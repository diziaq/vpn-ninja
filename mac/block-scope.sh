#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# block-scope.sh v1.2 - a server stopped answering from this network: is it the server's address, its /24, its wider
# network, or this network? Read-only; light (at most about 60 short TCP connection attempts and a few pings).
#
# Server C stopped answering from the user's network on 2026-12-10. Checks, all straight from this computer (run it
# with every VPN client quit, else the answers come through the tunnel; a running client is named in the log):
#   1. control: HTTPS by address to two big public services (this network works at all);
#   2. the server: ping, and a TCP connection to each --ports port;
#   3. its /24: up to --sample neighbours (spread over the range), ports 443 and 80;
#   4. its /16: one or two addresses in each of 8 nearby /24 ranges, ports 443 and 80;
#   5. the path: traceroute to the server (where answers stop).
# "Answers" means a TCP connection was accepted or refused: a refusal also proves the packets got there and back.
# Only a timeout counts as silence. Verdict:
#   NO INTERNET HERE   the control fails: fix this network first, the rest says nothing;
#   SERVER ANSWERS     a server port accepts a connection: the block (if any) is in TLS or the protocol, not the address:
#                      run mac/diagnose-links.sh;
#   ADDRESS ONLY       the server is silent, its /24 neighbours answer: the address is blocked, or the server is down
#                      (check it from another network: the hoster's console, a phone on mobile data);
#   RANGE /24          the server and its /24 are silent, the wider /16 answers: the range is blocked;
#   WIDER NETWORK      nothing in the /16 answers either: the hoster's network is blocked or down;
#   VIA A TUNNEL       traffic to the server goes into a VPN client's tunnel: no conclusion (quit the client, run again).
# v1.2: names the gateway and warns when it is a router that may run a VPN of its own (2026-12-10: the run without
#       v2rayN still went out through the travel router, whose Podkop sends everything through server C).
# v1.1: VIA A TUNNEL instead of a verdict (2026-12-10: with v2rayN's Tun on, every address of the /16 was "open",
#       because the tunnel accepts every connection itself; v1.0 warned but still said SERVER ANSWERS).
# Writes <log-dir>/EVIDENCE-block-scope-<time>.txt.
#
# Usage:  bash mac/block-scope.sh [--ip] 203.0.113.7 [--ports 443,8443,22] [--sample 16] --log-dir DIR
# Time: about 30 to 60 seconds.
# Works with the bash macOS ships (3.2); built-in tools only (nc, ping, curl, traceroute).
# Exit: 0 SERVER ANSWERS, 1 any other verdict, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def ip      --ip      pos1 ip     -           "the server's address"
p_def ports   --ports   opt  str    443,8443,22 "the server's ports to try, comma-separated"
p_def sample  --sample  opt  str    16          "how many /24 neighbours to try (1-64)"
p_def out_dir --log-dir req  logdir -           "folder for the log"
p_parse "$@"
p_complete
case "$ports" in *[!0-9,]*|,*|*,|*,,*|"") echo "--ports: numbers separated by commas, e.g. 443,8443,22" >&2; exit 2 ;; esac
case "$sample" in ''|*[!0-9]*) echo "--sample: a number from 1 to 64" >&2; exit 2 ;; esac
if [ "$sample" -lt 1 ] || [ "$sample" -gt 64 ]; then echo "--sample: a number from 1 to 64" >&2; exit 2; fi
IFS=. read -r o1 o2 o3 o4 <<< "$ip"

log="$out_dir/EVIDENCE-block-scope-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin block-scope.sh 1.2 "$log" "server: $ip"
echo "Expected time: about 30 to 60 seconds."
sec() { printf '\n---- %s ----\n' "$1"; }
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT

# One TCP attempt -> "open", "refused" or "silent" (3 s). A refusal means the address answered.
tcp() {   # host port
  local e
  if e=$(nc -z -G 3 -w 3 "$1" "$2" 2>&1 < /dev/null); then echo open; return; fi
  case "$e" in *[Rr]efused*) echo refused ;; *) echo silent ;; esac
}
# Many attempts at once, one result file each; then one line per address.
probe_all() {   # file with "host port" lines -> lines "host port result"
  local h p n=0
  while read -r h p; do
    n=$((n + 1)); ( echo "$h $p $(tcp "$h" "$p")" > "$work/r.$n" ) &
  done < "$1"
  wait
  cat "$work"/r.* 2>/dev/null | sort -t. -k4,4n; rm -f "$work"/r.*
}
answered() { awk '$3 != "silent" {print $1}' | sort -u | wc -l | tr -d ' '; }

sec "VPN clients"
cores=$(ps -axo pid=,comm= | awk '{ c = $0; sub(/^ *[0-9]+ +/, "", c) } tolower(c) ~ /(^|\/)(xray|sing-box|mihomo|v2rayn|v2rayng)$/ {print "  " $1 " " c}')
echo "${cores:-  none}"
via=$(route -n get "$ip" 2>/dev/null | awk '/interface:/ {print $2}')
echo "  traffic to $ip goes through: ${via:-no route}"
gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
echo "  this computer's gateway: ${gw:-none}"
echo "  If that gateway is a router with a VPN of its own (Podkop on a travel router), everything below goes through"
echo "  its tunnel, not the provider's line: pause its VPN (the MODE switch) or connect past it, then run again."
case "$via" in utun*) echo "  WARNING: through a tunnel ($via): these results describe the tunnel, not this network. Quit the VPN client and run again." ;; esac

sec "1. Control: this network"
ctl=0
for t in 1.1.1.1 8.8.8.8; do
  c=$(curl -s -o /dev/null --max-time 6 -w '%{http_code}' "https://$t/" 2>/dev/null || true)
  echo "  https://$t/: HTTP ${c:-000}"; case "$c" in ""|000) ;; *) ctl=$((ctl + 1)) ;; esac
done

sec "2. The server $ip"
pg=$(ping -c 3 -t 6 "$ip" 2>/dev/null | grep -E 'packets transmitted' || true)
echo "  ping: ${pg:-no answer}"
: > "$work/server"
for p in $(echo "$ports" | tr ',' ' '); do echo "$ip $p" >> "$work/server"; done
srv=$(probe_all "$work/server")
echo "$srv" | awk '{print "  port " $2 ": " $3}'
srv_open=$(echo "$srv" | awk '$3 == "open"' | wc -l | tr -d ' ')
srv_any=$(echo "$srv" | answered)

sec "3. Its /24: $o1.$o2.$o3.0/24, $sample neighbours, ports 443 and 80"
: > "$work/n24"
step=$((254 / sample)); [ "$step" -lt 1 ] && step=1
h=1; k=0
while [ "$h" -le 254 ] && [ "$k" -lt "$sample" ]; do
  if [ "$h" -ne "$o4" ]; then echo "$o1.$o2.$o3.$h 443" >> "$work/n24"; echo "$o1.$o2.$o3.$h 80" >> "$work/n24"; k=$((k + 1)); fi
  h=$((h + step))
done
n24=$(probe_all "$work/n24")
echo "$n24" | awk '$3 != "silent" {print "  " $1 " port " $2 ": " $3}'
n24_any=$(echo "$n24" | answered)
echo "  answered: $n24_any of $k addresses"

sec "4. Its /16: 8 nearby /24 ranges, ports 443 and 80"
: > "$work/n16"; m=0
for d in -4 -3 -2 -1 1 2 3 4; do
  t=$((o3 + d)); [ "$t" -lt 0 ] || [ "$t" -gt 255 ] && continue
  for hh in 1 10 100; do echo "$o1.$o2.$t.$hh 443" >> "$work/n16"; echo "$o1.$o2.$t.$hh 80" >> "$work/n16"; m=$((m + 1)); done
done
n16=$(probe_all "$work/n16")
echo "$n16" | awk '$3 != "silent" {print "  " $1 " port " $2 ": " $3}'
n16_any=$(echo "$n16" | answered)
echo "  answered: $n16_any of $m addresses"

sec "5. The path (traceroute, 20 hops at most)"
traceroute -n -q 1 -w 1 -m 20 "$ip" 2>&1 | sed 's/^/  /' | head -n 22

sec "Verdict"
case "$via" in utun*) tun=1 ;; *) tun=0 ;; esac
if [ "$tun" -eq 1 ]; then
  echo "  VIA A TUNNEL: traffic to $ip went into $via, a VPN client's tunnel, which accepts every connection itself:"
  echo "  nothing above describes this network. Quit every VPN client (v2rayN: menu bar icon -> Quit), wait 10 seconds,"
  echo "  check that this computer reaches websites without it, then run this again."
  verdict="VIA A TUNNEL"
elif [ "$ctl" -eq 0 ]; then
  echo "  NO INTERNET HERE: neither control answered. Fix this network first; nothing below says anything about the server."
  verdict="NO INTERNET HERE"
elif [ "$srv_open" -gt 0 ]; then
  echo "  SERVER ANSWERS: a port of $ip accepts connections from here. The address is not blocked; if the VPN still fails,"
  echo "  the block is in TLS or the protocol: run mac/diagnose-links.sh with the server's links."
  verdict="SERVER ANSWERS"
elif [ "$n24_any" -gt 0 ]; then
  [ "$srv_any" -gt 0 ] && echo "  (the server refuses its ports: it is reached but nothing listens: Xray down?)"
  echo "  ADDRESS ONLY: $ip does not accept connections, $n24_any of its /24 neighbours answer. Either this one address is"
  echo "  blocked from here, or the server is down. Tell them apart from another network (the hoster's console, a phone on"
  echo "  mobile data, a computer abroad)."
  verdict="ADDRESS ONLY"
elif [ "$n16_any" -gt 0 ]; then
  echo "  RANGE /24: nothing in $o1.$o2.$o3.0/24 answers, $n16_any addresses in nearby ranges do: the whole /24 is blocked"
  echo "  from here (or that range is down at the hoster)."
  verdict="RANGE /24"
else
  echo "  WIDER NETWORK: nothing answers in $o1.$o2.$o3.0/24 or the 8 ranges around it: the hoster's network is blocked from"
  echo "  here, or down."
  verdict="WIDER NETWORK"
fi
f_end "$verdict" "$([ "$verdict" = "SERVER ANSWERS" ] && echo 0 || echo 1)"
