"""Stage 1, the full tunnel test. Port of phase2b-tunnel.ps1 v1.1 (the rule diagnose-links.sh v1.6 shares):
part A Xray, every link, fingerprints per transport; part B sing-box, Vision links only. Per variant (client x
fingerprint): exit address, the series to series_url, a full_bytes download, the site groups through the tunnel.
One result line per variant with its start time; the failing variants listed by name (field run of 2026-12-08:
on one link some variants failed after a good start while others passed)."""

import time

from . import net, verdict
from .clients import Client
from .stagebase import StageRun
from .util import now


def estimate_minutes(ctx):
    t = ctx.cfg.tests
    n = 0
    for _, link in ctx.link_list():
        n += len(t["fingerprints_xray_vision" if link.is_vision else "fingerprints_xray_xhttp"])
        if link.is_vision:
            n += len(t["fingerprints_singbox"])
    per = 15 + t["series_count"] * 3 + (t["series_count"] - 1) * t["series_gap_seconds"] + 10 + 3 * len(ctx.sites())
    return max(1, round(n * per / 60.0))


def run(ctx):
    t = ctx.cfg.tests
    rows = []      # client, transport, name, verdict, line
    sites = ctx.sites()

    def finalize(st):
        ev = st.ev
        rx, rs, status = verdict.tunnel_results(rows, st.completed)
        ev.say("")
        ev.say("== Overall ==")
        for r in rows:
            ev.say("   " + r["line"])
        failing = [r["name"] for r in rows if r["verdict"] != "PASS"]
        links_ok = {}
        for r in rows:
            links_ok.setdefault(r["link"], []).append(r["verdict"])
        for lk, vs in links_ok.items():
            ev.say("Link %s: %s (%d of %d variants pass)" % (lk, "WORKS" if verdict.link_works(vs) else "NO PASSING VARIANT",
                                                          vs.count("PASS"), len(vs)))
        ev.say("Failing variants: %s" % (", ".join(failing) if failing else "none"))
        ev.say("Result tunnel-xray: %s" % rx)
        ev.say("Result tunnel-sing-box: %s" % rs)
        ev.say("Pass criteria: at least one Xray Vision variant PASS; at least one sing-box Vision variant PASS.")
        ev.say("  Variant PASS = exit address is the server, series >= %d of %d, %d MB complete, >= 80%% of the "
               "blocked sites (group A) open." % (t["series_count"] - 1, t["series_count"], t["full_bytes"] // 1000000))
        ev.status = status if st.completed else "INCOMPLETE (%s)" % st.why
        ev.params = ("series=%d x %s, gap %d s; bytes=%d (max %d s); fingerprints xray vision/xhttp=%s/%s, sing-box=%s; "
                     "exit_check=%s; sites X%d A%d C%d B%d; xray=%s; sing-box=%s" % (
                         t["series_count"], t["series_url"], t["series_gap_seconds"], t["full_bytes"],
                         t["download_max_seconds"], ",".join(t["fingerprints_xray_vision"]),
                         ",".join(t["fingerprints_xray_xhttp"]), ",".join(t["fingerprints_singbox"]), t["exit_check"],
                         *[sum(1 for g, _ in sites if g == x) for x in "XACB"],
                         ctx.versions.get("xray") or "n/a", ctx.versions.get("sing-box") or "n/a"))

    with StageRun(ctx, "full", finalize) as st:
        ev = st.ev
        logs = ctx.rundir(ev)
        ev.say("")
        ev.say("FULL TUNNEL TEST: about %d minutes. Leave the window open. Run ID: %s" % (estimate_minutes(ctx), ev.run_id))
        ev.say("== 1. Clients ==")
        ev.say("Xray client: %s" % (ctx.versions.get("xray") or "does not start"))
        ev.say("sing-box client: %s (upstream; the router runs podkop-engine: close, not identical)" %
               (ctx.versions.get("sing-box") or "does not start"))
        ev.say("== 2. Links ==")
        for key, link in ctx.link_list():
            ev.say("%s (%s): %s" % (link.name, key, link.describe()))
        port_next = [ctx.cfg.machine["port_base"] + 50]
        total = sum(len(t["fingerprints_xray_vision" if l.is_vision else "fingerprints_xray_xhttp"]) +
                    (len(t["fingerprints_singbox"]) if l.is_vision else 0) for _, l in ctx.link_list())
        count = [0]

        def variant(kind, key, link, fp):
            count[0] += 1
            vname = "%s %s fp=%s" % (kind, link.name, fp)
            started = now()
            ev.say("")
            ev.say("== Variant %d of %d: %s (started %s) ==" % (count[0], total, vname, started.strftime("%H:%M:%S")))
            port = net.free_port(port_next[0])
            port_next[0] = port + 1
            c = None
            try:
                c = Client(kind, ctx.exes[kind], link, fp, port, logs, "%s%d" % (kind[0], count[0]), wait_sec=10)
                if not c.up:
                    ev.say("Local proxy did not start (see the client log).")
                    for x in c.tail():
                        ev.say("   %s: %s" % (kind, x))
                    ev.row(vname, "start", "FAIL", "%s did not listen" % kind)
                    v, detail = "FAIL", "the local client did not start"
                else:
                    ip = net.text_via(t["exit_ip_url"], 15, port)
                    ip_ok = (t["exit_check"] == "off" and bool(ip)) or ctx.exit_matches(ip, link)
                    ev.row(vname, "exit-ip", "OK" if ip_ok else ("OTHER" if ip else "FAIL"), ip or "no answer")
                    ev.say("Exit address through the tunnel: %s (%s)" % (
                        ip or "no answer", "not compared: exit_check off" if t["exit_check"] == "off" and ip else
                        ("matches the server" if ip_ok else "PROBLEM")))
                    ok_s, marks = 0, []
                    for n in range(1, t["series_count"] + 1):
                        r = net.fetch(t["series_url"], 20, port)
                        ok_s += 1 if r.http_ok else 0
                        marks.append(r.mark())
                        if n < t["series_count"]:
                            time.sleep(t["series_gap_seconds"])
                    ev.row(vname, "series", "%d/%d" % (ok_s, t["series_count"]), " ".join(marks))
                    ev.say("Series to %s: %d/%d OK  [%s]" % (t["series_url"], ok_s, t["series_count"], " ".join(marks)))
                    size = t["full_bytes"]
                    d = net.fetch(t["download_url"].replace("{bytes}", str(size)), t["download_max_seconds"], port)
                    dcls = verdict.download_class(d.exit, d.bytes, size)
                    ev.row(vname, "download", dcls, "%d bytes, %.1f Mbit/s, exit %d" % (d.bytes, d.mbps, d.exit))
                    ev.say("Download %d MB: %s (%d bytes, %.1f Mbit/s)" % (size // 1000000, dcls, d.bytes, d.mbps))
                    grp = {}
                    for g, url in sites:
                        r = net.fetch(url, 12, port)
                        good = r.http_ok
                        a = grp.setdefault(g, [0, 0])
                        a[1] += 1
                        a[0] += 1 if good else 0
                        ev.row(vname, "site-%s" % g, "OK" if good else "FAIL",
                               "%s %s" % ("HTTP_%s" % r.http if r.exit == 0 else "exit %d" % r.exit, url))
                    ev.say("Sites through the tunnel: %s" % ", ".join(
                        "%s %d/%d" % (g, grp[g][0], grp[g][1]) for g in "XACB" if g in grp))
                    a_ok, a_tot = grp.get("A", [0, 0])
                    v = verdict.variant(ip_ok, ok_s, t["series_count"], dcls, a_ok, a_tot)
                    detail = "exit %s, series %d/%d, download %s, blocked (A) %d/%d" % (
                        "OK" if ip_ok else "not the server", ok_s, t["series_count"], dcls, a_ok, a_tot)
                    if v != "PASS":
                        for x in c.tail():
                            ev.say("   %s: %s" % (kind, x))
            except Exception as e:
                # one variant's unexpected error does not end the test (as phase2b-tunnel.ps1 lines 192-193)
                ev.error(e, "variant %s" % vname)
                ev.say("ERROR in variant %s: %s (details under Errors)" % (vname, str(e) or e.__class__.__name__))
                v, detail = "FAIL", "error: %s" % (str(e)[:60] or e.__class__.__name__)
            except BaseException:   # Ctrl+C: the client stops, the stage writes its evidence
                if c:
                    c.stop()
                raise
            try:
                ev.row(vname, "VERDICT", v, "")
                line = "%-6s %s  %-8s %s fp=%s: %s" % ("PASS" if v == "PASS" else v, started.strftime("%H:%M:%S"),
                                                     kind, link.name, fp, detail)
                rows.append({"client": kind, "transport": "vision" if link.is_vision else "xhttp", "link": link.name,
                             "name": vname, "verdict": v, "line": line})
                ev.say("Variant verdict: " + line)
            finally:
                if c:
                    c.stop()
                ev.status = "INCOMPLETE (running, or the window was closed during the run)"
                ev.save()

        for key, link in ctx.link_list():
            for fp in t["fingerprints_xray_vision" if link.is_vision else "fingerprints_xray_xhttp"]:
                if not ctx.versions.get("xray"):
                    break
                variant("xray", key, link, fp)
        ev.say("")
        ev.say("== sing-box (router engine family), Vision links only ==")
        vision = [(k, l) for k, l in ctx.link_list() if l.is_vision]
        if not ctx.versions.get("sing-box"):
            ev.say("Not run: sing-box does not start (see the check).")
        elif not vision:
            ev.say("Not run: no Vision link in probe.ini (XHTTP is not tested with sing-box).")
        for key, link in vision:
            for fp in t["fingerprints_singbox"]:
                if not ctx.versions.get("sing-box"):
                    break
                variant("sing-box", key, link, fp)
    return st.ev
