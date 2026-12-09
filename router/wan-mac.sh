#!/bin/sh
# wan-mac.sh v2.1 - the hardware address (MAC address) the router shows on its WAN socket: show it, set one, go back to
# the built-in one, or go back to one used before. POSIX sh, runs on the router. Part of the standard setup: --install
# keeps it on the router as the command "wan-mac" (router setup, step tools), so it works without the computer
# (ssh root@10.77.0.1, then "wan-mac --show"). From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --show
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --set AA:BB:CC:DD:EE:FF
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --factory
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --restore [N]
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --install
# A MAC address may be written any way: AA:BB:CC:DD:EE:FF, aa-bb-cc-dd-ee-ff, aabb.ccdd.eeff, AaBbCcDdEeFf (12 hex
# digits, any characters between them, any case); it is stored and shown as aa:bb:cc:dd:ee:ff. A multicast address (first byte odd)
# is refused: it cannot be a device's address.
# --set MAC:    the WAN shows MAC (the setting macaddr on the WAN device); the built-in address removes the setting.
# --factory:    the setting is removed: the WAN shows the built-in address (device tree / factory data, see --show).
# --restore [N]: back to an address from the history /etc/wan-mac.backup: without N the newest one that differs from
#               the address in use; with N the line N of --show (1 = newest).
# History: before every change the address in use is added to /etc/wan-mac.backup (one line: address, time, what
#               came next) unless it is there already; the file keeps the newest 10 lines; lines it cannot read are
#               dropped at the next write (older formats).
# --show:       the address in use, the setting, the built-in address (the WAN device's node in the device tree holds it
#               (mac-address) or points (nvmem-cells) to a cell of the factory data: offset, length, plus the cell's
#               index, OpenWrt's mac-base), the history numbered, whether installed. Read-only.
# --install:    copies this script to /usr/bin/wan-mac and lists it and the history in /etc/sysupgrade.conf, so a
#               settings backup (System -> Backup -> Generate archive) and a firmware upgrade keep both. Run again: same.
# Every change can be run again: what is already in place is left as it is, without a network reload (UNCHANGED).
# --set without a MAC address, typed on the router: the MAC address is asked until it is valid.
# Why: the provider's line may let through only one registered device's WAN MAC address (L62): borrowing it proves that in
# one try. Only one device with a given MAC address on one line at a time (two clash: docs/SPEED.md). Changes refuse
# while the settings storage is not ready (L61) or LuCI holds unapplied network changes; a change reloads the network
# (a connection through the router may drop for a few seconds). (WAN_MAC_ROOT: a fake root for the tests.)
# v2.1: any separators (%, _, ...; 2026-12-09 on BERYL-150F v2.0 refused an address written like 0:200%00_00-00.a5).
# v2.0: --factory, --restore N, a history of addresses in use instead of one backup, any written form (user, 2026-12-09:
#       BERYL-7C95's backup from 2026-12-06 was in another format, and --restore v1.2 would have refused it).
# v1.3: --show reads the built-in address. Exit: 0 done, 1 refused, 2 wrong usage.
BACKUP=/etc/wan-mac.backup
BIN=/usr/bin/wan-mac
SUPG=/etc/sysupgrade.conf
OWN="the built-in address"
MAXLINES=10
mode=""; mac=""; pick=""
while [ $# -gt 0 ]; do
  case "$1" in
    --show|--factory|--install) mode="${1#--}"; shift ;;
    --restore) mode=restore; shift; case "${1:-}" in [0-9]*) pick="$1"; shift ;; esac ;;
    --set) mode="set"; mac="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    -h|--help) sed -n '2,36p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --show, --set <MAC address>, --factory, --restore [N], --install)"; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "error: --show, --set <MAC address>, --factory, --restore [N] or --install is required"; exit 2; }
canon() {   # any written form -> aa:bb:cc:dd:ee:ff, or nothing when it is not 12 hex digits
  c=$(printf '%s' "$1" | sed 's/[^0-9A-Za-z]//g' | tr 'A-F' 'a-f')   # every separator out; letters other than a-f stay and fail
  echo "$c" | grep -Eq '^[0-9a-f]{12}$' || return 1
  echo "$c" | sed 's/../&:/g; s/:$//'
}
unicast() { [ $((0x$(echo "$1" | cut -c2) & 1)) -eq 0 ]; }   # the lowest bit of the first byte: 1 = multicast
if [ "$mode" = set ] && [ -z "$mac" ] && [ -t 0 ]; then   # typed on the router: asked until valid (a MAC address is no secret)
  while :; do
    printf 'MAC address to show on the WAN socket (any form, e.g. AA:BB:CC:DD:EE:FF; empty = stop): '
    read -r mac || exit 2; [ -n "$mac" ] || exit 2
    c=$(canon "$mac") && unicast "$c" && break
    echo "  not a device MAC address (12 hex digits, first byte even); again"
  done
fi
if [ "$mode" = set ]; then
  c=$(canon "$mac") || { echo "error: --set needs a MAC address: 12 hex digits in any form, e.g. AA:BB:CC:DD:EE:FF"; exit 2; }
  unicast "$c" || { echo "error: $c is a multicast address (first byte odd): not a device's address"; exit 2; }
  mac="$c"
fi
echo "==== EVIDENCE ===="
echo "Script:     router/wan-mac.sh v2.1"
echo "Parameters: --$mode${mac:+ $mac}${pick:+ $pick}"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
R="${WAN_MAC_ROOT:-}"
hexb() { hexdump -v -e '1/1 "%02x"' "$@" 2>/dev/null; }   # bytes -> hex digits (OpenWrt's busybox has no od)
macfmt() { echo "$1" | sed 's/../&:/g; s/:$//'; }
builtin_mac() {   # the WAN device's built-in address from the device tree / factory data -> sets BUILTIN and HOW; changes nothing
  BUILTIN=""; HOW=""
  node="$R/sys/class/net/$dev/of_node"
  if [ -f "$node/mac-address" ]; then BUILTIN=$(macfmt "$(hexb "$node/mac-address")"); HOW="device tree"; return; fi
  if [ -f "$node/nvmem-cells" ]; then
    ph=$(hexb -n 4 "$node/nvmem-cells"); idx=$(hexb -s 4 -n 4 "$node/nvmem-cells"); idx=$((0x${idx:-0}))
    # shellcheck disable=SC2044  # device-tree paths have no spaces
    for cell in $(find "$R/proc/device-tree/" -name phandle 2>/dev/null); do
      [ "$(hexb "$cell")" = "$ph" ] || continue
      cell=$(dirname "$cell"); reg=$(hexb "$cell/reg"); off=$((0x${reg%????????})); len=$((0x${reg#????????}))
      part=$(cd "$cell/.." 2>/dev/null && pwd -P); [ "$(basename "$part")" = nvmem-layout ] && part=$(dirname "$part")
      for d in "$R"/sys/bus/nvmem/devices/*; do
        [ "$(cd "$d/of_node" 2>/dev/null && pwd -P)" = "$part" ] || continue
        raw=$(dd if="$d/nvmem" bs=1 skip="$off" count="$len" 2>/dev/null | hexb)
        [ "${#raw}" = 12 ] || continue
        v=$(printf '%012x' $((0x$raw + idx)))
        BUILTIN=$(macfmt "$v"); HOW="factory data"; HOWX=" (factory offset 0x$(printf '%x' "$off"), +$idx)"; return
      done
    done
  fi
}
dev=$(uci -q get network.wan.device); [ -n "$dev" ] || dev=eth0
sect=$(uci -q show network | sed -n "s/^network\.\([^.=]*\)\.name='$dev'$/\1/p" | head -n 1)
now=$(canon "$(cat "$R/sys/class/net/$dev/address" 2>/dev/null)")
set_mac=""; [ -n "$sect" ] && set_mac=$(canon "$(uci -q get "network.$sect.macaddr")")   # LuCI may keep capitals
HOWX=""; builtin_mac
hist() { [ -f "$BACKUP" ] && while read -r a rest; do c=$(canon "$a") && echo "$c $rest"; done < "$BACKUP"; }   # readable lines, oldest first
newest_first() { hist | awk '{l[NR] = $0} END {for (i = NR; i >= 1; i--) print l[i]}'; }
echo "WAN device $dev: address in use ${now:-?}; $( [ -n "$set_mac" ] && echo "set to $set_mac" || echo "no setting ($OWN)")"
if [ -n "$BUILTIN" ]; then echo "Built-in address ($HOW): $BUILTIN$HOWX"
else echo "Built-in address: not readable here (no mac-address or factory cell for $dev in the device tree)"; fi
if [ -s "$BACKUP" ]; then
  echo "History $BACKUP (newest first):"; newest_first | awk '{printf "  %d. %s\n", NR, $0}'
  bad=$(( $(grep -c . "$BACKUP") - $(hist | grep -c .) )); [ "$bad" -gt 0 ] && echo "  ($bad line(s) in another format: ignored, dropped at the next change)"
else echo "History $BACKUP: none"; fi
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
  end "INSTALLED: on the router run  wan-mac --show | --set <MAC address> | --factory | --restore [N]" 0
fi

case "$mode" in
  set) target="$mac" ;;
  factory) target="${BUILTIN:-builtin}" ;;
  restore)
    if [ -n "$pick" ]; then target=$(newest_first | sed -n "${pick}p" | cut -d' ' -f1)
      [ -n "$target" ] || end "REFUSED: no line $pick in the history (--show lists them)" 1
    else target=$(newest_first | awk -v n="$now" '$1 != n {print $1; exit}')
      [ -n "$target" ] || end "REFUSED: the history holds no address other than the one in use; --factory goes back to $OWN" 1
    fi ;;
esac
# the target as a setting: the built-in address (or --factory) means no setting at all
want="$target"; { [ "$target" = builtin ] || [ "$target" = "$BUILTIN" ]; } && want=""
if [ "$want" = "$set_mac" ]; then end "UNCHANGED: the WAN already shows ${want:-$OWN}" 0; fi
# history: the address in use, unless it is there already; the newest MAXLINES readable lines are kept
if [ -n "$now" ] && ! hist | cut -d' ' -f1 | grep -qx "$now"; then
  if ! { { hist; echo "$now $(date -u +%Y-%m-%dT%H:%M:%SZ) in use before --$mode"; } | tail -n "$MAXLINES" > "$BACKUP.new" && mv "$BACKUP.new" "$BACKUP"; }; then
    end "FAILED: could not write $BACKUP" 1
  fi
  echo "Recorded in $BACKUP: $now (the address in use)"
elif [ -f "$BACKUP" ]; then hist | tail -n "$MAXLINES" > "$BACKUP.new" && mv "$BACKUP.new" "$BACKUP"; fi   # drops unreadable lines
if [ -n "$want" ]; then
  if [ -z "$sect" ]; then sect=wan_dev; uci set "network.$sect=device"; uci set "network.$sect.name=$dev"; fi
  uci set "network.$sect.macaddr=$want"
elif [ -n "$sect" ]; then uci -q delete "network.$sect.macaddr"; fi
uci commit network && sync
/etc/init.d/network reload 2>/dev/null
sleep 5
echo "WAN device $dev now: $(cat "$R/sys/class/net/$dev/address" 2>/dev/null || echo '?')"
echo "Next: wait 30 seconds, then  bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh"
case "$mode" in
  set) end "SET: the WAN shows ${want:-$OWN} (only one device with it on the line)" 0 ;;
  factory) end "FACTORY: the WAN shows $OWN${BUILTIN:+ ($BUILTIN)}" 0 ;;
  restore) end "RESTORED: the WAN shows ${want:-$OWN${BUILTIN:+ ($BUILTIN)}}" 0 ;;
esac
