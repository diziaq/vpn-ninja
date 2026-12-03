#!/usr/bin/env bash
# load-test.sh v1.3 - push a chosen amount of traffic through a VPN server, as a device behind the router would.
#
# A container (OpenWrt 25.12.6, the router's system) runs the VPN client with the server's Vision link:
#   --client xray      Xray (default; the client our Russian-PC tests used; works with Xray 26.9.8+ servers)
#   --client sing-box  sing-box, the engine Podkop uses on the router (the kit's build unless --sing-box FILE).
#                      sing-box before 1.14.5 fails against Xray 26.9.8+ servers (LESSONS L50).
# This Mac then downloads through it from one or more URLs, several at once if asked, until --bytes arrived.
# The link is read from the server over SSH straight into the container: never shown, never stored on the Mac.
# Records: bytes received, failed requests, overall and per-request speed, the exit address, and a server snapshot
# at start and end with the difference (memory available, Xray's memory and restarts, disk used and free); optionally the same downloads without the VPN for comparison.
# Writes one log: .private/evidence-raw/EVIDENCE-load-<name>-<time>.txt (no secrets).
#
# Usage (from the repository root):
#   bash mac/load-test.sh <name> <server-ip> [options]
#     --bytes SIZE      total to download (K, M, G = 1000-based; default 200M)
#     --url URL         what to download; repeat for several (used in turn). A URL containing {bytes} gets the
#                       request size filled in; any other URL is downloaded whole each time.
#                       Default: https://speed.cloudflare.com/__down?bytes={bytes} (at most 99M per request)
#     --chunk SIZE      request size for {bytes} URLs (default 50M)
#     --streams N       downloads at the same time, 1-16 (default 1; a household is often 3-4)
#     --direct          also download the same amount without the VPN, for comparison
#     --client NAME     xray (default) or sing-box
#     --sing-box FILE   another sing-box build: an OpenWrt .apk or an upstream linux-arm64-musl .tar.gz
#     --fingerprint F   browser the client imitates (chrome, firefox, safari, ios, edge, randomized; default: link's)
# Needs: Docker running; the key loaded (ssh-add); .private/downloads/xray-v*/Xray-linux-arm64-v8a.zip for xray,
# the router kit (bash tools/fetch-router-kit.sh) for sing-box.
# Exit: 0 all requests succeeded and --bytes arrived, 1 not, 2 wrong usage, 3 Docker/files/SSH/tunnel problem.
# v1.1: --url (several, any site), --client xray (default), --sing-box, --fingerprint.
# v1.2: a timestamped progress line per finished request (its speed, running total and average); the result lines
#       now reach the log too (v1.1 printed them on screen only); clear error under bash 3.2.
# v1.3: server snapshot at start and end (memory available, Xray memory and restarts, disk used and free) and
#       their difference.
set -euo pipefail
if [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then
  echo "error: needs bash 4 or newer (macOS /bin/bash is 3.2): brew install bash, then run it with 'bash' from Homebrew" >&2; exit 2
fi

SCRIPT_VERSION="1.3"
# shellcheck source=mac/lib-ssh.sh
. "$(dirname "$0")/lib-ssh.sh"
usage="usage: bash mac/load-test.sh <name> <server-ip> [--bytes 1G] [--url URL ...] [--chunk 50M] [--streams 1] [--direct] [--client xray|sing-box]"
name="${1:?$usage}"; ip="${2:?$usage}"; shift 2
vpn_check_name "$name"; vpn_check_ip "$ip"
bytes_arg=200M; chunk_arg=50M; streams=1; direct=0; fingerprint=""; sbfile=""; client=xray; urls=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bytes) bytes_arg="${2:?--bytes needs a size like 1G}"; shift ;;
    --url) urls+=("${2:?--url needs a URL}"); shift ;;
    --chunk) chunk_arg="${2:?--chunk needs a size like 50M}"; shift ;;
    --streams) streams="${2:?--streams needs a number}"; shift ;;
    --direct) direct=1 ;;
    --client) client="${2:?--client needs xray or sing-box}"; shift ;;
    --sing-box) sbfile="${2:?--sing-box needs a file}"; shift ;;
    --fingerprint) fingerprint="${2:?--fingerprint needs a name like chrome}"; shift ;;
    *) echo "error: unknown option '$1'" >&2; echo "$usage" >&2; exit 2 ;;
  esac
  shift
done
to_bytes() {   # 200M -> 200000000; prints nothing for a malformed size
  [[ "$1" =~ ^([0-9]+)([KMG]?)$ ]] || return 0
  case "${BASH_REMATCH[2]}" in K) echo $((BASH_REMATCH[1] * 1000)) ;; M) echo $((BASH_REMATCH[1] * 1000000)) ;;
    G) echo $((BASH_REMATCH[1] * 1000000000)) ;; *) echo "${BASH_REMATCH[1]}" ;; esac
}
total=$(to_bytes "$bytes_arg"); chunk=$(to_bytes "$chunk_arg")
[[ -n "$total" && "$total" -gt 0 ]] || { echo "error: --bytes '$bytes_arg' is not a size like 500M or 1G" >&2; exit 2; }
[[ -n "$chunk" && "$chunk" -gt 0 ]] || { echo "error: --chunk '$chunk_arg' is not a size like 50M" >&2; exit 2; }
[[ "$streams" =~ ^([1-9]|1[0-6])$ ]] || { echo "error: --streams must be 1-16, got '$streams'" >&2; exit 2; }
[[ "$client" =~ ^(xray|sing-box)$ ]] || { echo "error: --client must be xray or sing-box, got '$client'" >&2; exit 2; }
[[ -z "$fingerprint" || "$fingerprint" =~ ^(chrome|firefox|safari|ios|edge|android|random|randomized|360|qq)$ ]] \
  || { echo "error: --fingerprint '$fingerprint' is not a known one (chrome, firefox, safari, ios, edge, randomized)" >&2; exit 2; }
[[ "${#urls[@]}" -gt 0 ]] || urls=("https://speed.cloudflare.com/__down?bytes={bytes}")
for u in "${urls[@]}"; do
  [[ "$u" =~ ^https?://[^[:space:]]+$ ]] || { echo "error: --url '$u' is not an http(s) URL" >&2; exit 2; }
  if [[ "$u" == *speed.cloudflare.com* && "$chunk" -gt 99000000 ]]; then echo "error: Cloudflare serves at most 99M per request: use --chunk 99M or less" >&2; exit 2; fi
done

release="${KIT_RELEASE:-25.12.6}"
image="${LOAD_IMAGE:-openwrt/rootfs:aarch64_generic-$release}"
if [[ "$client" == xray ]]; then
  bin=$(find "$VPN_ROOT/.private/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' 2>/dev/null | sort | tail -n 1)
  [[ -n "$bin" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/downloads/xray-v*/" >&2; exit 3; }
elif [[ -n "$sbfile" ]]; then
  [[ -f "$sbfile" && "$sbfile" =~ \.(apk|tar\.gz)$ ]] || { echo "error: --sing-box '$sbfile' is not an existing .apk or .tar.gz" >&2; exit 2; }
  bin="$sbfile"
else
  bin=$(find "$VPN_ROOT/.private/downloads/router-kit/apk-$release" -maxdepth 1 -name 'sing-box-*.apk' 2>/dev/null | head -n 1)
  [[ -n "$bin" ]] || { echo "error: no sing-box in the router kit (run: bash tools/fetch-router-kit.sh)" >&2; exit 3; }
fi
docker info >/dev/null 2>&1 || { echo "error: Docker is not running (open -a Docker)" >&2; exit 3; }

stamp=$(date -u +%Y%m%d-%H%M%S)
mkdir -p -- "$VPN_LOG_DIR"
log="$VPN_LOG_DIR/EVIDENCE-load-$name-$stamp.txt"
work=$(mktemp -d) || exit 3
cid=""; status="INCOMPLETE (interrupted)"; lines=()
say() { lines+=("$*"); echo "$*"; }
now() { python3 -c 'import time; print(f"{time.time():.3f}")'; }
finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     mac/load-test.sh v$SCRIPT_VERSION"
    echo "Run ID:     $stamp"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $status"
    echo "Parameters: name=$name ip=$ip bytes=$bytes_arg chunk=$chunk_arg streams=$streams direct=$direct client=$client ($(basename "$bin")) fingerprint=${fingerprint:-from link}"
    echo "URLs:       ${urls[*]}"
    echo
    for l in "${lines[@]}"; do echo "$l"; done
    echo "==== END ===="
  } > "$log"
  [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1
  rm -rf -- "$work"
  echo "LOG: $log"
}
trap finish EXIT

# Server snapshot (read-only): memory total/available, Xray's memory and restarts, disk used/free on /, all in MB.
# Prints "key=value" pairs; POSIX sh on the server.
snapshot() {   # $1 = name of the associative array to fill; returns 1 when the server cannot be read
  local -n into="$1"
  local out kv key val
  # shellcheck disable=SC2016  # expanded on the server
  out=$(ssh "${VPN_SSH_OPTS[@]}" -o BatchMode=yes "root@$ip" \
    'p=$(systemctl show -p MainPID --value xray); x=$(awk "/VmRSS/ {print int(\$2 / 1024)}" /proc/$p/status 2>/dev/null); echo "xray=${x:-0} restarts=$(systemctl show -p NRestarts --value xray) $(awk "/MemTotal/ {t=\$2} /MemAvailable/ {a=\$2} END {printf \"memtotal=%d memavail=%d\", t / 1024, a / 1024}" /proc/meminfo) $(df -Pm / | awk "NR == 2 {printf \"diskused=%d diskfree=%d\", \$3, \$4}")"' 2>/dev/null) || return 1
  for kv in $out; do   # word splitting on purpose: "key=value key=value ..."
    key=${kv%%=*}; val=${kv#*=}
    if [[ "$key" =~ ^(xray|restarts|memtotal|memavail|diskused|diskfree)$ && "$val" =~ ^[0-9]+$ ]]; then into["$key"]="$val"; fi
  done
  [[ "${#into[@]}" -eq 6 ]]
}
snapshot_line() {   # $1 = label, $2 = array name
  local -n s="$2"
  echo "   server at $1 memory ${s[memavail]} MB available of ${s[memtotal]} MB, Xray ${s[xray]} MB, restarts ${s[restarts]}; disk ${s[diskused]} MB used, ${s[diskfree]} MB free"
}
declare -A snap0=() snap1=()

say "1. Client container (OpenWrt $release, $client from $(basename "$bin"))"
cid=$(docker run -d --label vpn-ninja-test=1 -p 127.0.0.1::1080 "$image" sleep 7200 2>/dev/null) || { status="FAILED: container"; exit 3; }
if [[ "$client" == xray ]]; then
  # OpenWrt has no unzip: unpack on the Mac, copy only the program
  unzip -o -q "$bin" xray -d "$work/xray" || { status="FAILED: could not unpack Xray"; exit 3; }
  if ! { docker exec "$cid" mkdir -p /opt/c && docker cp "$work/xray/xray" "$cid:/opt/c/xray" >/dev/null; }; then
    status="FAILED: could not copy Xray into the container"; exit 3
  fi
  run='/opt/c/xray run -c /tmp/c.json'
  say "   $(docker exec "$cid" /opt/c/xray version | head -n 1)"
elif [[ "$bin" == *.apk ]]; then
  docker cp "$bin" "$cid:/tmp/sb.apk" >/dev/null
  docker exec "$cid" sh -c 'mkdir -p /opt/x && apk extract --allow-untrusted --destination /opt/x /tmp/sb.apk >/dev/null 2>&1 && mkdir -p /opt/c && cp /opt/x/usr/bin/sing-box /opt/c/' \
    || { status="FAILED: could not unpack sing-box"; exit 3; }
  run='/opt/c/sing-box run -c /tmp/c.json'
else   # upstream release archive: sing-box-<version>-linux-arm64-musl/sing-box (OpenWrt uses musl, not glibc)
  docker cp "$bin" "$cid:/tmp/sb.tar.gz" >/dev/null
  docker exec "$cid" sh -c 'mkdir -p /opt/c /tmp/x && tar -C /tmp/x -xzf /tmp/sb.tar.gz && cp /tmp/x/*/sing-box /opt/c/ && chmod 755 /opt/c/sing-box' \
    || { status="FAILED: could not unpack sing-box"; exit 3; }
  run='/opt/c/sing-box run -c /tmp/c.json'
fi
if [[ "$client" == sing-box ]]; then
  ver=$(docker exec "$cid" /opt/c/sing-box version 2>&1 | head -n 1 || true)
  [[ "$ver" == "sing-box version"* ]] || { status="FAILED: this sing-box does not run here ($ver; a glibc build? use the -musl archive)"; say "   $status"; exit 3; }
  say "   $ver"
fi
port=$(docker port "$cid" 1080/tcp | head -n 1 | sed 's/.*://')

say "2. Link from the server into the container (not shown, not stored on the Mac)"
# shellcheck disable=SC2016  # Python, run by python3 below
conv='
import json, sys, urllib.parse as up
line = sys.stdin.readline().strip()
if not line.startswith("vless://"):
    sys.exit("no Vision link found on the server")
u = up.urlsplit(line); q = dict(up.parse_qsl(u.query))
server, client, fp = sys.argv[1], sys.argv[2], sys.argv[3] or q.get("fp", "chrome")
if client == "xray":
    cfg = {"log": {"loglevel": "warning"},
           "inbounds": [{"listen": "0.0.0.0", "port": 1080, "protocol": "socks", "settings": {"udp": False}}],
           "outbounds": [{"protocol": "vless",
                          "settings": {"vnext": [{"address": server, "port": u.port or 443,
                                                  "users": [{"id": u.username, "encryption": "none", "flow": q.get("flow", "")}]}]},
                          "streamSettings": {"network": "tcp", "security": "reality",
                                             "realitySettings": {"serverName": q.get("sni", ""), "fingerprint": fp,
                                                                 "publicKey": q.get("pbk", ""), "shortId": q.get("sid", "")}}}]}
else:
    cfg = {"log": {"level": "warn"},
           "inbounds": [{"type": "mixed", "listen": "0.0.0.0", "listen_port": 1080}],
           "outbounds": [{"type": "vless", "tag": "proxy", "server": server, "server_port": u.port or 443,
                          "uuid": u.username, "flow": q.get("flow", ""),
                          "tls": {"enabled": True, "server_name": q.get("sni", ""),
                                  "utls": {"enabled": True, "fingerprint": fp},
                                  "reality": {"enabled": True, "public_key": q.get("pbk", ""), "short_id": q.get("sid", "")}}}]}
json.dump(cfg, sys.stdout)'
if ! ssh "${VPN_SSH_OPTS[@]}" -o BatchMode=yes "root@$ip" "grep -m 1 'flow=xtls-rprx-vision' /root/vpn-links.txt" 2>/dev/null \
     | python3 -c "$conv" "$ip" "$client" "$fingerprint" | docker exec -i "$cid" sh -c 'umask 077; cat > /tmp/c.json; test -s /tmp/c.json'; then
  status="FAILED: could not read the Vision link from the server (key loaded? setup done?)"; say "   $status"; exit 3
fi
docker exec -d "$cid" sh -c "$run > /tmp/c.log 2>&1"
up=0
for _ in $(seq 1 20); do
  if curl -s -o /dev/null --max-time 5 -x "socks5h://127.0.0.1:$port" https://www.gstatic.com/generate_204; then up=1; break; fi
  sleep 1
done
if [[ "$up" -ne 1 ]]; then
  say "   client log: $(docker exec "$cid" tail -n 3 /tmp/c.log | sed 's/\x1b\[[0-9;]*m//g' | tr '\n' ' ' | cut -c1-400)"
  status="FAILED: no connection through the server"; exit 3
fi
exit_ip=$(curl -s --max-time 10 -x "socks5h://127.0.0.1:$port" https://api.ipify.org || true)
say "   tunnel up; exit address seen by websites: ${exit_ip:-unknown}$([[ "$exit_ip" == "$ip" ]] && echo " (the server: OK)")"
if snapshot snap0; then say "$(snapshot_line "start:" snap0)"; else say "   server at start: not readable"; fi

declare -A whole_size=()
for u in "${urls[@]}"; do   # learn the size of whole-file URLs once (headers only, through the tunnel)
  if [[ "$u" != *"{bytes}"* ]]; then
    s=$(curl -sIL --max-time 15 -x "socks5h://127.0.0.1:$port" "$u" | tr -d '\r' | awk 'tolower($1)=="content-length:" {v=$2} END {print v}' || true)
    if [[ "$s" =~ ^[0-9]+$ && "$s" -gt 0 ]]; then whole_size[$u]=$s; say "   $u: $s bytes per download"
    else say "   $u: size unknown (counted as $chunk_arg per download for planning)"; fi
  fi
done

# Request list: {bytes} URLs in chunks of --chunk, other URLs whole, all in turn, until --bytes is planned.
plan_requests() {
  local i=0 left="$total" u size
  : > "$work/plan"
  while [[ "$left" -gt 0 && "$i" -lt 10000 ]]; do
    u="${urls[$((i % ${#urls[@]}))]}"
    if [[ "$u" == *"{bytes}"* ]]; then
      size=$(( left < chunk ? left : chunk )); echo "${u//\{bytes\}/$size}" >> "$work/plan"
    else
      size="${whole_size[$u]:-$chunk}"; echo "$u" >> "$work/plan"
    fi
    left=$((left - size)); i=$((i + 1))
  done
}

progress() {   # one line per finished request: time, size and speed of the request, running total and average
  local code size secs t0="$1" n="$2" k=0 sum=0 el
  while read -r code size secs; do
    k=$((k + 1)); size=${size%.*}; sum=$((sum + size))
    echo "$code $size $secs" >> "$work/res"
    el=$(python3 -c "import time; print(f'{time.time() - $t0:.1f}')")
    say "$(printf '   %s  request %d/%d  %s  %.1f MB in %.1f s (%.1f Mbit/s)  total %.1f MB in %s s, average %.1f Mbit/s' \
      "$(date +%H:%M:%S)" "$k" "$n" "$([[ "$code" == 200 ]] && echo OK || echo "FAILED (HTTP $code)")" \
      "$(bc -l <<< "$size / 1000000")" "$secs" "$(bc -l <<< "if ($secs > 0) $size * 8 / $secs / 1000000 else 0")" \
      "$(bc -l <<< "$sum / 1000000")" "$el" "$(bc -l <<< "if ($el > 0) $sum * 8 / $el / 1000000 else 0")")"
  done
}

run_download() {   # $1 = label, $2 = proxy option or empty; sets last_got and last_bad
  local n t0 t1 l
  plan_requests
  n=$(wc -l < "$work/plan" | tr -d ' ')
  say "3. Download $bytes_arg $1 ($n requests, $streams at a time); one line per finished request:"
  : > "$work/res"
  t0=$(now)
  # Process substitution, not a pipe: progress() runs in this shell, so its lines also reach the log (v1.1 lost them).
  # shellcheck disable=SC2016  # $1 belongs to the inner sh
  progress "$t0" "$n" < <(xargs -P "$streams" -I{} sh -c 'curl -s $1 -L -o /dev/null --max-time 900 -w "%{http_code} %{size_download} %{time_total}\n" "{}" || echo "000 0 0"' _ "$2" < "$work/plan" || true)
  t1=$(now)
  python3 - "$work/res" "$total" "$t0" "$t1" > "$work/sum" <<'PY'
import statistics, sys
rows = [l.split() for l in open(sys.argv[1]) if l.strip()]
want, t0, t1 = int(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
got = sum(int(float(r[1])) for r in rows)
bad = sum(1 for r in rows if r[0] != "200" or int(float(r[1])) == 0)
speeds = [int(float(r[1])) * 8 / float(r[2]) / 1e6 for r in rows if r[0] == "200" and float(r[2]) > 0]
wall = t1 - t0
print(f"   received {got:,} bytes (asked {want:,}) in {wall:.1f} s; failed requests {bad} of {len(rows)}")
print(f"   average {got * 8 / wall / 1e6:.1f} Mbit/s overall" + (f"; per request min {min(speeds):.1f} / median {statistics.median(speeds):.1f} / max {max(speeds):.1f} Mbit/s" if speeds else ""))
print(f"RESULT {got} {bad}")
PY
  while IFS= read -r l; do say "$l"; done < <(grep -v '^RESULT' "$work/sum")
  read -r _ last_got last_bad < <(grep '^RESULT' "$work/sum")
}

last_got=0; last_bad=0
run_download "through the VPN" "-x socks5h://127.0.0.1:$port"
got_vpn=$last_got; bad_vpn=$last_bad
if snapshot snap1; then say "$(snapshot_line "end:  " snap1)"; else say "   server at end: not readable"; fi
if [[ "$direct" -eq 1 ]]; then run_download "without the VPN (comparison)" ""; fi

if [[ "${#snap0[@]}" -eq 6 && "${#snap1[@]}" -eq 6 ]]; then
  say "$(printf 'Change on the server: memory available %+d MB, Xray %+d MB, restarts %+d, disk used %+d MB' \
    $((snap1[memavail] - snap0[memavail])) $((snap1[xray] - snap0[xray])) $((snap1[restarts] - snap0[restarts])) $((snap1[diskused] - snap0[diskused])))"
fi
if [[ "$got_vpn" -ge "$total" && "$bad_vpn" -eq 0 ]]; then
  status="PASS: $bytes_arg through the VPN ($client), all requests succeeded"
else
  status="FAIL: $got_vpn of $total bytes through the VPN, $bad_vpn failed requests"
fi
say "Status: $status"
[[ "$status" == PASS* ]] || exit 1
