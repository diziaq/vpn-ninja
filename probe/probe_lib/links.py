"""vless:// links: parse, validate (each problem as one plain sentence), describe with secrets masked,
and the client configurations (Xray, sing-box) built from them."""

import json
import re
from urllib.parse import unquote

from .util import mask, safe_echo

UUID_RE = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
PBK_RE = re.compile(r"^[A-Za-z0-9_-]{43}=?$")
SID_RE = re.compile(r"^[0-9a-fA-F]{0,16}$")
HOST_RE = re.compile(r"^[A-Za-z0-9.-]+$|^\[[0-9A-Fa-f:]+\]$")
LINK_PATTERN = ("vless://<uuid>@<address>:<port>?encryption=none&security=reality&sni=<name>&fp=<fingerprint>"
                "&pbk=<public key>&sid=<short id>&type=<tcp|xhttp>[&flow=xtls-rprx-vision][&path=<path>]#<name>")
TRANSPORTS = ("vision", "xhttp")


class Link:
    """One parsed vless:// link. Fields: name uuid host port type security flow sni fp pbk sid path mode hosthdr."""

    def __init__(self, **kw):
        self.__dict__.update(kw)

    @property
    def is_vision(self):
        return self.type != "xhttp"

    @property
    def secrets(self):
        return [self.uuid, self.pbk, self.sid]

    def describe(self):
        """One line, secrets masked."""
        return ("%s:%s type=%s flow=%s sni=%s id=%s pbk=%s sid=%s" %
                (self.host, self.port, self.type, self.flow or "-", self.sni, mask(self.uuid), mask(self.pbk),
                 mask(self.sid) if self.sid else "-"))


def parse(text):
    """Returns (Link or None, [problems]). A link with problems is never used."""
    text = (text or "").strip()
    problems = []
    if not text.lower().startswith("vless://"):
        return None, ["it does not start with vless://"]
    rest = text[len("vless://"):]
    name = ""
    if "#" in rest:
        rest, frag = rest.split("#", 1)
        name = unquote(frag)
    query = ""
    if "?" in rest:
        rest, query = rest.split("?", 1)
    rest = rest.rstrip("/")
    if "@" not in rest:
        return None, ["the part <uuid>@<address>:<port> is missing"]
    uuid, hostport = rest.rsplit("@", 1)
    uuid = unquote(uuid)
    m = re.match(r"^(\[[^\]]+\]|[^:]+):(\d+)$", hostport)
    if not m:
        return None, ["<address>:<port> after the @ is not readable"]
    host, port = m.group(1), int(m.group(2))
    q = {}
    for kv in query.split("&"):
        if not kv:
            continue
        k, _, v = kv.partition("=")
        q[k] = unquote(v.replace("+", " "))
    link = Link(name=name, uuid=uuid, host=host.strip("[]"), port=port, type=q.get("type", "tcp") or "tcp",
                security=q.get("security", ""), flow=q.get("flow", ""), sni=q.get("sni", ""), fp=q.get("fp", ""),
                pbk=q.get("pbk", ""), sid=q.get("sid", ""), path=q.get("path", ""), mode=q.get("mode", "") or "auto",
                hosthdr=q.get("host", ""), encryption=q.get("encryption", "none"))
    if not UUID_RE.match(uuid):
        problems.append("the client ID before the @ is not a UUID (pattern 8-4-4-4-12 hex digits)")
    if not HOST_RE.match(host):
        problems.append("the server address is not an address or a host name")
    if not 1 <= port <= 65535:
        problems.append("the port %d is not between 1 and 65535" % port)
    if link.security != "reality":
        problems.append("security=%s, expected security=reality" % (safe_echo(link.security) if link.security else "(missing)"))
    if not link.pbk:
        problems.append("pbk= (the server's public key) is missing")
    elif not PBK_RE.match(link.pbk):
        problems.append("pbk= is not a 43-character key")
    if not link.sni:
        problems.append("sni= (the camouflage name) is missing")
    if not SID_RE.match(link.sid) or len(link.sid) % 2:
        problems.append("sid= must be 0 to 16 hex digits, an even number of them")
    if link.encryption not in ("", "none"):
        problems.append("encryption=%s, expected encryption=none" % safe_echo(link.encryption))
    if link.type not in ("tcp", "raw", "xhttp"):
        problems.append("type=%s, expected type=tcp (Vision) or type=xhttp" % safe_echo(link.type))
    if link.type in ("tcp", "raw") and link.flow != "xtls-rprx-vision":
        problems.append("a type=tcp link needs flow=xtls-rprx-vision (got '%s')" % (safe_echo(link.flow) if link.flow else "nothing"))
    if link.type == "xhttp" and not link.path:
        problems.append("a type=xhttp link needs path=")
    return (None if problems else link), problems


def transport(link):
    return "vision" if link.is_vision else "xhttp"


def xray_config(link, fp, port):
    """Xray client: one local SOCKS inbound on 127.0.0.1, one VLESS + Reality outbound (as probe-lib.ps1 v1.0)."""
    stream = {"network": link.type, "security": "reality",
              "realitySettings": {"serverName": link.sni, "fingerprint": fp, "publicKey": link.pbk,
                                  "password": link.pbk, "shortId": link.sid, "spiderX": ""}}
    if link.type == "xhttp":
        x = {"path": link.path, "mode": link.mode}
        if link.hosthdr:
            x["host"] = link.hosthdr
        stream["xhttpSettings"] = x
    user = {"id": link.uuid, "encryption": "none"}
    if link.flow:
        user["flow"] = link.flow
    cfg = {"log": {"loglevel": "warning"},
           "inbounds": [{"listen": "127.0.0.1", "port": port, "protocol": "socks", "settings": {"udp": False}}],
           "outbounds": [{"protocol": "vless", "tag": "proxy",
                          "settings": {"vnext": [{"address": link.host, "port": link.port, "users": [user]}]},
                          "streamSettings": stream}]}
    return json.dumps(cfg, indent=1)


def singbox_config(link, fp, port):
    """sing-box client (the router's engine family): one local mixed inbound, one VLESS + Reality + uTLS outbound.
    Vision links only (upstream sing-box has no XHTTP)."""
    ob = {"type": "vless", "tag": "proxy", "server": link.host, "server_port": link.port, "uuid": link.uuid}
    if link.flow:
        ob["flow"] = link.flow
    ob["tls"] = {"enabled": True, "server_name": link.sni, "utls": {"enabled": True, "fingerprint": fp},
                 "reality": {"enabled": True, "public_key": link.pbk, "short_id": link.sid}}
    cfg = {"log": {"level": "warn"},
           "inbounds": [{"type": "mixed", "tag": "in", "listen": "127.0.0.1", "listen_port": port}],
           "outbounds": [ob]}
    return json.dumps(cfg, indent=1)
