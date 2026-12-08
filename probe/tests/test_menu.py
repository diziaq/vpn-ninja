"""Menu recommendation from the evidence state, and input handling: Enter, wrong keys, Ctrl+C, end of input."""

import io
import os
import shutil
import time
import unittest
from contextlib import redirect_stdout
from unittest import mock

import helpers
from probe_lib import app, context, state, ui, util


def ev(d, name, stamp, status, results=()):
    with open(os.path.join(d, "EVIDENCE-%s-%s.txt" % (name, stamp)), "w", encoding="utf-8") as f:
        f.write("==== PROBE EVIDENCE ====\nStatus:     %s\n" % status)
        for k, v in results:
            f.write("Result %s: %s\n" % (k, v))


class RecommendTest(unittest.TestCase):
    def setUp(self):
        self.k = helpers.Keys()
        self.root = helpers.make_package(self.k)
        self.ctx = context.Ctx(self.root, echo=None)
        self.e = self.ctx.evdir

    def tearDown(self):
        shutil.rmtree(self.root)
        util.SECRETS._values.clear()

    def rec(self, running=None):
        return state.recommend(state.gather(self.ctx, running))[0]

    def test_sequence(self):
        self.assertEqual(self.rec(), "0")
        ev(self.e, "smoke", "20261208-100000", "INCOMPLETE (interrupted)")
        self.assertEqual(self.rec(), "0")
        ev(self.e, "smoke", "20261208-100100", "PASS", [("smoke", "GO (3 of 3)")])
        self.assertEqual(self.rec(), "1")
        ev(self.e, "phase2b-tunnel", "20261208-100200", "INCOMPLETE (interrupted: Ctrl+C or window closed)")
        self.assertEqual(self.rec(), "1")
        ev(self.e, "phase2b-tunnel", "20261208-100300", "PASS", [("tunnel-xray", "PASS (5 of 5)")])
        self.assertEqual(self.rec(), "2")
        ev(self.e, "phase2c-monitor", "20261208-100400", "INCOMPLETE (RUNNING)", [("monitor", "INCOMPLETE (x)")])
        self.assertEqual(self.rec({"pid": 1}), "3")
        with open(os.path.join(self.e, "EVIDENCE-phase2c-monitor-20261208-100400.txt"), "a") as f:
            f.write("     VERDICT: PASS\n     VERDICT: FAIL\n")
        self.assertEqual(self.rec({"pid": 1}), "4")
        self.assertEqual(self.rec(), "2")      # stopped without a final verdict: start again
        ev(self.e, "phase2c-monitor", "20261208-200000", "PASS (all) (run STOPPED)", [("monitor", "PASS (all 2 link(s) pass)")])
        self.assertEqual(self.rec(), "5")
        time.sleep(0.05)
        open(os.path.join(self.root, "probe-evidence-x.zip"), "w").close()
        self.assertEqual(self.rec(), "q")

    def test_smoke_stop_recommends_pack_and_warns_before_the_full_test(self):
        ev(self.e, "smoke", "20261208-100100", "FAIL", [("smoke", "STOP (0 of 3)")])
        s = state.gather(self.ctx, None)
        self.assertEqual(state.recommend(s)[0], "5")
        self.assertIn("STOP", state.warning("1", s))
        self.assertIn("STOP", state.warning("2", s))

    def test_full_test_repeated_twice_warns(self):
        ev(self.e, "smoke", "20261208-100100", "PASS", [("smoke", "GO")])
        ev(self.e, "phase2b-tunnel", "20261208-100200", "FAIL")
        ev(self.e, "phase2b-tunnel", "20261208-100300", "PARTIAL")
        self.assertIn("already run 2 times", state.warning("1", state.gather(self.ctx, None)))


class InputTest(unittest.TestCase):
    def run_choose(self, answers, default="0"):
        out = io.StringIO()
        with mock.patch("builtins.input", side_effect=answers), redirect_stdout(out):
            r = ui.choose("What now?", [("0", "a"), ("1", "b"), ("q", "quit")], default)
        return r, out.getvalue()

    def test_enter_takes_the_recommended(self):
        self.assertEqual(self.run_choose([""], "1")[0], "1")

    def test_wrong_key_is_asked_again(self):
        r, out = self.run_choose(["7", "hello", " Q "])
        self.assertEqual(r, "q")
        self.assertEqual(out.count("is not one of the choices"), 2)

    def test_yes_no(self):
        with mock.patch("builtins.input", side_effect=["maybe", ""]), redirect_stdout(io.StringIO()):
            self.assertFalse(ui.yes_no("Run?", False))
        with mock.patch("builtins.input", side_effect=["Y"]):
            self.assertTrue(ui.yes_no("Run?", False))

    def test_end_of_input_is_quit(self):
        with mock.patch("builtins.input", side_effect=EOFError), redirect_stdout(io.StringIO()):
            with self.assertRaises(ui.Quit):
                ui.choose("x", [("0", "a")], "0")


class MenuTest(unittest.TestCase):
    def setUp(self):
        self.k = helpers.Keys()
        self.root = helpers.make_package(self.k)
        self.ctx = context.Ctx(self.root, echo=None)
        self.ctx.load_config()
        self.ctx.versions = {"xray": "Xray 26.11.9", "sing-box": "sing-box version 1.14.7"}

    def tearDown(self):
        shutil.rmtree(self.root)
        util.SECRETS._values.clear()

    def menu(self, answers, **patches):
        out = io.StringIO()
        with mock.patch("builtins.input", side_effect=answers), redirect_stdout(out), \
                mock.patch.object(app.monitor, "running", return_value=None):
            ps = [mock.patch.object(getattr(app, m), "run", side_effect=f) for m, f in patches.items()]
            for p in ps:
                p.start()
            try:
                app.menu(self.ctx)
            finally:
                for p in ps:
                    p.stop()
        return out.getvalue()

    def test_ctrl_c_in_a_stage_returns_to_the_menu(self):
        out = self.menu(["", "", "q"], smoke=KeyboardInterrupt)
        self.assertIn("Stopped. The evidence so far is written. Back to the menu.", out)
        self.assertIn("Bye.", out)

    def test_unexpected_error_is_recorded_not_shown_as_a_traceback(self):
        out = self.menu(["0", "", "q"], smoke=ValueError("bad thing " + self.k.uuid))
        self.assertNotIn("Traceback", out)
        self.assertIn("It is recorded in", out)
        files = [f for f in os.listdir(self.ctx.evdir) if f.startswith("EVIDENCE-error-")]
        self.assertEqual(len(files), 1)
        with open(os.path.join(self.ctx.evdir, files[0]), encoding="utf-8") as f:
            text = f.read()
        self.assertIn("Traceback", text)
        self.assertNotIn(self.k.uuid, text)

    def test_warning_is_confirmed_with_no_by_default(self):
        ran = []
        out = self.menu(["1", "", "q"], full=lambda ctx: ran.append(1))
        self.assertIn("no finished smoke test yet", out)
        self.assertEqual(ran, [])

    def test_ctrl_c_at_the_menu_prompt_ends_cleanly(self):
        out = io.StringIO()
        with mock.patch("builtins.input", side_effect=KeyboardInterrupt), redirect_stdout(out), \
                mock.patch.object(app, "do_check", return_value=True), mock.patch.object(app, "_signals"), \
                mock.patch.object(app, "Ctx", return_value=self.ctx):
            rc = app.main(["--config", self.ctx.ini])
        self.assertEqual(rc, 0)
        self.assertIn("Bye.", out.getvalue())


if __name__ == "__main__":
    unittest.main()
