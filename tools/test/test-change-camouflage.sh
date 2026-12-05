#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stub text expands inside the container
# Test for server/change-camouflage.sh in a systemd Ubuntu 24.04 container with a real Xray service.
# Start state = server C on 2026-12-05: the camouflage target takes connections and never answers (a silent local
# listener), so no port relays. Cases: --dry-run changes nothing; an unreachable site is refused, nothing changed;
# no terminal and no --yes: nothing changed; --yes with a reachable site: changed, both ports relay, links' sni
# updated, backups kept, no secret printed; the same site again: no change; xray rejecting the config: rolled back.
# Not tested: the /24 neighbour scan (a container has no real neighbours). Needs Docker, internet (the new site) and
# the Xray linux-arm64 zip in .private/downloads. KEEP=1 leaves the container for inspection. The new site must
# answer 3 times in a row: on a flaky network a run can fail on that (as designed); run it again.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
image="vpn-ninja-test/ubuntu-systemd:24.04"
camo="${TEST_CAMOUFLAGE:-www.microsoft.com}"
tmp=$(mktemp -d) || exit 2
cid=""
cleanup() { [[ -n "$cid" && -z "${KEEP:-}" ]] && docker rm -f "$cid" >/dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
zip=$(find "$root/.private/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
[[ -n "$zip" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/downloads" >&2; exit 3; }
unzip -q -o "$zip" xray -d "$tmp"
docker build -q -t "$image" -f "$root/tools/test/docker/ubuntu-systemd.Dockerfile" "$root/tools/test/docker" >/dev/null
cid=$(docker run -d --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock --label vpn-ninja-test=1 "$image")
inct() { docker exec "$cid" bash -c "$1"; }
for _ in $(seq 1 30); do s=$(inct 'systemctl is-system-running' 2>/dev/null || true); [[ "$s" == running || "$s" == degraded ]] && break; sleep 1; done
docker cp "$tmp/xray" "$cid:/usr/local/bin/xray" >/dev/null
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
run again --camouflage "$camo" --yes
[[ "$(cat "$tmp/again.rc")" -eq 1 ]] && has again "NO CHANGE: $camo is already the camouflage site" && ok "same site again: no change" || bad "second run (exit $(cat "$tmp/again.rc"))"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
