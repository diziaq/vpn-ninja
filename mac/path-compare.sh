#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# path-compare.sh v1.2 - where does the path to a silent server die, compared with a neighbour that answers, and is the
# server's address on Russia's published blocklist? Read-only.
#
# Server C's address went dark on several Russian providers at once on 2026-12-10, while its /24 neighbours answered
# (mac/range-scan.sh). Two causes need different fixes: a filter inside Russia (a new address at the same hoster
# helps) or one outside, at the hoster or a transit network (another hoster is needed). This script tells them apart:
#   1. a traceroute (--proto: icmp by default; tcp to --port needs admin rights on macOS, run with sudo) to the server
#      and to --ref, a neighbour in the same range
#      that answers: both paths run together up to a point; the hop where the server's path stops while the
#      neighbour's goes on is where its packets die; its name usually tells the network (a Russian operator or not);
#   2. a few plain connection attempts to the server, so a capture on the server (server/syn-watch.sh) sees them;
#   3. --registry: Russia's official register as published (antifilter.download: ip.lst addresses, subnet.lst ranges),
#      downloaded whole and searched here, so the address is sent nowhere. Absence proves little: blocks by the
#      filtering equipment (TSPU) are mostly not in the register.
# Run it straight from the network in question: through a VPN app the traceroute measures the tunnel (refused).
# Writes <log-dir>/EVIDENCE-path-compare-<time>.txt.
#
# Usage:  bash mac/path-compare.sh [--ip] 203.0.113.7 --ref 203.0.113.8 [--port 443] [--registry] --log-dir DIR
# Time: about 1 to 2 minutes.
# Works with the bash macOS ships (3.2); built-in tools only (traceroute, nc, curl, awk).
# Exit: 0 done, 1 refused (tunnel), 2 wrong usage.
# v1.2: names the first hop that answers the neighbour but not the server (2026-12-10: the reading said "hop 1",
#       the router, while the useful fact was hop 3, the provider's router, silent only for the server).
# v1.1: ICMP trace by default (2026-12-10: macOS's TCP traceroute printed nothing, "pcap_activate() failed" without
#       admin rights, and v1.0 read the empty trace as NO COMPARISON); a failed trace tool is named (TRACE FAILED).
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def ip       --ip       pos1 ip          -   "the silent server's address"
p_def ref      --ref      req  ip          -   "a neighbour in the same range that answers (from mac/range-scan.sh)"
p_def port     --port     opt  int:1-65535 443 "the port for the connection attempts (and a tcp trace)"
p_def proto    --proto    opt  'enum:icmp|udp|tcp' icmp "trace protocol (tcp needs sudo on macOS)"
p_def registry --registry bool -           -   "also search Russia's published blocklist (downloads about 1 MB)"
p_def out_dir  --log-dir  req  logdir      -   "folder for the log"
p_parse "$@"
p_complete
REG_BASE="${VPN_REGISTRY_BASE:-https://antifilter.download/list}"   # tests point this at local files

log="$out_dir/EVIDENCE-path-compare-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin path-compare.sh 1.2 "$log" "server: $ip, neighbour: $ref, port $port"
echo "Expected time: about 1 to 2 minutes."
sec() { printf '\n---- %s ----\n' "$1"; }
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT

sec "The way out"
via=$(route -n get "$ip" 2>/dev/null | awk '/interface:/ {print $2}')
gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
echo "  traffic to $ip goes through: ${via:-no route}; gateway: ${gw:-none}"
echo "  the address websites see (give it to server/syn-watch.sh --report --src): $(f_public_ip)"
case "$via" in utun*)
  echo; echo "  VIA A TUNNEL: a traceroute through a VPN app measures the tunnel. Quit the VPN client and run again."
  f_end "VIA A TUNNEL" 1 ;;
esac

sec "1. Traceroute, $proto (the server and the neighbour at once)"
trace() { if [ "$proto" = tcp ]; then traceroute -P tcp -p "$port" -q 1 -w 2 -m 25 "$1"; else traceroute -P "$proto" -q 1 -w 2 -m 25 "$1"; fi; }
trace "$ip" > "$work/srv" 2> "$work/srv.err" & trace "$ref" > "$work/ref" 2> "$work/ref.err" & wait
hops() { awk '$1 ~ /^[0-9]+$/ { if ($2 == "*") print $1, "*"; else print $1, $2, $3 }' "$1"; }
hops "$work/srv" > "$work/srv.h"; hops "$work/ref" > "$work/ref.h"
echo "  hop  the server ($ip)                              the neighbour ($ref)"
join -a 1 -a 2 -e '-' -o 0,1.2,1.3,2.2,2.3 <(sort -k1,1 "$work/srv.h") <(sort -k1,1 "$work/ref.h") | sort -n \
  | awk '{ s = ($2 == "*") ? "*" : $2 " " $3; r = ($4 == "*") ? "*" : $4 " " $5; printf "  %3s  %-45s %s\n", $1, s, r }'
last_srv=$(awk '$2 != "*" {n = $1; a = $2 " " $3} END {print n " " a}' "$work/srv.h")
srv_done=$(awk -v t="$ip" '$1 ~ /^[0-9]+$/ && index($0, "(" t ")") {f = 1} END {print f + 0}' "$work/srv")
ref_done=$(awk -v t="$ref" '$1 ~ /^[0-9]+$/ && index($0, "(" t ")") {f = 1} END {print f + 0}' "$work/ref")

sec "2. Connection attempts to $ip:$port (for a capture on the server)"
for i in 1 2 3; do
  if nc -z -G 4 -w 4 "$ip" "$port" < /dev/null 2>/dev/null; then echo "  try $i: connected"; else echo "  try $i: no connection"; fi
done
echo "  sent at about $(date -u +%H:%M:%S) UTC"

if [ "$registry" = 1 ]; then
  sec "3. Russia's published blocklist ($REG_BASE)"
  for f in ip subnet; do
    curl -fsS --max-time 60 -o "$work/$f.lst" "$REG_BASE/$f.lst" 2>/dev/null || echo "  $f.lst: download failed"
  done
  if [ -s "$work/ip.lst" ]; then
    echo "  ip.lst: $(wc -l < "$work/ip.lst" | tr -d ' ') addresses; $ip $(grep -qxF "$ip" "$work/ip.lst" && echo "IS on it" || echo "is not on it")"
  fi
  if [ -s "$work/subnet.lst" ]; then
    hit=$(awk -v ip="$ip" 'function n(a,  p) {split(a, p, "."); return ((p[1] * 256 + p[2]) * 256 + p[3]) * 256 + p[4]}
      { split($1, c, "/"); b = (c[2] == "") ? 32 : c[2]; s = 2 ^ (32 - b); if (int(n(ip) / s) == int(n(c[1]) / s)) print $1 }' "$work/subnet.lst" | head -n 3)
    echo "  subnet.lst: $(wc -l < "$work/subnet.lst" | tr -d ' ') ranges; $ip ${hit:+IS in }${hit:-is in none of them}"
  fi
fi

sec "Reading"
if [ ! -s "$work/srv.h" ] && [ ! -s "$work/ref.h" ]; then
  echo "  TRACE FAILED: traceroute printed no hops. Its message:"
  grep -v "^traceroute to" "$work/srv.err" "$work/ref.err" 2>/dev/null | sed 's/^[^:]*:/    /' | sort -u | head -n 3
  echo "  (--proto tcp needs admin rights: run it with sudo, or use --proto icmp)"
  verdict="TRACE FAILED"
elif [ "$srv_done" = 1 ]; then
  echo "  REACHED: the trace reached $ip on port $port: no block on this path now."
  verdict="REACHED"
elif [ "$ref_done" = 1 ]; then
  # shellcheck disable=SC2086  # split into hop number, name, (address) on purpose
  set -- $last_srv
  echo "  DIES AT HOP ${1:-0}: the neighbour's trace reaches it; the server's last answer is hop ${1:-0}: ${2:-none} ${3:-}."
  echo "  Packets to $ip are dropped right after that hop. A Russian operator's name there (or the first hop with"
  echo "  no name after Russian ones) puts the drop inside Russia; a foreign transit or the hoster's name puts it outside."
  split=$(join <(sort -k1,1 "$work/srv.h") <(sort -k1,1 "$work/ref.h") | sort -n | awk '$2 == "*" && $3 != "*" {print $1 ": " $3 " " $4; exit}')
  [ -n "$split" ] && echo "  First hop that answers the neighbour but not the server: $split. The server's packets never get that far."
  verdict="DIES AT HOP ${1:-0}"
else
  echo "  NO COMPARISON: the neighbour's trace did not reach it either (this network drops traceroute answers);"
  echo "  only the capture on the server (server/syn-watch.sh) can tell where the packets die."
  verdict="NO COMPARISON"
fi
f_end "$verdict" 0
