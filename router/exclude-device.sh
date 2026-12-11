#!/bin/sh
# exclude-device.sh v1.0 - a whole device past the VPN (plan R5): the work laptop's traffic always direct, so the
# employer always sees where the user is (CLAUDE.md, gate 0.1). POSIX sh, not bash: it runs on the router. From the Mac:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/exclude-device.sh -- --show
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/exclude-device.sh -- --add --mac AA:BB:CC:DD:EE:FF --ip 10.77.0.50 --name worklaptop
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/exclude-device.sh -- --remove --mac AA:BB:CC:DD:EE:FF
# --show    read-only: the devices on the router now (address server leases: address, MAC, name), the reservations this
#           script made, and Podkop's excluded addresses.
# --add     reserves the address for that MAC on the address server (a dhcp "host" entry named vpnx_NAME) and adds the
#           address to Podkop's settings.routing_excluded_ips: Podkop 0.7.24 then sends everything from it direct (its
#           first route rule, before the lists). The device gets the address at its next connection (reconnect it).
#           Refuses: storage not ready, unsaved changes, an address outside the LAN or the router's own, an address
#           reserved for another device. Running it again changes nothing.
# --remove  the reservation(s) this script made for that MAC and their addresses from Podkop's list.
# Podkop is restarted only when something changed, not while the MODE switch pauses the VPN.
# Exit: 0 shown / added / removed / unchanged, 1 refused or failed, 2 wrong usage or Podkop not installed.

action=""; mac=""; ip=""; name="device"
while [ $# -gt 0 ]; do
  case "$1" in
    --show) action=show ;; --add) action=add ;; --remove) action=remove ;;
    --mac) shift; mac="${1:-}" ;; --ip) shift; ip="${1:-}" ;; --name) shift; name="${1:-}" ;;
    *) echo "error: unknown option '$1' (accepted: --show, --add, --remove, --mac, --ip, --name)"; exit 2 ;;
  esac
  shift
done
[ -n "$action" ] || { echo "error: give --show, --add or --remove"; exit 2; }
[ -x /usr/bin/podkop ] || { echo "error: Podkop is not installed"; exit 2; }
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
echo "==== EVIDENCE ===="
echo "Script:     router/exclude-device.sh v1.0 ($action)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"

# a MAC in any written form -> aa:bb:cc:dd:ee:ff, or empty
normmac() { printf '%s' "$1" | tr 'A-F' 'a-f' | tr -d ':.-' | sed -n 's/^\([0-9a-f]\{2\}\)\([0-9a-f]\{2\}\)\([0-9a-f]\{2\}\)\([0-9a-f]\{2\}\)\([0-9a-f]\{2\}\)\([0-9a-f]\{2\}\)$/\1:\2:\3:\4:\5:\6/p'; }
ours() { uci -q show dhcp | sed -n "s/^dhcp\.\(vpnx_[a-z0-9_]*\)=host$/\1/p"; }
excluded() { uci -q get podkop.settings.routing_excluded_ips; }

show() {
  echo; echo "---- Devices on the router now (address, MAC, name) ----"
  if [ -s /tmp/dhcp.leases ]; then awk '{print "  " $3 "  " $2 "  " $4}' /tmp/dhcp.leases; else echo "  none"; fi
  echo; echo "---- Reservations made by this script ----"
  n=0; for s in $(ours); do n=1; echo "  $s: $(uci -q get "dhcp.$s.ip")  $(uci -q get "dhcp.$s.mac")"; done; [ "$n" = 1 ] || echo "  none"
  echo; echo "---- Podkop: addresses that always go direct ----"
  e=$(excluded); if [ -n "$e" ]; then for a in $e; do echo "  EXCLUDED $a"; done; else echo "  none"; fi
}
restart_podkop() {
  if [ -f /etc/mode-switch.paused ]; then echo "  the VPN is paused by the MODE switch: Podkop not restarted; this applies on resume"
  else /etc/init.d/podkop restart > /dev/null 2>&1 || end "FAILED (Podkop did not restart)" 1; echo "  Podkop restarted"; fi
}

if [ "$action" = show ]; then show; end SHOWN 0; fi

m=$(normmac "$mac"); [ -n "$m" ] || { echo "error: --mac '$mac' is not a MAC address (aa:bb:cc:dd:ee:ff, any separators)"; exit 2; }
state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
[ "$state" = 2 ] || { echo "  the settings storage is not ready (state $state): a change now would be lost"; end "REFUSED (storage not ready)" 1; }
for c in dhcp podkop; do [ -z "$(uci changes "$c" 2>/dev/null)" ] || { echo "  $c has unsaved changes: revert them first (uci revert $c)"; end "REFUSED (unsaved changes in $c)" 1; }; done

if [ "$action" = remove ]; then
  removed=""
  for s in $(ours); do
    [ "$(normmac "$(uci -q get "dhcp.$s.mac")")" = "$m" ] || continue
    a=$(uci -q get "dhcp.$s.ip"); uci delete "dhcp.$s"; removed="$removed $s"
    [ -n "$a" ] && uci -q del_list podkop.settings.routing_excluded_ips="$a"
  done
  [ -n "$removed" ] || { show; end "UNCHANGED (no reservation of this script for that MAC)" 0; }
  uci commit dhcp && uci commit podkop || end "FAILED (uci commit)" 1
  sync; /etc/init.d/dnsmasq reload > /dev/null 2>&1; restart_podkop
  show; end "REMOVED:$removed" 0
fi

# --add
case "$name" in ""|*[!a-z0-9_]*) echo "error: --name '$name': lower-case letters, digits and _ only"; exit 2 ;; esac
echo "$ip" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || { echo "error: --ip '$ip' is not an IPv4 address"; exit 2; }
lan=$(uci -q get network.lan.ipaddr | sed 's|/.*||')
[ "${ip%.*}" = "${lan%.*}" ] || { echo "  $ip is not in the router's LAN ($lan/24)"; end "REFUSED (address outside the LAN)" 1; }
[ "$ip" != "$lan" ] || { echo "  $ip is the router's own address"; end "REFUSED (the router's address)" 1; }
sec="vpnx_$name"; changed=""
for s in $(uci -q show dhcp | sed -n 's/^dhcp\.\([^.=]*\)=host$/\1/p'); do   # every reservation, ours or not
  [ "$(uci -q get "dhcp.$s.ip")" = "$ip" ] || continue
  [ "$(normmac "$(uci -q get "dhcp.$s.mac")")" = "$m" ] && continue
  echo "  $ip is reserved for another device ($s)"; end "REFUSED (address taken)" 1
done
if [ "$(uci -q get "dhcp.$sec")" != host ]; then uci set "dhcp.$sec=host"; changed="$changed reservation"; fi
[ "$(normmac "$(uci -q get "dhcp.$sec.mac")")" = "$m" ] || { uci set "dhcp.$sec.mac=$m"; changed="${changed:- reservation}"; }
[ "$(uci -q get "dhcp.$sec.ip")" = "$ip" ] || { uci set "dhcp.$sec.ip=$ip"; changed="${changed:- reservation}"; }
[ "$(uci -q get "dhcp.$sec.name")" = "$name" ] || uci set "dhcp.$sec.name=$name"
case " $(excluded) " in *" $ip "*) ;; *) uci add_list podkop.settings.routing_excluded_ips="$ip"; changed="$changed exclusion" ;; esac
if [ -z "$changed" ] && [ -z "$(uci changes dhcp)" ]; then uci revert dhcp 2>/dev/null; show; end "UNCHANGED (already reserved and excluded)" 0; fi
uci commit dhcp && uci commit podkop || end "FAILED (uci commit)" 1
sync; /etc/init.d/dnsmasq reload > /dev/null 2>&1
echo "  changed:$changed"; restart_podkop
echo "  the device gets $ip at its next connection: switch its Wi-Fi off and on (or replug its cable)"
show; end "ADDED: $ip always direct" 0
