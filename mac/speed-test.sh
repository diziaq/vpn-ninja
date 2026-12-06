#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2119,SC2086,SC2009  # parameters from lib/params.sh; f_public_ip_timed takes optional curl options; curl fields split on purpose
# speed-test.sh v1.3 - the same speed measurements in any network mode, so modes can be compared (docs/SPEED.md).
#
# Once per run: which way the computer sends traffic (interface, gateway), its Wi-Fi link when on Wi-Fi (band, channel,
# signal, noise, link rate), and the address websites see (two services on different networks: the VPN server's, or
# not). Then --runs rounds of: delay and loss to the gateway; connection setup (TCP+TLS) to two sites; a download of
# --bytes from each --url (not Cloudflare: blocked at times, L58), at most --seconds each; an upload of --upload, at most
# --seconds. At the end the median of each
# measurement, and a CSV with every value: <log-dir>/EVIDENCE-speed-<label>-<time>.csv beside the log.
# v1.3: each download and the upload stop after --seconds (default 10): a slow line is measured on the part that
#       arrived (at least 256 KB; marked "time cap"), instead of waiting up to 90 s for the whole size per source.
# v1.2: every source probed first (1 KB within 3 s) and skipped when silent, so the list keeps sources unreachable at
#       times; their reachability per round is recorded (reach_<host>); the run fails only when no source works.
# v1.1: default sources reachable from a restrictive network (OVH and Hetzner were not: Google's download CDN and
#       Selectel, checked 2026-12-06); a failed connection setup is FAIL, not 0 ms; host names of http:// sources.
# Small on purpose: every test through the VPN is also one connection to the server's camouflage site (D-24).
#
# Usage:  bash mac/speed-test.sh --label <mode, e.g. beryl-lan> [--runs 3] [--bytes 20M] [--upload 5M] [--seconds 10]
#                                [--url URL ...] [--up-url URL] [--log-dir DIR]   (VPN_LOG_DIR supplies --log-dir)
# Time: about 1-2 minutes with the defaults; at most about runs x (sources + 1) x (seconds + 3), 3 minutes on a slow line.
# Works with the bash macOS ships (3.2); built-in tools only.
# Exit: 0 measured (at least one source downloaded), 1 no source reachable, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def label   --label   req  name   -    "the mode measured, e.g. tplink-wifi5, beryl-lan, beryl-work5, repeater"
p_def runs    --runs    opt  int:1-10 3  "rounds"
p_def bytes_arg --bytes opt  size   20M  "download per source and round (K or M)"
p_def up_arg  --upload  opt  size   5M   "upload per round (K or M; 0 = none)"
p_def secs    --seconds opt  int:3-120 10 "time cap per download and upload: a slow line is measured on what arrived"
p_def urls    --url     list url    "https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg
https://speedtest.selectel.ru/100MB
https://proof.ovh.net/files/1Gb.dat
https://fsn1-speed.hetzner.com/1GB.bin
http://speedtest.tele2.net/100MB.zip" "files to download ranges of (not Cloudflare); each probed first, skipped if silent"
p_def up_url  --up-url  opt  url    https://speed.cloudflare.com/__up "where the upload goes (Cloudflare: may be blocked; then n/a)"
p_def out_dir --log-dir req  logdir -    "folder for the log and the CSV"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
num() { case "$1" in *K) echo $(( ${1%K} * 1000 )) ;; *M) echo $(( ${1%M} * 1000000 )) ;; 0) echo 0 ;; *) echo "" ;; esac; }
bytes=$(num "$bytes_arg"); upb=$(num "$up_arg")
[ -n "$bytes" ] && [ -n "$upb" ] || { echo "error: --bytes/--upload like 500K or 20M (upload 0 = none)" >&2; exit 2; }
stamp=$(date -u +%Y%m%d-%H%M%S)
log="$out_dir/EVIDENCE-speed-$label-$stamp.txt"; csv="${log%.txt}.csv"
f_begin speed-test.sh 1.3 "$log" "mode: $label"
echo "Expected time: about 1-2 minutes; each transfer stops after $secs s."
echo "label,round,metric,value" > "$csv"
rec() { echo "$label,$1,$2,$3" >> "$csv"; }
mb() { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1e6 }'; }
min_part=256000   # a capped transfer counts from 256 KB: less is mostly connection setup, not speed
sec() { printf '\n---- %s ----\n' "$1"; }

sec "The way out"
ifc=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}'); gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
echo "  interface ${ifc:-?}, gateway ${gw:-?}"
wifi=$(networksetup -listallhardwareports 2>/dev/null | awk '/Hardware Port: Wi-Fi/ {getline; print $2}')
if [ -n "$ifc" ] && [ "$ifc" = "$wifi" ]; then
  system_profiler SPAirPortDataType -detailLevel basic 2>/dev/null | awk '/Current Network Information:/ {c = 1; next} c && /Other Local Wi-Fi Networks:/ {exit}
    c && /PHY Mode:|Channel:|Signal \/ Noise:|Transmit Rate:/ { sub(/^ +/, ""); print "  Wi-Fi " $0 }' | head -n 4
else echo "  not on Wi-Fi (cable or adapter)"; fi
cores=$(ps -axo comm= | grep -ciE '(^|/)(xray|sing-box|v2rayn)$' || true)
echo "  VPN app on this computer: $([ "$cores" -gt 0 ] && echo 'running' || echo 'none')"
seen=$(f_public_ip_timed); echo "  websites see: $seen"

for r in $(seq 1 "$runs"); do
  sec "Round $r of $runs"
  if [ -n "$gw" ]; then
    p=$(ping -c 10 -i 0.2 -t 8 "$gw" 2>/dev/null | awk -F'[/ ]' '/packets transmitted/ {loss = $0; sub(/.*received, /, "", loss); sub(/ packet loss.*/, "", loss)} /round-trip/ {avg = $(NF-2)} END {print avg " " loss}')
    set -- $p
    echo "  gateway delay: ${1:-?} ms, loss ${2:-?}"; rec "$r" gateway_ms "${1:-}"
  fi
  for site in www.google.com www.amazon.com; do
    t=$(curl -s -o /dev/null --max-time 10 -w '%{time_appconnect}' "https://$site/" 2>/dev/null || echo "")
    if awk -v t="${t:-0}" 'BEGIN { exit !(t > 0) }'; then
      ms=$(awk -v t="$t" 'BEGIN { printf "%d", t * 1000 }'); echo "  connection setup to $site: ${ms} ms"; rec "$r" "setup_ms_${site#www.}" "$ms"
    else echo "  connection setup to $site: FAIL (no connection within 10 s)"; rec "$r" "setup_ms_${site#www.}" ""; fi
  done
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    host=${u#*://}; host=${host%%/*}
    # a probe of the first 1 KB within 3 seconds: a source that does not answer is not worth a download (some
    # sources are unreachable from a restrictive network; which ones is itself a result)
    pc=$(curl -s -r 0-1023 --connect-timeout 3 --max-time 3 -o /dev/null -w '%{http_code}' "$u" 2>/dev/null || true)
    if [ "$pc" != 206 ] && [ "$pc" != 200 ]; then
      echo "  source $host: unreachable (no answer in 3 s), skipped"; rec "$r" "reach_$host" 0; continue
    fi
    rec "$r" "reach_$host" 1
    # curl still prints its numbers when the time cap ends the transfer (exit 28): the part that arrived is measured
    o=$(curl -s -r "0-$((bytes - 1))" --max-time "$secs" -o /dev/null -w '%{http_code} %{size_download} %{speed_download}' "$u" 2>/dev/null || true)
    set -- ${o:-000 0 0}
    got=${2%.*}; m=$(awk -v s="$3" 'BEGIN { printf "%.1f", s * 8 / 1e6 }')
    if [ "$1" != 206 ] && [ "$1" != 200 ]; then echo "  download from $host: FAIL (HTTP $1, $got bytes)"; rec "$r" "down_mbit_$host" ""
    elif [ "$got" -ge "$bytes" ]; then echo "  download $bytes_arg from $host: $m Mbit/s"; rec "$r" "down_mbit_$host" "$m"
    elif [ "$got" -ge "$min_part" ]; then
      echo "  download from $host: $m Mbit/s (time cap $secs s: $(mb "$got") MB of $bytes_arg arrived)"; rec "$r" "down_mbit_$host" "$m"; rec "$r" "capped_$host" 1
    else echo "  download from $host: FAIL (only $((got / 1000)) KB in $secs s: too little to measure, below about 0.2 Mbit/s)"; rec "$r" "down_mbit_$host" ""; fi
  done <<< "$urls"
  if [ "$upb" -gt 0 ]; then
    cx=0; o=$(head -c "$upb" /dev/zero | curl -s --max-time "$secs" -o /dev/null -w '%{http_code} %{speed_upload} %{size_upload}' --data-binary @- "$up_url" 2>/dev/null) || cx=$?
    set -- ${o:-000 0 0}
    m=$(awk -v s="$2" 'BEGIN { printf "%.1f", s * 8 / 1e6 }')
    if [ "$1" = 200 ]; then echo "  upload $up_arg: $m Mbit/s"; rec "$r" up_mbit "$m"
    elif [ "$cx" -eq 28 ] && [ "${3%.*}" -ge "$min_part" ]; then echo "  upload: $m Mbit/s (time cap $secs s: $(mb "${3%.*}") MB of $up_arg sent)"; rec "$r" up_mbit "$m"; rec "$r" capped_upload 1
    else echo "  upload: n/a (HTTP $1; the upload target may be blocked here)"; rec "$r" up_mbit ""; fi
  fi
done

sec "Medians over $runs round(s)"
fail=0
for m in $(tail -n +2 "$csv" | cut -d, -f3 | grep -v -e '^reach_' -e '^capped_' | sort -u); do
  vals=$(awk -F, -v k="$m" '$3 == k && $4 != "" {print $4}' "$csv" | sort -n)
  n=$(grep -c . <<< "$vals" || true)
  if [ "$n" -eq 0 ]; then echo "  $m: no value"; continue; fi
  med=$(awk -v n="$n" 'NR == int((n + 1) / 2) {print; exit}' <<< "$vals")
  echo "  $m: $med  (min $(head -n 1 <<< "$vals"), max $(tail -n 1 <<< "$vals"), $n value(s))"
done
awk -F, '$3 ~ /^down_mbit_/ && $4 != "" {ok = 1} END {exit !ok}' "$csv" || fail=1
reach=$(awk -F, '$3 ~ /^reach_/ { h = $3; sub(/^reach_/, "", h); t[h]++; s[h] += $4 } END { for (h in t) printf "%s %d/%d; ", h, s[h], t[h] }' "$csv")
echo "  sources reachable (rounds): ${reach:-none probed}"
capped=$(awk -F, '$3 ~ /^capped_/ { h = $3; sub(/^capped_/, "", h); t[h]++ } END { for (h in t) printf "%s %d; ", h, t[h] }' "$csv")
[ -n "$capped" ] && echo "  time cap $secs s reached (rounds; measured on the part that arrived): $capped"
echo "  CSV: $csv"
f_end "$([ "$fail" -eq 0 ] && echo "MEASURED: $label" || echo "NO SOURCE REACHABLE: $label")" "$fail"
