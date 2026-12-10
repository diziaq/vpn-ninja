#!/usr/bin/env bash
# Test for server/user-xray.sh, end to end in Docker as an ordinary user (no root), with the real pinned Xray:
# install from --zip (checksum checked), a wrong zip refused, config valid, the link file (mode 600, nothing secret in
# the log), a request through the server (seen arriving at its direct-out) with a client over plain HTTP (the host's proxy does TLS, so the hop to the
# program is plain) for xhttp and ws, a second run keeps the ID, --new changes it, a bad port is refused.
# Needs Docker, the image vpn-ninja-test/python-probe:24.04 (tools/test/docker/python-probe.Dockerfile; no unzip in it, so
# the script's Python fallback is tested) and the pinned Xray-linux zip for the Docker machine's CPU (on an ARM Mac
# Xray-linux-arm64-v8a.zip), passed as $1 or VPN_XRAY_ZIP.
# Not tested here: the host's own reverse proxy (only the real host proves it passes XHTTP or WebSocket).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
zip="${1:-${VPN_XRAY_ZIP:-}}"
[ -f "$zip" ] || { echo "usage: $0 path/to/Xray-linux-64.zip (pinned version)" >&2; exit 2; }
zipdir=$(cd "$(dirname "$zip")" && pwd); zipname=$(basename "$zip")
command -v docker > /dev/null || { echo "Docker is needed" >&2; exit 2; }

img="${VPN_TEST_IMAGE:-vpn-ninja-test/python-probe:24.04}"   # built from tools/test/docker/python-probe.Dockerfile: no download in the test
docker run --rm -i -v "$root:/repo:ro" -v "$zipdir:/zips:ro" -e ZIP="/zips/$zipname" "$img" bash -s <<'IN'
set -u
useradd -m u
su u -s /bin/bash <<'USER' || exit 1
set -u
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
cd ~ && mkdir -p bin && cp /repo/server/user-xray.sh bin/ && cp /repo/lib/params.sh bin/params.sh
run() { bash bin/user-xray.sh --host acc.example.net --listen-ip 127.0.0.1 --listen-port 8100 --zip "$ZIP" --log-dir ~/logs "$@" < /dev/null; }

head -c 1000 /dev/urandom > bad.zip
bash bin/user-xray.sh --host acc.example.net --listen-ip 127.0.0.1 --listen-port 8100 --zip ~/bad.zip --dir ~/x2 --log-dir ~/logs < /dev/null > out.bad 2>&1
[ $? -eq 1 ] && grep -q "FAILED (checksum)" out.bad && ok "a zip with the wrong checksum is refused" || bad "wrong zip: $(tail -n 3 out.bad)"

run > out1 2>&1 && grep -q "^Status:     DONE" out1 && ok "first run DONE" || bad "first run: $(tail -n 5 out1)"
[ "$(stat -c %a ~/vpn-links.txt)" = 600 ] && ok "link file mode 600" || bad "link file mode"
id1=$(sed -n 's/^ID=//p' ~/xray/client.env); path=$(sed -n 's/^WPATH=//p' ~/xray/client.env)
grep -q "$id1" ~/logs/EVIDENCE-user-xray-* && bad "client ID in the log" || ok "no client ID in the log"
grep -q "type=xhttp" ~/vpn-links.txt && grep -q "mode=packet-up" ~/vpn-links.txt && grep -q "security=tls" ~/vpn-links.txt && ok "xhttp link with TLS" || bad "link: $(cut -c1-40 ~/vpn-links.txt)"

through() {   # network -> traffic through the server works
  ~/xray/xray run -c ~/xray/config.json > srv.log 2>&1 & s=$!
  if [ "$1" = ws ]; then st='{"network":"ws","wsSettings":{"path":"'"$path"'"}}'; else st='{"network":"xhttp","xhttpSettings":{"path":"'"$path"'","mode":"packet-up"}}'; fi
  cat > cli.json <<EOF
{"inbounds":[{"listen":"127.0.0.1","port":10808,"protocol":"socks"}],
 "outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"127.0.0.1","port":8100,"users":[{"id":"$(sed -n 's/^ID=//p' ~/xray/client.env)","encryption":"none"}]}]},"streamSettings":$st}]}
EOF
  ~/xray/xray run -c cli.json > cli.log 2>&1 & c=$!
  sleep 2
  curl -s --max-time 5 --socks5-hostname 127.0.0.1:10808 http://127.0.0.1:8099/hello.txt > /dev/null || true
  kill "$s" "$c" 2>/dev/null; wait "$s" "$c" 2>/dev/null
  # The request crossed the tunnel when the server's direct-out saw its target (Xray refuses private targets itself).
  grep -q "tcp:127.0.0.1:8099" srv.log
}
through xhttp && ok "traffic through the server (xhttp, packet-up)" || bad "xhttp traffic: $(tail -n 3 srv.log cli.log)"

run > out2 2>&1; [ "$(sed -n 's/^ID=//p' ~/xray/client.env)" = "$id1" ] && grep -q "already there" out2 && ok "second run keeps the ID and Xray" || bad "second run"
run --transport ws > out3 2>&1 && grep -q "type=ws" ~/vpn-links.txt && ok "ws run DONE, ws link added" || bad "ws run: $(tail -n 3 out3)"
[ "$(grep -c '^vless://' ~/vpn-links.txt)" = 2 ] && ok "one link per transport" || bad "links: $(grep -c vless ~/vpn-links.txt)"
through ws && ok "traffic through the server (ws)" || bad "ws traffic: $(tail -n 3 srv.log cli.log)"
run --new > out4 2>&1; [ "$(sed -n 's/^ID=//p' ~/xray/client.env)" != "$id1" ] && ok "--new makes a new ID" || bad "--new"
bash bin/user-xray.sh --host acc.example.net --listen-ip 127.0.0.1 --listen-port 99999 --log-dir ~/logs < /dev/null > out5 2>&1
[ $? -eq 2 ] && ok "bad port: exit 2" || bad "bad port: $(tail -n 2 out5)"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
USER
IN
