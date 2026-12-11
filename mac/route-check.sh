#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2034  # parameters from lib/params.sh; P_SUMMARY_QUIET is read by lib/params.sh
# route-check.sh v1.3 - behind the router with split routing on (D-30): does this computer's traffic go the way the list
# says? Read-only (plan R3).
#
# Three checks, from a computer behind the router, no VPN app running, the router's VPN on (not paused):
#   1. names: a listed name (--listed-name) must resolve to Podkop's fake range 198.18.0.0/15 (Podkop 0.7.24
#      SB_FAKEIP_INET4_RANGE): that proves the router answers this computer's lookups. A real address means the lookups
#      go around the router (a DNS server set by hand, secure DNS), and no listed site would go through the VPN.
#      Browsers' own secure DNS cannot be seen from here: switch it off in the browser.
#   2. a direct marker (--direct-url, an address echo on no list): the provider's address.
#   3. a listed marker (--listed-url, an address echo whose name is on the list): it must NOT show the same address.
#      With no working server yet, it times out: that already shows it was sent into the VPN.
# Verdict: ROUTED (listed through the server, direct direct), ROUTED, NO SERVER (listed into the VPN, no answer),
# NOT ROUTED (the listed marker came out direct), BYPASSES PODKOP (check 1 failed), REFUSED (a VPN app here, the router
# paused or not split). Writes <log-dir>/EVIDENCE-route-check-<time>.txt.
#
# Usage:  bash mac/route-check.sh --router 10.77.0.1 --log-dir DIR [--listed-name ifconfig.me]
#           [--listed-url https://ifconfig.me/ip] [--direct-url https://api.ipify.org] [--server-ip IP]
# Time: about 30 seconds (the router's root password asked once).
# Works with the bash macOS ships (3.2).
# Exit: 0 ROUTED (with or without a server), 1 any other verdict, 2 wrong usage.
# v1.3: an IPv6 answer counts (2026-12-11: through alwaysdata, which has IPv6, ifconfig.me answered with one and v1.2
#       called the working path NO SERVER); fe80::/10, fc00::/7 and ::1 are not public.
# v1.2: --direct-url takes several echoes; one whose name is on the router's list is skipped (it would not be direct), the
#       first that answers with a public address is used (2026-12-11: api.ipify.org timed out from the home line).
# v1.1: an echo answer counts only as a public address (loopback, private ranges and Podkop's fake range do not):
#       v1.0 took the Yandex echo's "127.0.0.1" as the provider's address and said ROUTED (2026-12-11, L87); the
#       direct marker is now api.ipify.org (on no list).
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def router  --router      req ip   -  "the router"
p_def lname   --listed-name opt text ifconfig.me "a name on the router's VPN list (the marker)"
p_def lurl    --listed-url  opt url  https://ifconfig.me/ip "an address echo under that name"
p_def durl    --direct-url  opt text "https://checkip.amazonaws.com https://api.ipify.org https://icanhazip.com https://ident.me" "address echoes for the direct path, tried in order; any on the router's list are skipped"
p_def sip     --server-ip   opt ip   -  "the server's address, if known (the listed marker must show it)"
p_def out_dir --log-dir     req logdir - "folder for the log"
p_def sroot   --scripts-root opt dir "$root" "where the repository's scripts are (tests only)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
log="$out_dir/EVIDENCE-route-check-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin route-check.sh 1.3 "$log" "router $router"
echo "Expected time: about 30 seconds."
sec() { printf '\n---- %s ----\n' "$1"; }
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT
echo_addr() {   # url -> the address it echoes, or "FAIL <reason>"
  local out rc
  out=$(curl -s --max-time 12 "$1" 2>/dev/null); rc=$?
  out=$(printf '%s' "$out" | tr -d '"[:space:]' | grep -oE '^([0-9]{1,3}(\.[0-9]{1,3}){3}|[0-9a-fA-F:]*:[0-9a-fA-F:]+)$')
  if [ "$rc" -ne 0 ]; then echo "FAIL $(f_curl_reason "$rc")"; return; fi
  case "$out" in
    "") echo "FAIL no address in the answer" ;;
    127.*|10.*|192.168.*|169.254.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|198.1[89].*|0.*|::1|[fF][eE][89abAB]?:*|[fF][cdCD]*:*) echo "FAIL not a public address ($out)" ;;
    *) echo "$out" ;;
  esac
}

sec "This computer and the router"
via=$(route -n get 1.1.1.1 2>/dev/null | awk '/interface:/ {print $2}'); gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
echo "  traffic goes through: ${via:-?}; gateway: ${gw:-?}"
case "$via" in utun*) echo "  a VPN app's tunnel is on: quit it (this check is about the router)"; f_end "REFUSED (VPN app)" 1 ;; esac
bash "$sroot/mac/run-on-router.sh" --router "$router" --script router/podkop-lists.sh --log-dir "$out_dir" -- --show < /dev/null > "$work/r.raw" 2>&1
tr -d '\r' < "$work/r.raw" > "$work/r.out"
grep -q '^Status: *SHOWN' "$work/r.out" || { sed 's/^/    /' "$work/r.out" | tail -n 12; f_end "FAILED (router not readable: its log is named above)" 1; }
echo "  router: $(grep '^MODE' "$work/r.out"), $(grep '^PAUSED' "$work/r.out"), its list: $(grep -c '^LIST ' "$work/r.out") domains"
grep -q '^PAUSED no' "$work/r.out" || { echo "  the router's VPN is paused: flip the MODE switch to VPN, then run again"; f_end "REFUSED (router paused)" 1; }
grep -q '^MODE split' "$work/r.out" || { echo "  the router sends everything through the VPN: push the list first (mac/routes.sh --push)"; f_end "REFUSED (not split)" 1; }
grep -qx "LIST $lname" "$work/r.out" || echo "  NOTE: $lname is not on the router's list: the listed marker will not test anything (routes.sh --set vpn --site $lname, then --push)"

sec "1. Names: does the router answer this computer's lookups?"
echo "  resolvers this computer uses: $(f_system_resolvers)"
fa=$(dig +short +time=4 +tries=1 A "$lname" 2>/dev/null | grep -E '^[0-9.]+$' | head -n 1)
echo "  $lname resolves to: ${fa:-no answer}"
case "$fa" in 198.1[89].*) echo "  in Podkop's fake range 198.18.0.0/15: the router answers this computer's lookups"; names=ok ;;
  "") names=none ;;
  *) echo "  a real address: lookups go around the router (a DNS server set by hand on this computer? secure DNS?)"; names=bypass ;; esac

sec "2. The direct marker (not on the list)"
d="FAIL none tried"
for u in $durl; do
  h="${u#*://}"; h="${h%%/*}"; listed=""
  for e in $(sed -n 's/^LIST //p' "$work/r.out"); do case "$h" in "$e"|*".$e") listed="$e" ;; esac; done
  if [ -n "$listed" ]; then echo "  $u: skipped (its name is on the router's list: $listed)"; continue; fi
  d=$(echo_addr "$u"); echo "  $u -> $d"
  case "$d" in FAIL*) ;; *) break ;; esac
done
sec "3. The listed marker (on the list)"
l=$(echo_addr "$lurl"); echo "  $lurl -> $l"

sec "Verdict"
if [ "$names" = bypass ]; then
  echo "  BYPASSES PODKOP: this computer does not ask the router for names, so nothing on the list goes through the VPN."
  echo "  Set the computer's DNS back to automatic (MACOS-VPN-SETTINGS.md) and switch off secure DNS in the browser."
  verdict="BYPASSES PODKOP"
elif case "$d" in FAIL*) true ;; *) false ;; esac; then
  echo "  the direct marker did not answer ($d): this network has no direct internet now, or the marker is down"
  verdict="NO DIRECT ANSWER"
elif case "$l" in FAIL*) true ;; *) false ;; esac; then
  echo "  the listed marker went into the VPN and got no answer ($l): routing works; the server does not answer (expected"
  echo "  while no working server is set). Direct: $d."
  verdict="ROUTED, NO SERVER"
elif [ "$l" = "$d" ]; then
  echo "  NOT ROUTED: the listed marker came out at the same address as the direct one ($d)."
  verdict="NOT ROUTED"
elif [ -n "$sip" ] && [ "$l" != "$sip" ]; then
  echo "  the listed marker came out at $l, not the server $sip: some other way (another VPN?)"
  verdict="NOT ROUTED (unexpected exit)"
else
  echo "  ROUTED: listed through $l$([ -n "$sip" ] && echo " (the server)"), the rest direct at $d."
  verdict="ROUTED"
fi
case "$verdict" in ROUTED*) f_end "$verdict" 0 ;; *) f_end "$verdict" 1 ;; esac
