#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# test-singbox-config.sh v1.1 - test every vless outbound of a sing-box config.json separately.
#
# Runs podkop-engine (the router kit's sing-box build) in an OpenWrt container with a test config made from the given
# one: one local port per vless outbound, each routed to that outbound only. Through each port: a connection, the exit
# address websites see, and a download of --bytes (a range of a public test file). Reads the config, never prints it.
# Writes one log: <log-dir>/EVIDENCE-singbox-test-<time>.txt (no secrets).
#
# Usage:  bash mac/test-singbox-config.sh [--config] config.json --sing-box ENGINE.apk --log-dir DIR
#                                         [--bytes 2M] [--server IP] [--probe-url URL] [--image IMAGE]
#         (missing required values are asked; VPN_<FLAG> variables also supply them)
# Make a config: bash mac/vless-to-singbox.sh --sing-box ENGINE.apk - < links.txt > config.json
# v1.1: parameters via lib/params.sh; --sing-box and --log-dir required (no lookup in .private/).
# Exit: 0 every outbound passed, 1 at least one failed, 2 wrong usage, 3 Docker/kit problem.
set -euo pipefail
if [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then echo "error: needs bash 4 or newer (brew install bash)" >&2; exit 2; fi

SCRIPT_VERSION="1.1"
# shellcheck source=mac/lib-ssh.sh
. "$(dirname "$0")/lib-ssh.sh"
p_def config    --config    pos1 file -   "sing-box config.json to test (from mac/vless-to-singbox.sh)"
p_def engine    --sing-box  req  file -   "podkop-engine (the router kit's sing-box build), an OpenWrt .apk"
p_def log_dir   --log-dir   req  logdir - "folder for this run's log"
p_def bytes_arg --bytes     opt  size 2M  "download per outbound (K or M)"
p_def server    --server    opt  ip   -   "connect to this address instead of the one in each outbound (e.g. a test server)"
p_def probe_url --probe-url opt  url  https://proof.ovh.net/files/1Gb.dat "file to download a range of"
p_def image     --image     opt  text openwrt/rootfs:aarch64_generic-25.12.6 "container image for the test"
p_parse "$@"
p_complete
VPN_LOG_DIR="$log_dir"
[[ "$bytes_arg" =~ ^([0-9]+)([KM])$ ]] || { echo "error: --bytes '$bytes_arg' is not like 500K or 2M" >&2; exit 2; }
bytes=$(( BASH_REMATCH[1] * $([[ "${BASH_REMATCH[2]}" == M ]] && echo 1000000 || echo 1000) ))
docker info >/dev/null 2>&1 || { echo "error: Docker is not running (open -a Docker)" >&2; exit 3; }

stamp=$(date -u +%Y%m%d-%H%M%S)
mkdir -p -- "$VPN_LOG_DIR"
log="$VPN_LOG_DIR/EVIDENCE-singbox-test-$stamp.txt"
work=$(mktemp -d) || exit 3; chmod 700 "$work"
cid=""; status="INCOMPLETE (interrupted)"; lines=(); fails=0
say() { lines+=("$*"); echo "$*"; }
finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     mac/test-singbox-config.sh v$SCRIPT_VERSION"
    echo "Run ID:     $stamp"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $status"
    echo "$P_SUMMARY"
    echo
    for l in "${lines[@]}"; do echo "$l"; done
    echo "==== END ===="
  } > "$log"
  [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1
  rm -rf -- "$work"
  echo "LOG: $log"
}
trap finish EXIT

# Test config: one local port (1081, 1082, ...) per vless outbound, routed to it alone. Prints "tag port" per outbound.
python3 - "$config" "$work/test.json" "$server" > "$work/plan" <<'PY' || { status="FAILED: not a sing-box config with vless outbounds"; exit 2; }
import json, sys
cfg = json.load(open(sys.argv[1]))
obs = [o for o in cfg.get("outbounds", []) if o.get("type") == "vless"]
if not obs:
    sys.exit("no vless outbound")
for o in obs:
    if sys.argv[3]:
        o["server"] = sys.argv[3]
test = {"log": {"level": "warn"},
        "inbounds": [{"type": "mixed", "tag": f"t{k}", "listen": "0.0.0.0", "listen_port": 1081 + k} for k in range(len(obs))],
        "outbounds": obs,
        "route": {"rules": [{"inbound": [f"t{k}"], "outbound": o["tag"]} for k, o in enumerate(obs)], "final": obs[0]["tag"]}}
json.dump(test, open(sys.argv[2], "w"))
for o in obs:
    print(o["tag"], o.get("server_port", 443))
PY
n=$(wc -l < "$work/plan" | tr -d ' ')
ports=(); for k in $(seq 1 "$n"); do ports+=(-p "127.0.0.1::$((1080 + k))"); done

say "1. Test container (OpenWrt, $(basename "$engine")), $n outbound(s)"
cid=$(docker run -d --label vpn-ninja-test=1 "${ports[@]}" "$image" sleep 3600 2>/dev/null) || { status="FAILED: container"; exit 3; }
docker cp "$engine" "$cid:/tmp/engine.apk" >/dev/null
docker exec "$cid" sh -c 'mkdir -p /x && apk extract --allow-untrusted --destination /x /tmp/engine.apk >/dev/null 2>&1 && test -x /x/usr/bin/sing-box' \
  || { status="FAILED: could not unpack $(basename "$engine")"; exit 3; }
say "   $(docker exec "$cid" /x/usr/bin/sing-box version | head -n 1)"
docker cp "$work/test.json" "$cid:/tmp/test.json" >/dev/null
docker exec "$cid" /x/usr/bin/sing-box check -c /tmp/test.json > "$work/check.txt" 2>&1 \
  || { status="FAILED: sing-box check: $(head -n 1 "$work/check.txt")"; say "   $status"; exit 2; }
docker exec -d "$cid" sh -c '/x/usr/bin/sing-box run -c /tmp/test.json > /tmp/run.log 2>&1'

say "2. Each outbound separately"
k=0
while read -r tag sport; do
  hp=$(docker port "$cid" "$((1081 + k))/tcp" | head -n 1 | sed 's/.*://'); k=$((k + 1))
  up=0
  for _ in $(seq 1 15); do
    if curl -s -o /dev/null --max-time 5 -x "socks5h://127.0.0.1:$hp" https://www.gstatic.com/generate_204; then up=1; break; fi
    sleep 1
  done
  if [[ "$up" -ne 1 ]]; then
    say "   FAIL  $tag (port $sport): no connection; $(docker exec "$cid" tail -n 2 /tmp/run.log | sed 's/\x1b\[[0-9;]*m//g' | tr '\n' ' ' | cut -c1-200)"
    fails=$((fails + 1)); continue
  fi
  exit_ip=$(curl -s --max-time 10 -x "socks5h://127.0.0.1:$hp" https://api.ipify.org || true)
  r=$(curl -s -r "0-$((bytes - 1))" --max-time 120 -o /dev/null -w '%{http_code} %{size_download} %{speed_download}' -x "socks5h://127.0.0.1:$hp" "$probe_url" || echo "000 0 0")
  read -r code size speed <<< "$r"
  if [[ "$code" =~ ^20[06]$ && "${size%.*}" -eq "$bytes" ]]; then
    say "$(printf '   PASS  %s (port %s): exit address %s, %s at %.1f Mbit/s' "$tag" "$sport" "${exit_ip:-unknown}" "$bytes_arg" "$(bc -l <<< "${speed%.*} * 8 / 1000000")")"
  else
    say "   FAIL  $tag (port $sport): download HTTP $code, ${size%.*} bytes"; fails=$((fails + 1))
  fi
done < "$work/plan"

if [[ "$fails" -eq 0 ]]; then status="PASS: all $n outbound(s) carried traffic"; else status="FAIL: $fails of $n outbound(s) failed"; fi
say "Status: $status"
[[ "$fails" -eq 0 ]] || exit 1
