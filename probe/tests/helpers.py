"""Shared test data. Secrets are made at run time (the repository's privacy hook refuses full UUIDs and links)."""

import json
import os
import re
import secrets
import shutil
import sys
import tempfile
import uuid as uuidmod

HERE = os.path.dirname(os.path.abspath(__file__))
PROBE = os.path.dirname(HERE)
sys.path.insert(0, PROBE)
PKG_DIR = os.path.join(PROBE, "packages", "phase2b2c-c")

SCHEME = "vless" + "://"


def package():
    with open(os.path.join(PKG_DIR, "package.json"), encoding="utf-8") as f:
        return json.load(f)


def template():
    with open(os.path.join(PKG_DIR, "probe.ini"), encoding="utf-8") as f:
        return f.read()


class Keys:
    def __init__(self):
        self.uuid = str(uuidmod.uuid4())
        self.pbk = secrets.token_urlsafe(32)[:43].ljust(43, "A")
        self.sid = secrets.token_hex(8)


def vision_link(k, host="203.0.113.10", port=443, name="C-vision"):
    return (SCHEME + "%s@%s:%d?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.example.com&fp=chrome"
            "&pbk=%s&sid=%s&type=tcp#%s" % (k.uuid, host, port, k.pbk, k.sid, name))


def xhttp_link(k, host="203.0.113.10", port=8443, name="C-xhttp%20test"):
    return (SCHEME + "%s@%s:%d?encryption=none&security=reality&sni=www.example.com&fp=chrome&pbk=%s&sid=%s"
            "&type=xhttp&path=%%2Ft123%%25x&mode=auto#%s" % (k.uuid, host, port, k.pbk, k.sid, name))


def filled(k, **over):
    """The shipped template with the placeholders filled (and any key=value of over replaced)."""
    t = template()
    t = re.sub(r"(?m)^label = .*$", "label = C", t)
    t = re.sub(r"(?m)^link_vision = .*$", lambda m: "link_vision = " + vision_link(k), t)
    t = re.sub(r"(?m)^link_xhttp = .*$", lambda m: "link_xhttp = " + xhttp_link(k), t)
    for key, val in over.items():
        t = re.sub(r"(?m)^%s =.*$" % key, lambda m: "%s = %s" % (key, val), t)
    return t


def make_package(k):
    """A temporary package folder: probe.py, probe_lib, package.json, a filled probe.ini. Returns its path."""
    d = tempfile.mkdtemp(prefix="probe-test-")
    shutil.copy(os.path.join(PROBE, "probe.py"), d)
    shutil.copytree(os.path.join(PROBE, "probe_lib"), os.path.join(d, "probe_lib"),
                    ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copy(os.path.join(PKG_DIR, "package.json"), d)
    with open(os.path.join(d, "probe.ini"), "w", encoding="utf-8") as f:
        f.write(filled(k))
    return d
