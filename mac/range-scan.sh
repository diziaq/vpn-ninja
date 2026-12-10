#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# range-scan.sh v1.0 - which addresses of a server's /24 really answer from here, and (with --compare) which answer
# from one network but not from another. Read-only; light (3 short requests per address, --parallel at a time).
#
# Server C's address went silent on Russian networks on 2026-12-10 while C was up and its neighbours answered. To see
# exactly what is blocked, the same scan runs twice: from the network in question, and from outside (for example
# through a foreign VPN), then --compare lists the addresses that answer outside and not here.
# "Answers" needs real data back, which no VPN app can fake (a tunnel app accepts every TCP connection itself, so a
# bare connection proves nothing through it): port 80 an HTTP status, port 443 a finished TLS handshake and an HTTP
# status (any certificate), port 22 an SSH greeting. Without a tunnel the TCP result (open, refused, silent) is also
# shown: a refusal proves the packets got there and back.
# Machine-readable lines "R <address> <port> ok|no" let --compare read an earlier log.
# Writes <log-dir>/EVIDENCE-range-scan-<time>.txt.
#
# Usage:  bash mac/range-scan.sh [--ip] 203.0.113.7 [--first 1] [--last 254] [--parallel 32] [--timeout 4]
#                                [--compare EARLIER-LOG] --log-dir DIR
# Time: about 1 to 4 minutes for a whole /24 (silent addresses take longest).
# Works with the bash macOS ships (3.2); built-in tools only (curl, nc, route, ps).
# Exit: 0 done, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def ip       --ip       pos1 ip       -  "an address in the /24 to scan (the server's)"
p_def first    --first    opt  int:1-254 1   "first last-number of the range"
p_def last     --last     opt  int:1-254 254 "last last-number of the range"
p_def par      --parallel opt  int:1-64  32  "requests at a time"
p_def tmo      --timeout  opt  int:1-15  4   "seconds per request"
p_def compare  --compare  opt  str      -   "an earlier range-scan log to compare with"
p_def out_dir  --log-dir  req  logdir   -   "folder for the log"
p_parse "$@"
p_complete
[ "$first" -le "$last" ] || { echo "--first must not be above --last" >&2; exit 2; }
if [ -n "$compare" ] && [ ! -f "$compare" ]; then echo "--compare: no such file: $compare" >&2; exit 2; fi
net="${ip%.*}"; me="${ip##*.}"

log="$out_dir/EVIDENCE-range-scan-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin range-scan.sh 1.0 "$log" "range: $net.$first-$last"
echo "Expected time: about 1 to 4 minutes for a whole /24."
sec() { printf '\n---- %s ----\n' "$1"; }
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT

sec "The way out"
via=$(route -n get "$ip" 2>/dev/null | awk '/interface:/ {print $2}')
gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
echo "  traffic to $ip goes through: ${via:-no route}; gateway: ${gw:-none}"
pub=$(f_public_ip)
echo "  the address websites see: $pub"
tun=0; case "$via" in utun*) tun=1; echo "  through a tunnel: only real answers count; the TCP result is not shown (the tunnel fakes it)." ;; esac

tcp() {   # host port -> open|refused|silent
  local e
  if e=$(nc -z -G "$tmo" -w "$tmo" "$1" "$2" 2>&1 < /dev/null); then echo open; return; fi
  case "$e" in *[Rr]efused*) echo refused ;; *) echo silent ;; esac
}
probe() {   # host -> one line: "host 80=ok|no 443=ok|no 22=ok|no [tcp ...]"
  local h="$1" c80 c443 ssh t=""
  c80=$(curl -s -o /dev/null --max-time "$tmo" -w '%{http_code}' "http://$h/" 2>/dev/null || true)
  c443=$(curl -sk -o /dev/null --max-time "$tmo" -w '%{http_code}' "https://$h/" 2>/dev/null || true)
  ssh=$( (nc -G "$tmo" -w "$tmo" "$h" 22 < /dev/null 2>/dev/null || true) | head -c 8 | LC_ALL=C tr -cd '[:print:]')
  [ "$tun" -eq 0 ] && t=" tcp 80:$(tcp "$h" 80) 443:$(tcp "$h" 443) 22:$(tcp "$h" 22)"
  printf '%s 80=%s 443=%s 22=%s%s\n' "$h" "$(case "$c80" in ""|000) echo no ;; *) echo ok ;; esac)" \
    "$(case "$c443" in ""|000) echo no ;; *) echo ok ;; esac)" "$(case "$ssh" in SSH-*) echo ok ;; *) echo no ;; esac)" "$t"
}

sec "Scan $net.$first-$last ($par at a time, $tmo s per request)"
n=0; h="$first"
while [ "$h" -le "$last" ]; do
  ( probe "$net.$h" > "$work/p.$h" ) &
  n=$((n + 1)); [ $((n % par)) -eq 0 ] && wait
  h=$((h + 1))
done
wait
res=$(for h in $(seq "$first" "$last"); do cat "$work/p.$h" 2>/dev/null; done)
echo "$res" | awk -v me="$net.$me" '/=ok/ || $1 == me {m = ($1 == me) ? "  <- the server" : ""; print "  " $0 m}'
total=$((last - first + 1))
live=$(echo "$res" | grep -c '=ok' || true)
echo "  answering (any port, real data): $live of $total addresses"
[ "$tun" -eq 0 ] && echo "  reached at TCP but no data (refused or open): $(echo "$res" | grep -v '=ok' | grep -cE ':(open|refused)' || true)"

sec "Machine-readable results"
echo "$res" | awk '{for (i = 2; i <= 4; i++) {split($i, a, "="); print "R " $1 " " a[1] " " a[2]}}'

if [ -n "$compare" ]; then
  sec "Compared with $(basename "$compare")"
  grep '^R ' "$compare" | sort > "$work/then"
  echo "$res" | awk '{for (i = 2; i <= 4; i++) {split($i, a, "="); print "R " $1 " " a[1] " " a[2]}}' | sort > "$work/now"
  echo "  answer there, not here:"
  join -j 1 <(awk '$4 == "ok" {print $2":"$3}' "$work/then" | sort) <(awk '$4 == "no" {print $2":"$3}' "$work/now" | sort) | sed 's/^/    /'
  echo "  answer here, not there:"
  join -j 1 <(awk '$4 == "ok" {print $2":"$3}' "$work/now" | sort) <(awk '$4 == "no" {print $2":"$3}' "$work/then" | sort) | sed 's/^/    /'
  echo "  (only addresses scanned both times are compared)"
fi
f_end DONE 0
