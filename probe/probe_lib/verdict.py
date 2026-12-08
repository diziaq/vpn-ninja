"""The verdict rules, as pure functions (unit-tested at their boundaries). Ported from the Windows kit:
phase2b-tunnel.ps1 v1.1 (variant and test results), phase0-smoke.ps1 v1.0 (smoke), phase2c-monitor.ps1 v1.2
(monitor), write-summary.ps1 v1.0 (summary); diagnose-links.sh v1.6 applies the same variant rule."""


def download_class(curl_exit, got, want):
    """OK: complete (curl exit 0 and at least 95 % of the size: 19,000,000 of 20 MB as the Windows kit);
    SLOW: at least 1 MB arrived; FREEZE: something arrived (the ~16 KB freeze); FAIL: nothing."""
    if curl_exit == 0 and got * 100 >= want * 95:
        return "OK"
    if got >= 1000000:
        return "SLOW"
    if got > 0:
        return "FREEZE"
    return "FAIL"


def variant(exit_ok, series_ok, series_n, dl_class, a_ok, a_total):
    """One client + fingerprint. PASS: exit address = server, the series opens in at least series_n - 1 tries,
    the download is complete, at least 80 % of the blocked sites (group A) open. PARTIAL: exit OK and the series
    opened at least once. Otherwise FAIL. Controls, foreign and local sites are reported, not judged."""
    a80 = a_total > 0 and a_ok * 100 >= a_total * 80
    if exit_ok and series_ok >= series_n - 1 and dl_class == "OK" and a80:
        return "PASS"
    if exit_ok and series_ok > 0:
        return "PARTIAL"
    return "FAIL"


def link_works(variant_results):
    """A link works when at least one of its variants fully passes."""
    return any(v == "PASS" for v in variant_results)


def tunnel_results(rows, completed, clients=("xray", "sing-box")):
    """rows: dicts with client, transport ('vision'|'xhttp'), name, verdict. Returns (xray text, sing-box text,
    status) exactly as phase2b-tunnel.ps1 v1.1 decides them."""
    vx = [r for r in rows if r["client"] == "xray"]
    vs = [r for r in rows if r["client"] == "sing-box"]
    vx_pass = sum(1 for r in vx if r["verdict"] == "PASS")
    vx_vision = sum(1 for r in vx if r["verdict"] == "PASS" and r["transport"] == "vision")
    vs_pass = sum(1 for r in vs if r["verdict"] == "PASS")
    if "xray" not in clients:
        rx = "INCOMPLETE (Xray not selected)"
    elif vx_vision >= 1:
        rx = "PASS (%d of %d Xray variants pass, %d of them Vision)" % (vx_pass, len(vx), vx_vision)
    elif not completed:
        rx = "INCOMPLETE (%d of %d Xray variants pass so far; run not finished)" % (vx_pass, len(vx))
    elif vx_pass >= 1:
        rx = "PARTIAL (%d of %d Xray variants pass, none of them Vision)" % (vx_pass, len(vx))
    else:
        rx = "FAIL (0 of %d Xray variants pass)" % len(vx)
    if "sing-box" not in clients:
        rs = "INCOMPLETE (sing-box not selected)"
    elif vs_pass >= 1:
        rs = "PASS (%d of %d sing-box Vision variants pass)" % (vs_pass, len(vs))
    elif not completed or not vs:
        rs = "INCOMPLETE (%d of %d sing-box variants pass)" % (vs_pass, len(vs))
    else:
        rs = "FAIL (0 of %d sing-box Vision variants pass)" % len(vs)
    wx, ws = rx.split()[0], rs.split()[0]
    if not completed:
        status = "INCOMPLETE"
    elif wx == "PASS" and ws == "PASS":
        status = "PASS"
    elif wx == "FAIL" and ws != "PASS":
        status = "FAIL"
    else:
        status = "PARTIAL"
    return rx, rs, status


def smoke(results):
    """results: list of (label, ok). Returns (word GO|PARTIAL|STOP, verdict line, status PASS|PARTIAL|FAIL)."""
    ok_n = sum(1 for _, ok in results if ok)
    failed = [label for label, ok in results if not ok]
    if ok_n >= 1 and not failed:
        return "GO", "SMOKE: GO - at least one link carries traffic; run the full test (step 1).", "PASS"
    if ok_n >= 1:
        return ("PARTIAL", "SMOKE: PARTIAL - %s failed; run the full test, it tells why." % ", ".join(failed),
                "PARTIAL")
    return "STOP", "SMOKE: STOP - no link carries traffic; send the evidence file now, do not run the full test.", "FAIL"


def monitor_link(n_adj, ok_adj, worst_streak, interval, evening_sec, min_sec, min_evening_sec):
    """Per link: PASS after min_sec of cycles on a working line including min_evening_sec of evening, with >= 97 %
    OK cycles and no outage of an hour; FAIL when that time is reached without it; FAILING when under 50 % after
    8 cycles; NOT YET otherwise (phase2c-monitor.ps1 v1.2, minimum times from probe.ini)."""
    pct = round(100.0 * ok_adj / n_adj, 1) if n_adj else 0
    if n_adj > 0 and n_adj * interval >= min_sec and evening_sec >= min_evening_sec:
        return "PASS" if pct >= 97 and worst_streak * interval < 3600 else "FAIL"
    if n_adj >= 8 and pct < 50:
        return "FAILING (under 50% so far)"
    return "NOT YET (needs %g h including %g h of evening)" % (min_sec / 3600.0, min_evening_sec / 3600.0)


def monitor_overall(link_verdicts):
    v = list(link_verdicts)
    if not v:
        return "INCOMPLETE (no cycle yet)"
    p = sum(1 for x in v if x == "PASS")
    f = sum(1 for x in v if x == "FAIL")
    if p == len(v):
        return "PASS (all %d link(s) pass)" % len(v)
    if p > 0:
        return "PARTIAL (%d of %d link(s) pass)" % (p, len(v))
    if f > 0:
        return "FAIL (%d of %d link(s) fail)" % (f, len(v))
    return "INCOMPLETE (minimum time or evening not reached yet)"


def overall(words):
    """words: the first word of each required test's result. PASS all; FAIL any; PARTIAL some PASS; else INCOMPLETE."""
    words = list(words)
    p = sum(1 for w in words if w == "PASS")
    if p == len(words):
        return "PASS"
    if any(w == "FAIL" for w in words):
        return "FAIL"
    if p > 0:
        return "PARTIAL"
    return "INCOMPLETE"
