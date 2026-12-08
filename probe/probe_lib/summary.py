"""SUMMARY-<time>.txt: one line per test from every evidence file of evidence/ (port of write-summary.ps1 v1.0:
per test the newest run that passed, else the newest run; only the newest SUMMARY file is kept), plus the
failing variants of the chosen full test by name."""

import os

from . import verdict
from .evidence import list_files
from .util import SECRETS, local_utc, machine_id, now, stamp, write_atomic


def tests(ctx):
    return [("smoke", ctx.evname("smoke"), "0 smoke test (Xray + sing-box, one fingerprint)"),
            ("tunnel-xray", ctx.evname("full"), "1 tunnel test, Xray"),
            ("tunnel-sing-box", ctx.evname("full"), "2 router-engine test, sing-box Vision"),
            ("monitor", ctx.evname("monitor"), "3 monitor")]


REQUIRED = ("tunnel-xray", "tunnel-sing-box", "monitor")


def pick(files, key):
    """(chosen file info or None, its result text, number of runs)."""
    runs = []
    for f in files:
        res = f["results"].get(key)
        if res is None:
            res = "INCOMPLETE (%s)" % (f["status"] or "no status line")
        runs.append((f, res))
    if not runs:
        return None, "NOT RUN", 0
    for f, res in runs:
        if res.split()[0] in ("PASS", "GO"):
            return f, res, len(runs)
    return runs[0][0], runs[0][1], len(runs)


def build(ctx):
    t = now()
    out = ["==== PROBE SUMMARY ====",
           "Script:     probe.py summary v1.0 (package %s)" % ctx.name,
           "Written:    %s" % local_utc(t),
           ""]
    final = {}
    for key, evname, label in tests(ctx):
        f, res, n = pick(list_files(ctx.evdir, evname), key)
        final[key] = res.split()[0] if res else "NOT"
        out.append("%-42s %s" % (label, res))
        out.append("%-42s from %s (%d run(s))" % ("", f["file"] if f else "-", n))
        if key == "tunnel-sing-box" and f:
            for line in f["lines"]:
                if line.startswith("Failing variants:"):
                    out.append("%-42s %s" % ("", line))
    out.append("")
    words = [final[k] for k in REQUIRED]
    o = verdict.overall(words)
    out.append("Overall:    %s (%d of %d required tests PASS)" % (o, words.count("PASS"), len(REQUIRED)))
    out.append("Machine:    %s (hash of the computer name)" % machine_id())
    out += ["",
            "Pass criteria:",
            "  tunnel test (Xray):   at least one Vision variant PASS (exit address = server, blocked-site series,",
            "                        full download complete, >= 80% of the blocked sites (group A) open).",
            "  sing-box test:        at least one sing-box Vision variant PASS (same checks), any fingerprint.",
            "  monitor:              the minimum hours including the evening, >= 97% OK cycles per link, no outage >= 1 h.",
            "  smoke test:           informational (GO / PARTIAL / STOP), not required.",
            "",
            "Every evidence file:"]
    for f in sorted(os.listdir(ctx.evdir)):
        if f.startswith("EVIDENCE-") and f.endswith(".txt"):
            st = ""
            try:
                with open(os.path.join(ctx.evdir, f), encoding="utf-8", errors="replace") as fh:
                    for line in fh:
                        if line.startswith("Status:"):
                            st = line.split(":", 1)[1].strip()
                            break
            except OSError:
                pass
            out.append("  %s  %s" % (f, st or "(no status line)"))
    out.append("==== END ====")
    return SECRETS.redact("\n".join(out) + "\n"), t


def write(ctx):
    text, t = build(ctx)
    path = os.path.join(ctx.evdir, "SUMMARY-%s.txt" % stamp(t))
    write_atomic(path, text)
    for f in os.listdir(ctx.evdir):
        if f.startswith("SUMMARY-") and f.endswith(".txt") and os.path.join(ctx.evdir, f) != path:
            try:
                os.remove(os.path.join(ctx.evdir, f))
            except OSError:
                pass
    return path, text


def write_safe(ctx):
    try:
        return write(ctx)
    except Exception:
        return None, ""
