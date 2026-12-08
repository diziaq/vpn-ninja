"""Tests for the findings of the independent review of 2026-12-08 (H1, M1-M3, M6, M7, L2, L4-L9; M4, M5, L1, L3 held:
monitor design decision pending). Each failed before its fix (M6, L8: guards that passed at once, see result.md)."""

import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from contextlib import redirect_stdout
from unittest import mock

import helpers
from probe_lib import app, check, clients, config, context, full, monitor, net, pack, smoke, ui, util

UUID_RE = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
HOME = os.path.expanduser("~")


def all_text(folder):
    out = []
    for dp, _, files in os.walk(folder):
        for f in files:
            p = os.path.join(dp, f)
            if f.endswith(".zip"):
                with zipfile.ZipFile(p) as z:
                    out += [z.read(n).decode("utf-8", "replace") for n in z.namelist()]
            else:
                with open(p, encoding="utf-8", errors="replace") as fh:
                    out.append(fh.read())
    return "\n".join(out)


class Base(unittest.TestCase):
    def setUp(self):
        util.SECRETS._values.clear()
        util.SECRETS._paths = []
        self.k = helpers.Keys()
        self.root = helpers.make_package(self.k)
        self.ini = os.path.join(self.root, "probe.ini")

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)
        util.SECRETS._values.clear()
        util.SECRETS._paths = []

    def write_ini(self, text):
        with open(self.ini, "w", encoding="utf-8") as f:
            f.write(text)

    def ctx(self):
        return context.Ctx(self.root, echo=None)


def quiet_check(ctx):
    """run_check without network or programs: no bin folder (a FIX), a fake direct answer and clock."""
    with mock.patch.object(net, "fetch", return_value=net.Result(0, "200")), \
            mock.patch.object(check, "_clock", return_value=0.0):
        return check.run_check(ctx)


class H1SecretsTest(Base):
    def link_in_sites(self):
        t = helpers.filled(self.k)
        return t.replace("    https://www.ozon.ru/", "    https://www.ozon.ru/\n    " + helpers.vision_link(self.k))

    def test_validator_messages_never_echo_a_link(self):
        cfg, probs = config.parse_text(self.link_in_sites(), helpers.package())
        text = "\n".join(str(p) for p in probs)
        self.assertTrue(probs)
        for s in (self.k.uuid, self.k.pbk):
            self.assertNotIn(s, text)
        self.assertNotRegex(text, r"vless://\w")
        cfg, probs = config.parse_text(helpers.filled(self.k, exit_check=helpers.vision_link(self.k)), helpers.package())
        self.assertNotIn(self.k.uuid, "\n".join(str(p) for p in probs))

    def test_secrets_are_registered_even_when_the_config_is_invalid(self):
        self.write_ini(self.link_in_sites())
        ctx = self.ctx()
        self.assertIsNone(ctx.load_config())
        for s in (self.k.uuid, self.k.pbk, self.k.sid):
            self.assertIn(s, util.SECRETS.values())

    def test_check_and_pack_never_carry_a_link_from_a_wrong_key(self):
        self.write_ini(self.link_in_sites())
        ctx = self.ctx()
        with redirect_stdout(io.StringIO()):
            quiet_check(ctx)
            pack.run(ctx, lambda s: None)
        text = all_text(ctx.evdir)
        for z in os.listdir(self.root):
            if z.endswith(".zip"):
                with zipfile.ZipFile(os.path.join(self.root, z)) as zf:
                    text += "\n".join(zf.read(n).decode() for n in zf.namelist())
        for s in (self.k.uuid, self.k.pbk):
            self.assertNotIn(s, text)
        self.assertNotRegex(text, r"vless://\w")

    def test_pack_refuses_a_file_with_an_unknown_uuid_or_a_link(self):
        ctx = self.ctx()
        for bad in (str(__import__("uuid").uuid4()), "vless" + "://abc@host:1"):
            for f in os.listdir(ctx.evdir):
                os.remove(os.path.join(ctx.evdir, f))
            with open(os.path.join(ctx.evdir, "EVIDENCE-smoke-20261208-100000.txt"), "w") as f:
                f.write("Status:     PASS\nsomething %s\n" % bad)
            said = []
            self.assertIsNone(pack.run(ctx, said.append))
            self.assertIn("NOT PACKED", " ".join(said))
            self.assertNotIn(bad, " ".join(said))


class M1PathsTest(Base):
    def test_no_absolute_folder_or_home_in_check_or_error_evidence(self):
        ctx = self.ctx()
        with redirect_stdout(io.StringIO()):
            quiet_check(ctx)
            try:
                raise ValueError("boom")
            except ValueError as e:
                app.record_error(ctx, e, "test")
        text = all_text(ctx.evdir)
        self.assertIn("Traceback", text)
        for p in {ctx.root, os.path.realpath(ctx.root), HOME}:
            self.assertNotIn(p, text)


class M2PasteTest(Base):
    def test_set_value_adds_a_deleted_key_under_its_section(self):
        t = re.sub(r"(?m)^link_vision = .*\n", "", helpers.template())
        self.write_ini(t)
        config.set_value(self.ini, "server", "link_vision", helpers.vision_link(self.k))
        with open(self.ini, encoding="utf-8") as f:
            cfg, probs = config.parse_text(f.read(), helpers.package())
        self.assertNotIn("[server] link_vision", [p.key for p in probs])

    def test_paste_with_the_line_deleted_reaches_the_menu(self):
        t = re.sub(r"(?m)^link_vision = .*\n", "", helpers.filled(self.k))
        self.write_ini(t)
        ctx = self.ctx()
        ctx.load_config()
        answers = ["y", helpers.vision_link(self.k), "y", "m"]
        out = io.StringIO()
        with mock.patch("builtins.input", side_effect=answers), redirect_stdout(out), \
                mock.patch.object(check, "run_check", side_effect=lambda c: (c.load_config(), [("x", "FIX", "y")])[1]):
            self.assertTrue(app.do_check(ctx))
        self.assertIn("Written into", out.getvalue())
        self.assertIsNotNone(ctx.load_config())

    def test_error_outside_the_menu_does_not_say_back_to_the_menu(self):
        ctx = self.ctx()
        out = io.StringIO()
        with redirect_stdout(out), mock.patch.object(app, "Ctx", return_value=ctx), \
                mock.patch.object(app, "_signals"), mock.patch.object(app, "do_check", side_effect=KeyError("x")):
            rc = app.main([])
        self.assertEqual(rc, 1)
        self.assertNotIn("Back to the menu", out.getvalue())


def fake_program(folder):
    """A stand-in client program: runs until killed (a python script, so its command line holds its path)."""
    p = os.path.join(folder, "fakeclient")
    with open(p, "w") as f:
        f.write("#!%s\nimport time\ntime.sleep(60)\n" % sys.executable)
    os.chmod(p, 0o755)
    return p


class M3ClientCleanupTest(Base):
    def test_ctrl_c_during_the_start_wait_stops_the_started_program(self):
        exe = fake_program(self.root)
        k = helpers.Keys()
        from probe_lib import links
        link, _ = links.parse(helpers.vision_link(k))
        started = []
        real = subprocess.Popen

        def rec(*a, **kw):
            p = real(*a, **kw)
            started.append(p)
            return p
        with mock.patch.object(clients.subprocess, "Popen", side_effect=rec), \
                mock.patch.object(clients, "tcp_ok", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                clients.Client("xray", exe, link, "chrome", 1, self.root, "t", wait_sec=5)
        self.assertEqual(len(started), 1)
        started[0].wait(5)
        self.assertIsNotNone(started[0].poll())

    def test_stop_all_stops_every_running_client(self):
        exe = fake_program(self.root)
        from probe_lib import links
        link, _ = links.parse(helpers.vision_link(self.k))
        with mock.patch.object(clients, "tcp_ok", return_value=True):
            c = clients.Client("xray", exe, link, "chrome", 1, self.root, "t", wait_sec=5)
        self.assertTrue(c.alive())
        clients.stop_all()
        c.proc.wait(5)
        self.assertFalse(c.alive())






class FakeClock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


def fake_client_class(clock, starts, up=True):
    class C:
        def __init__(self, kind, exe, link, fp, port, logdir, tag, wait_sec=10):
            starts.append(clock.t)
            clock.t += wait_sec if not up else 0.2
            self.up, self.port, self.kind = up, port, kind

        def stop(self):
            pass

        def tail(self, n=5):
            return []

        def alive(self):
            return True
    return C


class M6SmokeBudgetTest(Base):
    def test_budget_and_worst_case_stay_under_110_seconds(self):
        self.assertLessEqual(smoke.BUDGET, 110)
        ctx = self.ctx()
        ctx.load_config()
        from probe_lib import links as lm
        ctx.cfg.links = {"l%d" % i: lm.parse(helpers.vision_link(self.k, port=1000 + i, name="v%d" % i))[0]
                         for i in range(6)}
        ctx.cfg.link_keys = list(ctx.cfg.links)
        ctx.versions = {"xray": "x", "sing-box": "s"}
        ctx.exes = {"xray": "x", "sing-box": "s"}
        clock, starts = FakeClock(), []

        def slow_tcp(host, port, timeout):
            clock.t += timeout
            return True

        def slow_text(url, max_time, port=None):
            clock.t += max_time
            return ""
        with mock.patch.object(smoke, "monotonic", clock), mock.patch.object(smoke, "Client", fake_client_class(clock, starts)), \
                mock.patch.object(net, "tcp_ok", slow_tcp), mock.patch.object(net, "text_via", slow_text), \
                mock.patch.object(net, "free_port", lambda p: p), redirect_stdout(io.StringIO()):
            smoke.run(ctx)
        self.assertTrue(starts)
        self.assertLessEqual(max(starts), smoke.BUDGET - 5)
        self.assertLessEqual(clock.t, 110)


class L2MonitorErrorTest(Base):
    """L2 after the foreground-monitor decision: an unexpected error in a cycle ends the monitor with its evidence
    complete, the traceback only in the evidence, and the lock released."""

    def test_an_unexpected_error_in_the_monitor_is_recorded_not_shown(self):
        ctx = self.ctx()
        ctx.load_config()
        ctx.exes, ctx.versions = {"xray": "x"}, {"xray": "x"}
        out = io.StringIO()
        with redirect_stdout(out), mock.patch.object(monitor, "Client", fake_client_class(FakeClock(), [])), \
                mock.patch.object(net, "text_via", return_value=""), mock.patch.object(net, "free_port", lambda p: p), \
                mock.patch.object(net, "fetch", side_effect=RuntimeError("disk")), \
                mock.patch.object(monitor, "_keep_awake", return_value=("no (test)", lambda: None)):
            ev = monitor.run(ctx, print)
        self.assertNotIn("Traceback", out.getvalue())
        with open(ev.path, encoding="utf-8") as f:
            text = f.read()
        self.assertIn("FAILED: disk", text)
        self.assertIn("Traceback", text)
        self.assertFalse(os.path.exists(os.path.join(ctx.work, "monitor.lock")))


class L4VariantErrorTest(Base):
    def test_one_failing_variant_does_not_end_the_full_test(self):
        self.write_ini(helpers.filled(self.k, series_gap_seconds="0"))
        ctx = self.ctx()
        ctx.load_config()
        ctx.versions = {"xray": "x", "sing-box": "s"}
        ctx.exes = {"xray": "x", "sing-box": "s"}
        calls = []

        def text(url, max_time, port=None):
            calls.append(1)
            if len(calls) == 1:
                raise RuntimeError("unexpected")
            return "203.0.113.10"
        with mock.patch.object(full, "Client", fake_client_class(FakeClock(), [])), \
                mock.patch.object(net, "text_via", text), mock.patch.object(net, "free_port", lambda p: p), \
                mock.patch.object(net, "fetch", return_value=net.Result(0, "200", 20000000)), redirect_stdout(io.StringIO()):
            ev = full.run(ctx)
        with open(ev.path, encoding="utf-8") as f:
            text_ev = f.read()
        self.assertEqual(len(re.findall(r"(?m)^Variant verdict: ", text_ev)), 8)
        self.assertIn("Status:     PASS", text_ev)   # one Xray Vision variant FAIL (its error), the others PASS
        self.assertIn("unexpected", text_ev)


class L5DnsTest(unittest.TestCase):
    def test_a_slow_name_lookup_is_bounded(self):
        def slow(*a, **kw):
            time.sleep(6)
            raise socket.gaierror("slow")
        t0 = time.monotonic()
        with mock.patch.object(socket, "getaddrinfo", slow):
            self.assertFalse(net.tcp_ok("slow.example", 443, 1))
        self.assertLess(time.monotonic() - t0, 3)


class L6EchoTest(unittest.TestCase):
    def test_a_long_wrong_answer_is_not_echoed(self):
        long_answer = "vless" + "://" + "x" * 40
        out = io.StringIO()
        with mock.patch("builtins.input", side_effect=[long_answer, "0"]), redirect_stdout(out):
            ui.choose("x", [("0", "a")], "0")
        self.assertNotIn(long_answer, out.getvalue())
        self.assertNotIn("x" * 21, out.getvalue())


class L8DefaultsTest(unittest.TestCase):
    def test_template_values_equal_the_code_defaults(self):
        import configparser
        cp = configparser.ConfigParser(interpolation=None)
        cp.read_string(helpers.template())
        for sec in ("tests", "machine"):
            for key, (kind, default, hint) in config.SCHEMA[sec].items():
                self.assertEqual(cp.get(sec, key).strip(), default, "[%s] %s" % (sec, key))


class M7UnpackTest(unittest.TestCase):
    def read(self, *p):
        with open(os.path.join(helpers.PROBE, *p), encoding="utf-8") as f:
            return f.read()

    def test_readmes_say_unpack_first_and_launchers_check_it(self):
        # the rendered READMEs: tests/test_build.py (ReadmeTest)
        self.assertIn('if not exist "%~dp0probe.py"', self.read("START.cmd"))
        self.assertIn("Extract the zip first", self.read("START.cmd"))
        self.assertIn("Extract the zip first", self.read("START.command"))

    def test_start_cmd_checks_that_python_runs(self):
        t = self.read("START.cmd")
        self.assertNotIn("where python", t)
        self.assertIn('-c "import sys', t)


if __name__ == "__main__":
    unittest.main()
