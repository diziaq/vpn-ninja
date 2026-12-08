#!/bin/sh
# button-probe.sh v1.1 - does this router's MODE switch reach the system? Read-only: it changes nothing, so it is safe
# on a working router. POSIX sh, runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/button-probe.sh
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/button-probe.sh -- --watch 30
# Why: on BERYL-7C95 (2026-12-08) router/mode-switch.sh never saw a position, while on BERYL-150F it did (same model,
# same OpenWrt). This tells the cases apart:
#   description: the board name; the switch as the device tree describes it (gpio-keys nodes: label, linux,code,
#                linux,input-type: OpenWrt's MT3000 description has "mode", code 256 = BTN_0, type 5 = switch);
#                the button driver (gpio_button_hotplug) loaded; the handlers in /etc/rc.button.
#   watch:       --watch seconds (default 20) while you flip the switch away and back, twice: the pin's level
#                (/sys/kernel/debug/gpio), the interrupt counts of the key lines (/proc/interrupts), and the events
#                a handler leaves (mode-switch's /tmp/mode-switch.last and its log lines) before and after.
# Verdict:
#   EVENTS ARRIVE           an event reached a handler: mode-switch.sh can work (learn it again: --install, flip, --show);
#   PIN CHANGES, NO EVENT   the pin moved but no handler ran: the driver or the handler file (/etc/rc.button/BTN_0);
#   NOTHING CHANGED         neither the pin nor an event: the switch was not flipped, or it is not wired to that pin;
#   NOT DESCRIBED           the device tree has no switch (type 5) or no key with code 256: this unit's description
#                           (the board name above) lacks it, so no script can use it.
# v1.1: follows /proc/device-tree (a link on OpenWrt); v1.0 found no keys at all and said NOT DESCRIBED (BERYL-7C95).
# For tests only: BUTTON_PROBE_ROOT puts every path under a fake root.
# Exit: 0 EVENTS ARRIVE or PIN CHANGES, NO EVENT, 1 NOTHING CHANGED or NOT DESCRIBED, 2 wrong usage.

watch=20
while [ $# -gt 0 ]; do
  case "$1" in
    --watch) watch="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --watch SECONDS)"; exit 2 ;;
  esac
done
case "$watch" in ''|*[!0-9]*) echo "error: --watch needs a number of seconds (e.g. 20)"; exit 2 ;; esac
R="${BUTTON_PROBE_ROOT:-}"
DT="$R/proc/device-tree"
GPIO="$R/sys/kernel/debug/gpio"
LAST=/tmp/mode-switch.last
echo "==== EVIDENCE ===="
echo "Script:     router/button-probe.sh v1.1"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC (router clock)"
echo "Parameters: --watch $watch"

be32() {   # a 4-byte big-endian device-tree cell -> a number (hexdump: OpenWrt's busybox has no od)
  hexdump -v -e '1/1 "%u "' "$1" 2>/dev/null | awk '{for (i = 1; i <= NF; i++) v = v * 256 + $i} END {if (NR) print v}'
}
str() { tr -d '\000' < "$1" 2>/dev/null; }

echo; echo "---- This router ----"
echo "  board: $(cat "$R/tmp/sysinfo/board_name" 2>/dev/null || echo '?')  model: $(cat "$R/tmp/sysinfo/model" 2>/dev/null || echo '?')"
[ -z "$R" ] && echo "  system: $(. /etc/openwrt_release 2>/dev/null; echo "${DISTRIB_DESCRIPTION:-?}")"
if [ -d "$R/sys/module/gpio_button_hotplug" ]; then echo "  button driver (gpio_button_hotplug): loaded"; else echo "  button driver (gpio_button_hotplug): NOT loaded"; fi
echo "  handlers in /etc/rc.button: $(ls "$R/etc/rc.button" 2>/dev/null | tr '\n' ' ')"

echo; echo "---- The keys in the device tree ----"
switch=""; keys=0
# shellcheck disable=SC2044  # device-tree paths have no spaces
for c in $(find "$DT/" -name compatible 2>/dev/null); do   # "$DT/": /proc/device-tree is a link; follow it
  tr -d '\000' < "$c" 2>/dev/null | grep -q gpio-keys || continue   # gpio-keys or gpio-keys-polled
  d=$(dirname "$c")
  for k in "$d"/*/; do
    [ -f "$k/linux,code" ] || continue
    keys=$((keys + 1))
    name=$(str "$k/label"); [ -n "$name" ] || name=$(basename "$k")
    code=$(be32 "$k/linux,code"); type=$(be32 "$k/linux,input-type"); type=${type:-1}
    what="key"; [ "$type" = 5 ] && what="switch"; extra=""; [ "$code" = 256 ] && extra=" (BTN_0)"
    echo "  $name: code $code$extra, type $type ($what)  [$(echo "$k" | sed "s|^$DT/*|/|; s|/$||")]"
    [ "$type" = 5 ] && switch="$name"; [ "$code" = 256 ] && [ -z "$switch" ] && switch="$name"
  done
done
[ "$keys" -eq 0 ] && echo "  no gpio-keys nodes found under /proc/device-tree"

pin() { [ -n "$switch" ] && grep -F "|$switch " "$GPIO" 2>/dev/null | awk '{for (i = 1; i <= NF; i++) if ($i == "hi" || $i == "lo") {print $i; exit}}'; }
irq() { grep -i -e "$switch" -e gpio-keys -e button /proc/interrupts 2>/dev/null | awk '{s = 0; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) s += $i; t += s} END {print t + 0}'; }
evlines() { logread 2>/dev/null | grep -c -e 'mode-switch' -e 'BTN_0'; }

if [ -z "$switch" ]; then
  echo; echo "---- Verdict ----"
  echo "  NOT DESCRIBED: the device tree has no switch (type 5) and no key with code 256 (BTN_0). This unit's"
  echo "  description (board above) lacks the MODE switch, so router/mode-switch.sh cannot use it."
  echo; echo "Status:     NOT DESCRIBED"; echo "==== END ===="; exit 1
fi

p0=$(pin); i0=$(irq); e0=$(evlines); l0=$(cat "$LAST" 2>/dev/null)
echo; echo "---- Watch ($watch s) ----"
echo "  before: pin ${p0:-not readable (no /sys/kernel/debug)}, key interrupts $i0, handler log lines $e0, last position ${l0:-none}"
echo "  NOW flip the switch away and back, twice, within $watch seconds."
seen=""; n=0
while [ "$n" -lt "$watch" ]; do
  sleep 1; n=$((n + 1)); p=$(pin)
  [ -n "$p" ] && [ "$p" != "$p0" ] && case " $seen " in *" $p "*) ;; *) seen="$seen $p" ;; esac
done
p1=$(pin); i1=$(irq); e1=$(evlines); l1=$(cat "$LAST" 2>/dev/null)
echo "  after:  pin ${p1:-not readable}, key interrupts $i1, handler log lines $e1, last position ${l1:-none}"
[ -n "$seen" ] && echo "  the pin showed:$seen during the window"

echo; echo "---- Verdict ----"
if [ "$e1" -gt "$e0" ] || [ "$l1" != "$l0" ]; then
  echo "  EVENTS ARRIVE: a switch event reached the handler. router/mode-switch.sh can work: --show, flip, --show."
  v="EVENTS ARRIVE"; rc=0
elif [ -n "$seen" ] || { [ -n "$p0" ] && [ "$p1" != "$p0" ]; } || [ "$i1" -gt "$i0" ]; then
  echo "  PIN CHANGES, NO EVENT: the switch moves the pin, but no handler ran. Check that the driver is loaded (above)"
  echo "  and that /etc/rc.button/BTN_0 exists (router/mode-switch.sh --install)."
  v="PIN CHANGES, NO EVENT"; rc=0
else
  echo "  NOTHING CHANGED: neither the pin nor an event moved. Flip it again during the window (--watch 30); still"
  echo "  nothing: the switch on this unit is not wired to the pin its description names."
  v="NOTHING CHANGED"; rc=1
fi
echo; echo "Status:     $v"; echo "==== END ===="
exit "$rc"
