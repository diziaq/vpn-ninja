"""Minimal Markdown to HTML for the project's own guides (docs/*.md), so they become handbook tabs.

Supports what the guides use: # headings (with ids from their text), paragraphs, - and 1. lists (one level, with
continuation lines), tables (| a | b | with a --- row), ``` code blocks, > quotes, --- rules, inline `code`, **bold**,
*italic*, [text](link), and raw inline HTML (<a id="..."></a>, &rarr;). Anything else stays plain text.
Standard library only; no third-party Markdown package (the handbook builds offline).
"""
import html
import re


def slug(text):
    s = re.sub(r"<[^>]+>", "", text)
    s = re.sub(r"[`*]", "", s).lower()
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-")
    return s or "section"


def inline(text):
    out, pos = [], 0
    for m in re.finditer(r"`([^`]+)`", text):   # code spans are kept literal
        out.append(_inline_plain(text[pos:m.start()]))
        out.append("<code>" + html.escape(m.group(1), quote=False) + "</code>")
        pos = m.end()
    out.append(_inline_plain(text[pos:]))
    return "".join(out)


def _inline_plain(t):
    # escape &, < and > except where they start HTML the guides write on purpose (tags, entities)
    t = re.sub(r"&(?!#?[a-zA-Z0-9]+;)", "&amp;", t)
    t = re.sub(r"<(?!/?[a-zA-Z][a-zA-Z0-9]*(\s[^<>]*)?>)", "&lt;", t)
    t = re.sub(r"(?<![a-zA-Z0-9\"'/-])>", "&gt;", t)
    t = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", t)
    t = re.sub(r"(?<![*\w])\*(?!\s)(.+?)(?<!\s)\*(?![*\w])", r"<i>\1</i>", t)
    t = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: f'<a href="{m.group(2)}">{m.group(1)}</a>', t)
    return t


def convert(md):
    lines = md.split("\n")
    out, i, used = [], 0, set()

    def hid(text):
        s = base = slug(text)
        n = 2
        while s in used:
            s = f"{base}-{n}"
            n += 1
        used.add(s)
        return s

    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        if line.startswith("```"):
            j = i + 1
            while j < len(lines) and not lines[j].startswith("```"):
                j += 1
            out.append("<pre><code>" + html.escape("\n".join(lines[i + 1:j]), quote=False) + "</code></pre>")
            i = j + 1
            continue
        m = re.match(r"^(#{1,4})\s+(.*)$", line)
        if m:
            lvl, text = len(m.group(1)), m.group(2).strip()
            out.append(f'<h{lvl} id="{hid(text)}">{inline(text)}</h{lvl}>')
            i += 1
            continue
        if re.match(r"^-{3,}\s*$", line):
            out.append("<hr>")
            i += 1
            continue
        if line.lstrip().startswith("|") and i + 1 < len(lines) and re.match(r"^\s*\|?\s*:?-{3,}", lines[i + 1]):
            cells = lambda r: [c.strip() for c in r.strip().strip("|").split("|")]
            head = cells(line)
            i += 2
            rows = []
            while i < len(lines) and lines[i].lstrip().startswith("|"):
                rows.append(cells(lines[i]))
                i += 1
            out.append('<div class="table-wrap"><table><thead><tr>' + "".join(f"<th>{inline(c)}</th>" for c in head) +
                       "</tr></thead><tbody>" + "".join("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>" for r in rows) +
                       "</tbody></table></div>")
            continue
        if line.startswith(">"):
            q = []
            while i < len(lines) and lines[i].startswith(">"):
                q.append(lines[i].lstrip(">").strip())
                i += 1
            out.append("<blockquote><p>" + inline(" ".join(q)) + "</p></blockquote>")
            continue
        lm = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)$", line)
        if lm:
            ordered = lm.group(2)[0].isdigit()
            items = []
            while i < len(lines):
                cm = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)$", lines[i])
                if cm and len(cm.group(1)) <= 1:
                    items.append([cm.group(3)])
                    i += 1
                elif lines[i].strip() and (lines[i].startswith("  ") or lines[i].startswith("\t")) and items:
                    if lines[i].strip().startswith("```"):   # a code block inside an item
                        j = i + 1
                        while j < len(lines) and not lines[j].strip().startswith("```"):
                            j += 1
                        items[-1].append("\x00" + "\n".join(x.strip() for x in lines[i + 1:j]))
                        i = j + 1
                    else:
                        sub = re.match(r"^\s+([-*]|\d+\.)\s+(.*)$", lines[i])
                        items[-1].append(("\x01" + sub.group(2)) if sub else lines[i].strip())
                        i += 1
                else:
                    break
            tag = "ol" if ordered else "ul"
            parts = []
            for it in items:
                text, extra, subs = [], [], []
                for x in it:
                    if x.startswith("\x00"):
                        extra.append("<pre><code>" + html.escape(x[1:], quote=False) + "</code></pre>")
                    elif x.startswith("\x01"):
                        subs.append("<li>" + inline(x[1:]) + "</li>")
                    else:
                        text.append(x)
                parts.append("<li>" + inline(" ".join(text)) + "".join(extra) + (f"<ul>{''.join(subs)}</ul>" if subs else "") + "</li>")
            out.append(f"<{tag}>" + "".join(parts) + f"</{tag}>")
            continue
        para = []
        while i < len(lines) and lines[i].strip() and not re.match(r"^(#{1,4}\s|```|>|\s*([-*]|\d+\.)\s|\s*\|)", lines[i]):
            para.append(lines[i].strip())
            i += 1
        if not para:   # a line that matched nothing above: keep it as text
            para, i = [line.strip()], i + 1
        out.append("<p>" + inline(" ".join(para)) + "</p>")
    return "\n".join(out)
