"""Where the session stands, from the evidence already present (so the menu resumes after a closed window or a
restart), the recommended next stage, and the reasons a stage should not run now."""

import glob
import os

from .evidence import list_files


def word(text):
    return (text or "").split()[0] if text else ""


class State:
    def __init__(self, smoke="", full_runs=0, full_complete=0, full_status="", monitor_running=False,
                 monitor_files=0, monitor_result="", monitor_ready=False, packed_after_last=False):
        self.smoke = smoke                  # '' (none), GO, PARTIAL, STOP, INCOMPLETE
        self.full_runs = full_runs
        self.full_complete = full_complete
        self.full_status = full_status
        self.monitor_running = monitor_running
        self.monitor_files = monitor_files
        self.monitor_result = monitor_result  # newest monitor file's Result monitor first word
        self.monitor_ready = monitor_ready    # running and every link has a final verdict (min time reached)
        self.packed_after_last = packed_after_last


def gather(ctx, monitor_info=None):
    s = State()
    sm = list_files(ctx.evdir, ctx.evname("smoke"))
    if sm:
        r = sm[0]["results"].get("smoke")
        s.smoke = word(r) if r and not sm[0]["status"].startswith("INCOMPLETE") else "INCOMPLETE"
    fl = list_files(ctx.evdir, ctx.evname("full"))
    s.full_runs = len(fl)
    s.full_complete = sum(1 for f in fl if not f["status"].startswith("INCOMPLETE"))
    s.full_status = fl[0]["status"] if fl else ""
    mf = list_files(ctx.evdir, ctx.evname("monitor"))
    s.monitor_files = len(mf)
    s.monitor_running = bool(monitor_info)
    if mf:
        s.monitor_result = word(mf[0]["results"].get("monitor", ""))
        if monitor_info:
            verdicts = [l.split("VERDICT:", 1)[1].strip() for l in mf[0]["lines"] if "VERDICT:" in l]
            s.monitor_ready = bool(verdicts) and all(v.startswith(("PASS", "FAIL")) for v in verdicts)
    newest_ev = max([os.path.getmtime(p) for p in glob.glob(os.path.join(ctx.evdir, "EVIDENCE-*.txt"))
                     if "EVIDENCE-%s-" % ctx.evname("pack") not in p and "EVIDENCE-%s-" % ctx.evname("check") not in p]
                    or [0])
    packs = [os.path.getmtime(p) for p in glob.glob(os.path.join(ctx.root, "probe-evidence-*.zip"))]
    s.packed_after_last = bool(packs) and newest_ev > 0 and max(packs) >= newest_ev
    return s


def recommend(s):
    """The menu key of the recommended next stage, and why."""
    if s.monitor_running:
        if s.monitor_ready:
            return "4", "the monitor has run long enough for its verdict: stop it (Ctrl+C in its window)"
        return "3", "the monitor is running in another window: look at its status (it needs its minimum hours incl. the evening)"
    if s.smoke in ("", "INCOMPLETE"):
        return "0", "start with the smoke test (2 minutes)"
    if s.smoke == "STOP":
        return "5", "the smoke test said STOP: pack the evidence and send it"
    if s.full_complete == 0:
        return "1", "the smoke test passed: run the full tunnel test"
    if s.monitor_files == 0:
        return "2", "the full test is done: start the monitor (best in the late afternoon)"
    if s.monitor_result not in ("PASS", "FAIL", "PARTIAL"):
        if not s.packed_after_last:
            return "2", "the monitor ran too short for a verdict: start it again (or pack what is there: 5)"
    if not s.packed_after_last:
        return "5", "pack the evidence and send it"
    return "q", "everything is packed: you are done"


def warning(key, s):
    """A reason not to run stage `key` now (asked to confirm), or ''. Stage 2 while a monitor runs is refused
    elsewhere."""
    if key == "1":
        if s.smoke == "STOP":
            return "The smoke test said STOP: no link carries traffic from here. The full test would only fail slowly."
        if s.smoke in ("", "INCOMPLETE"):
            return "There is no finished smoke test yet (2 minutes; it tells whether the full test is worth it)."
        if s.full_complete >= 2:
            return "The full test has already run %d times; repeating it does not add much." % s.full_complete
        if s.monitor_running:
            return "The monitor is running: both tests at once slow each other down."
    if key == "0" and s.monitor_running:
        return "The monitor is running: both tests at once slow each other down."
    if key == "2" and not s.monitor_running:
        if s.smoke == "STOP":
            return "The smoke test said STOP: no link carries traffic from here."
        if s.full_complete == 0:
            return "The full tunnel test has not run yet (the runbook runs it before the monitor)."
    if key == "5" and s.monitor_running:
        return "The monitor is still running: the pack will hold its results only up to now."
    return ""
