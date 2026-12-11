#!/usr/bin/env bash
# Does the routers' engine (podkop-engine, the router kit's sing-box build) reach Xray through a web host's HTTPS
# front, as on alwaysdata? Imitated locally in Docker: Xray (server/user-xray.sh's inbound: VLESS, plain HTTP) behind
# nginx (TLS, a self-signed certificate, forwarding plain HTTP like a host's reverse proxy); podkop-engine in the
# OpenWrt container decodes the link with its own "tools decode-link" (what Podkop 0.7.24 does for XHTTP links), the
# test adds only "insecure" (the self-signed certificate), and a request through it must reach Xray's direct-out.
# Cases: XHTTP packet-up, XHTTP auto, WebSocket. Needs Docker, the images openwrt/rootfs:aarch64_generic-25.12.6,
# nginx:alpine and vpn-ninja-test/python-probe:24.04 (all cached: no download), the engine .apk and the pinned Xray zip
# for this machine's CPU: bash tools/test/test-engine-front.sh ENGINE.apk XRAY.zip
set -euo pipefail
engine="${1:?the podkop-engine .apk (the router kit)}"; xzip="${2:?the pinned Xray-linux zip for this CPU}"
tmp=$(mktemp -d) || exit 2
net="vpnn-front-$$"; ids=()
cleanup() { for c in "${ids[@]+"${ids[@]}"}"; do docker rm -f "$c" > /dev/null 2>&1; done; docker network rm "$net" > /dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker network create "$net" > /dev/null

# Xray server: one container, both inbounds (as two path-bound sites would be)
python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extract("xray", sys.argv[2])' "$xzip" "$tmp"; chmod +x "$tmp/xray"
id=$(python3 -I -c 'import uuid; print(uuid.uuid4())')
cat > "$tmp/server.json" <<EOF
{"log": {"loglevel": "info"},
 "inbounds": [
  {"listen": "0.0.0.0", "port": 8100, "protocol": "vless", "settings": {"clients": [{"id": "$id"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/abc", "mode": "auto"}}},
  {"listen": "0.0.0.0", "port": 8101, "protocol": "vless", "settings": {"clients": [{"id": "$id"}], "decryption": "none"},
   "streamSettings": {"network": "ws", "wsSettings": {"path": "/abcw"}}}],
 "outbounds": [{"protocol": "freedom"}]}
EOF
xs=$(docker run -d --network "$net" --name "xs-$$" -v "$tmp:/t:ro" vpn-ninja-test/python-probe:24.04 sh -c '/t/xray run -c /t/server.json > /tmp/xray.log 2>&1'); ids+=("$xs")

# the front: nginx with TLS, plain HTTP to Xray (a host's reverse proxy: HTTP/1.1 upstream, WebSocket upgrade passed)
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=front" -keyout "$tmp/k.pem" -out "$tmp/c.pem" > /dev/null 2>&1
cat > "$tmp/nginx.conf" <<EOF
events {}
http {
  map \$http_upgrade \$conn { default upgrade; '' ''; }
  server {
    listen 443 ssl; http2 on; server_name front;
    ssl_certificate /t/c.pem; ssl_certificate_key /t/k.pem;
    location /abcw { proxy_pass http://xs-$$:8101; proxy_http_version 1.1;
      proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection \$conn; proxy_set_header Host \$host; }
    location /abc { proxy_pass http://xs-$$:8100; proxy_http_version 1.1; proxy_set_header Host \$host; }
    location / { return 200 "a site\n"; }
  }
}
EOF
fr=$(docker run -d --network "$net" --name "front-$$" --network-alias front -v "$tmp:/t:ro" nginx:alpine nginx -c /t/nginx.conf -g 'daemon off;'); ids+=("$fr")

# the engine in OpenWrt
en=$(docker run -d --network "$net" openwrt/rootfs:aarch64_generic-25.12.6 /bin/sh -c 'sleep 900'); ids+=("$en")
docker cp "$engine" "$en:/tmp/engine.apk" > /dev/null
docker exec "$en" sh -c 'mkdir -p /x && apk extract --allow-untrusted --destination /x /tmp/engine.apk > /dev/null 2>&1 && test -x /x/usr/bin/sing-box' \
  && ok "podkop-engine unpacked ($(docker exec "$en" /x/usr/bin/sing-box version 2>/dev/null | head -n 1))" || { bad "engine unpack"; exit 1; }
sleep 2

through() {   # name link -> a request through the engine reaches Xray's direct-out
  local name="$1" link="$2"
  printf '%s\n' "$link" | docker exec -i "$en" /x/usr/bin/sing-box tools decode-link > "$tmp/$name.ob" 2> "$tmp/$name.err" \
    || { echo "decode-link: $(head -c 300 "$tmp/$name.err")"; return 1; }
  python3 -I - "$tmp/$name.ob" "$tmp/$name.cfg" "$((2080 + $3))" <<'PY' || return 1
import json, sys
ob = json.load(open(sys.argv[1]))
if "outbounds" in ob: ob = ob["outbounds"][0]
ob["tag"] = "proxy"; ob.setdefault("tls", {})["insecure"] = True   # the self-signed test certificate only
cfg = {"log": {"level": "warn"}, "inbounds": [{"type": "mixed", "listen": "127.0.0.1", "listen_port": 2080}],
       "outbounds": [ob], "route": {"final": "proxy"}}
cfg["inbounds"][0]["listen_port"] = int(sys.argv[3])   # its own port: no case can use another case's engine
json.dump(cfg, open(sys.argv[2], "w"))
PY
  docker cp "$tmp/$name.cfg" "$en:/tmp/$name.json" > /dev/null
  docker exec -d "$en" sh -c "/x/usr/bin/sing-box run -c /tmp/$name.json > /tmp/$name.log 2>&1"
  sleep 2
  docker exec "$en" sh -c "netstat -ltn 2>/dev/null | grep -q ':$((2080 + $3)) '" || { echo "the engine did not listen: $(docker exec "$en" cat /tmp/$name.log | tail -n 2)"; return 1; }
  docker exec "$en" sh -c "http_proxy=http://127.0.0.1:$((2080 + $3)) wget -q -T 8 -O /dev/null http://10.9.9.$3/ 2>/dev/null; true"
  docker exec "$en" sh -c "killall sing-box 2>/dev/null; true"   # busybox has no pkill
  sleep 1
  docker exec "$xs" grep -q "10.9.9.$3:80" /tmp/xray.log
}
L="vless://$id@front:443?encryption=none&security=tls&sni=front&fp=chrome&alpn=h2%2Chttp%2F1.1"
through packetup "$L&type=xhttp&host=front&path=%2Fabc&mode=packet-up#t" 11 && ok "XHTTP packet-up through the TLS front reaches Xray" \
  || bad "XHTTP packet-up: $(docker exec "$en" cat /tmp/packetup.log 2>/dev/null | tail -n 3)"
through auto "$L&type=xhttp&host=front&path=%2Fabc&mode=auto#t" 12 && ok "XHTTP auto through the TLS front reaches Xray" \
  || bad "XHTTP auto: $(docker exec "$en" cat /tmp/auto.log 2>/dev/null | tail -n 3)"
through ws "$L&type=ws&host=front&path=%2Fabcw#t" 13 && ok "WebSocket through the TLS front reaches Xray" \
  || bad "WebSocket: $(docker exec "$en" cat /tmp/ws.log 2>/dev/null | tail -n 3)"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; docker exec "$xs" tail -n 8 /tmp/xray.log; exit 1; }
