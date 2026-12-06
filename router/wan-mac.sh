#!/bin/sh
# wan-mac.sh v1.2 - the hardware address (MAC address) the router shows on its WAN socket: show it, set another device's, or
# put the earlier one back. POSIX sh, runs on the router. Part of the standard setup: --install keeps it on the router
# as the command "wan-mac" (router setup, step tools), so it works without the computer (ssh root@10.77.0.1, then
# "wan-mac --show"). From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --install
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --show
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --set AA:BB:CC:DD:EE:FF
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --restore
# --set MAC address:  the WAN device's macaddr becomes MAC address (AA:BB:.. or AA-BB-.., any case). Before the first --set the setting
#             in force is saved in the backup file /etc/wan-mac.backup (the earlier macaddr, empty = the router's own,
#             the address then in use, the time); a further --set keeps that backup, so --restore always goes back to
#             the state before borrowing.
# --restore:  puts back the backup's macaddr (empty: the router's own) and removes the backup; without a backup:
#             the router's own.
# Every action can be run again: what is already in place is left as it is, without a network reload (UNCHANGED).
# --set without a MAC address, typed on the router: the MAC address is asked until it is valid.
# --install:  copies this script to /usr/bin/wan-mac and lists it and the backup file in /etc/sysupgrade.conf, so a
#             settings backup (System -> Backup -> Generate archive) and a firmware upgrade keep both. Run again: same.
# --show:     the address in use, the setting, the backup, whether installed. Read-only.
# Why: the provider's line may let through only one registered device's WAN MAC address (L62): borrowing it proves that in
# one try. Only one device with a given MAC address on one line at a time (two clash: docs/SPEED.md). --set, --restore and
# --install change settings and refuse while the settings storage is not ready (L61); --set and --restore reload
# the network (a connection through the router may drop for a few seconds). Exit: 0 done, 1 refused, 2 wrong usage.

BACKUP=/etc/wan-mac.backup
BIN=/usr/bin/wan-mac
SUPG=/etc/sysupgrade.conf
OWN="the router's own"
mode=""; mac=""
while [ $# -gt 0 ]; do
  case "$1" in
    --show|--restore|--install) mode="${1#--}"; shift ;;
    --set) mode="set"; mac=$(echo "${2:-}" | tr -d ' ' | tr 'ABCDEF-' 'abcdef:'); shift; [ $# -gt 0 ] && shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --show, --set <MAC address>, --restore, --install)"; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "error: --show, --set <MAC address>, --restore or --install is required"; exit 2; }
valid() { echo "$1" | grep -Eq '^([0-9a-f]{2}:){5}[0-9a-f]{2}$'; }
if [ "$mode" = set ] && [ -z "$mac" ] && [ -t 0 ]; then   # typed on the router: asked until valid (a MAC address is no secret)
  while ! valid "$mac"; do
    printf 'MAC address to show on the WAN socket (AA:BB:CC:DD:EE:FF or AA-BB-CC-DD-EE-FF; empty = stop): '
    read -r mac || exit 2; [ -n "$mac" ] || exit 2
    mac=$(echo "$mac" | tr -d ' ' | tr 'ABCDEF-' 'abcdef:')
    valid "$mac" || echo "  not a MAC address (six pairs of 0-9 / A-F); again"
  done
fi
if [ "$mode" = set ] && ! valid "$mac"; then
  echo "error: --set needs a MAC address like AA:BB:CC:DD:EE:FF or AA-BB-CC-DD-EE-FF"; exit 2
fi
echo "==== EVIDENCE ===="
echo "Script:     router/wan-mac.sh v1.2"
echo "Parameters: --$mode${mac:+ $mac}"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
dev=$(uci -q get network.wan.device); [ -n "$dev" ] || dev=eth0
sect=$(uci -q show network | sed -n "s/^network\.\([^.=]*\)\.name='$dev'$/\1/p" | head -n 1)
now=$(cat "/sys/class/net/$dev/address" 2>/dev/null)
set_mac=""; [ -n "$sect" ] && set_mac=$(uci -q get "network.$sect.macaddr" | tr 'A-F-' 'a-f:')   # LuCI may keep capitals
bk_get() {   # KEY -> its value in the backup; fails unless the key is there exactly once
  [ "$(grep -c "^$1=" "$BACKUP" 2>/dev/null)" = 1 ] || return 1
  sed -n "s/^$1=//p" "$BACKUP"
}
echo "WAN device $dev: address in use ${now:-?}; $( [ -n "$set_mac" ] && echo "set to $set_mac" || echo "$OWN")"
if [ -f "$BACKUP" ]; then p=$(bk_get previous_macaddr) || p="?"; echo "Backup $BACKUP: before borrowing ${p:-$OWN} (saved $(bk_get saved || echo '?'))"
else echo "Backup $BACKUP: none (nothing borrowed)"; fi
echo "Installed as $BIN: $([ -x "$BIN" ] && echo yes || echo no)"
[ "$mode" = show ] && end "SHOWN" 0
st=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
[ "$st" = 2 ] || end "REFUSED: the settings storage is not marked ready (router/state.sh)" 1
[ "$mode" = install ] || [ -z "$(uci changes network 2>/dev/null)" ] || end "REFUSED: unapplied changes in network (a LuCI page saved without Save & Apply): apply or revert them there first" 1

if [ "$mode" = install ]; then
  if [ "$(readlink -f "$0" 2>/dev/null)" != "$BIN" ] && ! cmp -s "$0" "$BIN"; then   # replaced, never rewritten in place
    if ! { cp "$0" "$BIN.new" && chmod 755 "$BIN.new" && mv "$BIN.new" "$BIN"; }; then end "FAILED: could not write $BIN" 1; fi
  fi
  touch "$SUPG"
  for f in "$BIN" "$BACKUP"; do grep -qx "$f" "$SUPG" || echo "$f" >> "$SUPG"; done
  sync
  echo "Kept in settings backups and upgrades ($SUPG): $BIN, $BACKUP"
  end "INSTALLED: on the router run  wan-mac --show | --set <MAC address> | --restore" 0
fi

if [ "$mode" = set ]; then
  [ "$set_mac" = "$mac" ] && end "UNCHANGED: the WAN is already set to $mac" 0
  if [ -f "$BACKUP" ]; then echo "A backup exists: kept (--restore goes back to the state before the first borrowing)"
  else
    if ! { printf '# wan-mac backup: the WAN MAC address setting before borrowing; wan-mac --restore puts it back\nprevious_macaddr=%s\nprevious_in_use=%s\nsaved=%s\n' \
      "$set_mac" "$now" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$BACKUP.new" && mv "$BACKUP.new" "$BACKUP"; }; then end "FAILED: could not write $BACKUP" 1; fi
    echo "Saved the setting in force to $BACKUP"
  fi
  if [ -z "$sect" ]; then sect=wan_dev; uci set "network.$sect=device"; uci set "network.$sect.name=$dev"; fi
  uci set "network.$sect.macaddr=$mac"
  target="$mac"
else   # restore
  target=""
  if [ -f "$BACKUP" ]; then target=$(bk_get previous_macaddr) || end "REFUSED: $BACKUP is damaged (previous_macaddr= missing or twice); fix or remove it" 1
    target=$(echo "$target" | tr 'A-F-' 'a-f:')
    echo "$target" | grep -Eq '^(([0-9a-f]{2}:){5}[0-9a-f]{2})?$' || end "REFUSED: $BACKUP holds no MAC address: '$target'" 1
  else echo "No backup: back to the router's own address"; fi
  if [ -n "$target" ]; then
    if [ -z "$sect" ]; then sect=wan_dev; uci set "network.$sect=device"; uci set "network.$sect.name=$dev"; fi
    uci set "network.$sect.macaddr=$target"
  elif [ -n "$sect" ]; then uci -q delete "network.$sect.macaddr"; fi
fi
if [ -z "$(uci changes network)" ]; then   # nothing differs: no commit, no reload (uci records no change for an equal value)
  [ "$mode" = restore ] && rm -f "$BACKUP" && sync
  end "UNCHANGED: the WAN already shows ${target:-$OWN address}" 0
fi
uci commit network && sync
/etc/init.d/network reload 2>/dev/null
[ "$mode" = restore ] && rm -f "$BACKUP" && sync
sleep 5
echo "WAN device $dev now: $(cat "/sys/class/net/$dev/address" 2>/dev/null || echo '?')"
echo "Next: wait 30 seconds, then  bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh"
[ "$mode" = set ] && end "SET: the WAN shows $mac (only one device with it on the line)" 0
end "RESTORED: the WAN shows ${target:-$OWN address} again" 0
