#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2086  # parameters are set by p_def/p_complete (lib/params.sh); curl's numbers split on purpose
# sites-check.sh v1.1 - which sites does this computer's network reach right now? Read-only.
#
# A list of lines "GROUP URL" (default: mac/sites-default.txt: X controls, A blocked in Russia, C foreign services that
# refuse Russian addresses, B Russian services, S download files) is checked in parallel, --parallel at a time, each
# with a --timeout: HTTP code and time, or the failure (timeout, refused, TLS, name). Group S lines also get a short
# speed probe (the first 2 MB). The reachable S files are printed as --url options for mac/speed-test.sh, so a speed test
# on a network that blocks some of them (a direct Russian line: the MODE switch's pause) measures only working ones.
# v1.1: a download that answers but refuses (HTTP 403, 0 MB) is not offered to speed-test.sh; an untrusted certificate
#       is named without guessing "substituted" (Russian sites use Russia's own authority, 2026-12-08).
# Writes <log-dir>/EVIDENCE-sites-check-<time>.txt.
#
# Usage:  bash mac/sites-check.sh [--list FILE] [--parallel 8] [--timeout 8] [--log-dir DIR]   (VPN_LOG_DIR supplies --log-dir)
# Time: about (lines / parallel) x timeout at the most: the default list in under 40 seconds.
# Works with the bash macOS ships (3.2).
# Exit: 0 checked (whatever the results), 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def list     --list     opt  file      "$root/mac/sites-default.txt" "lines GROUP URL to check"
p_def par      --parallel opt  int:1-32  8   "checks at the same time"
p_def tmo      --timeout  opt  int:2-60  8   "seconds per check"
p_def out_dir  --log-dir  req  logdir    -   "folder for the log"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
log="$out_dir/EVIDENCE-sites-check-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin sites-check.sh 1.1 "$log"
work=$(mktemp -d) || f_end "FAILED: no temporary folder" 1
trap 'rm -rf -- "$work"' EXIT
echo "list: $list"
echo "network: what websites see from here: $(f_public_ip)"

one() {   # INDEX GROUP URL -> writes "GROUP URL result" into $work/INDEX
  local i="$1" g="$2" u="$3" out rc=0 res
  out=$(curl -s -o /dev/null -r 0-1023 --connect-timeout "$tmo" --max-time "$tmo" -w '%{http_code} %{time_total}' "$u" 2>/dev/null) || rc=$?
  set -- $out
  if [ "$rc" -eq 0 ] && [ "${1:-000}" != 000 ]; then
    res=$(printf 'ok   HTTP %s, %.1f s' "$1" "${2:-0}")
    if [ "$g" = S ]; then
      rc=0; out=$(curl -s -o /dev/null -r 0-2097151 --max-time 10 -w '%{http_code} %{size_download} %{time_total}' "$u" 2>/dev/null) || rc=$?
      set -- $out
      case "${1:-000}" in
        200|206) if [ "${2:-0}" -ge 1000000 ] 2>/dev/null; then
                   res="$res, $(awk -v b="$2" -v t="$3" 'BEGIN { printf "%.1f Mbit/s (%.1f MB)", (t > 0 ? b * 8 / t / 1e6 : 0), b / 1e6 }')"
                 else res="$res, speed probe: under 1 MB in 10 s ($(f_curl_reason "$rc")): not usable for a speed test"; fi ;;
        *) res="$res, download refused: not usable for a speed test" ;;
      esac
    fi
  else
    if [ "$rc" -eq 60 ]; then res="FAIL certificate from an authority macOS does not trust (Russian sites: Russia's own CA)"
    else res="FAIL $(f_curl_reason "$rc")"; fi
  fi
  printf '%s %s %s\n' "$g" "$u" "$res" > "$work/$i"
}

n=0; running=0
while read -r g u _; do
  case "$g" in ''|\#*) continue ;; esac
  [ -n "${u:-}" ] || continue
  n=$((n + 1)); one "$n" "$g" "$u" &
  running=$((running + 1))
  if [ "$running" -ge "$par" ]; then wait; running=0; fi   # bash 3.2 has no wait -n: in batches
done < "$list"
wait
[ "$n" -gt 0 ] || f_end "FAILED: no lines GROUP URL in $list" 2

printf '\n---- Results (%s lines, %s at a time, %s s each) ----\n' "$n" "$par" "$tmo"
ok=0; urls=""
i=1
while [ "$i" -le "$n" ]; do
  read -r g u res < "$work/$i"
  printf '  %-2s %-58s %s\n' "$g" "$u" "$res"
  case "$res" in ok*) ok=$((ok + 1)); [ "$g" = S ] && case "$res" in *Mbit/s*) urls="$urls --url $u" ;; esac ;; esac
  i=$((i + 1))
done
echo
for grp in X A C B S; do
  t=$(cat "$work"/* | awk -v g="$grp" '$1 == g' | wc -l | tr -d ' '); [ "$t" -gt 0 ] || continue
  r=$(cat "$work"/* | awk -v g="$grp" '$1 == g && $3 == "ok"' | wc -l | tr -d ' ')
  echo "  group $grp: $r of $t reachable"
done
echo "  reachable: $ok of $n"
echo
if [ -n "$urls" ]; then echo "Speed test with only the files that answer here:"; echo "  bash mac/speed-test.sh --label <name>$urls --log-dir <folder>"
else echo "No download file (group S) answered: a speed test would measure nothing here."; fi
f_end "CHECKED: $ok of $n reachable" 0
