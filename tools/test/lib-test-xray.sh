#!/usr/bin/env bash
# shellcheck disable=SC2154  # root and tmp are set by the sourcing test
# lib-test-xray.sh - a throwaway Xray server for the Mac link-script tests (sourced by test-smoke-links.sh,
# test-link-monitor.sh, test-mac-probe-package.sh). Vision and XHTTP inbounds with Reality (camouflage
# www.microsoft.com) in a container, both ports published on 127.0.0.1; test keys made here, no real secrets.
# Needs Docker, internet (camouflage site, download source) and Xray-linux-arm64-v8a.zip under .private/work/downloads.
# The server's freedom outbound allows Docker Desktop's host network (192.168.65.0/24: host.docker.internal) so the
# tests can download from xs_range_server; Xray blocks private targets by default.
# The caller sets root and tmp, and removes the container in its EXIT trap: [[ -n "$xs_cid" ]] && docker rm -f "$xs_cid".

xs_cid=""; xs_uuid=""; xs_pub=""
xs_start() {   # VISION_PORT XHTTP_PORT -> container running, $tmp/links.txt with a Vision and an XHTTP link
  local zip keys priv
  docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
  zip=$(find "${VPN_DOWNLOADS:-$root/.private/work/downloads}" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
  [[ -n "$zip" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/work/downloads" >&2; exit 3; }
  unzip -q -o "$zip" xray -d "$tmp/srv"
  xs_cid=$(docker run -d --label vpn-ninja-test=1 -p "127.0.0.1:$1:443" -p "127.0.0.1:$2:8443" openwrt/rootfs:aarch64_generic-25.12.6 sleep 3600)
  docker cp "$tmp/srv/xray" "$xs_cid:/usr/bin/xray" >/dev/null
  keys=$(docker exec "$xs_cid" /usr/bin/xray x25519)
  priv=$(sed -nE 's/^Private[^:]*: *//p' <<< "$keys" | head -n 1)
  xs_pub=$(sed -nE 's/^(Password|Public)[^:]*: *//p' <<< "$keys" | head -n 1)
  xs_uuid=$(docker exec "$xs_cid" /usr/bin/xray uuid)
  [[ -n "$priv" && -n "$xs_pub" && -n "$xs_uuid" ]] || { echo "error: could not make test keys" >&2; exit 3; }
  cat > "$tmp/server.json" <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$xs_uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "www.microsoft.com:443",
     "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$xs_uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123", "mode": "auto"}, "security": "reality",
     "realitySettings": {"dest": "www.microsoft.com:443", "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}}],
 "outbounds": [{"protocol": "freedom", "settings": {"finalRules": [{"action": "allow", "ip": ["192.168.65.0/24"]}]}}]}
EOF
  docker cp "$tmp/server.json" "$xs_cid:/tmp/server.json" >/dev/null
  xs_up
  { echo "# test links"
    xs_link vision 127.0.0.1 "$1"
    xs_link xhttp 127.0.0.1 "$2"; } > "$tmp/links.txt"
}
xs_link() {   # vision|xhttp ADDRESS PORT [NAME] -> one link line
  if [[ "$1" == vision ]]; then
    echo "vless://$xs_uuid@$2:$3?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$xs_pub&sid=ab12&type=tcp#${4:-test-vision}"
  else
    echo "vless://$xs_uuid@$2:$3?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$xs_pub&sid=ab12&type=xhttp&path=%2Ft123&mode=auto#${4:-test-xhttp}"
  fi
}
xs_up() { docker exec -d "$xs_cid" sh -c '/usr/bin/xray run -c /tmp/server.json > /tmp/xray.log 2>&1'; sleep 2; }
xs_down() { docker exec "$xs_cid" sh -c 'kill $(pidof xray) 2>/dev/null; true'; sleep 1; }   # by PID, never pkill -f (L22)
xs_silent() {   # PORT -> PID of a local listener that accepts connections and never answers (as server C on 2026-12-05)
  python3 -c 'import socket,sys; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(50); c=[]; [c.append(s.accept()) for _ in iter(int, 1)]' "$1" >/dev/null 2>&1 &
  echo $!
}
xs_range_server() {   # PORT -> PID of a local web server: every path is a zero-filled 1 GB file that honours Range, or
                      # with ?bytes=N exactly N bytes (as speed.cloudflare.com/__down)
  # (the download source for the tests: public test files answer HTTP 429 when the tests ask too often). The test
  # server reaches it as http://host.docker.internal:PORT/ (Docker Desktop forwards that name to this Mac).
  python3 -I -c '
import http.server, re, sys
SIZE = 10**9
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        q = re.search(r"[?&]bytes=(\d+)", self.path)
        m = None if q else re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        a, b = (int(m.group(1)), int(m.group(2) or SIZE - 1)) if m else (0, (int(q.group(1)) if q else SIZE) - 1)
        n = b - a + 1
        self.send_response(206 if m else 200)
        if m: self.send_header("Content-Range", "bytes %d-%d/%d" % (a, b, SIZE))
        self.send_header("Content-Length", str(n)); self.end_headers()
        chunk = bytes(65536)
        try:
            while n > 0:
                k = min(n, len(chunk)); self.wfile.write(chunk[:k]); n -= k
        except (BrokenPipeError, ConnectionResetError): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
' "$1" >/dev/null 2>&1 &
  echo $!
}
