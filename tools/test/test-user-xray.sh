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
  ~/xray/run.sh "$1" > srv.log 2>&1 & s=$!   # the site's command, as the web host runs it
  if [ "$1" = ws ]; then st='{"network":"ws","wsSettings":{"path":"'"${path}w"'"}}'; else st='{"network":"xhttp","xhttpSettings":{"path":"'"$path"'","mode":"packet-up"}}'; fi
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
through ws && ok "traffic through the server (ws, its own path)" || bad "ws traffic: $(tail -n 3 srv.log cli.log)"
grep -q "site command:  $HOME/xray/run.sh ws" out3 && grep -q "site address:  acc.example.net${path}w" out3 && ok "run.sh command and path-bound address printed" || bad "printed: $(grep site out3)"
# off: the flag file makes run.sh answer 404 to everything, and no Xray runs
touch ~/xray/OFF; ~/xray/run.sh xhttp > off.log 2>&1 & o=$!; sleep 2
code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 -X POST "http://127.0.0.1:8100$path/abc" || true)
[ "$code" = 404 ] && ok "off: 404 to a request on the secret path" || bad "off: HTTP $code ($(cat off.log))"
pgrep -x xray > /dev/null && bad "off: an Xray process runs" || ok "off: no Xray process"
kill "$o" 2>/dev/null; wait "$o" 2>/dev/null
RUNSH_PYTHON=no-such-python ~/xray/run.sh xhttp > /dev/null 2>&1; [ $? -eq 1 ] && ok "off without Python: run.sh exits (the host then answers 502)" || bad "off without Python"
rm -f ~/xray/OFF
# the host's PORT wins over the port given at setup, for Xray too (review 5)
PORT=8199 ~/xray/run.sh xhttp > port.log 2>&1 & q=$!; sleep 2
c2=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://127.0.0.1:8199$path" || true)
kill "$q" 2>/dev/null; wait "$q" 2>/dev/null
[ "$c2" != 000 ] && grep -q '"port": 8199,' ~/xray/.run-xhttp.json && ok "run.sh: Xray listens on the host's PORT (8199, HTTP $c2)" || bad "PORT: HTTP $c2 ($(tail -n 2 port.log))"
grep -q "^Status:     DONE" out1 && grep -q "^==== END ====" out1 && ok "the last lines arrive (tee waited for)" || bad "last lines missing"
through xhttp && ok "on again: traffic through the server" || bad "on again: $(tail -n 3 srv.log cli.log)"
run --new > out4 2>&1; [ "$(sed -n 's/^ID=//p' ~/xray/client.env)" != "$id1" ] && ok "--new makes a new ID" || bad "--new"
bash bin/user-xray.sh --host acc.example.net --listen-ip 127.0.0.1 --listen-port 99999 --log-dir ~/logs < /dev/null > out5 2>&1
[ $? -eq 2 ] && ok "bad port: exit 2" || bad "bad port: $(tail -n 2 out5)"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
USER
IN
