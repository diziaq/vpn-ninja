"""The check (always first, under 30 s): Python, curl, the client programs, probe.ini, local ports, the clock and
plain internet. Ends with a table OK / FIX; writes EVIDENCE-check-<time>.txt."""

import email.utils
import platform
import sys
import time

from . import clients, net
from .evidence import Evidence
from .util import MACOS, WINDOWS, run

OK, FIX, INFO = "OK", "FIX", "INFO"


def _clock(url):
    """Seconds this machine's clock is off (positive: ahead), from the Date header of url; None without an answer."""
    exe = net.curl_path()
    if not exe:
        return None
    rc, out = run([exe, "-s", "-I", "-m", "8", "-A", net.UA, url], 15)
    for line in out.splitlines():
        if line.lower().startswith("date:"):
            try:
                t = email.utils.parsedate_to_datetime(line.split(":", 1)[1].strip()).timestamp()
                return time.time() - t
            except (TypeError, ValueError):
                return None
    return None


def run_check(ctx):
    """Returns the list of rows (item, OK|FIX|INFO, text). ctx.cfg, ctx.exes, ctx.versions are set as found."""
    ev = Evidence(ctx.evdir, "check", ctx.evname("check"), ctx.name, echo=None)
    rows = []

    def add(item, state, text):
        rows.append((item, state, text))
        ev.say("%-14s %-4s %s" % (item, state, text))

    try:
        v = sys.version_info
        add("Python", OK if v >= (3, 9) else FIX,
            "%d.%d.%d" % v[:3] if v >= (3, 9) else "%d.%d is too old: Python 3.9 or newer is needed" % v[:2])
        c = net.curl_path()
        if c:
            rc, out = run([c, "--version"], 10)
            add("curl", OK, (out.splitlines() or ["curl"])[0][:60])
        else:
            add("curl", FIX, "curl is missing. Windows 10/11 and macOS have it built in; on Linux install curl.")
        # programs
        if MACOS:
            rc, _ = run(["xattr", "-dr", "com.apple.quarantine", ctx.root], 60)
            add("Download mark", OK if rc == 0 else INFO,
                "removed from this folder (macOS would block the programs)" if rc == 0 else
                "could not remove it (the check of the programs below tells whether it matters)")
        ctx.load_config()
        want = clients.auto_set()
        ctx.bin_set = want
        try:
            wrong = clients.wrong_bundle(ctx.bundle, want, ctx.name)
            if wrong:
                raise clients.BinProblem(wrong)
            ctx.exes = clients.prepare(ctx.root, want)
            for name, exe in ctx.exes.items():
                ver = clients.version(exe, 20 if name == "xray" else 60)
                ctx.versions[name] = ver
                add(name, OK if ver else FIX,
                    "%s (%s)" % (ver[:60], want) if ver else
                    "does not start (%s). %s" % (want, "The antivirus or a policy blocks it: tell the agent."
                                                 if WINDOWS else "Tell the agent the message above, if any."))
        except clients.BinProblem as e:
            ctx.exes = {}
            add("Programs", FIX, str(e))
        # probe.ini
        if ctx.problems:
            for p in ctx.problems:
                add("probe.ini", FIX, str(p))
        else:
            add("probe.ini", OK, "complete: %s; server %s" % (", ".join(
                "%s %s:%d" % (k, l.host, l.port) for k, l in ctx.link_list()) or "no links", ctx.cfg.server["label"]))
        # local ports
        base = ctx.cfg.machine["port_base"] if ctx.cfg else 10800
        free = [p for p in range(base, base + 40) if net.port_free(p)]
        add("Local ports", OK if len(free) >= 10 else FIX,
            "%d of 40 free from 127.0.0.1:%d" % (len(free), base) if len(free) >= 10 else
            "only %d of 40 free from %d: set another port_base in [machine] of probe.ini" % (len(free), base))
        # clock and plain internet
        direct = ctx.cfg.tests["direct_url"] if ctx.cfg else "https://ya.ru/"
        r = net.fetch(direct, 10)
        if r.any_answer:
            add("Internet", OK, "plain line reaches %s (HTTP %s)" % (direct, r.http))
        else:
            add("Internet", FIX, "no answer from %s without VPN (curl exit %d). Check this computer's network "
                                 "connection, then check again." % (direct, r.exit))
        off = _clock(direct) if r.any_answer else None
        if off is None:
            add("Clock", INFO, "not compared (no answer from %s)" % direct)
        elif abs(off) <= 120:
            add("Clock", OK, "within %d s of %s" % (abs(off), direct.split("/")[2]))
        else:
            add("Clock", FIX, "%s by %d minutes. Set date and time to automatic in the system settings, then check "
                              "again." % ("ahead" if off > 0 else "behind", abs(off) // 60))
    except Exception as e:   # never a traceback on screen: into the evidence, one line on screen
        ev.error(e, "check")
        add("Check", FIX, "the check itself failed (%s); details are in %s" % (e.__class__.__name__, ev.path))
    fixes = sum(1 for _, s, _ in rows if s == FIX)
    ev.status = "PASS" if not fixes else "FAIL (%d item(s) to fix)" % fixes
    ev.params = "python=%s; os=%s %s; bin_set=%s; ini=%s" % (platform.python_version(), platform.system(),
                                                              platform.machine(), ctx.bin_set or "-", ctx.rel(ctx.ini))
    ev.say("Result check: %s" % ev.status)
    ev.save()
    return rows


def show(rows, say=print):
    say("")
    say("Check of this computer and probe.ini")
    say("-" * 72)
    for item, state, text in rows:
        say("%-4s %-14s %s" % (state, item, text))
    say("-" * 72)
