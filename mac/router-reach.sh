#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2001  # parameters are set by p_def/p_complete (lib/params.sh); sed indents a list
# router-reach.sh v1.5 - can this computer reach the router over the cable, and if not, why? Read-only.
#
# For router setup (Router setup tab): after the router moved to its own address range, "ssh root@10.77.0.1" closed
# at once (2026-12-06). Checks: VPN clients running (a Tun client claims large address blocks, and a router address
# outside the adapter's range then goes into the tunnel, which answers and closes the connection itself); each
# interface's IPv4 address and whether one is in the router's /24; which interface the computer sends traffic to the router
# through; the router's SSH greeting on port 22 and its web page on port 80. Verdict:
#   REACHABLE        the adapter is in the router's range, the route uses it, SSH greets: ssh root@<router> works;
#   VIA A TUNNEL     traffic to the router goes into a VPN tunnel: quit the VPN client, then run this again;
#   NO ADDRESS       no interface is in the router's range: replug the network cable, Renew DHCP Lease;
#   NOT ANSWERING    the route is right but the router does not greet: it is still booting (wait 1 minute; never
#                    its power), or the cable is in the wrong socket.
# v1.5: NO ADDRESS names an address from another network on the cable (the old firmware's, 192.168.8.x after a flash,
#       2026-12-08: renewing did not help) and gives the manual address as the next step.
# v1.4: WRONG WAY when the route to the router uses another interface than the one in its range (the Wi-Fi on a home
#       network with the same range): v1.3 then called the home router REACHABLE.
# v1.3: reads only the SSH greeting line (v1.2 also read the binary key exchange: "tr: Illegal byte sequence").
# v1.2: ping and ARP tell "nothing at this address" from "a device that does not greet", with the next step for
#       each (four runs at 10.77.0.1 on 2026-12-06 got nothing).
# v1.1: a self-assigned 169.254.x address names the two causes (cable in WAN, no address server) and the manual
#       address to try (five runs on 2026-12-06 kept getting 169.254.x).
# Writes <log-dir>/EVIDENCE-router-reach-<time>.txt.
#
# Usage:  bash mac/router-reach.sh [--router 10.77.0.1] [--log-dir DIR]   (VPN_LOG_DIR supplies --log-dir)
# Time: about 10 seconds.
# Works with the bash macOS ships (3.2); built-in tools only.
# Exit: 0 REACHABLE, 1 any other verdict, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def router  --router  opt ip     10.77.0.1 "the router's address"
p_def out_dir --log-dir req logdir -         "folder for the log"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
log="$out_dir/EVIDENCE-router-reach-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin router-reach.sh 1.5 "$log" "router: $router"
echo "Expected time: about 10 seconds."
sec() { printf '\n---- %s ----\n' "$1"; }
net="${router%.*}"

sec "VPN clients"
cores=$(ps -axo pid=,comm= | awk '{ c = $0; sub(/^ *[0-9]+ +/, "", c) } tolower(c) ~ /(^|\/)(xray|sing-box|mihomo|v2rayn)$/ {print "  " $1 " " c}')
echo "${cores:-  none}"

sec "This computer's IPv4 addresses"
addrs=$(ifconfig 2>/dev/null | awk '/^[a-z0-9]+:/ {i = $1; sub(/:$/, "", i)} /inet / && $2 != "127.0.0.1" {print i " " $2}')
echo "$addrs" | sed 's/^/  /'
inrange=$(awk -v n="$net." 'index($2, n) == 1 {print $1 " (" $2 ")"}' <<< "$addrs" | head -n 1)
echo "  in the router's range ($net.x): ${inrange:-none}"

sec "The way to the router"
via=$(route -n get "$router" 2>/dev/null | awk '/interface:/ {print $2}')
echo "  traffic to $router goes through: ${via:-no route}"

sec "The router"
pg=$(ping -c 2 -t 4 "$router" 2>/dev/null | grep -E 'packets transmitted' || true)   # 100% loss exits non-zero
echo "  ping: ${pg:-no answer}"
mac=$(arp -n "$router" 2>/dev/null | awk '{for (i = 1; i <= NF; i++) if ($i ~ /^([0-9a-f]{1,2}:){5}[0-9a-f]{1,2}$/) print $i}' | head -n 1)
echo "  a device with this address on the cable (ARP): ${mac:-none}"
alive=0; case "$pg" in *" 0 packets received"*|"") ;; *) alive=1 ;; esac; [ -n "$mac" ] && alive=1
greet=$( (nc -G 5 -w 5 "$router" 22 < /dev/null 2>/dev/null || true) | head -n 1 | LC_ALL=C tr -cd '[:print:]' | head -c 60)   # the greeting line only; binary key exchange after it is dropped
echo "  port 22 (SSH) greeting: ${greet:-none}"
web=$(curl -s -o /dev/null --max-time 6 -w '%{http_code}' "http://$router/" 2>/dev/null || true)
echo "  port 80 (web page): HTTP ${web:-000}"

sec "Verdict"
case "$via" in
  utun*)
    echo "  VIA A TUNNEL: traffic to $router goes into $via (a VPN client's tunnel), not the cable."
    echo "  Quit the VPN client (v2rayN: menu bar icon -> Quit; Terminal sing-box: Ctrl+C), wait 10 seconds, run this again."
    [ -z "$inrange" ] && echo "  Also no interface is in $net.x yet: replug the network cable, then Renew DHCP Lease."
    verdict="VIA A TUNNEL" ;;
  *)
    if [ -z "$inrange" ]; then
      self=$(awk 'index($2, "169.254.") == 1 {print $1}' <<< "$addrs" | head -n 1)
      echo "  NO ADDRESS: no interface has an address in $net.x, so the computer does not know the router is on the cable."
      if [ -n "$self" ]; then
        echo "  $self has a self-assigned address (169.254.x): the cable works, but the router hands out no address."
        echo "  1. Check the cable is in the router's LAN socket (the one NOT marked WAN): WAN never hands out addresses."
        echo "  2. Still nothing: give the adapter an address by hand (System Settings -> Network -> the adapter -> Details"
        echo "     -> TCP/IP -> Configure IPv4: Manually; IP address ${net}.2, subnet mask 255.255.255.0, router $router),"
        echo "     then run this again: the router may answer without handing out addresses (its address server is off)."
      else
        other=$(awk -v i="$via" '$1 == i {print $2}' <<< "$addrs" | head -n 1)
        [ -n "$via" ] && [ -n "$other" ] && echo "  $via has $other, an address from another network: the router's old firmware, or the router before its last change."
        echo "  1. Unplug the network cable at the computer's adapter, wait 5 seconds, plug it back (never the router's power);"
        echo "     then System Settings -> Network -> the adapter -> Details -> TCP/IP -> Renew DHCP Lease. Run this again."
        echo "  2. Still no address in $net.x: give the adapter one by hand (Details -> TCP/IP -> Configure IPv4: Manually;"
        echo "     IP address ${net}.2, subnet mask 255.255.255.0, router $router), run this again; set it back to"
        echo "     Using DHCP after the step."
      fi
      verdict="NO ADDRESS"
    elif [ -n "$via" ] && [ "$via" != "${inrange%% *}" ]; then
      echo "  WRONG WAY: ${inrange%% *} is in $net.x (the cable), but traffic to $router goes through $via: another network"
      echo "  on this computer uses the same range (often the Wi-Fi on a home network). Turn the computer's Wi-Fi off, run this again."
      verdict="WRONG WAY"
    elif [[ "$greet" == SSH-* ]]; then
      echo "  REACHABLE: $inrange is in $net.x, the route uses ${via:-?}, the router greets ($greet)."
      echo "  Connect: ssh root@$router   (answer yes to a new host key; then the root password)"
      verdict="REACHABLE"
    else
      echo "  NOT ANSWERING: the route is right ($via) but the router gives no SSH greeting."
      if [ "$alive" -eq 0 ]; then
        echo "  Nothing at all answers at $router (no ping, no device on the cable with this address):"
        echo "  the router is not at this address, or not running normally."
        echo "  1. Try its other address: adapter by hand to 192.168.1.2 (router 192.168.1.1), then"
        echo "     bash mac/router-reach.sh --router 192.168.1.1"
        echo "  2. Nothing there either: put a fresh system on with recovery mode (Router setup, 1b); it cannot break the"
        echo "     router and needs no internet. Never unplug the power while it writes."
      else
        echo "  A device answers at $router but SSH does not greet: still starting, or SSH is off."
        echo "  Wait 1 minute (never unplug its power) and run this again; then try the web page http://$router ."
      fi
      verdict="NOT ANSWERING"
    fi ;;
esac
f_end "$verdict" "$([ "$verdict" = REACHABLE ] && echo 0 || echo 1)"
