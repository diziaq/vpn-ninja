#!/usr/bin/env python3
"""Build guide/index.html: every page of the generic guide in one offline file, one tab each.

Sources (edit these, never guide/index.html):
  guide/pages/NN-name.md   one page per tab, in file-name order; the tab label is the page's first `# Title`
  docs/src/md2html.py      the Markdown converter (shared with the project handbook, read by path)
  docs/src/fonts.css       IBM Plex faces (SIL OFL 1.1), embedded once

Run:  python3 guide/src/build_guide.py [--pages DIR] [--out FILE]

A link to another page, `[Router](30-router.md#flash)`, becomes a tab link (`#30-router-flash`); a link to
`30-router.md` alone opens its tab. The build fails (exit 1) and names the page and the link when a link points to
a page that does not exist or to an anchor the page does not have. Anchors are `<a id="..."></a>` written in a
page and the ids of its headings (lower-case words of the heading joined by `-`). Without JavaScript all tabs are
shown one after another; with it, one tab at a time, and the address opens the right tab. A fenced code block
indented inside a list item is moved to the left margin first, so it stays a code block.
Standard library only.
"""
from __future__ import annotations

import argparse
import glob
import html as htmlmod
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DOCS_SRC = os.path.join(ROOT, "docs", "src")
sys.dont_write_bytecode = True   # no __pycache__ next to the shared sources
sys.path.insert(0, DOCS_SRC)
import md2html  # noqa: E402

PAGE_RE = re.compile(r"^\d\d-[a-z0-9-]+\.md$")
LINK_RE = re.compile(r'href="(?:\./)?([A-Za-z0-9_-]+\.md)(?:#([^"]*))?"')
LOCAL_RE = re.compile(r'href="#([^"]+)"')

CSS = """
:root{color-scheme:light;--sh-surface:#fcfcfb;--sh-surface-2:#f2f1ee;--sh-rule:#d9d7d2;--sh-ink:#1b1b1a;--sh-ink-2:#52514e;--sh-accent:#0072B2;
  --sh-font:"IBM Plex Sans",system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;--sh-font-c:"IBM Plex Sans Condensed","IBM Plex Sans","Arial Narrow",system-ui,sans-serif;
  --sh-mono:"IBM Plex Mono",ui-monospace,monospace}
html{background:var(--sh-surface);color:var(--sh-ink);font:16px/1.55 var(--sh-font);-webkit-text-size-adjust:100%}
body{margin:0;background:var(--sh-surface)}
.shell{border-bottom:1px solid var(--sh-rule);background:var(--sh-surface-2)}
.shell-in{max-width:80rem;margin:0 auto;padding:.6rem 24px 0;display:flex;flex-wrap:wrap;align-items:flex-end;gap:.25rem 1.5rem}
.brand{font:600 1rem var(--sh-font-c);margin:0 0 .55rem;letter-spacing:.02em}
.tabs{display:flex;flex-wrap:wrap;gap:0 .25rem;margin:0;padding:0;list-style:none}
.tabs a{display:block;padding:.45rem .8rem .5rem;font:600 .92rem var(--sh-font-c);color:var(--sh-ink-2);text-decoration:none;
  border:1px solid transparent;border-bottom:0;border-radius:4px 4px 0 0;margin-bottom:-1px}
.tabs a:hover{color:var(--sh-ink)}
.tabs a[aria-selected="true"]{background:var(--sh-surface);color:var(--sh-ink);border-color:var(--sh-rule);border-top:3px solid var(--sh-accent)}
.tabs a:focus-visible{outline:2px solid var(--sh-accent);outline-offset:2px}
.js .tab-panel{display:none} .js .tab-panel.active{display:block}
.nojs-note{max-width:80rem;margin:0 auto;padding:.4rem 24px;font-size:.85rem;color:var(--sh-ink-2)} .js .nojs-note{display:none}
.tab-sep{border:0;border-top:3px solid var(--sh-rule);margin:0} .js .tab-sep{display:none}
.md{max-width:62rem;margin:0 auto;padding:1.25rem 24px 3rem}
.md h1{font-size:1.8rem;margin:.3rem 0 .8rem} .md h2{font-size:1.35rem;margin:2rem 0 .6rem;border-top:1px solid var(--sh-rule);padding-top:.7rem}
.md h3{font-size:1.1rem;margin:1.4rem 0 .4rem} .md p,.md li{max-width:75ch}
.md code{font-family:var(--sh-mono);font-size:.88em;background:var(--sh-surface-2);padding:0 .2em;border-radius:3px}
.md pre{background:var(--sh-surface-2);padding:.7rem .9rem;border-radius:4px;overflow:auto} .md pre code{background:none;padding:0}
.md table{border-collapse:collapse;margin:.6rem 0;font-size:.92rem} .md th,.md td{border:1px solid var(--sh-rule);padding:.35rem .5rem;text-align:left;vertical-align:top}
.md th{background:var(--sh-surface-2)} .md .table-wrap{overflow-x:auto}
.md blockquote{border-left:4px solid var(--sh-accent);margin:.6rem 0;padding:.2rem .9rem;background:#f6f5f2}
.md hr{border:0;border-top:1px solid var(--sh-rule);margin:1.4rem 0}
@media (max-width:40rem){.shell-in{padding:.5rem 16px 0}.tabs a{padding:.4rem .55rem .45rem;font-size:.85rem}}
@media print{.js .shell{display:none} .js .tab-panel{display:block} .tab-sep,.js .tab-sep{display:block;break-after:page;border:0}}
"""

JS = r"""
(function () {
  var panels = Array.prototype.slice.call(document.querySelectorAll('.tab-panel'));
  var tabs = Array.prototype.slice.call(document.querySelectorAll('.tabs a'));
  function show(panel) {
    panels.forEach(function (p) { p.classList.toggle('active', p === panel); });
    tabs.forEach(function (t) { var on = t.getAttribute('href') === '#' + panel.id; t.setAttribute('aria-selected', String(on)); t.tabIndex = on ? 0 : -1; });
    document.title = panel.getAttribute('data-title') + ' · ' + document.documentElement.getAttribute('data-brand');
  }
  function route(scroll) {
    var h = decodeURIComponent(location.hash.slice(1));
    var el = h && document.getElementById(h);
    var panel = el ? (el.classList.contains('tab-panel') ? el : el.closest('.tab-panel')) : panels[0];
    show(panel || panels[0]);
    if (!scroll) return;
    if (el && el !== panel) el.scrollIntoView({ block: 'start', behavior: 'auto' }); else window.scrollTo(0, 0);
  }
  tabs.forEach(function (t, i) {
    t.addEventListener('keydown', function (ev) {
      var j = ev.key === 'ArrowRight' ? i + 1 : ev.key === 'ArrowLeft' ? i - 1 : null;
      if (j === null) return;
      ev.preventDefault();
      var n = tabs[(j + tabs.length) % tabs.length]; n.focus(); n.click();
    });
  });
  window.addEventListener('hashchange', function () { route(true); });
  route(false);
  window.addEventListener('load', function () { setTimeout(function () { route(!!location.hash); }, 0); });
})();
"""

BRAND = "Self-hosted VPN guide"


def dedent_fences(text: str) -> str:
    """Move a fenced code block that is indented (inside a list item) to the left margin, with its lines dedented by
    the fence's indent: the shared converter renders only unindented fences as code blocks, and would otherwise run
    the commands together into one line of inline code."""
    out: list[str] = []
    indent = None
    for line in text.split("\n"):
        stripped = line.lstrip(" ")
        if indent is None and stripped.startswith("```") and len(line) > len(stripped):
            indent = len(line) - len(stripped)
            out.append(stripped)
        elif indent is not None:
            lead = len(line) - len(line.lstrip(" "))
            out.append(line[min(indent, lead):])
            if stripped.startswith("```"):
                indent = None
        else:
            out.append(line)
    return "\n".join(out)


def page_title(text: str, fname: str) -> str:
    for line in text.split("\n"):
        m = re.match(r"^#\s+(.+?)\s*$", line)
        if m:
            return re.sub(r"[`*]", "", re.sub(r"<[^>]+>", "", m.group(1))).strip()
        if line.strip():
            break
    raise ValueError(f"{fname}: the first line must be '# <Title>'")


def build(pages_dir: str, out: str) -> int:
    names = sorted(os.path.basename(p) for p in glob.glob(os.path.join(pages_dir, "*.md")))
    errors = [f"{n}: file name is not NN-name.md (two digits, lower-case words joined by '-')" for n in names if not PAGE_RE.match(n)]
    names = [n for n in names if PAGE_RE.match(n)]
    if not names:
        print(f"no pages (NN-name.md) in {pages_dir}", file=sys.stderr)
        return 1
    pages: list[tuple[str, str, str, str]] = []   # (fname, key, title, body)
    for n in names:
        text = open(os.path.join(pages_dir, n), encoding="utf-8").read()
        try:
            title = page_title(text, n)
        except ValueError as e:
            errors.append(str(e))
            title = n[:-3]
        body = md2html.convert(dedent_fences(text))
        # an <a id="x"></a> before a heading whose text gives the same id: the written anchor wins
        manual = set(re.findall(r'<a id="([^"]+)"></a>', body))
        body = re.sub(r'<(h[1-4]) id="([^"]+)">', lambda m: f"<{m.group(1)}>" if m.group(2) in manual else m.group(0), body)
        pages.append((n, n[:-3], title, body))
    anchors = {n: set(re.findall(r'\bid="([^"]+)"', body)) for n, _, _, body in pages}
    key_of = {n: k for n, k, _, _ in pages}

    for n, _, _, body in pages:
        for m in LINK_RE.finditer(body):
            target, frag = m.group(1), m.group(2)
            link = target + (f"#{frag}" if frag else "")
            if target not in anchors:
                errors.append(f"{n}: link '{link}': no such page")
            elif frag and frag not in anchors[target]:
                errors.append(f"{n}: link '{link}': {target} has no anchor '{frag}'")
        for m in LOCAL_RE.finditer(body):
            if m.group(1) not in anchors[n]:
                errors.append(f"{n}: link '#{m.group(1)}': no such anchor on this page")

    sections, tabbar = [], []
    for n, key, title, body in pages:
        p = key + "-"
        body = re.sub(r'\bid="([^"]+)"', lambda m: f'id="{p}{m.group(1)}"', body)
        body = LOCAL_RE.sub(lambda m: f'href="#{p}{m.group(1)}"', body)

        def tab_link(m: re.Match[str]) -> str:
            k = key_of.get(m.group(1))
            if k is None:
                return m.group(0)
            return f'href="#{k}-{m.group(2)}"' if m.group(2) else f'href="#tab-{k}"'
        body = LINK_RE.sub(tab_link, body)
        t = htmlmod.escape(title)
        sections.append(f'<section class="tab-panel" id="tab-{key}" role="tabpanel" aria-label="{t}" data-title="{t}" '
                        f'data-source="guide/pages/{n}"><main class="md">{body}</main></section>')
        tabbar.append(f'<li role="presentation"><a href="#tab-{key}" role="tab" aria-controls="tab-{key}">{t}</a></li>')

    fonts = open(os.path.join(DOCS_SRC, "fonts.css"), encoding="utf-8").read()
    page = f"""<!doctype html>
<html lang="en" data-brand="{BRAND}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{BRAND}</title>
<script>document.documentElement.classList.add('js');</script>
<style>
/* Built by guide/src/build_guide.py from guide/pages/*.md; edit the pages, then rebuild. */
{fonts}
{CSS}
</style>
</head>
<body>
<header class="shell"><div class="shell-in">
  <p class="brand">{BRAND}</p>
  <nav aria-label="Pages"><ul class="tabs" role="tablist">{"".join(tabbar)}</ul></nav>
</div></header>
<p class="nojs-note">All pages follow one after another below; the tab links jump to each.</p>
{'<hr class="tab-sep">'.join(sections)}
<script>{JS}</script>
</body>
</html>
"""
    ids = re.findall(r'\bid="([^"]+)"', page)
    dup = sorted({i for i in ids if ids.count(i) > 1})
    if dup:
        errors.append("duplicate ids after the build: " + ", ".join(dup))
    dangling = sorted(h for h in set(re.findall(r'href="#([^"]+)"', page)) if h not in set(ids))
    if dangling and not errors:   # a broken page link is already named above
        errors.append("dangling tab links after the build: " + ", ".join(dangling))
    if errors:
        for e in errors:
            print("ERROR " + e, file=sys.stderr)
        print(f"not written: {out} ({len(errors)} error(s))", file=sys.stderr)
        return 1
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write(page)
    print(f"wrote {out}: {len(pages)} tabs, {len(page)} bytes")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Build the guide's single offline HTML file from its Markdown pages.")
    ap.add_argument("--pages", default=os.path.join(ROOT, "guide", "pages"), help="folder of NN-name.md pages (default: guide/pages)")
    ap.add_argument("--out", default=os.path.join(ROOT, "guide", "index.html"), help="output file (default: guide/index.html)")
    a = ap.parse_args()
    return build(a.pages, a.out)


if __name__ == "__main__":
    sys.exit(main())
