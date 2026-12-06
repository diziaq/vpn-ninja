"""The Speed results tab: every number of the speed series as charts, trends and conclusions.

Data: evidence/speed-2026-12-06/EVIDENCE-speed-<mode>-<time>.csv (mac/speed-test.sh, label,round,metric,value;
redacted copies of the raw files). Each chart uses the latest run of a mode (as mac/speed-compare.sh v1.2 does); the
trend chart uses every run. Router-side numbers (ROUTER) are read by hand from the router/perf.sh logs of the same
runs, which stay private (they name nearby networks). Charts are inline SVG: no script, no network; hovering a mark
shows its exact values (the SVG title), and every chart has the same numbers in a table below.
Medians as in speed-test.sh and speed-compare.sh: the middle value, the lower one of two.
"""
from __future__ import annotations

import csv
import glob
import html
import os
import re
from dataclasses import dataclass, field

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DATA_DIR = "evidence/speed-2026-12-06"
e = html.escape

# mode, short label, what it is, through the VPN
MODES: list[tuple[str, str, str, bool]] = [
    ("tplink-wifi", "TPLINK Wi-Fi", "the computer on TPLINK-2195's Wi-Fi (2.4 GHz), no VPN", False),
    ("v2rayn-tplink", "v2rayN on the computer", "v2rayN on the computer, on TPLINK-2195's Wi-Fi", True),
    ("tplink-lan", "TPLINK cable", "the computer on TPLINK-2195 by cable, no VPN", False),
    ("beryl-lan", "BERYL cable", "the computer on BERYL by cable, BERYL behind TPLINK-2195", True),
    ("beryl-nopodkop", "BERYL, VPN off", "as BERYL cable with Podkop stopped", False),
    ("beryl-work", "BERYL WORK Wi-Fi", "the computer on WORK (5 GHz), BERYL behind TPLINK-2195", True),
    ("repeater", "BERYL repeater", "BERYL on TPLINK-2195's Wi-Fi, no cables (after the repair)", True),
    ("beryl-provider", "BERYL on the line", "BERYL on the provider's line itself, TPLINK-2195's MAC address borrowed", True),
]
SOURCES: list[tuple[str, str]] = [   # host, short name; the order is the categorical slot order
    ("dl.google.com", "Google CDN"), ("speedtest.selectel.ru", "Selectel"),
    ("proof.ovh.net", "OVH"), ("fsn1-speed.hetzner.com", "Hetzner"),
]
REACH_HOSTS = [h for h, _ in SOURCES] + ["speedtest.tele2.net"]
SERIES = ["#257de0", "#f47230", "#00b894", "#f2a600"]   # validated: adjacent CVD dE 11.8, normal 23.8 (light)
SEQ = ["#efefef", "#9dc8f7", "#519ced", "#1b64be"]     # reach 0..3 of 3: blue ramp, light to dark
INK, INK2, RULE, SURF = "#1b1b1a", "#52514e", "#d9d7d2", "#ffffff"
SOCKET_CAP = 94.0   # about the most a 100 Mbit/s socket carries as payload (TL-WR940N's sockets)

# router/perf.sh, read by hand from the logs of the runs used here: mode -> (WAN or uplink link, sing-box share of one
# core, processor busy of all cores, note). A 30-second sample at the start of the speed test.
ROUTER: dict[str, tuple[str, str, str, str]] = {
    "beryl-lan": ("WAN cable 100 Mbit/s", "8 %", "13 %", "2.4 GHz channel busy 42 %"),
    "beryl-nopodkop": ("WAN cable 100 Mbit/s", "- (stopped)", "2 %", ""),
    "beryl-work": ("WAN cable 100 Mbit/s", "0 %", "1 %", "the computer's link 780 / 867 Mbit/s at 5 GHz"),
    "repeater": ("Wi-Fi uplink 216 / 243 Mbit/s", "6 %", "12 %", "before the repair: 1.0 Mbit/s with two client entries (L64)"),
    "beryl-provider": ("WAN cable 1000 Mbit/s", "9 %", "13 %", "TPLINK-2195's MAC address borrowed (L62)"),
}


@dataclass
class Run:
    mode: str
    stamp: str                                   # YYYYMMDD-HHMMSS from the file name (UTC)
    values: dict[str, list[float]] = field(default_factory=dict)

    def med(self, metric: str) -> float | None:
        v = sorted(self.values.get(metric, []))
        return v[(len(v) + 1) // 2 - 1] if v else None

    def rng(self, metric: str) -> tuple[float, float] | None:
        v = self.values.get(metric, [])
        return (min(v), max(v)) if v else None

    def count(self, metric: str) -> int:
        return len(self.values.get(metric, []))

    def time(self) -> str:
        return f"{self.stamp[9:11]}:{self.stamp[11:13]} UTC"


def load(data_dir: str) -> list[Run]:
    runs: list[Run] = []
    for path in sorted(glob.glob(os.path.join(data_dir, "EVIDENCE-speed-*.csv"))):
        m = re.search(r"EVIDENCE-speed-(.+)-(\d{8}-\d{6})\.csv$", os.path.basename(path))
        if not m or m.group(1) == "summary":
            continue
        run = Run(m.group(1), m.group(2))
        with open(path, encoding="utf-8", newline="") as f:
            for row in csv.DictReader(f):
                if row["value"] != "":
                    run.values.setdefault(row["metric"], []).append(float(row["value"]))
        runs.append(run)
    runs.sort(key=lambda r: r.stamp)
    return runs


def latest(runs: list[Run]) -> dict[str, Run]:
    out: dict[str, Run] = {}
    for r in runs:
        out[r.mode] = r   # sorted by time: the last one wins
    return out


def fmt(v: float | None, nd: int = 1) -> str:
    return "-" if v is None else f"{v:.{nd}f}"


# ---------- charts (inline SVG) ----------

def axis_x(x0: int, w: int, top: int, bottom: int, vmax: float, step: float, unit: str) -> str:
    out = []
    v = 0.0
    while v <= vmax + 1e-9:
        x = x0 + w * v / vmax
        out.append(f'<line x1="{x:.1f}" y1="{top}" x2="{x:.1f}" y2="{bottom}" stroke="{RULE}" stroke-width="1"/>'
                   f'<text x="{x:.1f}" y="{bottom + 16}" text-anchor="middle" class="tick">{v:g}</text>')
        v += step
    out.append(f'<text x="{x0 + w}" y="{bottom + 32}" text-anchor="end" class="tick">{e(unit)}</text>')
    return "".join(out)


def bar(x0: int, y: float, h: float, w: int, vmax: float, val: float, color: str, tip: str,
        rng: tuple[float, float] | None, label: str) -> str:
    bw = max(w * val / vmax, 1.0)
    s = [f'<g><title>{e(tip)}</title>',
         f'<rect x="{x0}" y="{y:.1f}" width="{bw:.1f}" height="{h:.1f}" rx="2" fill="{color}"/>']
    if rng and rng[1] > rng[0]:
        a, b = x0 + w * rng[0] / vmax, x0 + w * rng[1] / vmax
        cy = y + h / 2
        s.append(f'<line x1="{a:.1f}" y1="{cy:.1f}" x2="{b:.1f}" y2="{cy:.1f}" stroke="{INK}" stroke-width="1.5"/>'
                 f'<line x1="{a:.1f}" y1="{cy - 3:.1f}" x2="{a:.1f}" y2="{cy + 3:.1f}" stroke="{INK}" stroke-width="1.5"/>'
                 f'<line x1="{b:.1f}" y1="{cy - 3:.1f}" x2="{b:.1f}" y2="{cy + 3:.1f}" stroke="{INK}" stroke-width="1.5"/>')
        lx = max(x0 + bw, b) + 5
    else:
        lx = x0 + bw + 5
    s.append(f'<text x="{lx:.1f}" y="{y + h / 2 + 4:.1f}" class="val">{e(label)}</text></g>')
    return "".join(s)


def chart_download(lt: dict[str, Run]) -> str:
    x0, w, bh, gap, gpad = 170, 520, 9, 2, 14
    vmax = 100.0
    rows = [m for m in MODES if m[0] in lt]
    gh = len(SOURCES) * (bh + gap) + gpad
    top = 34
    hgt = top + len(rows) * gh + 40
    s = [f'<svg viewBox="0 0 760 {hgt}" role="img" aria-labelledby="dl-t" class="chart">',
         '<title id="dl-t">Download, median of 3 rounds per source and mode, with min to max</title>']
    s.append(axis_x(x0, w, top - 6, top + len(rows) * gh - gpad + 4, vmax, 20, "Mbit/s"))
    cx = x0 + w * SOCKET_CAP / vmax
    s.append(f'<line x1="{cx:.1f}" y1="{top - 14}" x2="{cx:.1f}" y2="{top + len(rows) * gh - gpad + 4}" stroke="{INK2}" '
             f'stroke-width="1.5" stroke-dasharray="4 3"/><text x="{cx - 4:.1f}" y="{top - 18}" text-anchor="end" class="tick">'
             f'100 Mbit/s socket: about {SOCKET_CAP:g} at most</text>')
    for i, (mode, short, _, vpn) in enumerate(rows):
        r = lt[mode]
        gy = top + i * gh
        s.append(f'<text x="{x0 - 10}" y="{gy + 2 * (bh + gap) + 3}" text-anchor="end" class="lab">{e(short)}</text>'
                 f'<text x="{x0 - 10}" y="{gy + 2 * (bh + gap) + 16}" text-anchor="end" class="sub">{"VPN" if vpn else "no VPN"}</text>')
        for j, (host, name) in enumerate(SOURCES):
            y = gy + j * (bh + gap)
            met = f"down_mbit_{host}"
            v = r.med(met)
            if v is None:
                reach = r.values.get(f"reach_{host}", [])
                why = "blocked" if reach and sum(reach) == 0 else "no value"
                s.append(f'<g><title>{e(f"{short} - {name}: {why} ({int(sum(reach))}/{len(reach)} rounds reachable)")}</title>'
                         f'<text x="{x0 + 4}" y="{y + bh - 1}" class="na">{e(name)}: {why}</text></g>')
                continue
            rg = r.rng(met)
            tip = f"{short} - {name}: median {v:.1f} Mbit/s (min {rg[0]:.1f}, max {rg[1]:.1f}, {r.count(met)} rounds)" if rg else ""
            s.append(bar(x0, y, bh, w, vmax, v, SERIES[j], tip, rg, f"{v:.0f}"))
    ly = top + len(rows) * gh + 22
    for j, (_, name) in enumerate(SOURCES):
        lx = x0 + j * 130
        s.append(f'<rect x="{lx}" y="{ly - 9}" width="12" height="12" rx="2" fill="{SERIES[j]}"/>'
                 f'<text x="{lx + 17}" y="{ly + 1}" class="lab">{e(name)}</text>')
    s.append("</svg>")
    return "".join(s)


def chart_single(lt: dict[str, Run], metric: str, title: str, unit: str, vmax: float, step: float, nd: int,
                 cid: str, color: str = SERIES[0]) -> str:
    x0, w, bh, gap = 170, 520, 16, 10
    rows = [m for m in MODES if m[0] in lt]
    top = 14
    hgt = top + len(rows) * (bh + gap) + 40
    s = [f'<svg viewBox="0 0 760 {hgt}" role="img" aria-labelledby="{cid}-t" class="chart">', f'<title id="{cid}-t">{e(title)}</title>']
    s.append(axis_x(x0, w, top - 4, top + len(rows) * (bh + gap) - gap + 4, vmax, step, unit))
    for i, (mode, short, _, _) in enumerate(rows):
        r = lt[mode]
        y = top + i * (bh + gap)
        s.append(f'<text x="{x0 - 10}" y="{y + bh - 3}" text-anchor="end" class="lab">{e(short)}</text>')
        v = r.med(metric)
        if v is None:
            s.append(f'<text x="{x0 + 4}" y="{y + bh - 3}" class="na">no value</text>')
            continue
        rg = r.rng(metric)
        tip = f"{short}: median {v:.{nd}f} {unit} (min {rg[0]:.{nd}f}, max {rg[1]:.{nd}f}, {r.count(metric)} rounds)" if rg else ""
        s.append(bar(x0, y, bh, w, vmax, min(v, vmax), color, tip, (min(rg[0], vmax), min(rg[1], vmax)) if rg else None, f"{v:.{nd}f}"))
    s.append("</svg>")
    return "".join(s)


def chart_trend(runs: list[Run]) -> str:
    """Repeater runs over the session: median download per source, before and after the repair."""
    reps = [r for r in runs if r.mode == "repeater"]
    notes = {0: "two client entries; nothing got out", 1: "two client entries; link 1.0 Mbit/s", 2: "after --repair; link 216 Mbit/s"}
    x0, w, bh, gap, gpad = 230, 460, 9, 2, 16
    vmax = 70.0
    gh = len(SOURCES) * (bh + gap) + gpad
    top = 14
    hgt = top + len(reps) * gh + 40
    s = [f'<svg viewBox="0 0 760 {hgt}" role="img" aria-labelledby="tr-t" class="chart">',
         '<title id="tr-t">Repeater runs in time order: median download per source</title>']
    s.append(axis_x(x0, w, top - 4, top + len(reps) * gh - gpad + 4, vmax, 10, "Mbit/s"))
    for i, r in enumerate(reps):
        gy = top + i * gh
        s.append(f'<text x="{x0 - 10}" y="{gy + 2 * (bh + gap) + 3}" text-anchor="end" class="lab">run at {r.time()}</text>'
                 f'<text x="{x0 - 10}" y="{gy + 2 * (bh + gap) + 16}" text-anchor="end" class="sub">{e(notes.get(i, ""))}</text>')
        for j, (host, name) in enumerate(SOURCES):
            y = gy + j * (bh + gap)
            met = f"down_mbit_{host}"
            v = r.med(met)
            if v is None:
                s.append(f'<text x="{x0 + 4}" y="{y + bh - 1}" class="na">{e(name)}: no value</text>')
                continue
            rg = r.rng(met)
            tip = f"repeater {r.time()} - {name}: median {v:.1f} Mbit/s ({r.count(met)} rounds)"
            s.append(bar(x0, y, bh, w, vmax, v, SERIES[j], tip, rg, f"{v:.1f}"))
    s.append("</svg>")
    return "".join(s)


def reach_table(lt: dict[str, Run]) -> str:
    head = "".join(f"<th>{e(h)}</th>" for h in REACH_HOSTS)
    body = []
    for mode, short, _, vpn in MODES:
        if mode not in lt:
            continue
        cells = []
        for h in REACH_HOSTS:
            v = lt[mode].values.get(f"reach_{h}", [])
            k, n = int(sum(v)), len(v)
            bg = SEQ[min(k, 3)] if n else "#ffffff"
            ink = "#ffffff" if k >= 3 else INK
            cells.append(f'<td style="background:{bg};color:{ink}" title="{e(f"{short}: {h} answered in {k} of {n} rounds")}">{k}/{n}</td>')
        body.append(f"<tr><th>{e(short)}<span class='sub'> {'VPN' if vpn else 'no VPN'}</span></th>{''.join(cells)}</tr>")
    return (f'<div class="tw"><table class="reach"><thead><tr><th>mode</th>{head}</tr></thead><tbody>{"".join(body)}</tbody></table></div>'
            '<p class="note">Rounds in which the source answered 1 KB within 3 seconds (of 3). Darker = more often.</p>')


def data_table(lt: dict[str, Run]) -> str:
    cols = [(f"down_mbit_{h}", n + " down", 1) for h, n in SOURCES] + [("up_mbit", "upload", 1), ("gateway_ms", "delay to router, ms", 1),
                                                                          ("setup_ms_google.com", "TLS setup google, ms", 0)]
    head = "".join(f"<th>{e(c[1])}</th>" for c in cols)
    body = []
    for mode, short, desc, _ in MODES:
        if mode not in lt:
            continue
        r = lt[mode]
        tds = []
        for met, _, nd in cols:
            v, rg = r.med(met), r.rng(met)
            tds.append(f"<td>{fmt(v, nd)}<span class='sub'>{'' if rg is None else f' {rg[0]:.{nd}f}-{rg[1]:.{nd}f}'}</span></td>")
        body.append(f"<tr><th title='{e(desc)}'>{e(short)}<span class='sub'> {r.time()}</span></th>{''.join(tds)}</tr>")
    return (f'<div class="tw"><table class="data"><thead><tr><th>mode (run)</th>{head}</tr></thead><tbody>{"".join(body)}</tbody></table></div>'
            '<p class="note">Median, then min-max in small type; Mbit/s unless named. "-": the source was blocked or failed in every round.</p>')


def router_table() -> str:
    names = {m: s for m, s, _, _ in MODES}
    body = "".join(f"<tr><th>{e(names[m])}</th><td>{e(a)}</td><td>{e(b)}</td><td>{e(c)}</td><td>{e(d)}</td></tr>" for m, (a, b, c, d) in ROUTER.items())
    return ('<div class="tw"><table class="data"><thead><tr><th>mode</th><th>BERYL\'s way out</th><th>VPN engine (sing-box), one core</th>'
            f'<th>processor, all cores</th><th>note</th></tr></thead><tbody>{body}</tbody></table></div>')


def tiles(lt: dict[str, Run]) -> str:
    def m(mode: str, host: str) -> str:
        return fmt(lt[mode].med(f"down_mbit_{host}")) if mode in lt else "-"
    t = [
        (f"{m('beryl-lan', 'dl.google.com')} / {m('beryl-lan', 'proof.ovh.net')}", "Mbit/s", "BERYL by cable through the VPN (Google / OVH)"),
        (f"{m('beryl-provider', 'dl.google.com')} / {m('beryl-provider', 'proof.ovh.net')}", "Mbit/s", "the same, straight on the provider's line (1000 Mbit/s link)"),
        (f"{m('repeater', 'dl.google.com')}", "Mbit/s", "repeater after the repair (before: link 1 Mbit/s)"),
        ("9 %", "of one core", "the most the VPN engine used on BERYL"),
    ]
    return '<div class="tiles">' + "".join(f'<div class="tile"><div class="big">{e(a)} <small>{e(b)}</small></div><div class="cap">{e(c)}</div></div>' for a, b, c in t) + "</div>"


CSS = f"""
.sp{{max-width:62rem;margin:0 auto;padding:1.25rem 24px 3rem;font:16px/1.55 var(--sh-font,system-ui);color:{INK}}}
.sp h1{{font-size:1.8rem;margin:.3rem 0 .4rem}} .sp h2{{font-size:1.35rem;margin:2rem 0 .5rem;border-top:1px solid {RULE};padding-top:.7rem}}
.sp p,.sp li{{max-width:75ch}} .sp .lead{{color:{INK2}}}
.sp .tiles{{display:grid;grid-template-columns:repeat(auto-fit,minmax(13rem,1fr));gap:.8rem;margin:1rem 0}}
.sp .tile{{border:1px solid {RULE};border-radius:6px;padding:.7rem .9rem;background:{SURF}}}
.sp .big{{font:600 1.6rem var(--sh-font-c,system-ui)}} .sp .big small{{font-size:.85rem;color:{INK2};font-weight:400}}
.sp .cap{{color:{INK2};font-size:.9rem}}
.sp .chart{{width:100%;height:auto;background:{SURF};border:1px solid {RULE};border-radius:6px;margin:.4rem 0}}
.sp .chart text{{font-family:var(--sh-font,system-ui)}}
.sp .chart .lab{{font-size:12px;fill:{INK}}} .sp .chart .sub{{font-size:10.5px;fill:{INK2}}}
.sp .chart .tick{{font-size:10.5px;fill:{INK2}}} .sp .chart .val{{font-size:10.5px;fill:{INK}}}
.sp .chart .na{{font-size:10.5px;fill:{INK2};font-style:italic}}
.sp .tw{{overflow-x:auto}} .sp table{{border-collapse:collapse;font-size:.88rem;margin:.4rem 0}}
.sp th,.sp td{{border:1px solid {RULE};padding:.3rem .45rem;text-align:left;vertical-align:top}} .sp thead th{{background:#f2f1ee}}
.sp td{{font-variant-numeric:tabular-nums}} .sp table .sub{{color:{INK2};font-size:.78rem;white-space:nowrap}}
.sp table.reach td{{text-align:center;min-width:4.5rem}}
.sp .note{{color:{INK2};font-size:.88rem}} .sp code{{font-family:var(--sh-mono,ui-monospace,monospace);font-size:.88em;background:#f2f1ee;padding:0 .2em;border-radius:3px}}
.sp .concl li{{margin:.35rem 0}}
"""


def build(data_dir: str | None = None) -> str:
    runs = load(data_dir or os.path.join(ROOT, DATA_DIR))
    lt = latest(runs)
    left_out = [f"{r.mode} {r.time()}" for r in runs if lt.get(r.mode) is not r]
    body = f"""<main class="sp">
<h1>Speed results</h1>
<p class="lead">The speed series of 2026-12-06 (<code>mac/speed-series.sh</code>): every way of connecting measured the same way from
the same desk, 3 rounds each, 20 MB per source, capped at 10 seconds. How it is measured and what each mode is:
<a href="docs/SPEED.md">Speed</a>. Hover a bar for its exact numbers; every chart has a table below.</p>
{tiles(lt)}

<h2 id="conclusions">Conclusions</h2>
<ul class="concl">
<li><b>Through the VPN, BERYL gives about 52-67 Mbit/s</b> by cable, on WORK and on the provider's line alike; the computer's
own v2rayN gives about 43-48. The router is the faster way to use the VPN.</li>
<li><b>Connecting BERYL straight to the provider's line gains nothing today</b>: with a 1000 Mbit/s link instead of
TPLINK-2195's 100 Mbit/s socket the VPN speed stayed the same. The limit is the VPN path to server C, not the socket
and not BERYL's processor (the VPN engine used at most 9 % of one core). Behind TPLINK-2195 stays the simple choice.</li>
<li><b>The provider's line lets through only TPLINK-2195's MAC address</b> (L62): BERYL got online there only with that MAC address borrowed.</li>
<li><b>Without the VPN, TPLINK-2195's socket caps the line</b>: Selectel reached 74-77 Mbit/s by cable, close to the
socket's {SOCKET_CAP:g}; over TPLINK-2195's 2.4 GHz Wi-Fi only about 34-52.</li>
<li><b>OVH and Hetzner are blocked on this network without the VPN</b> and reachable through it; Tele2 answered in no
mode; Google's CDN and Selectel work everywhere.</li>
<li><b>The repeater works once BERYL has one Wi-Fi client entry</b>: 47-59 Mbit/s, close to the cable. With two entries on
one radio the link fell to 1 Mbit/s (L64); see the trend below.</li>
<li><b>WORK on 5 GHz costs little</b>: 52-63 Mbit/s against 55-67 by cable; the computer's Wi-Fi link ran at 780-867 Mbit/s.</li>
<li><b>Upload</b>: medians 26-45 Mbit/s in every mode. Through the VPN, one round of three fell to 3-6 Mbit/s in three
modes (BERYL cable, repeater, provider line); without the VPN no round fell below 30. The cause is not known
(the upload target, server C or the VPN path); a longer upload test would tell.</li>
</ul>
<p class="note">What would change these conclusions: a second series at another time of day (evening load), and the VPN
through a second server (B, once it is set up, D-21) for comparison; neither is measured yet.</p>

<h2 id="download">Download per mode and source</h2>
{chart_download(lt)}

<h2 id="upload">Upload per mode</h2>
{chart_single(lt, "up_mbit", "Upload, median of 3 rounds per mode, with min to max", "Mbit/s", 60, 10, 1, "up")}

<h2 id="delay">Delay to the router (gateway)</h2>
{chart_single(lt, "gateway_ms", "Delay to the gateway, median of 3 rounds, milliseconds (lower is better)", "ms", 40, 10, 1, "gw", SERIES[1])}
<p class="note">By cable about 1.3-1.4 ms; WORK 3.5; the repeater 2.7 (through BERYL to TPLINK-2195's Wi-Fi). On TPLINK-2195's
own 2.4 GHz Wi-Fi and with v2rayN, 27-36 ms: the computer's Wi-Fi to the old router is the slow link there.</p>

<h2 id="trend">Trend: the repeater before and after the repair</h2>
{chart_trend(runs)}
<p class="note">The same mode, three times in one afternoon. The first two runs had two Wi-Fi client entries on BERYL's 2.4 GHz
radio; <code>router/join-wifi.sh --repair</code> kept one, and the third run is close to the cable.</p>

<h2 id="reach">Which sources answered</h2>
{reach_table(lt)}

<h2 id="router">The router during the tests</h2>
{router_table()}
<p class="note">From <code>router/perf.sh</code>, a 30-second sample at the start of each speed test (so a low share may miss
the busiest moment); the logs stay private because they name nearby networks.</p>

<h2 id="data">All numbers</h2>
{data_table(lt)}
<p class="note">The latest run of each mode{(' (earlier runs left out: ' + e(', '.join(left_out)) + ')') if left_out else ''}.
Data: <code>{DATA_DIR}/</code>; page: <code>docs/src/gen_speed.py</code>; rebuild with <code>python3 docs/src/build_docs.py</code>.
A new series: copy its CSVs there (<code>tools/privacy.py redact</code>), then rebuild.</p>
</main>"""
    return f"<html><head><style>{CSS}</style></head><body>{body}</body></html>"


if __name__ == "__main__":
    print(build())
