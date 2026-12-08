"""tools/build-probe.py: one OS per bundle, the questions it asks, the names, the per-OS READMEs."""

import importlib.util
import io
import os
import unittest
from contextlib import redirect_stdout, redirect_stderr

import helpers
from probe_lib import clients

spec = importlib.util.spec_from_file_location("build_probe", os.path.join(os.path.dirname(helpers.PROBE), "tools",
                                                                        "build-probe.py"))
bp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bp)


def answers(*a):
    it = iter(a)
    return lambda prompt: next(it)


class AskTest(unittest.TestCase):
    def test_os_question_has_no_default_and_asks_again(self):
        out = io.StringIO()
        with redirect_stdout(out):
            r = bp.ask("Which OS?", bp.OSES, read=answers("", "7", "x", "2"), interactive=True)
        self.assertEqual(r, "mac")
        self.assertEqual(out.getvalue().count("Please type one of the numbers"), 3)

    def test_without_a_terminal_it_ends_with_exit_2(self):
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as e:
            bp.ask("Which OS?", bp.OSES, interactive=False)
        self.assertEqual(e.exception.code, 2)

    def test_cpu_question_takes_both_on_enter_and_says_how_to_find_out(self):
        for os_name, hint in (("mac", "About This Mac"), ("linux", "uname -m")):
            out = io.StringIO()
            with redirect_stdout(out):
                self.assertEqual(bp.choose_arch(os_name, None, read=answers(""), interactive=True), "both")
            self.assertIn(hint, out.getvalue())
            with redirect_stdout(io.StringIO()):
                self.assertEqual(bp.choose_arch(os_name, None, read=answers("3"), interactive=True), "x64")

    def test_windows_is_x64_only(self):
        self.assertEqual(bp.choose_arch("win", None, interactive=False), "x64")
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            bp.choose_arch("win", "arm64")


class NamesTest(unittest.TestCase):
    def test_names_and_sets(self):
        self.assertEqual(bp.bundle_name("p", "win", "x64", "ru"), "probe-p-win-ru")
        self.assertEqual(bp.bundle_name("p", "mac", "both", "ru"), "probe-p-mac-ru")
        self.assertEqual(bp.bundle_name("p", "linux", "arm64", "ru"), "probe-p-linux-arm64-ru")
        self.assertEqual(bp.bundle_sets("mac", "both"), ["mac-arm64", "mac-amd64"])
        self.assertEqual(bp.bundle_sets("linux", "x64"), ["linux-amd64"])
        self.assertEqual(bp.bundle_sets("win", "x64"), ["win-amd64"])

    def test_every_set_has_pins(self):
        pins = clients.load_pins()
        for o in ("win", "mac", "linux"):
            for a in ("both", "arm64", "x64") if o != "win" else ("x64",):
                for s in bp.bundle_sets(o, a):
                    self.assertIn(s, pins["sets"])


class ReadmeTest(unittest.TestCase):
    def test_each_readme_names_only_its_own_os_and_the_unpack_step(self):
        others = {"win": ("START.command", "start.sh"), "mac": ("START.cmd", "start.sh"), "linux": ("START.cmd", "START.command")}
        launcher = {"win": "START.cmd", "mac": "START.command", "linux": "start.sh"}
        for o, bad in others.items():
            for lang in ("en", "ru"):
                t = bp.render_readme(o, lang)
                self.assertIn(launcher[o], t)
                self.assertNotIn("{", t)
                for b in bad:
                    self.assertNotIn(b, t, (o, lang))
        self.assertIn("Extract All", bp.render_readme("win", "en"))
        self.assertIn("Извлечь все", bp.render_readme("win", "ru"))


class WrongBundleTest(unittest.TestCase):
    def test_the_probe_names_the_bundle_to_build(self):
        b = {"os": "mac", "arch": "x64", "sets": ["mac-amd64"]}
        self.assertEqual(clients.wrong_bundle(b, "mac-amd64", "p"), "")
        msg = clients.wrong_bundle(b, "mac-arm64", "p")
        self.assertIn("--os mac --arch arm64", msg)
        self.assertIn("About This Mac", msg)
        self.assertIn("--os linux --arch x64", clients.wrong_bundle(b, "linux-amd64", "p"))
        self.assertIn("not one the probe has programs for", clients.wrong_bundle(b, "win-arm64", "p"))
        self.assertEqual(clients.wrong_bundle(None, "linux-amd64", "p"), "")


if __name__ == "__main__":
    unittest.main()
