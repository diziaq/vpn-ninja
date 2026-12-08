"""Stage 2-4, the monitor. Port of phase2c-monitor.ps1 v1.2: every interval, per link through its own Xray
client: the alive page (204), one blocked site (any HTTP answer; the sites take turns), a small download; without
the tunnel the direct page as a control; every Nth cycle a large download (reported, not judged).
It runs in the foreground of its own window (user decision 2026-12-08): leave the window open; Ctrl+C stops it
cleanly and writes the summary. One lock file (.work/monitor.lock, created with O_EXCL) refuses a second monitor;
a lock whose process is gone, or is not python running probe, is stale and taken over. Status reads its evidence
file. Keeps the machine awake where that needs no admin (macOS caffeinate -i, Windows SetThreadExecutionState);
on Linux it says that it cannot."""

import json
import os
import subprocess
import time

from . import config as configmod, net, verdict
from .clients import Client
from .evidence import Evidence, list_files
from .util import MACOS, SECRETS, WINDOWS, fmt_dur, now, pid_alive, run as run_cmd


def _lock(ctx):
    return os.path.join(ctx.work, "monitor.lock")


def read_lock(ctx):
    try:
        with open(_lock(ctx), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _is_probe(pid):
    """True when the process is python running the probe (so a recycled PID of another program is not taken for a
    monitor). Windows: the program's image name is python (its command line is not readable without admin tools)."""
    if WINDOWS:
        rc, out = run_cmd(["tasklist", "/FI", "PID eq %d" % int(pid), "/FO", "CSV", "/NH"], 15)
        return "python" in out.lower() or '"py.exe"' in out.lower()
    rc, out = run_cmd(["ps", "-o", "command=", "-p", str(int(pid))], 5)
    return rc == 0 and "python" in out.lower() and "probe" in out.lower()


def running(ctx):
    """The lock's content when a monitor holds it (its process is alive and is python running probe), else None."""
    info = read_lock(ctx)
    if info and pid_alive(info.get("pid", 0)) and _is_probe(info["pid"]):
        return info
    return None


def acquire(ctx, evidence):
    """Takes the lock (O_EXCL); a stale lock is moved aside first. Returns the lock content, or None when a live
    monitor holds it."""
    path = _lock(ctx)
    info = {"pid": os.getpid(), "started": now().strftime("%Y-%m-%d %H:%M:%S"), "evidence": evidence}
    for _ in range(2):
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
        except FileExistsError:
            if running(ctx):
                return None
            try:   # stale: only one of two racing starts can move it
                os.replace(path, path + ".stale")
            except OSError:
                pass
            continue
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(info, f)
        return info
    return None


def release(ctx):
    """Removes the lock if this process holds it."""
    info = read_lock(ctx)
    if info and info.get("pid") == os.getpid():
        try:
            os.remove(_lock(ctx))
        except OSError:
            pass


def status(ctx, say):
    info = running(ctx)
    if not info:
        say("The monitor is not running.")
        files = list_files(ctx.evdir, ctx.evname("monitor"))
        if files:
            say("Last monitor run: %s: %s" % (files[0]["file"], files[0]["status"]))
        return None
    say("The monitor is running in another window since %s." % info.get("started"))
    files = list_files(ctx.evdir, ctx.evname("monitor"))
    lines = files[0]["lines"] if files else []
    for line in lines:
        if line.startswith(("Updated:", "Cycles:", "Evening coverage", "Result monitor:")) or "VERDICT:" in line:
            say("   " + line.strip())
    cyc = [x for x in lines if " #" in x and " direct=" in x]
    if cyc:
        say("Last cycle: " + cyc[-1])
    return info


def stop(ctx, say):
    """The monitor stops in its own window (Ctrl+C there). When none runs: the summary is written (by the caller)."""
    info = running(ctx)
    if info:
        say("The monitor runs in its own window (started %s). Go to that window and press Ctrl+C: it stops, "
            "completes its evidence and writes the summary." % info.get("started"))
        return True
    say("The monitor is not running. Writing the summary of everything so far.")
    return False


def _keep_awake():
    """Returns (description, undo function)."""
    if MACOS:
        try:
            c = subprocess.Popen(["caffeinate", "-i", "-w", str(os.getpid())], stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return "yes (caffeinate -i; the display may sleep)", c.kill
        except OSError:
            return "no (caffeinate did not start)", lambda: None
    if WINDOWS:
        try:
            import ctypes
            k = ctypes.windll.kernel32
            if k.SetThreadExecutionState(0x80000001):     # ES_CONTINUOUS | ES_SYSTEM_REQUIRED
                return "yes (SetThreadExecutionState)", lambda: k.SetThreadExecutionState(0x80000000)
        except (OSError, AttributeError):
            pass
        return "no (SetThreadExecutionState refused)", lambda: None
    return "no (Linux: no way without admin rights; keep the machine from sleeping)", lambda: None


def is_evening(t, cfg):
    return cfg.tests["monitor_evening_from"] <= t.hour < cfg.tests["monitor_evening_to"]


def run(ctx, say):
    """The monitor in this window until Ctrl+C (or the planned end). Returns its Evidence, None when refused."""
    held = running(ctx)
    if held:
        say("The monitor is ALREADY RUNNING in another window (started %s). A second one will not start." %
            held.get("started", "?"))
        say("Use that window (Ctrl+C there stops it). If no such window exists, delete .work/monitor.lock.")
        return None
    cfg = ctx.cfg
    xray_version = ctx.versions.get("xray") or "n/a"
    ev = Evidence(ctx.evdir, "monitor", ctx.evname("monitor"), ctx.name, echo=None)
    if acquire(ctx, ctx.rel(ev.path)) is None:
        say("Another monitor started just now. A second one will not start.")
        return None
    logs = ctx.rundir(ev)
    t = cfg.tests
    interval = t["monitor_interval_seconds"]
    fp = t["monitor_fingerprint"]
    min_sec = t["monitor_min_hours"] * 3600
    min_eve = t["monitor_min_evening_hours"] * 3600
    events, cycles, stats, procs = [], [], {}, {}
    run_state = ["RUNNING"]
    links = []
    ini_mtime = [os.path.getmtime(ctx.ini)]

    def event(msg):
        events.append("%s  %s" % (now().strftime("%Y-%m-%d %H:%M:%S"), SECRETS.redact(msg)))

    def start_proxy(key, link, idx):
        port = net.free_port(cfg.machine["port_base"] + 100 + 5 * idx)
        return Client("xray", ctx.exes["xray"], link, fp, port, logs, "m%d" % idx, wait_sec=10)

    def load_links(initial):
        for c in procs.values():
            c.stop()
        procs.clear()
        links[:] = ctx.link_list()
        for idx, (key, link) in enumerate(links, 1):
            c = start_proxy(key, link, idx)
            procs[key] = c
            st = stats.setdefault(key, {"n": 0, "ok": 0, "part": 0, "fail": 0, "nadj": 0, "okadj": 0, "even": 0,
                                        "eveok": 0, "streak": 0, "worst": 0, "restarts": 0, "mbps": [], "bign": 0,
                                        "bigok": 0, "bigmbps": [], "ip": "", "desc": "", "idx": idx})
            st["desc"] = "%s fp=%s %s" % (link.name, fp, link.describe())
            if c.up:
                ip = net.text_via(t["exit_ip_url"], 15, c.port)
                st["ip"] = ("exit address = server (OK)" if ctx.exit_matches(ip, link) else
                            "exit address is NOT the server" if ip else "exit address: no answer")
            else:
                st["ip"] = "local proxy did not start"
            event("Link loaded: %s; %s" % (st["desc"], st["ip"]))
        if not initial:
            say("%s  probe.ini changed: now %d link(s)" % (now().strftime("%H:%M"), len(links)))

    def link_verdict(st):
        eve_sec = sum(1 for c in cycles if c["evening"]) * interval
        return verdict.monitor_link(st["nadj"], st["okadj"], st["worst"], interval, eve_sec, min_sec, min_eve)

    def median(v):
        return sorted(v)[len(v) // 2] if v else "-"

    def save(final=False):
        n = len(cycles)
        dir_ok = sum(1 for c in cycles if c["direct"])
        res = verdict.monitor_overall(link_verdict(stats[k]) for k in stats)
        ev.status = ("INCOMPLETE (RUNNING: rewritten after every cycle; if Updated is old, its window was closed or "
                     "the machine slept or restarted)" if not final else "%s (run %s)" % (res, run_state[0]))
        ev.params = ("interval=%d s; min %g h incl. %g h of %02d:00-%02d:00; fingerprint=%s; small=%d bytes; large=%d "
                     "bytes every %d cycles; keep-awake=%s; xray=%s; links=%d" % (
                         interval, t["monitor_min_hours"], t["monitor_min_evening_hours"], t["monitor_evening_from"],
                         t["monitor_evening_to"], fp, t["monitor_small_bytes"], t["monitor_large_bytes"],
                         t["monitor_large_every"], awake_desc, xray_version, len(links)))
        ev.results = []
        ev.note("Cycles: %d. Direct line (%s) OK in %d of %d (%s%%)." % (
            n, t["direct_url"], dir_ok, n, round(100.0 * dir_ok / n, 1) if n else 0))
        gaps = [(cycles[i]["t"] - cycles[i - 1]["t"]).total_seconds() for i in range(1, n)]
        gaps = [g for g in gaps if g > 2.5 * interval]
        ev.note("Gaps (no cycle for over %.1f min; machine asleep or frozen): %d, total %s" % (
            2.5 * interval / 60, len(gaps), fmt_dur(sum(gaps))))
        ev.note("Evening coverage (%02d:00-%02d:00 local): about %s" % (
            t["monitor_evening_from"], t["monitor_evening_to"], fmt_dur(sum(1 for c in cycles if c["evening"]) * interval)))
        ev.note("")
        ev.note("Per link (OK = alive page + blocked site + small download all passed in that cycle;")
        ev.note("\"line-adjusted\" leaves out cycles in which the direct line itself was down):")
        for k in sorted(stats):
            s = stats[k]
            pct = round(100.0 * s["ok"] / s["n"], 1) if s["n"] else 0
            pcta = round(100.0 * s["okadj"] / s["nadj"], 1) if s["nadj"] else 0
            pcte = round(100.0 * s["eveok"] / s["even"], 1) if s["even"] else 0
            ev.note("  %s" % k)
            ev.note("     %s; %s" % (s["desc"], s["ip"]))
            ev.note("     cycles %d: OK %d, partial %d, failed %d -> %s%% (line-adjusted %s%%), evening %s%%" % (
                s["n"], s["ok"], s["part"], s["fail"], pct, pcta, pcte))
            ev.note("     longest outage %s; proxy restarts %d; median speed %s Mbit/s" % (
                fmt_dur(s["worst"] * interval), s["restarts"], median(s["mbps"])))
            ev.note("     large download (%d MB, every %dth cycle): OK %d of %d; median %s Mbit/s (not part of the "
                    "verdict)" % (t["monitor_large_bytes"] // 1000000, t["monitor_large_every"], s["bigok"], s["bign"],
                                  median(s["bigmbps"])))
            ev.note("     VERDICT: %s" % link_verdict(s))
        ev.note("")
        ev.note("Result monitor: %s" % res)
        ev.note("Pass criteria: per link >= %g h line-adjusted, >= %g h in %02d:00-%02d:00 local, >= 97%% OK cycles, "
                "no outage >= 1 h; all links PASS." % (t["monitor_min_hours"], t["monitor_min_evening_hours"],
                                                       t["monitor_evening_from"], t["monitor_evening_to"]))
        ev.note("")
        ev.note("---- Events ----")
        for e in events or ["(none)"]:
            ev.note(e)
        ev.note("")
        ev.note("---- Cycles (time, cycle, direct, then per link: alive/blocked/download,Mbit/s[,L=large]) ----")
        for c in cycles:
            ev.note(c["line"])
        ev.save(running=not final)

    awake_desc, undo_awake = (_keep_awake() if cfg.machine["keep_awake"] else
                              ("no (keep_awake = no in probe.ini)", lambda: None))
    event("Monitor started. Keep-awake: %s" % awake_desc)
    say("MONITOR started %s; one line every %.1f min:  + all OK   ~ partly   x failed" % (
        ev.started.strftime("%Y-%m-%d %H:%M"), interval / 60.0))
    say("Keep-awake: %s%s" % (awake_desc, "" if awake_desc.startswith("yes") else
                               "  <- keep this computer from sleeping yourself"))
    say("Its evidence file is rewritten after every cycle: %s" % ctx.rel(ev.path))
    say("Leave this window open: closing it or signing out stops the monitor (closing the Remote Desktop window is "
        "fine). Press Ctrl+C here to stop it; the summary is written then.")
    blocked = cfg.sites["blocked"]
    try:
        load_links(True)
        if not links:
            raise RuntimeError("no link in probe.ini")
        save()
        cycle_no = 0
        while True:
            cycle_no += 1
            t0 = now()
            try:
                m = os.path.getmtime(ctx.ini)
                if m != ini_mtime[0]:
                    ini_mtime[0] = m
                    new, probs = configmod.load(ctx.ini, ctx.package)
                    if new:
                        for l in new.links.values():
                            for s_ in l.secrets:
                                SECRETS.add(s_)
                        ctx.cfg.links = new.links
                        load_links(False)
                        event("probe.ini changed: links reloaded")
                    else:
                        event("probe.ini changed but is not valid (kept the old links): %s" % probs[0])
            except OSError:
                pass
            d = net.fetch(t["direct_url"], 12)
            direct_ok = d.any_answer
            a_url = blocked[(cycle_no - 1) % len(blocked)]
            big = t["monitor_large_every"] > 0 and (cycle_no - 1) % t["monitor_large_every"] == 0
            parts, marks, bigmarks = [], [], []
            evening = is_evening(t0, cfg)
            for key, link in links:
                c, st = procs[key], stats[key]
                if not c.alive():
                    st["restarts"] += 1
                    event("%s: local xray had exited (code %s); restarted" % (key, c.proc.returncode if c.proc else "-"))
                    c = procs[key] = start_proxy(key, link, st["idx"])
                r1 = net.fetch(t["alive_url"], 15, c.port)
                ok1 = r1.exit == 0 and r1.http == "204"
                r2 = net.fetch(a_url, 15, c.port)
                ok2 = r2.any_answer
                small = t["monitor_small_bytes"]
                r3 = net.fetch(t["download_url"].replace("{bytes}", str(small)), 40, c.port)
                ok3 = r3.exit == 0 and r3.bytes >= small
                n_ok = sum((ok1, ok2, ok3))
                mark = "+" if n_ok == 3 else ("~" if n_ok else "x")
                st["n"] += 1
                st["ok" if n_ok == 3 else ("part" if n_ok else "fail")] += 1
                if direct_ok:
                    st["nadj"] += 1
                    st["okadj"] += 1 if n_ok == 3 else 0
                if evening:
                    st["even"] += 1
                    st["eveok"] += 1 if n_ok == 3 else 0
                if n_ok == 0 and direct_ok:
                    st["streak"] += 1
                    st["worst"] = max(st["worst"], st["streak"])
                elif n_ok > 0:
                    st["streak"] = 0
                if ok3:
                    st["mbps"].append(r3.mbps)
                bigpart = ""
                if big:
                    lb = t["monitor_large_bytes"]
                    r4 = net.fetch(t["download_url"].replace("{bytes}", str(lb)), 90, c.port)
                    ok4 = r4.exit == 0 and r4.bytes >= lb
                    st["bign"] += 1
                    if ok4:
                        st["bigok"] += 1
                        st["bigmbps"].append(r4.mbps)
                    bigpart = ",L=%s,%s" % ("ok" if ok4 else "%dB" % r4.bytes, r4.mbps)
                    bigmarks.append("%s %s" % ("ok" if ok4 else "FAIL", r4.mbps))
                parts.append("%s=%s/%s/%s,%s%s" % (
                    key, "ok" if ok1 else "e%dh%s" % (r1.exit, r1.http), "ok" if ok2 else "e%dh%s" % (r2.exit, r2.http),
                    "ok" if ok3 else "%dB" % r3.bytes, r3.mbps, bigpart))
                marks.append("%s %s %3d%%" % (link.name[:12], mark, round(100.0 * st["ok"] / st["n"])))
            cycles.append({"t": t0, "direct": direct_ok, "evening": evening,
                           "line": "%s #%d direct=%s %s" % (t0.strftime("%Y-%m-%dT%H:%M:%S"), cycle_no,
                                                           "ok" if direct_ok else "e%dh%s" % (d.exit, d.http),
                                                           " ".join(parts))})
            line = "%s  #%-4d %s  line %s  | up %s" % (t0.strftime("%H:%M"), cycle_no, "  ".join(marks),
                                                      "+" if direct_ok else "x", fmt_dur((now() - ev.started).total_seconds()))
            if big:
                line += "  | %d MB: %s Mbit/s" % (t["monitor_large_bytes"] // 1000000, ", ".join(bigmarks))
            say(SECRETS.redact(line))
            save()
            nxt = time.monotonic() + max(0, interval - (now() - t0).total_seconds())
            while time.monotonic() < nxt:
                time.sleep(1)
    except KeyboardInterrupt:
        run_state[0] = "STOPPED (Ctrl+C)"
        event("Stopped by Ctrl+C (or the window was closed).")
    except Exception as e:
        run_state[0] = "FAILED: %s" % e
        ev.error(e, "monitor")
        event("ERROR: %s" % e)
    finally:
        for c in procs.values():
            c.stop()
        try:
            undo_awake()
        except Exception:
            pass
        save(final=True)
        release(ctx)
        from . import summary
        summary.write_safe(ctx)
        say("")
        say("Status: %s" % ev.status)
        say("Evidence file: %s" % ev.path)
    return ev
