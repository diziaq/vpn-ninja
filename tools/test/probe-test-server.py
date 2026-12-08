"""probe-test-server.py - the local web server of tools/test/test-probe-py.sh (never a public service: L70).
  /__down?bytes=N  exactly N zero bytes (as speed.cloudflare.com/__down)
  /ip              the caller's address (an exit-address page)
  /204             HTTP 204 (an alive page)
  anything else    HTTP 200 "ok" (the site lists, the series, the direct page)
Usage: python3 -I probe-test-server.py ADDRESS PORT"""
import http.server
import re
import sys


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_HEAD(self):
        self.do_GET(head=True)

    def do_GET(self, head=False):
        q = re.search(r"[?&]bytes=(\d+)", self.path)
        if self.path.startswith("/__down") and q:
            n = int(q.group(1))
            self.send_response(200)
            self.send_header("Content-Length", str(n))
            self.end_headers()
            chunk = bytes(65536)
            try:
                while n > 0 and not head:
                    k = min(n, len(chunk))
                    self.wfile.write(chunk[:k])
                    n -= k
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if self.path.startswith("/204"):
            self.send_response(204)
            self.end_headers()
            return
        body = (self.client_address[0] if self.path.startswith("/ip") else "ok").encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if not head:
            self.wfile.write(body)


http.server.ThreadingHTTPServer((sys.argv[1], int(sys.argv[2])), H).serve_forever()
