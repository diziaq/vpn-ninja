"""probe.ini: the one file the user fills before the start. A strict loader: an unknown section or key is an
error naming it, a placeholder left is "not filled yet" with how to fill it, every value is validated, and every
message names the key and its line. INI via configparser with interpolation=None (% and # inside links are safe)
and no inline comments (a # inside a value belongs to the value; comments are whole lines starting with # or ;)."""

import configparser
import re

from . import links as linkmod
from .util import looks_secret, safe_echo

PLACEHOLDER = "<FILL:"
FINGERPRINTS = ("chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random", "randomized")


class Problem:
    def __init__(self, key, line, what, fix):
        self.key, self.line, self.what, self.fix = key, line, what, fix

    def __str__(self):
        where = "probe.ini line %d, %s" % (self.line, self.key) if self.line else "probe.ini, %s" % self.key
        return "%s: %s. %s" % (where, self.what, self.fix)


# ---- value kinds: each returns (value, problem text or None) ----

def _text(v):
    return (v, None) if v else (v, "empty")


def _url(v):
    if re.match(r"^https?://[^\s/]+", v or ""):
        return v, None
    return v, "not a web address (pattern http(s)://host/path)"


def _url_bytes(v):
    v2, p = _url(v)
    if p:
        return v2, p
    if "{bytes}" not in v:
        return v, "must contain {bytes} where the size goes (example https://speed.cloudflare.com/__down?bytes={bytes})"
    return v, None


def _urls(v):
    items = [x.strip() for x in (v or "").splitlines() if x.strip()]
    if not items:
        return [], "empty: give at least one address, one per line"
    bad = [x for x in items if not re.match(r"^https?://[^\s/]+", x)]
    if bad:
        return items, "%d of its lines %s not a web address (pattern http(s)://host/path, one per line)" % (
            len(bad), "is" if len(bad) == 1 else "are")
    return items, None


def _int(lo, hi):
    def f(v):
        try:
            n = int(v)
        except (TypeError, ValueError):
            return v, "not a whole number (allowed %d to %d)" % (lo, hi)
        if not lo <= n <= hi:
            return n, "%d is outside %d to %d" % (n, lo, hi)
        return n, None
    return f


def _num(lo, hi):
    def f(v):
        try:
            n = float(v)
        except (TypeError, ValueError):
            return v, "not a number (allowed %g to %g)" % (lo, hi)
        if not lo <= n <= hi:
            return n, "%g is outside %g to %g" % (n, lo, hi)
        return n, None
    return f


def _size(v):
    m = re.match(r"^(\d+)([KM]?)$", (v or "").strip().upper())
    if not m:
        return v, "not a size (pattern: a number with K or M, example 20M)"
    n = int(m.group(1)) * {"": 1, "K": 1000, "M": 1000000}[m.group(2)]
    if not 1000 <= n <= 1000000000:
        return n, "size outside 1K to 1000M"
    return n, None


def _fps(v):
    items = (v or "").split()
    if not items:
        return [], "empty: give at least one fingerprint (example: chrome firefox safari)"
    bad = [x for x in items if x not in FINGERPRINTS]
    if bad:
        return items, "unknown fingerprint %s (allowed: %s)" % (", ".join(safe_echo(b) for b in bad), " ".join(FINGERPRINTS))
    return items, None


def _fp(v):
    items, p = _fps(v)
    if p:
        return v, p
    if len(items) != 1:
        return v, "exactly one fingerprint (example: firefox)"
    return items[0], None


def _enum(*allowed):
    def f(v):
        return (v, None) if v in allowed else (v, "'%s' is not one of: %s" % (safe_echo(v), ", ".join(allowed)))
    return f


def _yesno(v):
    if v in ("yes", "no"):
        return v == "yes", None
    return v, "write yes or no"


def _opt(kind):
    def f(v):
        return ("", None) if v == "" else kind(v)
    return f


# section -> key -> (kind, default or None when required, fix hint)
SCHEMA = {
    "server": {
        "label": (_text, None, "a short name for the server, for example C"),
    },
    "sites": {
        "control": (_urls, None, "sites that open everywhere, one URL per line"),
        "blocked": (_urls, None, "sites blocked in the country, one URL per line"),
        "foreign": (_urls, None, "foreign services that refuse this country's addresses, one URL per line"),
        "local": (_urls, None, "the country's own services, one URL per line"),
    },
    "tests": {
        "download_url": (_url_bytes, "https://speed.cloudflare.com/__down?bytes={bytes}", ""),
        "exit_ip_url": (_url, "https://api.ipify.org", ""),
        "exit_check": (_enum("server", "off"), "server", ""),
        "alive_url": (_url, "https://www.gstatic.com/generate_204", ""),
        "direct_url": (_url, "https://ya.ru/", ""),
        "smoke_fingerprint": (_fp, "firefox", ""),
        "smoke_bytes": (_size, "1M", ""),
        "full_bytes": (_size, "20M", ""),
        "download_max_seconds": (_int(5, 600), "45", ""),
        "fingerprints_xray_vision": (_fps, "chrome firefox safari", ""),
        "fingerprints_xray_xhttp": (_fps, "chrome firefox", ""),
        "fingerprints_singbox": (_fps, "chrome firefox safari", ""),
        "series_url": (_url, "https://www.instagram.com/", ""),
        "series_count": (_int(1, 100), "6", ""),
        "series_gap_seconds": (_int(0, 600), "10", ""),
        "monitor_interval_seconds": (_int(5, 3600), "150", ""),
        "monitor_min_hours": (_num(0.01, 240), "3", ""),
        "monitor_min_evening_hours": (_num(0, 4), "1", ""),
        "monitor_evening_from": (_int(0, 23), "19", ""),
        "monitor_evening_to": (_int(1, 24), "23", ""),
        "monitor_fingerprint": (_fp, "firefox", ""),
        "monitor_small_bytes": (_size, "1M", ""),
        "monitor_large_bytes": (_size, "20M", ""),
        "monitor_large_every": (_int(0, 1000), "6", ""),
    },
    "machine": {
        "port_base": (_int(1025, 64000), "10800", ""),
        "keep_awake": (_yesno, "yes", ""),
    },
}


class Config:
    """The loaded values: cfg.server, cfg.sites, cfg.tests, cfg.machine (dicts), cfg.links (key -> Link)."""

    def __init__(self):
        self.server, self.sites, self.tests, self.machine = {}, {}, {}, {}
        self.links = {}
        self.link_keys = []


def line_map(text):
    """(section, key) -> line number of 'key = ...' (1-based); (section, None) -> the section header line."""
    out, sec = {}, None
    for i, raw in enumerate(text.splitlines(), 1):
        s = raw.strip()
        m = re.match(r"^\[([^\]]+)\]\s*$", s)
        if m:
            sec = m.group(1).strip().lower()
            out.setdefault((sec, None), i)
            continue
        if not s or s[0] in "#;" or raw[:1] in " \t":
            continue
        m = re.match(r"^([^=:\s]+)\s*[=:]", s)
        if m and sec:
            out.setdefault((sec, m.group(1).lower()), i)
    return out


def load(path, package):
    """Returns (Config or None, [Problem]). package: the package plan (package.json), it declares the link keys."""
    try:
        with open(path, encoding="utf-8-sig") as f:
            text = f.read()
    except FileNotFoundError:
        return None, [Problem("file", 0, "probe.ini is missing", "Unpack the package again: probe.ini comes with it.")]
    except (OSError, UnicodeDecodeError) as e:
        return None, [Problem("file", 0, "probe.ini cannot be read (%s)" % e.__class__.__name__,
                              "Save it again as plain text (UTF-8) in Notepad or TextEdit.")]
    return parse_text(text, package)


def parse_text(text, package):
    cp = configparser.ConfigParser(interpolation=None, comment_prefixes=("#", ";"), inline_comment_prefixes=None,
                                   strict=True, empty_lines_in_values=False, default_section="__none__")
    try:
        cp.read_string(text)
    except configparser.DuplicateOptionError as e:
        return None, [Problem("[%s] %s" % (e.section, e.option), e.lineno, "the key is written twice",
                              "Keep one of the two lines and delete the other.")]
    except configparser.DuplicateSectionError as e:
        return None, [Problem("[%s]" % e.section, e.lineno, "the section is written twice",
                              "Keep one [%s] header and put its keys under it." % e.section)]
    except configparser.MissingSectionHeaderError as e:
        return None, [Problem("start", e.lineno, "text before the first [section] header",
                              "Delete that line or start it with # to make it a comment.")]
    except configparser.ParsingError as e:
        ln = e.errors[0][0] if e.errors else 0
        return None, [Problem("line", ln, "this line is not 'key = value', a [section] or a # comment",
                              "Fix or delete it (a link must stay on one line after 'link_... =').")]
    lines = line_map(text)
    problems = []
    cfg = Config()
    link_decl = {d["key"]: d for d in package.get("links", [])}
    cfg.link_keys = list(link_decl)
    for sec in cp.sections():
        if sec not in SCHEMA:
            problems.append(Problem("[%s]" % sec, lines.get((sec, None), 0), "unknown section",
                                    "Allowed sections: %s. Check the spelling or delete it." %
                                    ", ".join("[%s]" % s for s in SCHEMA)))
            continue
        allowed = set(SCHEMA[sec]) | (set(link_decl) if sec == "server" else set())
        for key in cp[sec]:
            if key not in allowed:
                problems.append(Problem("[%s] %s" % (sec, key), lines.get((sec, key), 0), "unknown key",
                                        "Allowed in [%s]: %s. Check the spelling or delete the line." %
                                        (sec, ", ".join(sorted(allowed)))))
    for sec, keys in SCHEMA.items():
        target = getattr(cfg, sec)
        for key, (kind, default, hint) in keys.items():
            ln = lines.get((sec, key), lines.get((sec, None), 0))
            name = "[%s] %s" % (sec, key)
            if cp.has_option(sec, key):
                raw = cp.get(sec, key).strip()
            elif default is not None:
                raw = default
            else:
                problems.append(Problem(name, ln, "missing", "Add the line '%s = ...' under [%s] (%s)." % (key, sec, hint)))
                continue
            if looks_secret(raw):
                problems.append(Problem(name, ln, "a VPN link or a client ID is not allowed here",
                                        "Delete it from this key: links go only into %s." %
                                        (" and ".join(link_decl) or "the link keys")))
                continue
            if PLACEHOLDER in raw:
                problems.append(Problem(name, ln, "not filled yet",
                                        "Replace the <FILL: ...> text with %s (see the comment above that line)." %
                                        (hint or "the value")))
                continue
            value, p = kind(raw)
            if p:
                problems.append(Problem(name, ln, p, "Fix the value (the comment above the line shows an example)."))
                continue
            target[key] = value
    for key, d in link_decl.items():
        name = "[server] %s" % key
        ln = lines.get(("server", key), lines.get(("server", None), 0))
        raw = cp.get("server", key).strip() if cp.has_option("server", key) else ""
        if not raw or PLACEHOLDER in raw:
            if d.get("required", True):
                problems.append(Problem(name, ln, "not filled yet",
                                        "Paste the %s link from the password manager after '%s = ' (one line)." %
                                        (d.get("what", d["transport"]), key)))
            continue
        link, lp = linkmod.parse(raw)
        if link and linkmod.transport(link) != d["transport"]:
            lp = ["this is a %s link, but %s needs the %s link" % (linkmod.transport(link), key, d["transport"])]
            link = None
        if lp:
            problems.append(Problem(name, ln, "the link is not usable: " + "; ".join(lp),
                                    "Copy the %s link again from the password manager; pattern %s" %
                                    (d["transport"], linkmod.LINK_PATTERN)))
            continue
        if not link.name:
            link.name = key
        cfg.links[key] = link
    if not problems:
        t = cfg.tests
        if t["monitor_evening_from"] >= t["monitor_evening_to"]:
            problems.append(Problem("[tests] monitor_evening_from", lines.get(("tests", "monitor_evening_from"), 0),
                                    "the evening must start before it ends", "Example: from 19, to 23."))
    return (None if problems else cfg), problems


def set_value(path, section, key, value):
    """Write one single-line value into probe.ini in place: the comments and every other line stay as they are.
    The key must already be in its section (the shipped file has every key)."""
    with open(path, encoding="utf-8-sig", newline="") as f:
        text = f.read()
    nl = "\r\n" if "\r\n" in text else "\n"
    out, sec, done = [], None, False
    for raw in text.splitlines(True):
        s = raw.strip()
        m = re.match(r"^\[([^\]]+)\]\s*$", s)
        if m:
            sec = m.group(1).strip().lower()
        elif not done and sec == section and re.match(r"^%s\s*[=:]" % re.escape(key), s, re.I) and raw[:1] not in " \t":
            raw = "%s = %s%s" % (key, value, nl)
            done = True
        out.append(raw)
    if not done:
        # the key line was deleted: add it right after the section header (or a new section at the end)
        for i, raw in enumerate(out):
            if re.match(r"^\[%s\]\s*$" % re.escape(section), raw.strip(), re.I):
                out.insert(i + 1, "%s = %s%s" % (key, value, nl))
                done = True
                break
        if not done:
            if out and not out[-1].endswith(("\n", "\r")):
                out.append(nl)
            out.append("%s[%s]%s%s = %s%s" % (nl, section, nl, key, value, nl))
    import os
    from .util import write_atomic
    write_atomic(path, "".join(out), newline="", mode=os.stat(path).st_mode & 0o777)
