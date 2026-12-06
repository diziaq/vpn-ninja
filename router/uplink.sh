#!/bin/sh
# uplink.sh v1.3 - read-only: does the router have internet on its WAN side, and if not, which part is missing?
# POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh
#
# Router setup step 3. Checks: the WAN interface (up, its address, the gateway), whether WAN and LAN ranges clash
# (the reason for the router's own range), ping by address to Google (8.8.8.8) and Cloudflare (1.1.1.1) (some networks
# block Cloudflare at times, L58: one is enough), a name lookup through the router, and the router's clock (certificate
# checks fail while it is far off). Verdict:
#   ONLINE         an address beyond the gateway answers and names resolve;
#   NO NAMES       addresses answer, names do not (DNS): wait a minute, or check Podkop's DNS later;
#   NO INTERNET    WAN has an address but nothing beyond the gateway answers;
#   NO WAN ADDRESS the WAN side got no address: cable in WAN? the home router hands out addresses? (PPPoE: ask).
# v1.3: on the Wi-Fi uplink, "names answer, nothing connects" is a login page, not a line tied to another device.
# v1.2: --iface wan|wwan|auto: checks the Wi-Fi uplink of router/join-wifi.sh too (auto: the cable, else Wi-Fi).
# v1.1: a real HTTPS connection by address decides, not ping (the provider on unit 1's line ignored ping); names
#       answering while nothing connects is named: a line tied to another device (2026-12-06).
# Exit: 0 ONLINE, 1 otherwise, 2 not an OpenWrt system.
# no test of bash-isms: tested by tools/test/test-router-scripts.sh in an OpenWrt container.

[ -f /etc/openwrt_release ] || { echo "error: not an OpenWrt system"; exit 2; }
iface=auto
while [ $# -gt 0 ]; do
  case "$1" in
    --iface) iface="${2:-}"; shift 2 ;;
    *) echo "error: unknown option $1 (accepted: --iface wan|wwan|auto)"; exit 2 ;;
  esac
done
if [ "$iface" = auto ]; then   # the cable (wan) unless it has no address and a Wi-Fi uplink (wwan, router/join-wifi.sh) exists
  iface=wan
  ifstatus wan 2>/dev/null | grep -q '"address": "[0-9]' || { ifstatus wwan >/dev/null 2>&1 && iface=wwan; }
fi
echo "==== EVIDENCE ===="
echo "Script:     router/uplink.sh v1.3"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC (router clock)"

echo
echo "---- WAN side ----"
wan=$(ifstatus "$iface" 2>/dev/null)
up=$(echo "$wan" | grep -o '"up": [a-z]*' | head -n 1 | awk '{print $2}')
addr=$(echo "$wan" | sed -n 's/.*"address": "\([0-9.]*\)".*/\1/p' | head -n 1)
gw=$(echo "$wan" | sed -n 's/.*"nexthop": "\([0-9.]*\)".*/\1/p' | head -n 1)
dev=$(echo "$wan" | sed -n 's/.*"l3_device": "\([^"]*\)".*/\1/p' | head -n 1)
echo "  uplink: $iface ($( [ "$iface" = wwan ] && echo 'Wi-Fi, router/join-wifi.sh' || echo 'the WAN cable'))"
echo "  WAN interface: up=${up:-?}, device ${dev:-?}, address ${addr:-none}, gateway ${gw:-none}"
lan=$(uci -q get network.lan.ipaddr)
echo "  LAN address: ${lan:-?}"
lanpref=$(echo "${lan%%/*}" | cut -d. -f1-3); wanpref=$(echo "$addr" | cut -d. -f1-3)
[ -n "$addr" ] && [ "$lanpref" = "$wanpref" ] && echo "  WARNING: WAN and LAN are in the same range ($wanpref.x): move the LAN (router/set-lan.sh)"

echo
echo "---- Beyond the router ----"
pg=""; [ -n "$gw" ] && pg=$(ping -c 2 -W 3 "$gw" 2>/dev/null | grep -E 'packets transmitted' || true)
echo "  gateway ${gw:-?}: ${pg:-no answer}"
reach=0
for t in 8.8.8.8 1.1.1.1; do
  r=$(ping -c 3 -W 3 "$t" 2>/dev/null | grep -E 'packets transmitted' || true)
  echo "  ping $t: ${r:-no answer}  (many providers ignore ping: not decisive)"
  # a real connection: HTTPS by address (no DNS); the certificate is not the question here, reachability is
  if wget -q -T 6 --no-check-certificate -O /dev/null "https://$t/" 2>/dev/null; then echo "  HTTPS to $t: connects"; reach=1
  else echo "  HTTPS to $t: no connection"; fi
done
name=$(nslookup example.com 127.0.0.1 2>/dev/null | awk '/^Address/ && $NF !~ /#/ {print $NF}' | grep -E '^[0-9.]+$' | head -n 1)
echo "  name lookup through the router: ${name:-no answer}"
year=$(date +%Y)
echo "  router clock year: $year$([ "$year" -lt 2026 ] && echo '  (far off: certificate checks would fail; it syncs once online)')"

echo
echo "---- Verdict ----"
if [ -z "$addr" ]; then
  echo "  NO WAN ADDRESS: the $iface side got no address."
  [ "$iface" = wwan ] && echo "  Wi-Fi uplink: wrong password, a weak signal, or a login page network: router/join-wifi.sh --status."
  echo "  Check: the cable from the home router is in the socket marked WAN, and its other end in a LAN socket of the"
  echo "  home router (lights on at both ends). Unplug and plug it back. Still nothing: the home router may need a login"
  echo "  (PPPoE) or give no addresses on that socket: stop and ask. Or join a Wi-Fi instead (Router setup, step 3)."
  st="NO WAN ADDRESS"
elif [ "$reach" -eq 0 ] && [ -n "$name" ] && [ "$iface" = wwan ]; then
  echo "  LOGIN PAGE (likely): the Wi-Fi uplink has $addr and names resolve, but no connection gets out: a hotel or cafe"
  echo "  network that wants its login page first. Services -> Podkop -> Stop; on a device on WORK open any http:// address,"
  echo "  accept the page; then Podkop -> Start (router/join-wifi.sh header)."
  st="NO INTERNET (login page)"
elif [ "$reach" -eq 0 ] && [ -n "$name" ]; then
  echo "  LINE TIED TO ANOTHER DEVICE (likely): WAN has $addr and the provider answers name lookups, but no"
  echo "  connection gets out. Providers often let through only the device registered on the line (its hardware"
  echo "  address), e.g. the home router that works on this same cable."
  echo "  Fix: keep the home router on the provider's line and connect one of ITS LAN sockets to this router's WAN"
  echo "  socket (this router then gets a home-network address). Or ask the provider to register this router."
  st="NO INTERNET (line tied to another device)"
elif [ "$reach" -eq 0 ]; then
  echo "  NO INTERNET: WAN has $addr, but no connection gets out and names do not resolve."
  echo "  The home network itself may have no internet (check with a phone on it), or it blocks the router."
  st="NO INTERNET"
elif [ -z "$name" ]; then
  echo "  NO NAMES: addresses answer, but name lookups fail. Wait 1 minute and run this again."
  st="NO NAMES"
else
  echo "  ONLINE: WAN $addr via ${gw:-?}; the internet answers and names resolve. Next: step 4 (the router's Wi-Fi)."
  st="ONLINE"
fi
echo
echo "Status:     $st"
echo "==== END ===="
[ "$st" = ONLINE ]
