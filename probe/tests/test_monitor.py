"""The monitor in the foreground of its own window (user decision 2026-12-08): one lock (O_EXCL, stale when its
process is gone or is not python running probe), Ctrl+C stops it cleanly with the evidence complete."""

import io
import json
import os
import shutil
import subprocess
import sys
import time
import unittest
from contextlib import redirect_stdout
from unittest import mock

import helpers
from probe_lib import context, monitor, net, util


class FakeClient:
    def __init__(self, kind, exe, link, fp, port, logdir, tag, wait_sec=10):
        self.up, self.port, self.pid, self.proc = True, port, 0, None

    def alive(self):
        return True

    def stop(self):
        pass

    def tail(self, n=5):
        return []


class Base(unittest.TestCase):
    def setUp(self):
        self.k = helpers.Keys()
        self.root = helpers.make_package(self.k)
        with open(os.path.join(self.root, "probe.ini"), "w", encoding="utf-8") as f:
            f.write(helpers.filled(self.k, monitor_interval_seconds="5", monitor_large_every="2"))
        self.ctx = context.Ctx(self.root, echo=None)
        self.ctx.load_config()
        self.ctx.exes = {"xray": "x"}
        self.ctx.versions = {"xray": "Xray 26.11.9"}
        self.lock = os.path.join(self.ctx.work, "monitor.lock")

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)
        util.SECRETS._values.clear()


class LockTest(Base):
    def test_a_live_probe_holds_the_lock_and_a_stale_one_is_taken_over(self):
        holder = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)", "probe.py"])
        other = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        try:
            time.sleep(0.3)
            with open(self.lock, "w") as f:
                json.dump({"pid": holder.pid, "started": "x"}, f)
            self.assertIsNone(monitor.acquire(self.ctx, "e"))          # a live probe: refused
            with open(self.lock, "w") as f:
                json.dump({"pid": other.pid}, f)
            self.assertIsNotNone(monitor.acquire(self.ctx, "e"))       # alive, but not running probe: stale
            monitor.release(self.ctx)
            with open(self.lock, "w") as f:
                json.dump({"pid": 999999}, f)
            info = monitor.acquire(self.ctx, "e")                       # gone: stale
            self.assertEqual(info["pid"], os.getpid())
            monitor.release(self.ctx)
            self.assertFalse(os.path.exists(self.lock))
        finally:
            for p in (holder, other):
                p.kill()
                p.wait()

    def test_release_leaves_another_process_lock_alone(self):
        with open(self.lock, "w") as f:
            json.dump({"pid": 999999}, f)
        monitor.release(self.ctx)
        self.assertTrue(os.path.exists(self.lock))


class RunTest(Base):
    def run_monitor(self, cycles_before_ctrl_c):
        clock = [1000.0]   # fake time: one interval (5 s) per cycle; Ctrl+C during the wait after the given cycle

        def sleep(s):
            clock[0] += s
            if clock[0] >= 1000.0 + cycles_before_ctrl_c * 5:
                raise KeyboardInterrupt()
        out = io.StringIO()
        with mock.patch.object(monitor, "Client", FakeClient), mock.patch.object(monitor.time, "sleep", sleep), \
                mock.patch.object(monitor.time, "monotonic", lambda: clock[0]), \
                mock.patch.object(net, "fetch", return_value=net.Result(0, "204", 20000000)), \
                mock.patch.object(net, "text_via", return_value="203.0.113.10"), \
                mock.patch.object(net, "free_port", lambda p: p), mock.patch.object(monitor, "_keep_awake",
                                                                                   return_value=("no (test)", lambda: None)), \
                redirect_stdout(out):
            ev = monitor.run(self.ctx, print)
        return ev, out.getvalue()

    def test_ctrl_c_stops_it_cleanly_with_the_evidence_complete(self):
        ev, out = self.run_monitor(2)
        with open(ev.path, encoding="utf-8") as f:
            text = f.read()
        self.assertIn("(run STOPPED (Ctrl+C))", text)
        self.assertIn(" #2 direct=ok", text)
        self.assertIn("Result monitor: ", text)
        self.assertIn("leave this window open", out.lower())
        self.assertFalse(os.path.exists(self.lock))
        self.assertTrue([f for f in os.listdir(self.ctx.evdir) if f.startswith("SUMMARY-")])

    def test_a_second_monitor_is_refused(self):
        holder = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)", "probe.py"])
        try:
            time.sleep(0.3)
            with open(self.lock, "w") as f:
                json.dump({"pid": holder.pid, "started": "12:00", "evidence": "evidence/EVIDENCE-x.txt"}, f)
            said = []
            self.assertIsNone(monitor.run(self.ctx, said.append))
            self.assertIn("ALREADY RUNNING", " ".join(said))
        finally:
            holder.kill()
            holder.wait()

    def test_stop_explains_when_running_and_writes_the_summary_when_not(self):
        said = []
        monitor.stop(self.ctx, said.append)
        self.assertIn("not running", " ".join(said))
        with open(self.lock, "w") as f:
            json.dump({"pid": os.getpid(), "started": "12:00"}, f)
        said = []
        with mock.patch.object(monitor, "_is_probe", return_value=True):
            monitor.stop(self.ctx, said.append)
        self.assertIn("Ctrl+C", " ".join(said))


if __name__ == "__main__":
    unittest.main()
