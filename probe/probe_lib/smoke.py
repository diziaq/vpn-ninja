"""Stage 0, the smoke test (under 2 minutes in every case): is the full test worth running?
Port of phase0-smoke.ps1 v1.0: per link a TCP connect (5 s); one tunnel with Xray (and sing-box for a Vision
link), fingerprint smoke_fingerprint: exit address and a smoke_bytes download, everything within 20 s per tunnel;
no new step after 100 s. The last line is one of SMOKE: GO / PARTIAL / STOP."""

from time import monotonic

from . import net, verdict
from .clients import Client
from .stagebase import StageRun

TUNNEL_CAP, BUDGET, TCP_CAP = 20, 100, 5


def run(ctx):
    t = ctx.cfg.tests
    fp, size = t["smoke_fingerprint"], t["smoke_bytes"]
    results = []          # (label, ok)
    start = monotonic()
    deadline = start + BUDGET

    def left():
        return deadline - monotonic()

    def finalize(st):
        word, line, status = verdict.smoke(results)
        ok_n = sum(1 for _, ok in results if ok)
        st.ev.say("")
        st.ev.say("Result smoke: %s (%d of %d tunnels carried traffic; %d s)" %
                  (word, ok_n, len(results), monotonic() - start))
        st.ev.say(line)
        st.ev.status = status if st.completed else "INCOMPLETE (%s)" % st.why
        st.ev.params = ("fingerprint=%s; bytes=%d; tunnel cap %d s; budget %d s; links=%d; xray=%s; sing-box=%s" %
                        (fp, size, TUNNEL_CAP, BUDGET, len(ctx.link_list()), ctx.versions.get("xray") or "n/a",
                         ctx.versions.get("sing-box") or "n/a"))

    with StageRun(ctx, "smoke", finalize) as st:
        ev = st.ev
        logs = ctx.rundir(ev)
        ev.say("")
        ev.say("SMOKE TEST: under 2 minutes. Run ID: %s" % ev.run_id)
        ev.say("Clients: xray %s; sing-box %s" % (ctx.versions.get("xray") or "n/a", ctx.versions.get("sing-box") or "n/a"))
        port_next = [ctx.cfg.machine["port_base"] + 150]

        def tunnel(kind, link, tag):
            cap = min(TUNNEL_CAP, int(left()))
            if cap < 5:
                return False, "skipped: time limit of the smoke test reached"
            t0 = monotonic()
            port = net.free_port(port_next[0])
            port_next[0] = port + 1
            c = None
            try:
                c = Client(kind, ctx.exes[kind], link, fp, port, logs, tag, wait_sec=min(10, cap - 2))
                if not c.up:
                    tail = " | ".join(c.tail(2))
                    return False, "local %s did not start%s" % (kind, ": " + tail if tail else "")
                rest = int(cap - (monotonic() - t0))
                if rest < 2:
                    return False, "no time left after the client start"
                ip_cap = max(1, min(8, rest - 1))
                ip = net.text_via(t["exit_ip_url"], ip_cap, port)
                if not ip:
                    return False, "no answer through the tunnel within %d s (exit address)" % ip_cap
                if t["exit_check"] == "off":
                    note = "exit not compared (exit_check off)"
                else:
                    note = "exit = server" if ctx.exit_matches(ip, link) else "exit is NOT the server"
                rest = int(cap - (monotonic() - t0))
                if rest < 1:
                    return False, "%s; no time left for the download" % note
                d = net.fetch(t["download_url"].replace("{bytes}", str(size)), rest, port)
                ok = d.exit == 0 and d.bytes >= size
                return ok, "%s; %d bytes: %s (%d bytes, %.1f Mbit/s, curl exit %d)" % (
                    note, size, "OK" if ok else "FAILED", d.bytes, d.mbps, d.exit)
            finally:
                if c:
                    c.stop()

        for i, (key, link) in enumerate(ctx.link_list(), 1):
            ev.say("")
            ev.say("== %s (%s): port %d type=%s" % (link.name, key, link.port, link.type))
            tcp = left() >= 5 and net.tcp_ok(link.host, link.port, TCP_CAP)
            ev.say("   TCP connect: %s" % ("OK" if tcp else "FAILED (no connection within %d s)" % TCP_CAP))
            kinds = ["xray"] + (["sing-box"] if link.is_vision else [])
            for k in kinds:
                if not tcp:
                    ok, detail = False, "not tried: TCP connect failed"
                elif not ctx.versions.get(k):
                    ok, detail = False, "not tried: %s does not start" % k
                else:
                    ev.say("   %-8s fp=%s: trying (at most %d s) ..." % (k, fp, min(TUNNEL_CAP, max(0, int(left())))))
                    ok, detail = tunnel(k, link, "%s%d" % (k[0], i))
                results.append(("%s/%s" % (link.name, k), ok))
                ev.say("   %-8s fp=%s: %s  %s" % (k, fp, "PASS" if ok else "FAIL", detail))
        if not ctx.link_list():
            ev.say("No link in probe.ini.")
    return st.ev
