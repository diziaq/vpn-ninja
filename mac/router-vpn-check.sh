#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2119  # parameters are set by p_def/p_complete (lib/params.sh); f_public_ip takes optional curl options
# router-vpn-check.sh v1.3 - from a computer behind the travel router (cable or WORK Wi-Fi), with no VPN client running:
# does the router send this computer's traffic and DNS through the server? Read-only. Router setup step 6 (V2, V7).
#
# Checks: no VPN client on the computer (it would test itself, not the router); what websites see (two address services on
# different networks, L58) against --server-ip; the resolver Google sees for this computer's lookups (V7: not the local
# provider's); Instagram opens; a download through the router. Verdict:
#   THROUGH THE SERVER   websites see --server-ip;
#   NOT THROUGH          websites see another address (the router sends this computer direct);
#   NO INTERNET          nothing answers (Podkop down, the server's relay down: Router setup "When stuck").
# --repeat: rounds until you type q, one log: before each round it waits (do the change: flip the MODE switch, pull a
#   cable) and you press Enter at the same moment; it then polls the address websites see every second and reports
#   after how many seconds it changed from the previous round's (--switch-wait limits that wait; 0 = no timing), and
#   runs the whole check. The summary counts each verdict.
# v1.3: --server-ip optional (user, 2026-12-08): without it the check does what it can (client, address seen, DNS, sites,
#       switch timing) and says what it did not prove: that the address is the intended server (exit 3).
# v1.2: --repeat with the switch timing; --bytes 0 skips the download; the time estimate covers slow lines (2026-12-08:
#       a paused check looked stuck while Instagram and the download ran into their time limits).
# v1.1: the resolver lookup is tried 3 times (behind Podkop it went unanswered in 2 of 3 runs on 2026-12-06).
# Writes <log-dir>/EVIDENCE-router-vpn-<label>-<time>.txt.
#
# Usage:  bash mac/router-vpn-check.sh [--server-ip <the server's address>] [--label V2] [--bytes 10M|0] [--repeat [--switch-wait 60]]
#                                      [--log-dir DIR]
# Time: about 30 seconds through the server; up to 1.5 minutes when sites and the download time out (a direct Russian line).
# Works with the bash macOS ships (3.2); built-in tools only.
# Exit: 0 THROUGH THE SERVER (--repeat: 0 when stopped with q), 3 SERVER NOT COMPARED (no --server-ip), 1 otherwise,
#       2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def server    --server-ip opt  ip     -   "the address websites must see (the server the router uses); without it: not compared"
p_def label     --label     opt  name   V2  "what this run is (V2, V4, V5, ...)"
p_def bytes_arg --bytes     opt  size   10M "download through the router (K or M; 0: no download)"
p_def repeat    --repeat    bool -      -   "rounds until q: wait for Enter, time the switch, check"
p_def swait     --switch-wait opt int:0-600 60 "--repeat: seconds to wait for the address to change (0: no timing)"
p_def probe_url --probe-url opt  url    "$FIELD_PROBE_DEFAULT" "file to download a range of"
p_def out_dir   --log-dir   req  logdir -   "folder for the log"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
case "$bytes_arg" in 0) bytes=0 ;; *K) bytes=$(( ${bytes_arg%K} * 1000 )) ;; *M) bytes=$(( ${bytes_arg%M} * 1000000 )) ;;
  *) echo "error: --bytes '$bytes_arg' is not like 500K or 10M" >&2; exit 2 ;; esac
log="$out_dir/EVIDENCE-router-vpn-$label-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin router-vpn-check.sh 1.3 "$log" "$label, expected exit ${server:-not given}"
echo "Expected time: about 30 seconds through the server; up to 1.5 minutes when sites and the download time out."
sec() { printf '\n---- %s ----\n' "$1"; }
ask() { local a; if [ -t 0 ]; then read -r a; elif [ -r /dev/tty ] && [ -z "${VPN_CHECK_NO_TTY:-}" ] && [ ! -p /dev/stdin ]; then read -r a < /dev/tty; else read -r a || a=q; fi; echo "$a"; }

check_once() {   # the whole check; sets v (verdict) and ip (the address websites see)

  sec "This computer"
  cores=$(ps -axo pid=,comm= | awk '{ c = $0; sub(/^ *[0-9]+ +/, "", c) } tolower(c) ~ /(^|\/)(xray|sing-box|mihomo|v2rayn)$/ {print "  " $1 " " c}')
  if [ -n "$cores" ]; then echo "  VPN client running (quit it: this check must see the router's work, not the computer's):"; echo "$cores"; else echo "  no VPN client: good"; fi
  echo "  default route: $(route -n get default 2>/dev/null | awk '/gateway:/ {g = $2} /interface:/ {i = $2} END {print g " via " i}')"

  sec "What websites see"
  seen=$(f_public_ip_timed)
  echo "  $seen"
  ip="${seen%% *}"

  sec "DNS (V7)"
  res="no answer"; for _ in 1 2 3; do res=$(f_resolver_seen); [ "$res" != "no answer" ] && break; sleep 2; done   # the TXT lookup is sometimes unanswered at first
  echo "  resolver Google sees for this computer's lookups: $res  (must not be the local provider's resolver)"
  echo "  resolvers macOS uses: $(f_resolver_routes | tr '\n' ';' | sed 's/;$//; s/;/; /g')"

  sec "Through the router"
  for s in $FIELD_SITES_DEFAULT; do f_site "$s"; done   # each up to about 20 s when blocked
  if [ "$bytes" -eq 0 ]; then echo "  download: skipped (--bytes 0)"; else echo "  $bytes_arg download (up to 60 s): $(f_speed "$probe_url" "$bytes")"; fi

  sec "Verdict"
  if [ -n "$cores" ]; then
    echo "  NOT A ROUTER TEST: a VPN client runs on this computer. Quit it, wait 10 seconds, run this again."; v="NOT A ROUTER TEST"
  elif [ -z "$server" ] && [ "$seen" = "${seen#FAIL}" ]; then
    echo "  ADDRESS SEEN: websites see $ip; DNS answered by $res."
    echo "  NOT PROVED: that this is the intended server (no --server-ip or VPN_SERVER_IP given)."; v="SERVER NOT COMPARED"
  elif [ "$ip" = "$server" ]; then
    echo "  THROUGH THE SERVER: websites see $server; DNS answered by $res."; v="THROUGH THE SERVER"
  elif [ "$seen" = "${seen#FAIL}" ]; then
    echo "  NOT THROUGH: websites see $ip, not $server: the router sends this computer direct."
    echo "  Check Podkop's Fully Routed IPs (the router's LAN range) and that this computer has an address in it."; v="NOT THROUGH"
  else
    echo "  NO INTERNET: no address service answers. Services -> Podkop -> Stop: internet back means the link or the"
    echo "  server is the problem (with internet on the computer: docs/FIELD-CHECK.md step 3); still none: Router setup step 3."; v="NO INTERNET"
  fi
}
if [ "$repeat" -eq 0 ]; then
  check_once
  case "$v" in "THROUGH THE SERVER") rc=0 ;; "SERVER NOT COMPARED") rc=3 ;; *) rc=1 ;; esac
  f_end "$v" "$rc"
fi
prev=$(f_public_ip --max-time 3); n=0; tally=""
echo; echo "Now websites see: $prev"
while :; do
  echo; printf '  Do the change now (flip the switch, plug a cable) and press Enter at the same moment. Then press Enter to check (q = stop): '
  a=$(ask); echo
  case "$a" in q|Q) break ;; esac
  n=$((n + 1)); hr_round="==== ROUND $n ===="; echo "$hr_round"
  if [ "$swait" -gt 0 ]; then
    t0=$SECONDS; changed=""
    while [ $((SECONDS - t0)) -lt "$swait" ]; do
      now=$(f_public_ip --max-time 3)
      if [ "$now" != "no answer" ] && [ "$now" != "$prev" ]; then changed=$((SECONDS - t0)); break; fi
      sleep 1
    done
    if [ -n "$changed" ]; then echo "  switch: changed after $changed s ($prev -> $now; timed in whole seconds from your Enter)"
    else echo "  switch: no change within $swait s (still $prev)"; fi
  fi
  check_once
  echo "ROUND $n: $v"; tally="$tally
$v"; [ -n "${ip:-}" ] && prev="$ip"
done
sum=$(printf '%s\n' "$tally" | sed '/^$/d' | sort | uniq -c | awk '{c = $1; $1 = ""; sub(/^ /, ""); printf "%s%s %d", (NR > 1 ? ", " : ""), $0, c}')
f_end "ROUNDS $n${sum:+: $sum}" 0
