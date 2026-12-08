"""The one interactive entry point: check first, then the menu with the recommended stage on Enter."""

import argparse
import os
import signal
import sys

from . import VERSION, check, clients, config as configmod, full, links as linkmod, monitor, pack, smoke, state, summary, ui
from .context import Ctx
from .evidence import Evidence
from .util import SECRETS, mask


def _signals():
    """A closed window or a kill (SIGTERM, SIGHUP) is handled like Ctrl+C: the running stage writes its evidence."""
    def handler(signum, frame):
        raise KeyboardInterrupt()
    # Ctrl+C even when started with SIGINT ignored (a launcher that put it in the background)
    signal.signal(signal.SIGINT, signal.default_int_handler)
    for s in ("SIGTERM", "SIGHUP", "SIGBREAK"):
        if hasattr(signal, s):
            try:
                signal.signal(getattr(signal, s), handler)
            except (OSError, ValueError):
                pass


def record_error(ctx, exc, where, back=True):
    """An unexpected error: its traceback into an evidence file, one line on the screen."""
    try:
        ev = Evidence(ctx.evdir, "error", "error", ctx.name, echo=None)
        ev.error(exc, where)
        ev.status = "FAIL (unexpected error in %s)" % where
        ev.save()
        path = ev.path
    except Exception:
        path = "(could not be written)"
    ui.say("Something went wrong (%s). It is recorded in %s; send that file. %s" %
           (exc.__class__.__name__, path, "Back to the menu." if back else "The probe ends here; start it again."))


def offer_paste(ctx):
    """For each link that is missing or wrong: offer to paste it here and write it into probe.ini (confirmed)."""
    bad = [p for p in ctx.problems if p.key.startswith("[server] link_")]
    for p in bad:
        key = p.key.split()[-1]
        decl = next((d for d in ctx.package.get("links", []) if d["key"] == key), None)
        if not decl:
            continue
        what = decl.get("what", decl["transport"])
        if not ui.yes_no("Paste the %s link (%s) here now, instead of editing probe.ini?" % (what, key), True):
            continue
        while True:
            raw = ui.text("Paste the link (it is not shown) and press Enter, or just Enter to skip: ", hidden=True)
            if not raw:
                break
            link, probs = linkmod.parse(raw)
            if link and linkmod.transport(link) != decl["transport"]:
                probs = ["this is a %s link, but %s needs the %s link" % (linkmod.transport(link), key, decl["transport"])]
            if probs:
                ui.say("That link is not usable: %s." % "; ".join(probs))
                continue
            for s in link.secrets:
                SECRETS.add(s)
            ui.say("Read: %s" % link.describe())
            if ui.yes_no("Write it into probe.ini as %s?" % key, True):
                configmod.set_value(ctx.ini, "server", key, raw.strip())
                ui.say("Written into %s." % ctx.ini)
            break


def open_editor(path):
    """Notepad on Windows, TextEdit on macOS, the desktop's editor on Linux; never fatal."""
    from .util import MACOS, WINDOWS
    import subprocess
    cmd = ["notepad.exe", path] if WINDOWS else (["open", "-e", path] if MACOS else ["xdg-open", path])
    try:
        subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ui.say("probe.ini is open in the editor: fix, save, close it, then press Enter here.")
    except OSError:
        ui.say("Could not open an editor: open %s yourself." % path)


def do_check(ctx):
    """The check, repeated until everything is OK or the person goes on. Returns False to quit."""
    while True:
        ui.say("Checking this computer and probe.ini (under 30 seconds) ...")
        rows = check.run_check(ctx)
        check.show(rows, ui.say)
        fixes = [r for r in rows if r[1] == check.FIX]
        if not fixes:
            ui.say("Everything is ready.")
            return True
        ui.say("%d item(s) to fix. Each FIX line says what is wrong and how to fix it." % len(fixes))
        if any(p.key.startswith("[server] link_") for p in ctx.problems):
            offer_paste(ctx)
        c = ui.choose("Fix the items in probe.ini, save it, then come back here:",
                      [("", "(Enter) check again"), ("o", "open probe.ini in the text editor"),
                       ("m", "go to the menu anyway"), ("q", "quit")], "")
        if c == "o":
            open_editor(ctx.ini)
        if c == "m":
            return True
        if c == "q":
            return False


def ready(ctx, need_clients=True):
    if not ctx.cfg:
        ui.say("probe.ini is not complete yet (see the check). Choose c to check again after fixing it.")
        return False
    if need_clients and not ctx.versions.get("xray"):
        ui.say("The client programs are not ready (see the check). Choose c to check again.")
        return False
    return True


def menu(ctx):
    while True:
        info = monitor.running(ctx)
        st = state.gather(ctx, info)
        rec, why = state.recommend(st)
        mins = full.estimate_minutes(ctx) if ctx.cfg else 20
        hours = ctx.cfg.tests["monitor_min_hours"] if ctx.cfg else 3
        eve = ("%02d:00-%02d:00" % (ctx.cfg.tests["monitor_evening_from"], ctx.cfg.tests["monitor_evening_to"])
               if ctx.cfg else "19:00-23:00")
        ui.say("")
        ui.say("=" * 72)
        ui.say("PROBE %s  |  smoke: %s  full test runs: %d  monitor: %s" % (
            ctx.name, st.smoke or "not run", st.full_runs, "RUNNING" if info else (st.monitor_result or "not run")))
        ui.say("Next: %s." % why)
        options = [("0", "smoke test (under 2 minutes)"),
                   ("1", "full tunnel test, Xray then sing-box (about %d minutes)" % mins),
                   ("2", "run the monitor in this window (at least %g h incl. %s; Ctrl+C stops it)" % (hours, eve)),
                   ("3", "monitor status (when it runs in another window)"),
                   ("4", "how to stop the monitor; the summary"),
                   ("5", "pack the evidence into one zip to send"),
                   ("6", "show the results so far"),
                   ("c", "check this computer and probe.ini again"),
                   ("q", "quit")]
        c = ui.choose("What now?", options, rec)
        if c == "q":
            ui.say("Bye.")
            return
        warn = state.warning(c, st)
        if warn:
            ui.say(warn)
            if not ui.yes_no("Run it anyway?", False):
                continue
        try:
            if c == "0" and ready(ctx):
                smoke.run(ctx)
            elif c == "1" and ready(ctx):
                full.run(ctx)
            elif c == "2" and ready(ctx):
                ui.say("The monitor runs in THIS window until you press Ctrl+C; its verdict needs at least %g h "
                       "including %s." % (hours, eve))
                ui.say("Leave this window open: closing it or signing out stops the monitor. Closing the Remote "
                       "Desktop window is fine.")
                if ui.yes_no("Start the monitor now?", True):
                    try:
                        monitor.run(ctx, ui.say)
                    finally:
                        monitor.release(ctx)
            elif c == "3":
                monitor.status(ctx, ui.say)
            elif c == "4":
                if not monitor.stop(ctx, ui.say):
                    path, text = summary.write(ctx)
                    ui.say(text)
                    ui.say("Summary: %s" % path)
            elif c == "5":
                pack.run(ctx, ui.say)
            elif c == "6":
                path, text = summary.write(ctx)
                ui.say(text)
                ui.say("Summary: %s" % path)
            elif c == "c":
                if not do_check(ctx):
                    return
                continue
        except KeyboardInterrupt:
            ui.say("")
            ui.say("Stopped. The evidence so far is written. Back to the menu.")
        except ui.Quit:
            raise
        except Exception as e:
            record_error(ctx, e, "stage %s" % c)
        ui.pause("Press Enter to go back to the menu. ")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="probe.py", description="The probe: check, then the menu of test stages.")
    ap.add_argument("--config", help="the config file (default: probe.ini next to probe.py)")
    args = ap.parse_args(argv)
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    try:
        ctx = Ctx(root, args.config, echo=ui.say)
    except (OSError, ValueError, KeyError) as e:
        print("The package folder is incomplete (%s). Unpack the zip again and start again." % e.__class__.__name__)
        return 1
    _signals()
    ui.say("PROBE v%s  package %s  (%s)" % (VERSION, ctx.name, ctx.package.get("title", "")))
    ui.say("Nothing is installed and no VPN is switched on: every test uses its own local proxy on 127.0.0.1.")
    try:
        if not do_check(ctx):
            ui.say("Bye.")
            return 0
        menu(ctx)
    except (KeyboardInterrupt, ui.Quit):
        ui.say("")
        ui.say("Bye.")
    except Exception as e:
        record_error(ctx, e, "menu", back=False)
        return 1
    finally:
        clients.stop_all()   # no client program outlives the menu
    return 0


if __name__ == "__main__":
    sys.exit(main())
