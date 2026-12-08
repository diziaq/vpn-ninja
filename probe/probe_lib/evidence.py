"""Evidence files: one per stage run, EVIDENCE-<name>-<yyyyMMdd-HHmmss>.txt in evidence/, the shared header
(script and version, run ID, machine hash, times, Status line, parameters), written also on Ctrl+C or an error
(Status INCOMPLETE), every secret masked on the way out."""

import os
import re
import traceback

from . import VERSION
from .util import SECRETS, fmt_dur, local_utc, machine_id, now, stamp, write_atomic

STAGE_VERSIONS = {"check": "1.0", "smoke": "1.0", "full": "1.0", "monitor": "1.0", "summary": "1.0", "pack": "1.0"}
NAME_RE = re.compile(r"^EVIDENCE-(.+)-(\d{8}-\d{6})\.txt$")


class Evidence:
    """Collects the lines of one stage run; save() writes the file (atomically: never half a file)."""

    def __init__(self, evdir, stage, name, package, echo=print):
        self.evdir, self.stage, self.name, self.package = evdir, stage, name, package
        self.started = now()
        self.stamp = stamp(self.started)
        self.machine = machine_id()
        self.run_id = "%s-%s-%s" % (name, self.stamp, self.machine)
        self.path = os.path.join(evdir, "EVIDENCE-%s-%s.txt" % (name, self.stamp))
        self.params = ""
        self.results = []    # what the person saw (and the Result lines)
        self.detail = []     # one row per check
        self.errors = []     # exceptions, with their traceback (masked)
        self.status = "INCOMPLETE (interrupted: Ctrl+C or window closed)"
        self.updated_note = ""
        self.echo = echo

    def say(self, line=""):
        line = SECRETS.redact(line)
        self.results.append(line)
        if self.echo:
            self.echo(line)

    def note(self, line):
        """Into the evidence only (not on the screen)."""
        self.results.append(SECRETS.redact(line))

    def row(self, *cols):
        self.detail.append(SECRETS.redact("  ".join(str(c) for c in cols)))

    def error(self, exc=None, where=""):
        if exc is None:
            text = where
        else:
            text = "%s%s" % (where + ": " if where else "",
                             "".join(traceback.format_exception(type(exc), exc, exc.__traceback__)).strip())
        self.errors.append(SECRETS.redact(text))

    def render(self, finished=None, running=False):
        t = finished or now()
        out = ["==== PROBE EVIDENCE ====",
               "Script:     probe.py %s v%s (probe framework v%s, package %s)" %
               (self.stage, STAGE_VERSIONS.get(self.stage, "1.0"), VERSION, self.package),
               "Run ID:     %s" % self.run_id,
               "Machine:    %s (hash of the computer name)" % self.machine,
               "Started:    %s" % local_utc(self.started)]
        if running:
            out.append("Updated:    %s (%s running)" % (local_utc(t), fmt_dur((t - self.started).total_seconds())))
        else:
            out.append("Finished:   %s (%d s)" % (local_utc(t), (t - self.started).total_seconds()))
        out += ["Status:     %s" % self.status,
                "Parameters: %s" % self.params,
                "",
                "---- Results ----"] + self.results + [""]
        if self.detail:
            out += ["---- Detail ----"] + self.detail + [""]
        out += ["---- Errors during run (for diagnosis) ----"] + (self.errors or ["(none)"]) + ["==== END ===="]
        return SECRETS.redact("\n".join(out) + "\n")

    def save(self, running=False):
        """Never raises: a failed write is reported on the screen once."""
        try:
            write_atomic(self.path, self.render(running=running))
            return True
        except OSError as e:
            if self.echo:
                self.echo("WARNING: could not write the evidence file %s (%s)" % (self.path, e))
            return False


def parse_file(path):
    """The header fields and Result lines of an evidence file: dict with name, stamp, status, results{key: text},
    lines (all lines)."""
    base = os.path.basename(path)
    m = NAME_RE.match(base)
    info = {"file": base, "path": path, "name": m.group(1) if m else "", "stamp": m.group(2) if m else "",
            "status": "", "results": {}, "lines": []}
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            info["lines"] = f.read().splitlines()
    except OSError:
        return info
    for line in info["lines"]:
        if line.startswith("Status:") and not info["status"]:
            info["status"] = line.split(":", 1)[1].strip()
        r = re.match(r"^Result ([\w-]+): (.*)$", line)
        if r:
            info["results"][r.group(1)] = r.group(2).strip()
    return info


def list_files(evdir, name):
    """Evidence files of one name, newest first (names end in yyyyMMdd-HHmmss)."""
    try:
        files = [f for f in os.listdir(evdir) if NAME_RE.match(f) and NAME_RE.match(f).group(1) == name]
    except OSError:
        return []
    return [parse_file(os.path.join(evdir, f)) for f in sorted(files, reverse=True)]
