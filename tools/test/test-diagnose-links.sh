#!/usr/bin/env bash
# Test for mac/diagnose-links.sh (bash from Homebrew, as the script requires).
# A throwaway Xray server (Vision on 443, XHTTP on 8443, Reality with www.microsoft.com as camouflage) runs in a
# container with both ports published on 127.0.0.1; its links are generated here (no real secrets). Needs Docker,
# internet (camouflage site, download source) and the macOS client programs in .private/downloads/macos/.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
cid=""
cleanup() { [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
zip=$(find "$root/.private/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
[[ -n "$zip" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/downloads" >&2; exit 3; }
unzip -q -o "$zip" xray -d "$tmp/srv"

echo "Throwaway Xray server..."
cid=$(docker run -d --label vpn-ninja-test=1 -p 127.0.0.1:20443:443 -p 127.0.0.1:28443:8443 openwrt/rootfs:aarch64_generic-25.12.6 sleep 1800 2>/dev/null)
docker cp "$tmp/srv/xray" "$cid:/usr/bin/xray" >/dev/null
keys=$(docker exec "$cid" /usr/bin/xray x25519)
priv=$(sed -nE 's/^Private[^:]*: *//p' <<< "$keys" | head -n 1)
pub=$(sed -nE 's/^(Password|Public)[^:]*: *//p' <<< "$keys" | head -n 1)
uuid=$(docker exec "$cid" /usr/bin/xray uuid)
[[ -n "$priv" && -n "$pub" && -n "$uuid" ]] || { echo "error: could not make test keys" >&2; exit 3; }
cat > "$tmp/server.json" <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "www.microsoft.com:443",
     "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123", "mode": "auto"}, "security": "reality",
     "realitySettings": {"dest": "www.microsoft.com:443", "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}}],
 "outbounds": [{"protocol": "freedom"}]}
EOF
docker cp "$tmp/server.json" "$cid:/tmp/server.json" >/dev/null
docker exec -d "$cid" sh -c '/usr/bin/xray run -c /tmp/server.json > /tmp/xray.log 2>&1'
sleep 2
{ echo ""
  echo "vless://$uuid@127.0.0.1:20443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=ab12&type=tcp#test-vision"
  echo "   "
  echo "vless://$uuid@127.0.0.1:28443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=ab12&type=xhttp&path=%2Ft123&mode=auto#test-xhttp"
  echo ""; } > "$tmp/links.txt"

echo "diagnose-links.sh (bash $BASH_VERSION)..."
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints "chrome" --bytes 500K --bin-dir "$root/.private/downloads/macos" --log-dir "$tmp/out" > "$tmp/run.out" 2>&1 || rc=$?
log=$(find "$tmp/out" -name 'EVIDENCE-diagnose-links-*.txt' | head -n 1)
[[ "$rc" -eq 0 ]] && grep -q '^Status: PASS: every link has a working tunnel' "$tmp/run.out" && ok "two links, empty lines skipped: PASS" || { bad "run (exit $rc)"; tail -n 25 "$tmp/run.out"; }
[[ "$(grep -c '^== link' "$tmp/run.out")" -eq 2 ]] && ok "exactly 2 links diagnosed" || bad "link count"
[[ "$(grep -c 'TCP: 3/3 connected' "$tmp/run.out")" -eq 2 ]] && ok "TCP reachability for both" || bad "TCP lines"
grep -q 'TLS via the address: camouflage answers .*certificate valid for www.microsoft.com' "$tmp/run.out" && ok "TLS through the address reaches the camouflage site" || bad "TLS check"
grep -q 'PASS  xray fp=chrome' "$tmp/run.out" && [[ "$(grep -c 'PASS  xray fp=chrome' "$tmp/run.out")" -eq 2 ]] && ok "Xray tunnel: Vision and XHTTP" || bad "Xray tunnels"
grep -q 'PASS  sing-box fp=chrome' "$tmp/run.out" && grep -q 'skip  sing-box: no XHTTP' "$tmp/run.out" && ok "sing-box: Vision passes, XHTTP skipped with the reason" || bad "sing-box lines"
[[ -n "$log" ]] && ! grep -q "$uuid\|$pub" "$log" "$tmp/run.out" && ok "id and public key appear nowhere in output or log" || bad "secret in output or log"
printf 'not-a-link\n' > "$tmp/bad.txt"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/bad.txt" --bin-dir "$root/.private/downloads/macos" --log-dir "$tmp/out2" > "$tmp/bad.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'not a vless:// link, skipped' "$tmp/bad.out" && ok "a non-link line is reported and fails the run" || bad "non-link line (exit $rc)"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints opera --bin-dir "$root/.private/downloads/macos" --log-dir "$tmp/out3" > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "unknown fingerprint rejected" || bad "unknown fingerprint (exit $rc)"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
