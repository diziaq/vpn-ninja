#!/usr/bin/env bash
# shellcheck disable=SC2015  # "check && ok || bad": ok never fails
# Test for server/reality-check.sh in an Ubuntu 24.04 container (the server-script test image) with a real Xray.
# Cases: a healthy server (camouflage reachable): OK, exit 0; the fault seen on server C on 2026-12-05 (the
# camouflage target cannot be reached from the server, ports still open): PROBLEM naming the port and the cause,
# exit 1; a config without Reality: exit 2. The script is sent the way mac/run-on-server.sh sends it (with
# params.sh beside it). Needs Docker, internet (the camouflage site) and the Xray linux-arm64 zip in .private/work/downloads.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
image="vpn-ninja-test/ubuntu-systemd:24.04"
camo="${TEST_CAMOUFLAGE:-www.microsoft.com}"
tmp=$(mktemp -d) || exit 2
cid=""
cleanup() { [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
zip=$(find "$root/.private/work/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
[[ -n "$zip" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/work/downloads" >&2; exit 3; }
unzip -q -o "$zip" xray -d "$tmp"
docker build -q -t "$image" -f "$root/tools/test/docker/ubuntu-systemd.Dockerfile" "$root/tools/test/docker" >/dev/null
cid=$(docker run -d --label vpn-ninja-test=1 "$image" sleep 1800)
docker cp "$tmp/xray" "$cid:/usr/local/bin/xray" >/dev/null
docker exec "$cid" mkdir -p /root/vpn-ninja /usr/local/etc/xray
docker cp "$root/server/reality-check.sh" "$cid:/root/vpn-ninja/reality-check.sh" >/dev/null
docker cp "$root/lib/params.sh" "$cid:/root/vpn-ninja/params.sh" >/dev/null
priv=$(docker exec "$cid" /usr/local/bin/xray x25519 | sed -nE 's/^Private[^:]*: *//p' | head -n 1)
uuid=$(docker exec "$cid" /usr/local/bin/xray uuid)
config() {   # $1 = dest of both inbounds
  cat <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "$1",
     "serverNames": ["$camo"], "privateKey": "$priv", "shortIds": ["ab12"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123"}, "security": "reality",
     "realitySettings": {"dest": "$1", "serverNames": ["$camo"], "privateKey": "$priv", "shortIds": ["ab12"]}}}],
 "outbounds": [{"protocol": "freedom"}]}
EOF
}
start_xray() {   # $1 = dest
  config "$1" > "$tmp/config.json"
  docker cp "$tmp/config.json" "$cid:/usr/local/etc/xray/config.json" >/dev/null
  docker exec "$cid" sh -c 'pkill -x xray; while pgrep -x xray >/dev/null; do sleep 0.2; done' || true   # none running is fine
  docker exec -d "$cid" sh -c '/usr/local/bin/xray run -c /usr/local/etc/xray/config.json > /tmp/xray.log 2>&1'
  sleep 2
}
run() {   # label, options...
  local label="$1" rc=0; shift
  docker exec "$cid" bash /root/vpn-ninja/reality-check.sh --timeout 4 "$@" < /dev/null > "$tmp/$label.out" 2>&1 || rc=$?
  echo "$rc" > "$tmp/$label.rc"
}
has() { grep -qE -- "$2" "$tmp/$1.out"; }

echo "healthy server (camouflage $camo reachable)..."
start_xray "$camo:443"
run good
[[ "$(cat "$tmp/good.rc")" -eq 0 ]] && has good '^Status: OK' && has good "port 443, name $camo +ok" && has good "port 8443, name $camo +ok" \
  && ok "healthy: both ports relay a TLS visit, status OK, exit 0" || { bad "healthy (exit $(cat "$tmp/good.rc"))"; tail -n 25 "$tmp/good.out"; }
has good 'over IPv4 +ok' && has good 'IPv4 \(1.1.1.1\) +ok' && ok "healthy: camouflage and the internet reached over IPv4" || bad "healthy: IPv4 probes"
docker exec "$cid" sh -c 'ls /root/EVIDENCE-reality-check-*.txt' >/dev/null 2>&1 && ok "evidence file in /root" || bad "no evidence file"
! grep -q "$uuid\|$priv" "$tmp/good.out" && ok "no client id or key in the report" || bad "secret in the report"

echo "server C's fault: the camouflage target takes the connection and never answers (a silent local listener)..."
# Local on purpose: an outside address can be redirected by a VPN with Tun on the test Mac (it reads the site name).
docker exec -d "$cid" python3 -c 'import socket,time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", 9443)); s.listen(50); c=[]; [c.append(s.accept()) for _ in iter(int, 1)]'
start_xray "127.0.0.1:9443"
run broken
[[ "$(cat "$tmp/broken.rc")" -eq 1 ]] && has broken '^Status: PROBLEM' \
  && has broken 'port 443 does not pass a TLS visit on' && has broken 'port 8443 does not pass a TLS visit on' \
  && ok "fault: both ports named as hanging, status PROBLEM, exit 1" || { bad "fault (exit $(cat "$tmp/broken.rc"))"; tail -n 25 "$tmp/broken.out"; }
has broken 'cannot be reached from this server, although the internet can' && ok "fault: cause named (target unreachable, internet fine)" \
  || { bad "fault cause"; grep -n -A4 'Verdict' "$tmp/broken.out"; }
has broken 'Expected time' && ok "expected time printed" || bad "no expected time"

echo "a config without Reality..."
printf '{"inbounds": [{"port": 1080, "protocol": "socks"}]}' > "$tmp/plain.json"
docker cp "$tmp/plain.json" "$cid:/tmp/plain.json" >/dev/null
run plain --config /tmp/plain.json
[[ "$(cat "$tmp/plain.rc")" -eq 2 ]] && has plain 'no Reality inbound' && ok "no Reality inbound: exit 2, said so" || bad "plain config (exit $(cat "$tmp/plain.rc"))"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
