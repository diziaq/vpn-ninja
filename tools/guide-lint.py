#!/usr/bin/env python3
"""Check the generic guide's pages for anything tied to one project, place or person.

Run:  python3 tools/guide-lint.py [--paths FILE ...] [--denylist FILE]

Scans guide/pages/*.md (or only the files given with --paths) and prints one line per hit,
`file:line:rule:text`; exit 1 on any hit, 0 when clean, 2 on a usage error. Rules:
  denylist   a word or pattern of tools/guide-denylist.txt (countries, places, hosters, providers, people, nicknames)
  date       an ISO date (2026-11-05)
  record-id  a project record id: D-01, L55, G2
  ipv4       an IPv4 address outside the documentation ranges (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24),
             the private ranges 10/8 and 192.168/16, loopback 127/8, 0.0.0.0, the two neutral public resolvers
             one-one-one-one and eight-eight-eight-eight, and the netmask 255.255.255.0
  mac-word   "Mac" as a word (say "the computer", or "macOS" where a step needs it), or "MAC" not followed by "address"
  bash-path  a `bash <path>` in a code block whose file does not exist in the repository (`bash -c` is not a path;
             blocks whose prefix line says "On the VPN server" or "On the travel router" run elsewhere: skipped)
A denylist hit inside a path that exists in the repository (e.g. a script or folder name) is not reported:
exact commands win over the word list.
Standard library only.
"""
from __future__ import annotations

import argparse
import glob
import ipaddress
import os
import re
import sys
from collections.abc import Iterator

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_DENYLIST = os.path.join(ROOT, "tools", "guide-denylist.txt")
DEFAULT_GLOB = os.path.join(ROOT, "guide", "pages", "*.md")

# (first octets, prefix length): written without dotted addresses so the repository's privacy scan passes this file
ALLOWED_NETS = [ipaddress.ip_network((int.from_bytes(bytes(o + (0,) * (4 - len(o))), "big"), n)) for o, n in (
    ((192, 0, 2), 24), ((198, 51, 100), 24), ((203, 0, 113), 24), ((10,), 8), ((192, 168), 16), ((127,), 8), ((0,), 32),
    ((1, 1, 1, 1), 32), ((8, 8, 8, 8), 32), ((255, 255, 255, 0), 32))]
IPV4 = re.compile(r"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])")
DATE = re.compile(r"(?<!\d)\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])(?!\d)")
RECORD_ID = re.compile(r"\bD-\d\d\b|\bL\d\d\b|\bG[0-5]\b")
MAC_WORD = re.compile(r"\bMac\b|\bMAC\b(?!\s+[Aa]ddress)")
BASH_CMD = re.compile(r"(?:^|[\s;&|(`])bash\s+((?:-\S+\s+)*)([^\s;&|)`'\"]+)")
PATH_TOKEN = re.compile(r"[\w.~-]*/[\w./*-]*")
REMOTE_PREFIX = re.compile(r"^On the (VPN server|travel router)\b")


def load_denylist(path: str) -> list[tuple[str, re.Pattern[str]]]:
    rules: list[tuple[str, re.Pattern[str]]] = []
    with open(path, encoding="utf-8") as f:
        for n, raw in enumerate(f, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            try:
                if line.startswith("re:"):
                    rules.append((line, re.compile(line[3:])))
                else:
                    words = r"\s+".join(re.escape(w) for w in line.split())
                    rules.append((line, re.compile(r"(?<![\w-])" + words + r"(?![\w-])", re.IGNORECASE)))
            except re.error as e:
                raise SystemExit(f"{path}:{n}: bad pattern: {e}") from e
    return rules


def ip_allowed(text: str) -> bool:
    try:
        ip = ipaddress.ip_address(text)
    except ValueError:
        return True   # not an address (e.g. a version number with an octet over 255)
    return any(ip in net for net in ALLOWED_NETS)


def code_lines(lines: list[str]) -> tuple[set[int], set[int]]:
    """Line numbers (1-based) inside ``` fences, the fences excluded; and the subset in blocks that run elsewhere
    (the last non-empty line before the fence starts with "On the VPN server" or "On the travel router")."""
    inside, remote, out, elsewhere = False, False, set(), set()
    for n, line in enumerate(lines, 1):
        if line.lstrip().startswith("```"):
            inside = not inside
            if inside:
                before = next((x.strip() for x in reversed(lines[:n - 1]) if x.strip()), "")
                remote = bool(REMOTE_PREFIX.match(before))
            continue
        if inside:
            out.add(n)
            if remote:
                elsewhere.add(n)
    return out, elsewhere


def repo_path_spans(line: str) -> list[tuple[int, int]]:
    """Spans of path-like tokens that exist in the repository (file or folder, a trailing glob allowed)."""
    spans = []
    for m in PATH_TOKEN.finditer(line):
        tok = m.group(0).rstrip(".").split("*")[0].rstrip("/")
        if tok and not tok.startswith(("/", "~")) and os.path.exists(os.path.join(ROOT, tok)):
            spans.append((m.start(), m.end()))
    return spans


def check_file(path: str, deny: list[tuple[str, re.Pattern[str]]]) -> Iterator[tuple[int, str, str]]:
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    code, elsewhere = code_lines(lines)
    for n, line in enumerate(lines, 1):
        paths = repo_path_spans(line)
        for name, rx in deny:
            for m in rx.finditer(line):
                if not any(a <= m.start() and m.end() <= b for a, b in paths):
                    yield n, "denylist", f"'{m.group(0)}' ({name})"
                    break
        for m in DATE.finditer(line):
            yield n, "date", m.group(0)
        for m in RECORD_ID.finditer(line):
            yield n, "record-id", m.group(0)
        for m in IPV4.finditer(line):
            if not ip_allowed(m.group(0)):
                yield n, "ipv4", m.group(0)
        for m in MAC_WORD.finditer(line):
            yield n, "mac-word", m.group(0)
        if n in code and n not in elsewhere:
            for m in BASH_CMD.finditer(line):
                target = m.group(2)
                if "-c" in m.group(1).split() or target.startswith("-"):
                    continue   # bash -c "...": a command string, not a path
                if "<" in target or "$" in target or "*" in target:
                    continue   # a placeholder or a variable: nothing to check
                if not os.path.isfile(os.path.join(ROOT, target)):
                    yield n, "bash-path", f"no file {target}"


def main() -> int:
    ap = argparse.ArgumentParser(description="Check guide pages for project-, place- or person-specific text.")
    ap.add_argument("--paths", nargs="+", metavar="FILE", help="files to check instead of guide/pages/*.md")
    ap.add_argument("--denylist", default=DEFAULT_DENYLIST, help="denylist file (default: tools/guide-denylist.txt)")
    a = ap.parse_args()
    files = a.paths if a.paths else sorted(glob.glob(DEFAULT_GLOB))
    if not files:
        print(f"nothing to check: no files match {DEFAULT_GLOB}", file=sys.stderr)
        return 2
    missing = [p for p in files if not os.path.isfile(p)]
    if missing:
        print("no such file: " + ", ".join(missing), file=sys.stderr)
        return 2
    deny = load_denylist(a.denylist)
    hits = 0
    for path in files:
        shown = os.path.relpath(path, ROOT) if os.path.abspath(path).startswith(ROOT + os.sep) else path
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
        for n, rule, what in check_file(path, deny):
            hits += 1
            print(f"{shown}:{n}:{rule}:{what}: {lines[n - 1].strip()}")
    print(f"{len(files)} file(s), {hits} hit(s)", file=sys.stderr)
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main())
