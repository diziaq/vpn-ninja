#!/usr/bin/env bash
# Test for mac/lib-links.sh's client config builder: a Reality link and a plain-TLS link (security=tls, XHTTP, alpn)
# each give valid JSON with the right security block. With --xray XRAY (or VPN_XRAY_BIN) also "xray run -test" on both.
# No network; writes only under a temporary folder.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
xray="${VPN_XRAY_BIN:-}"; [ "${1:-}" = --xray ] && xray="$2"
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
# shellcheck source=mac/lib-links.sh
. "$root/mac/lib-links.sh"
check() {   # name link want-security
  links_parse "$2"; links_xray_config 21080 firefox > "$tmp/$1.json"
  python3 -I -c 'import json,sys; c=json.load(open(sys.argv[1])); s=c["outbounds"][0]["streamSettings"]; print(s["security"], json.dumps(s.get("tlsSettings", s.get("realitySettings"))))' "$tmp/$1.json" > "$tmp/$1.out" 2>&1 \
    && ok "$1: valid JSON" || { bad "$1: JSON: $(cat "$tmp/$1.out")"; return; }
  grep -q "^$3 " "$tmp/$1.out" && ok "$1: security $3" || bad "$1: $(cat "$tmp/$1.out")"
  if [ -n "$xray" ]; then "$xray" run -test -c "$tmp/$1.json" > "$tmp/$1.x" 2>&1 && ok "$1: xray run -test" || bad "$1: xray: $(tail -n 2 "$tmp/$1.x")"; fi
}
id=$(python3 -I -c "import uuid; print(uuid.uuid4())")   # made per run: no fixed ID in the repository
check reality "vless://$id@192.0.2.7:443?encryption=none&security=reality&sni=www.example.com&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=ab12&type=xhttp&path=%2Fp&mode=auto#r" reality
check tls "vless://$id@acc.example.net:443?encryption=none&security=tls&sni=acc.example.net&fp=chrome&alpn=h2%2Chttp%2F1.1&type=xhttp&host=acc.example.net&path=%2Fabc&mode=auto#t" tls
grep -q '"serverName": "acc.example.net"' "$tmp/tls.json" && grep -q '"alpn": \["h2", "http/1.1"\]' "$tmp/tls.json" && ok "tls: server name and alpn" || bad "tls: $(grep -o '"tlsSettings[^}]*' "$tmp/tls.json")"
grep -q '"host": "acc.example.net"' "$tmp/tls.json" && ok "tls: xhttp host" || bad "tls: host"
links_parse "vless://$id@192.0.2.7:443?security=reality&sni=a&pbk=AAAA#r" && links_supported && ok "supported: Reality with a key" || bad "supported: reality"
links_parse "vless://$id@acc.example.net:443?security=tls&sni=acc.example.net#t" && links_supported && ok "supported: plain TLS" || bad "supported: tls"
links_parse "vless://$id@192.0.2.7:443?security=none#n" && ! links_supported && ok "not supported: no security" || bad "supported: none"
links_parse "vless://$id@192.0.2.7:443?security=reality&sni=a#k" && ! links_supported && ok "not supported: Reality without a key" || bad "supported: reality no key"
check ws "vless://$id@acc.example.net:443?encryption=none&security=tls&sni=acc.example.net&fp=chrome&type=ws&host=acc.example.net&path=%2Fabcw#w" tls
grep -q '"network": "ws", "wsSettings": {"path": "/abcw", "headers": {"Host": "acc.example.net"}}' "$tmp/ws.json" && ok "ws: WebSocket path and Host header" || bad "ws: $(grep -o '"network[^}]*}' "$tmp/ws.json")"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
