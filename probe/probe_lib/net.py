"""Network helpers: curl (the program every target OS ships: curl.exe on Windows 10+, curl on macOS and Linux)
through a local proxy or directly, TCP connect tests, free local ports."""

import os
import shutil
import socket

from .util import WINDOWS, run

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36"


def curl_path():
    return shutil.which("curl.exe" if WINDOWS else "curl") or shutil.which("curl")


class Result:
    def __init__(self, exit, http="", bytes=0, mbps=0.0, total=0.0, body=""):
        self.exit, self.http, self.bytes, self.mbps, self.total, self.body = exit, http, bytes, mbps, total, body

    @property
    def http_ok(self):
        """2xx or 3xx (the rule of the series and the service list)."""
        return self.exit == 0 and self.http[:1] in ("2", "3")

    @property
    def any_answer(self):
        """Any HTTP answer: the site was reached (filtering shows as a timeout or a reset)."""
        return self.exit == 0 and len(self.http) == 3 and self.http[:1] in "12345" and self.http != "000"

    def mark(self):
        return self.http if self.http_ok else "x%d" % self.exit


def _num(s):
    try:
        return float(s)
    except (TypeError, ValueError):
        return 0.0


def fetch(url, max_time, port=None, connect_timeout=10, body=False):
    """One request with curl, every byte read and thrown away (or returned with body=True, for small answers).
    port: the local SOCKS/mixed proxy on 127.0.0.1 (names resolved by the proxy), None for the direct line."""
    exe = curl_path()
    if not exe:
        return Result(-1)
    max_time = max(1, int(max_time))
    args = [exe, "-s", "-m", str(max_time), "--connect-timeout", str(min(connect_timeout, max_time)), "-A", UA]
    if port:
        args += ["--socks5-hostname", "127.0.0.1:%d" % port]
    if body:
        args += ["-w", "\n%{http_code}|%{size_download}|%{speed_download}|%{time_total}", url]
    else:
        args += ["-o", os.devnull, "-w", "%{http_code}|%{size_download}|%{speed_download}|%{time_total}", url]
    rc, out = run(args, max_time + 10)
    text, _, w = out.rpartition("\n") if body else ("", "", out)
    f = (w.strip().split("|") + ["", "", "", ""])[:4]
    return Result(rc, f[0], int(_num(f[1])), round(_num(f[2]) * 8 / 1e6, 1), _num(f[3]), text.strip())


def text_via(url, max_time, port=None):
    """The body of a small answer (an exit-address page), or '' on any failure."""
    r = fetch(url, max_time, port, body=True)
    return r.body if r.exit == 0 and r.http[:1] == "2" else ""


def _lookup(host, port, timeout):
    """getaddrinfo with a time limit (its own wait is not bounded by a socket timeout): [] when slow or failing."""
    import threading
    box = []

    def work():
        try:
            box.append(socket.getaddrinfo(host, port, 0, socket.SOCK_STREAM))
        except OSError:
            box.append([])
    t = threading.Thread(target=work, daemon=True)
    t.start()
    t.join(timeout)
    return box[0] if box else []


def tcp_ok(host, port, timeout):
    """A TCP connection to host:port within timeout seconds in all (the name lookup included)."""
    import time
    end = time.monotonic() + timeout
    for fam, typ, proto, _, addr in _lookup(host, port, timeout):
        left = end - time.monotonic()
        if left <= 0:
            return False
        s = socket.socket(fam, typ, proto)
        s.settimeout(left)
        try:
            s.connect(addr)
            return True
        except OSError:
            continue
        finally:
            s.close()
    return False


def port_free(port):
    """Nothing answers on 127.0.0.1:port and it can be bound (no SO_REUSEADDR: a wildcard listener counts too)."""
    if tcp_ok("127.0.0.1", port, 0.2):
        return False
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        s.bind(("127.0.0.1", port))
        return True
    except OSError:
        return False
    finally:
        s.close()


def free_port(start):
    p = start
    while p < start + 500:
        if port_free(p):
            return p
        p += 1
    return p


def resolve(host):
    """Every address a host name stands for (the exit address is compared with each); the host itself if it is one."""
    try:
        return sorted({a[4][0] for a in socket.getaddrinfo(host, None)}) or [host]
    except OSError:
        return [host]
