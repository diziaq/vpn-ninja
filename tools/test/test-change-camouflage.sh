#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stub text expands inside the container
# Test for server/change-camouflage.sh in a systemd Ubuntu 24.04 container with a real Xray service.
# Start state = server C on 2026-12-05: the camouflage target takes connections and never answers (a silent local
# listener), so no port relays. Cases: --dry-run changes nothing; an unreachable site is refused, nothing changed;
# no terminal and no --yes: nothing changed; --yes with a reachable site: changed, both ports relay, links' sni
# updated, backups kept, no secret printed; the same site again: no change; xray rejecting the config: rolled back.
# Not tested: the /24 neighbour scan (a container has no real neighbours). Needs Docker, internet (the new site) and
# the Xray linux-arm64 zip in .private/work/downloads. KEEP=1 leaves the container for inspection. The new site must
# answer 3 times in a row. The new site is a local stand-in (nginx, TLS 1.3 + h2, a certificate from a test CA the
# server trusts) on a private Docker network: an outside site through the test Mac's network proved flaky (L58).
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
image="vpn-ninja-test/ubuntu-systemd:24.04"
camo="camo.test"
net="vpn-ninja-cc-$$"; sub=10.88.7
tmp=$(mktemp -d) || exit 2
cid=""; site=""
cleanup() {
  if [[ -z "${KEEP:-}" ]]; then for c in "$cid" "$site"; do [[ -n "$c" ]] && docker rm -f "$c" >/dev/null 2>&1; done; docker network rm "$net" >/dev/null 2>&1; fi
  rm -rf -- "$tmp"; true
}
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
zip=$(find "$root/.private/work/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
[[ -n "$zip" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/work/downloads" >&2; exit 3; }
unzip -q -o "$zip" xray -d "$tmp"
docker build -q -t "$image" -f "$root/tools/test/docker/ubuntu-systemd.Dockerfile" "$root/tools/test/docker" >/dev/null
docker network create --subnet "$sub.0/24" "$net" >/dev/null
# the stand-in camouflage site: one page, TLS 1.3 + h2, certificate from a test CA
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=vpn-ninja test CA" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" >/dev/null 2>&1
mkdir -p "$tmp/site"
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=$camo" -keyout "$tmp/site/key.pem" -out "$tmp/site/req.pem" >/dev/null 2>&1
printf 'subjectAltName=DNS:%s\n' "$camo" > "$tmp/site/ext"
openssl x509 -req -in "$tmp/site/req.pem" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 90 -extfile "$tmp/site/ext" -out "$tmp/site/cert.pem" >/dev/null 2>&1
printf '<html><body><p>Hello.</p></body></html>\n' > "$tmp/site/index.html"
printf 'server { listen 443 ssl; http2 on; server_name %s; ssl_protocols TLSv1.3;\n  ssl_certificate /s/cert.pem; ssl_certificate_key /s/key.pem; root /s; }\n' "$camo" > "$tmp/site/site.conf"
site=$(docker run -d --label vpn-ninja-test=1 --network "$net" --ip "$sub.10" -v "$tmp/site:/s:ro" -v "$tmp/site/site.conf:/etc/nginx/conf.d/default.conf:ro" nginx:alpine)
cid=$(docker run -d --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock --label vpn-ninja-test=1 --network "$net" --ip "$sub.20" "$image")
inct() { docker exec "$cid" bash -c "$1"; }
for _ in $(seq 1 30); do s=$(inct 'systemctl is-system-running' 2>/dev/null || true); [[ "$s" == running || "$s" == degraded ]] && break; sleep 1; done
docker cp "$tmp/xray" "$cid:/usr/local/bin/xray" >/dev/null
docker cp "$tmp/ca.crt" "$cid:/usr/local/share/ca-certificates/vpn-ninja-test.crt" >/dev/null
inct "update-ca-certificates >/dev/null 2>&1; echo '$sub.10 $camo' >> /etc/hosts"
docker cp "$root/server/change-camouflage.sh" "$cid:/root/change-camouflage.sh" >/dev/null
docker cp "$root/lib/params.sh" "$cid:/root/params.sh" >/dev/null
priv=$(inct '/usr/local/bin/xray x25519' | sed -nE 's/^Private[^:]*: *//p' | head -n 1)
uuid=$(inct '/usr/local/bin/xray uuid')
mkdir -p "$tmp/etc"
cat > "$tmp/etc/config.json" <<EOF
{"log": {"loglevel": "warning", "access": "none"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "silent.invalid:9443",
     "serverNames": ["silent.invalid"], "privateKey": "$priv", "shortIds": ["ab12"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123"}, "security": "reality",
     "realitySettings": {"dest": "silent.invalid:9443", "serverNames": ["silent.invalid"], "privateKey": "$priv", "shortIds": ["ab12"]}}}],
 "outbounds": [{"protocol": "freedom"}]}
EOF
inct 'mkdir -p /usr/local/etc/xray && echo "127.0.0.1 silent.invalid" >> /etc/hosts'
docker cp "$tmp/etc/config.json" "$cid:/usr/local/etc/xray/config.json" >/dev/null
inct "printf '%s\n' 'vless://$uuid@203.0.113.10:443?security=reality&sni=silent.invalid&fp=chrome&pbk=PUB&sid=ab12&type=tcp#t-vision' 'vless://$uuid@203.0.113.10:8443?security=reality&sni=silent.invalid&fp=chrome&pbk=PUB&sid=ab12&type=xhttp#t-xhttp' > /root/vpn-links.txt; chmod 600 /root/vpn-links.txt"
inct "printf '[Unit]\nDescription=Xray\n[Service]\nExecStart=/usr/local/bin/xray run -c /usr/local/etc/xray/config.json\nRestart=on-failure\n[Install]\nWantedBy=multi-user.target\n' > /etc/systemd/system/xray.service && systemctl daemon-reload && systemctl start xray"
docker exec -d "$cid" python3 -c 'import socket; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", 9443)); s.listen(50); c=[]; [c.append(s.accept()) for _ in iter(int, 1)]'
sleep 2
run() {   # label, options... (no terminal, like an unattended run)
  local label="$1" rc=0; shift
  docker exec "$cid" bash /root/change-camouflage.sh "$@" < /dev/null > "$tmp/$label.out" 2>&1 || rc=$?
  echo "$rc" > "$tmp/$label.rc"
}
has() { grep -qE -- "$2" "$tmp/$1.out"; }
sum() { inct 'sha256sum /usr/local/etc/xray/config.json /root/vpn-links.txt' | awk '{print $1}' | tr '\n' ' '; }
relay() { inct "curl -s -o /dev/null --connect-timeout 5 --max-time 6 --resolve $camo:$1:127.0.0.1 https://$camo:$1/"; }

relay 443 && bad "start state: port 443 relays already" || ok "start state: port 443 does not relay (as server C)"
before=$(sum)
run dry --camouflage "$camo" --dry-run
[[ "$(cat "$tmp/dry.rc")" -eq 0 ]] && has dry "DRY RUN: $camo would replace silent.invalid" && [[ "$(sum)" == "$before" ]] \
  && ok "--dry-run: site checked, nothing changed" || { bad "dry run (exit $(cat "$tmp/dry.rc"))"; tail -n 8 "$tmp/dry.out"; }
# fast swap: find-camouflage.sh's stored ranked list, a dead first entry, a healthy second; no scan
inct "mkdir -p /var/lib/vpn-ninja && printf '%s\n' '# name address selfsteal trusted days' 'dead.invalid 192.0.2.7 yes yes 60' '$camo 192.0.2.8 yes yes 60' > /var/lib/vpn-ninja/camouflage-ranked-10.99.1.tsv"
run ranked --net 10.99.1 --dry-run
[[ "$(cat "$tmp/ranked.rc")" -eq 0 ]] && has ranked 'using the ranked list of find-camouflage.sh' && has ranked 'skipped: dead.invalid' \
  && has ranked "chosen: $camo" && ! has ranked 'scanning' && [[ "$(sum)" == "$before" ]] \
  && ok "fast swap: the stored ranked list is tried in order, a dead entry skipped, no scan" || { bad "ranked list (exit $(cat "$tmp/ranked.rc"))"; tail -n 10 "$tmp/ranked.out"; }
run unreach --camouflage unreachable.invalid --yes
[[ "$(cat "$tmp/unreach.rc")" -eq 1 ]] && has unreach 'NO CHANGE: unreachable.invalid does not answer' && [[ "$(sum)" == "$before" ]] \
  && ok "unreachable site refused, nothing changed" || { bad "unreachable (exit $(cat "$tmp/unreach.rc"))"; tail -n 5 "$tmp/unreach.out"; }
run noyes --camouflage "$camo"
[[ "$(cat "$tmp/noyes.rc")" -eq 1 ]] && has noyes 'no terminal to confirm; rerun with --yes' && [[ "$(sum)" == "$before" ]] \
  && ok "no terminal, no --yes: nothing changed" || { bad "no --yes (exit $(cat "$tmp/noyes.rc"))"; tail -n 5 "$tmp/noyes.out"; }

# rollback: an xray that rejects every config (run -test fails); the service binary is put back afterwards
inct 'mv /usr/local/bin/xray /usr/local/bin/xray.real; printf "#!/bin/sh\n[ \"\$2\" = -test ] && exit 1\nexec /usr/local/bin/xray.real \"\$@\"\n" > /usr/local/bin/xray; chmod +x /usr/local/bin/xray'
run rollback --camouflage "$camo" --yes
inct 'mv -f /usr/local/bin/xray.real /usr/local/bin/xray'
[[ "$(cat "$tmp/rollback.rc")" -eq 1 ]] && has rollback 'FAILED, ROLLED BACK: xray run -test rejected' && [[ "$(sum)" == "$before" ]] && inct 'systemctl is-active xray >/dev/null' \
  && ok "rejected config: rolled back to the backup, Xray running" || { bad "rollback (exit $(cat "$tmp/rollback.rc"))"; tail -n 8 "$tmp/rollback.out"; }

run change --camouflage "$camo" --yes
[[ "$(cat "$tmp/change.rc")" -eq 0 ]] && has change "Status: CHANGED: silent.invalid -> $camo \(ports 443 8443\)" \
  && ok "changed: status names old and new site and both ports" || { bad "change (exit $(cat "$tmp/change.rc"))"; tail -n 15 "$tmp/change.out"; }
relay 443 && relay 8443 && ok "after the change both ports relay a TLS visit to $camo" || bad "ports do not relay after the change"
[[ "$(inct "grep -c 'sni=$camo&' /root/vpn-links.txt")" -eq 2 ]] && ! inct 'grep -q sni=silent.invalid /root/vpn-links.txt' \
  && inct "grep -q '$uuid@203.0.113.10:443' /root/vpn-links.txt" && ok "links file: only the sni changed, in both links" || bad "links file"
inct 'ls /usr/local/etc/xray/config.json.bak-* /root/vpn-links.txt.bak-* >/dev/null' && ok "backups of config and links kept" || bad "backups"
inct "python3 -c 'import json; c=json.load(open(\"/usr/local/etc/xray/config.json\")); r=[i[\"streamSettings\"][\"realitySettings\"] for i in c[\"inbounds\"]]; assert all(x[\"dest\"]==\"$camo:443\" and x[\"serverNames\"]==[\"$camo\"] and x[\"privateKey\"]==\"$priv\" for x in r)'" \
  && ok "config: dest and serverNames new, private key unchanged" || bad "config content"
! grep -q "$uuid\|$priv\|vless://" "$tmp"/*.out && ok "no client id, key or link printed in any run" || bad "a secret was printed"
inct 'ls /root/EVIDENCE-camouflage-*.txt >/dev/null' && ok "evidence files in /root" || bad "no evidence"
# the same site again, with the links file out of line (as after the cut session on C): verified and brought in line
inct "sed -i 's/sni=$camo/sni=silent.invalid/' /root/vpn-links.txt"
before2=$(inct 'sha256sum /usr/local/etc/xray/config.json' | awk '{print $1}')
run again --camouflage "$camo" --yes
[[ "$(cat "$tmp/again.rc")" -eq 0 ]] && has again "ALREADY SET: $camo \(ports 443 8443 relay; links in line\)" && [[ "$(inct "grep -c 'sni=$camo&' /root/vpn-links.txt")" -eq 2 ]] \
  && [[ "$(inct 'sha256sum /usr/local/etc/xray/config.json' | awk '{print $1}')" == "$before2" ]] \
  && ok "same site again: relays verified, links brought in line, config untouched" || { bad "second run (exit $(cat "$tmp/again.rc"))"; tail -n 8 "$tmp/again.out"; }

# a hang-up during the change (the SSH session cut by the Xray restart, server C 2026-12-05) must not stop it half-way
inct 'cp "$(ls /usr/local/etc/xray/config.json.bak-* | head -n 1)" /usr/local/etc/xray/config.json && systemctl restart xray; sed -i "s/sni=[^&]*/sni=silent.invalid/" /root/vpn-links.txt; rm -f /root/EVIDENCE-camouflage-*.txt'
docker exec -d "$cid" bash -c "bash /root/change-camouflage.sh --camouflage $camo --yes > /tmp/hup.out 2>&1"
for _ in $(seq 1 40); do inct 'grep -q "xray run -test: OK" /root/EVIDENCE-camouflage-*.txt' 2>/dev/null && break; sleep 0.5; done
inct 'pkill -HUP -f "bash /root/change-camouflage.sh"' || true   # the script may already be past the restart
for _ in $(seq 1 60); do inct 'pgrep -f "bash /root/change-camouflage.sh" >/dev/null' || break; sleep 0.5; done
ev=$(inct 'cat /root/EVIDENCE-camouflage-*.txt')
grep -q "Status: CHANGED: silent.invalid -> $camo" <<< "$ev" && grep -q 'SSH session closed; going on' <<< "$ev" && [[ "$(inct "grep -c 'sni=$camo&' /root/vpn-links.txt")" -eq 2 ]] \
  && ok "hang-up during the change: it finished, proved the ports, updated the links, logged the hang-up" || { bad "hang-up"; tail -n 12 <<< "$ev"; }

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
