#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2119  # parameters are set by p_def/p_complete (lib/params.sh); f_public_ip takes optional curl options
# watch-vpn.sh v1.2 - watch a running VPN client over time and log every sample, to catch failures that come and go.
#
# Every --interval seconds, one line: UTC time; what websites see through the default route (exit address or FAIL,
# with the time taken); through the client's local SOCKS port; for each --relay server, whether it passes a plain TLS
# visit on to its camouflage site, tested from the Wi-Fi interface outside the tunnel (FAIL there = the server side,
# as server C on 2026-12-05); and the VPN cores' process ids (a change = the client restarted them). A line is marked
# "<-- CHANGE" when any part differs from the previous sample, so a failure's start and end stand out.
# Read-only. Writes <log-dir>/EVIDENCE-watch-<label>-<time>.txt line by line (Ctrl+C keeps it); ends after --duration.
#
# v1.2: a system-proxy column (v2rayN's Set/Clear system proxy seemed delayed or ignored, 2026-12-05).
# v1.1: a direct column (outside the tunnel, no DNS) tells a blocked way around the tunnel from a server fault;
#       the evidence header and Status line of the other scripts (shared f_begin/f_end in lib-field.sh).
# Usage:  bash mac/watch-vpn.sh --label v2rayN-C-443 [--interval 10] [--duration 30m]
#                               [--relay C=203.0.113.10:443:<camouflage name> --relay A=...] [--port 10808]
#         (VPN_LOG_DIR supplies --log-dir; leave it running in its own Terminal window while you use the VPN)
# Time: as long as --duration (default 30 minutes); each sample takes up to about 25 seconds when everything times out.
# Works with the bash macOS ships (3.2); built-in tools only.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir  --log-dir  req  logdir -     "folder for the log"
p_def label    --label    req  name   -     "what is watched, e.g. v2rayN-C-443"
p_def interval --interval opt  int:5-600 10 "seconds between samples"
p_def duration --duration opt  text   30m   "how long to watch: like 90s, 30m, 2h"
p_def relays   --relay    list text   -     "NAME=ADDRESS:PORT:CAMOUFLAGE-NAME, a server whose relay is tested outside the tunnel (repeatable)"
p_def port     --port     opt  int:1-65535 10808 "the client's local SOCKS port (v2rayN: 10808)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
case "$duration" in *s) secs=${duration%s} ;; *m) secs=$(( ${duration%m} * 60 )) ;; *h) secs=$(( ${duration%h} * 3600 )) ;;
  *) echo "error: --duration '$duration' is not like 90s, 30m or 2h" >&2; exit 2 ;; esac
[[ "$secs" =~ ^[0-9]+$ ]] || { echo "error: --duration '$duration' is not like 90s, 30m or 2h" >&2; exit 2; }
while IFS= read -r r; do
  [ -z "$r" ] && continue
  [[ "$r" =~ ^[A-Za-z0-9_-]+=[0-9.]+:[0-9]+:[A-Za-z0-9.-]+$ ]] || { echo "error: --relay '$r' is not like C=203.0.113.10:443:site.example" >&2; exit 2; }
done <<< "$relays"
ifc=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
case "$ifc" in utun*|"") ifc=en0 ;; esac   # the physical interface, for the relay tests outside the tunnel
stamp=$(date -u +%Y%m%d-%H%M%S)
log="$out_dir/EVIDENCE-watch-$label-$stamp.txt"
f_begin watch-vpn.sh 1.2 "$log" "watching: $label"
echo "Runs for $duration (until $(date -u -v+"${secs}"S +%H:%M:%S 2>/dev/null || echo '?') UTC), a sample every ${interval}s; Ctrl+C stops it, the log stays."
echo "Columns: time UTC | default route: exit or FAIL (seconds) | SOCKS $port | direct via $ifc (HTTPS to 1.1.1.1 by address,"
echo "         outside the tunnel) | relays (outside the tunnel) | cores (pid). A relay FAIL counts as the server's only when"
echo "         direct is ok: with direct FAIL the Mac or its network blocks the way around the tunnel (e.g. a Tun's strict route)."
echo "         Last column: the system proxy as apps see it (off, or which kinds are set), to time v2rayN's Set/Clear."
echo "         With no VPN running the watcher still works: route and direct then show the bare network."

timed() {   # curl options... -> "ADDRESS (N.Ns)" or "FAIL (N.Ns)"
  local out rc=0
  out=$(curl -s --max-time 8 -w ' %{time_total}' "$@" https://api.ipify.org 2>/dev/null) || rc=$?
  # shellcheck disable=SC2086  # split curl's two fields on purpose
  set -- $out
  if [ "$rc" -eq 0 ] && [[ "${1:-}" =~ ^[0-9.]+$ ]] && [ $# -ge 2 ]; then printf '%s (%.1fs)' "$1" "$2"; elif [ "$rc" -eq 0 ]; then printf 'FAIL (unexpected answer)'; else printf 'FAIL (%s)' "$(f_curl_reason "$rc")"; fi
}
relay() {   # NAME=ADDR:PORT:SNI -> "NAME ok 0.15s" or "NAME FAIL reason"
  local name="${1%%=*}" rest="${1#*=}" addr port sni out rc=0
  addr="${rest%%:*}"; rest="${rest#*:}"; port="${rest%%:*}"; sni="${rest#*:}"
  out=$(curl -s -o /dev/null --interface "$ifc" --connect-timeout 6 --max-time 8 -w '%{time_appconnect}' --resolve "$sni:$port:$addr" "https://$sni:$port/" 2>/dev/null) || rc=$?
  if [ "$rc" -eq 0 ]; then printf '%s ok %.2fs' "$name" "$out"; else printf '%s FAIL %s' "$name" "$(f_curl_reason "$rc")"; fi
}
end=$(( $(date +%s) + secs )); prev=""; n=0; fails=0
trap 'f_end "INCOMPLETE (stopped by Ctrl+C after $n samples, $fails with a failure)" interrupt' INT
while [ "$(date +%s)" -lt "$end" ]; do
  t0=$(date +%s)
  d=$(timed)
  s=$(timed -x "socks5h://127.0.0.1:$port")
  dr=$(curl -s -o /dev/null --interface "$ifc" --max-time 6 -w '%{time_total}' https://1.1.1.1/ 2>/dev/null) && dr=$(printf 'ok %.1fs' "$dr") || dr="FAIL"
  r=""
  while IFS= read -r x; do [ -n "$x" ] && r="$r$(relay "$x"); "; done <<< "$relays"
  c=$(ps -axo pid=,comm= | awk '{ c = $0; sub(/^ *[0-9]+ +/, "", c) } c ~ /(^|\/)(xray|sing-box|mihomo)$/ { n = c; sub(/.*\//, "", n); printf "%s:%s ", n, $1 }')
  px=$(scutil --proxy 2>/dev/null | awk '/(HTTP|HTTPS|SOCKS)Enable : 1/ {sub(/Enable/, "", $1); printf "%s ", $1}')
  body="route $d | socks $s | direct $dr | ${r:-no relay tested} | ${c:-no core} | proxy ${px:-off}"
  n=$((n + 1))
  case "$body" in *FAIL*) fails=$((fails + 1)) ;; esac
  # the comparison ignores the timings, so only a change of state is marked
  key=$(sed -E 's/\([0-9.]+s\)//g; s/ ok [0-9.]+s/ ok/g' <<< "$body")
  mark=""; [ -n "$prev" ] && [ "$key" != "$prev" ] && mark="  <-- CHANGE"
  echo "$(date -u +%H:%M:%S) $body$mark"
  prev="$key"
  left=$(( interval - ($(date +%s) - t0) )); [ "$left" -gt 0 ] && sleep "$left"
done
f_end "FINISHED: $n samples, $fails with a failure" "$([ "$fails" -eq 0 ] && echo 0 || echo 1)"
