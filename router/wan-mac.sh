#!/bin/sh
# wan-mac.sh v1.0 - the hardware (MAC) address the router shows on its WAN socket: show it, borrow another device's,
# or go back to its own. POSIX sh, runs on the router. From the Mac:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --show
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --clone AA:BB:CC:DD:EE:FF
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --restore
# Why: on the provider's line itself BERYL got an address and name lookups but no traffic, while the home router works
# there (L62): providers often let through only the registered device's WAN MAC. Borrowing that MAC (from the home
# router's status page, TPLINK-2195: http://192.168.0.1 -> Status -> WAN -> MAC Address) proves it in one try; the lasting fix is asking the provider to
# register BERYL's own (docs/SPEED.md, "BERYL on the provider's line"). Only one of the two devices on the line at a
# time. --clone / --restore change the WAN device's macaddr, reload the network, and refuse while the settings storage
# is not ready (L61). Exit: 0 done, 1 refused, 2 wrong usage.

mode=""; mac=""
while [ $# -gt 0 ]; do
  case "$1" in
    --show) mode=show; shift ;;
    --restore) mode=restore; shift ;;
    --clone) mode=clone; mac=$(echo "${2:-}" | tr 'ABCDEF' 'abcdef'); shift 2 ;;
    *) echo "error: unknown option $1 (accepted: --show, --clone MAC, --restore)"; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "error: --show, --clone MAC or --restore is required"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/wan-mac.sh v1.0"
echo "Parameters: --$mode${mac:+ $mac}"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
dev=$(uci -q get network.wan.device); [ -n "$dev" ] || dev=eth0
sect=$(uci -q show network | sed -n "s/^network\.\([^.=]*\)\.name='$dev'$/\1/p" | head -n 1)
now=$(cat "/sys/class/net/$dev/address" 2>/dev/null)
set_mac=""; [ -n "$sect" ] && set_mac=$(uci -q get "network.$sect.macaddr")
echo "WAN device $dev: address in use ${now:-?}; $( [ -n "$set_mac" ] && echo "borrowed (set to $set_mac)" || echo 'its own')"
[ "$mode" = show ] && end "SHOWN" 0
st=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
[ "$st" = 2 ] || end "REFUSED: the settings storage is not marked ready (router/state.sh)" 1
if [ "$mode" = clone ]; then
  echo "$mac" | grep -Eq '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' || { echo "error: --clone needs a MAC like AA:BB:CC:DD:EE:FF"; exit 2; }
  if [ -z "$sect" ]; then sect=wan_dev; uci set "network.$sect=device"; uci set "network.$sect.name=$dev"; fi
  uci set "network.$sect.macaddr=$mac"
else
  [ -n "$sect" ] && uci -q delete "network.$sect.macaddr"
fi
uci commit network && sync
/etc/init.d/network reload 2>/dev/null
sleep 5
echo "WAN device $dev now: $(cat "/sys/class/net/$dev/address" 2>/dev/null || echo '?')"
echo "Next: wait 30 seconds, then  bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh"
[ "$mode" = clone ] && end "CLONED: the WAN shows $mac (only one device with it on the line)" 0
end "RESTORED: the WAN shows the router's own address again" 0
