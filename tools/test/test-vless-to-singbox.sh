#!/usr/bin/env bash
# shellcheck disable=SC2015  # "check && ok || bad": ok never fails, so bad runs only on a failed check
# Test for mac/vless-to-singbox.sh v2.0: the default TUN config really sends all traffic and DNS through the server.
# A throwaway Xray server (Vision on 443, XHTTP on 8443, Reality with www.microsoft.com as camouflage, access log on)
# and a client container (upstream sing-box linux-arm64-musl, the build family that runs the config on the Mac, with
# a TUN device) share a Docker network; the links are generated here (no real secrets). Proves: tun mode leaves the
# XHTTP link out and passes "sing-box check" (upstream, and the macOS build when cached), proxy mode keeps it, a web request from the client leaves through the tunnel, a DNS query to an address that does
# not exist is still answered (hijacked), and the server's access log shows the DNS-over-TLS connection to 1.1.1.1
# (lookups go through the tunnel, not the local network). Needs Docker, internet and the kit files in .private/work/downloads/.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
img=openwrt/rootfs:aarch64_generic-25.12.6
tmp=$(mktemp -d) || exit 2
srv=""; cli=""; net="vpn-ninja-v2s-$$"
cleanup() {
  [[ -n "$cli" ]] && docker rm -f "$cli" >/dev/null 2>&1
  [[ -n "$srv" ]] && docker rm -f "$srv" >/dev/null 2>&1
  docker network rm "$net" >/dev/null 2>&1
  rm -rf -- "$tmp"; true
}
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
zip=$(find "$root/.private/work/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
engine=$(find "$root/.private/work/downloads/router-kit/podkop-engine" -name 'podkop-engine_*.apk' | sort | tail -n 1)
upstream=$(find "$root/.private/work/downloads" -maxdepth 2 -name 'sing-box-*-linux-arm64-musl.tar.gz' | sort | tail -n 1)
[[ -n "$zip" && -n "$engine" && -n "$upstream" ]] || { echo "error: Xray zip, podkop-engine apk or upstream sing-box missing under .private/work/downloads" >&2; exit 3; }
unzip -q -o "$zip" xray -d "$tmp/srv"

echo "Throwaway Xray server..."
docker network create "$net" >/dev/null
srv=$(docker run -d --network "$net" --label vpn-ninja-test=1 "$img" sleep 1800 2>/dev/null)
docker cp "$tmp/srv/xray" "$srv:/usr/bin/xray" >/dev/null
keys=$(docker exec "$srv" /usr/bin/xray x25519)
priv=$(sed -nE 's/^Private[^:]*: *//p' <<< "$keys" | head -n 1)
pub=$(sed -nE 's/^(Password|Public)[^:]*: *//p' <<< "$keys" | head -n 1)
uuid=$(docker exec "$srv" /usr/bin/xray uuid)
sip=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$net\").IPAddress}}" "$srv")
[[ -n "$priv" && -n "$pub" && -n "$uuid" && -n "$sip" ]] || { echo "error: could not make test keys" >&2; exit 3; }
cat > "$tmp/server.json" <<EOF
{"log": {"loglevel": "warning", "access": "/tmp/access.log"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "www.microsoft.com:443",
     "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123", "mode": "auto"}, "security": "reality",
     "realitySettings": {"dest": "www.microsoft.com:443", "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}}],
 "outbounds": [{"protocol": "freedom"}]}
EOF
docker cp "$tmp/server.json" "$srv:/tmp/server.json" >/dev/null
docker exec -d "$srv" sh -c '/usr/bin/xray run -c /tmp/server.json > /tmp/xray.log 2>&1'
sleep 2
vision="vless://$uuid@$sip:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=firefox&pbk=$pub&sid=ab12&type=tcp#v"
xhttp="vless://$uuid@$sip:8443?encryption=none&security=reality&sni=www.microsoft.com&fp=firefox&pbk=$pub&sid=ab12&type=xhttp&path=%2Ft123&mode=auto#x"

echo "vless-to-singbox.sh (bash $BASH_VERSION)..."
v2s() { bash "$root/mac/vless-to-singbox.sh" --sing-box "$engine" --upstream "$upstream" "$@"; }
rc=0; printf '%s\n' "$vision" "$xhttp" | v2s - > "$tmp/tun.json" 2> "$tmp/tun.err" || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'mode tun, checked with sing-box version' "$tmp/tun.err" && ok "default mode is tun, upstream sing-box check OK" || { bad "tun conversion (exit $rc)"; cat "$tmp/tun.err"; }
grep -q 'link 2: XHTTP left out' "$tmp/tun.err" && ok "tun mode leaves the XHTTP link out and says so" || bad "XHTTP note"
rc=0; v2s "$xhttp" > /dev/null 2> "$tmp/xo.err" || rc=$?
[[ "$rc" -eq 2 ]] && grep -q 'use --mode proxy' "$tmp/xo.err" && ok "only an XHTTP link in tun mode: refused with the way out" || bad "XHTTP-only tun (exit $rc)"
rc=0; v2s --mode proxy "$vision" "$xhttp" > "$tmp/proxy2.json" 2> /dev/null || rc=$?
[[ "$rc" -eq 0 ]] && grep -q '"xhttp"' "$tmp/proxy2.json" && ok "proxy mode keeps XHTTP (podkop-engine check)" || bad "proxy mode with XHTTP (exit $rc)"
python3 - "$tmp/tun.json" <<'PY' && ok "tun config: TUN v4+v6, strict route, hijack-dns, DoT through the tunnel, LAN direct, proxy on loopback" || bad "tun config shape"
import json, sys
c = json.load(open(sys.argv[1]))
tun = [i for i in c["inbounds"] if i["type"] == "tun"][0]
mixed = [i for i in c["inbounds"] if i["type"] == "mixed"][0]
r, d = c["route"], c["dns"]
assert tun["auto_route"] and tun["strict_route"] and any(":" in a for a in tun["address"])
assert mixed["listen"] == "127.0.0.1"
assert {"protocol": "dns", "action": "hijack-dns"} in r["rules"] and r["auto_detect_interface"]
assert {"ip_is_private": True, "outbound": "direct"} in r["rules"] and r["final"] == "vision"
assert not any(o.get("transport", {}).get("type") == "xhttp" for o in c["outbounds"])
remote = [s for s in d["servers"] if s["tag"] == d["final"]][0]
assert remote["type"] == "tls" and remote["detour"] == "vision" and d["strategy"] == "ipv4_only"
PY
rc=0; v2s --mode proxy "$vision" > "$tmp/proxy.json" 2> "$tmp/proxy.err" || rc=$?
[[ "$rc" -eq 0 ]] && python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); assert [i["type"] for i in c["inbounds"]]==["mixed"] and "auto_detect_interface" not in c["route"] and c["dns"]["servers"][0]["detour"]=="vision"' "$tmp/proxy.json" \
  && ok "--mode proxy: local proxy only, DNS still through the tunnel" || { bad "proxy mode (exit $rc)"; cat "$tmp/proxy.err"; }
rc=0; v2s --fingerprint chrome "$vision" > "$tmp/fp.json" 2> /dev/null || rc=$?
[[ "$rc" -eq 0 ]] && python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); assert [o["tls"]["utls"]["fingerprint"] for o in c["outbounds"] if o["type"]=="vless"]==["chrome"]' "$tmp/fp.json" \
  && python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); assert [o["tls"]["utls"]["fingerprint"] for o in c["outbounds"] if o["type"]=="vless"]==["firefox"]' "$tmp/tun.json" \
  && ok "--fingerprint overrides the link's (chrome), the default keeps it (firefox)" || bad "fingerprint (exit $rc)"
rc=0; v2s --listen 0.0.0.0:1080 "$vision" > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "a non-loopback --listen is refused" || bad "non-loopback listen (exit $rc)"
mac_sb=$(find "$root/.private/work/downloads/macos" -name 'sing-box-*-darwin-arm64.tar.gz' | sort | tail -n 1)
if [[ -n "$mac_sb" && "$(uname -s)" == Darwin ]]; then
  mkdir -p "$tmp/macsb" && tar -xzf "$mac_sb" -C "$tmp/macsb"
  sb=$(find "$tmp/macsb" -name sing-box -type f | head -n 1)
  "$sb" check -c "$tmp/tun.json" > "$tmp/maccheck" 2>&1 && ok "macOS $("$sb" version | head -n 1): tun config (Vision) passes check" || { bad "macOS sing-box check"; cat "$tmp/maccheck"; }
else
  echo "skip macOS sing-box check (no cached darwin build)"
fi

echo "Client with the tun config (upstream sing-box, TUN device)..."
cli=$(docker run -d --network "$net" --cap-add NET_ADMIN --device /dev/net/tun --label vpn-ninja-test=1 "$img" sleep 1800 2>/dev/null)
docker cp "$upstream" "$cli:/tmp/upstream.tar.gz" >/dev/null
docker exec "$cli" sh -c 'mkdir -p /u && tar -xzf /tmp/upstream.tar.gz -C /u && mv /u/*/sing-box /u/sing-box'
docker cp "$tmp/tun.json" "$cli:/tmp/config.json" >/dev/null
docker exec -d "$cli" sh -c '/u/sing-box run -c /tmp/config.json > /tmp/sb.log 2>&1'
sleep 4
docker exec "$cli" sh -c 'ip -o addr show | grep -q 172.19.0.1' && ok "TUN interface up in the client" || { bad "TUN interface"; docker exec "$cli" cat /tmp/sb.log | tail -n 20; }
got=$(docker exec "$cli" sh -c 'nslookup www.gstatic.com 192.0.2.53 2>&1' || true)
grep -qE 'Address( 1)?: *[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' <<< "$(sed -n '/Name:/,$p' <<< "$got")" \
  && ok "a lookup sent to a resolver that does not exist is answered: DNS is hijacked" || { bad "DNS hijack"; echo "$got" | tail -n 8; }
code=$(docker exec "$cli" sh -c 'wget -q -T 15 -O /tmp/r http://www.gstatic.com/generate_204 && echo fetched' || true)
[[ "$code" == fetched ]] && ok "web request from the client works through the tunnel" || { bad "web request (got '$code')"; docker exec "$cli" tail -n 20 /tmp/sb.log; }
sleep 1
acc=$(docker exec "$srv" cat /tmp/access.log 2>/dev/null || true)
grep -q 'accepted tcp:1\.1\.1\.1:853' <<< "$acc" && ok "server log: DNS over TLS to 1.1.1.1 went through the tunnel" || { bad "no DoT through the tunnel"; echo "$acc" | tail -n 10; }
grep -q 'accepted tcp:www\.gstatic\.com:80\|accepted tcp:[0-9.]*:80$' <<< "$acc" && ok "server log: the web request went through the tunnel" || { bad "web request not seen on the server"; echo "$acc" | tail -n 10; }
docker exec "$cli" grep -qiE 'fatal|panic' /tmp/sb.log && bad "client log has fatal errors" || ok "client log: no fatal errors"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
