#!/bin/sh
# state.sh v1.0 - read-only state of an OpenWrt router: is it safe to change settings, and did they stick?
# POSIX sh, not bash: it runs on the router (OpenWrt has no bash). Run it from the computer with
#   bash mac/run-on-router.sh --router 192.168.1.1 --script router/state.sh
#
# Why (2026-12-06, unit 1): settings made right after the flash (root password, LAN address) were gone after a reboot,
# with a new SSH host key. The log said "UBIFS recovery needed" (the run before ended uncleanly: power cut or crash)
# and "overlay filesystem has not been fully initialized yet": OpenWrt discards settings written before it marks its
# settings storage ready (/overlay/.fs_state = 2). This shows: system and uptime; where settings are kept (the
# overlay: ubifs/jffs2 on flash, or tmpfs = memory only) and whether it is marked ready; an unclean last shutdown;
# the LAN address; the address server (dnsmasq) and its LAN range; SSH (dropbear); whether root has a password;
# Wi-Fi radios. Verdict:
#   READY        storage on flash and marked ready: changes made now survive a reboot;
#   NOT READY    storage not yet marked ready (or in memory): wait (a fresh flash finishes its first start in about
#                2 minutes), run this again; never change settings or unplug the power meanwhile.
# v1.1: reads the ready mark as the symbolic link fstools writes (v1.0 read it as a file: "state unknown" on unit 1).
# Prints no secrets (the root password is reported only as set or not set).
# Exit: 0 READY, 1 NOT READY, 2 not an OpenWrt system.
# no test of bash-isms: tested by tools/test/test-router-scripts.sh in an OpenWrt container.

[ -f /etc/openwrt_release ] || { echo "error: not an OpenWrt system"; exit 2; }
# shellcheck disable=SC1091  # the router's own file
. /etc/openwrt_release
echo "==== EVIDENCE ===="
echo "Script:     router/state.sh v1.1"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC (router clock; may be unset before internet)"
echo "System:     ${DISTRIB_DESCRIPTION:-?} on $(cat /tmp/sysinfo/model 2>/dev/null || echo '?')"
echo "Uptime:     $(uptime | sed 's/^ *//')"

echo
echo "---- Settings storage ----"
ov=$(mount | awk '$3 == "/overlay" {print $5 " on " $1}' | head -n 1)
echo "  /overlay: ${ov:-not mounted}"
# fstools keeps the mark as a symbolic link whose target is the number (2 = ready); a plain file is read too
state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
case "$state" in
  2) echo "  marked ready (.fs_state 2): changes are kept" ;;
  1) echo "  being prepared (.fs_state 1): changes made now may be discarded" ;;
  *) echo "  state unknown (.fs_state $state)" ;;
esac
unclean=$(logread 2>/dev/null | grep -c 'recovery needed' || true)
notinit=$(logread 2>/dev/null | grep -c 'has not been fully initialized' || true)
[ "${unclean:-0}" -gt 0 ] && echo "  the run before this one ended uncleanly (UBIFS recovery needed): a power cut or a crash"
[ "${notinit:-0}" -gt 0 ] && echo "  at this start the storage was not yet marked ready: settings written before it were discarded"

echo
echo "---- Network ----"
echo "  LAN address: $(uci -q get network.lan.ipaddr || echo '?')"
echo "  address server (dnsmasq): $(/etc/init.d/dnsmasq status 2>/dev/null || echo '?'); LAN range: start $(uci -q get dhcp.lan.start || echo '?'), $(uci -q get dhcp.lan.limit || echo '?') addresses, ignore=$(uci -q get dhcp.lan.ignore || echo 0)"
echo "  SSH (dropbear): $(/etc/init.d/dropbear status 2>/dev/null || echo '?')"
pw=$(awk -F: '$1 == "root" { if ($2 == "" || $2 == "*" || $2 == "!") print "NOT set"; else print "set" }' /etc/shadow 2>/dev/null)
echo "  root password: ${pw:-?}"
echo "  Wi-Fi radios: $(uci -q show wireless | grep -c '=wifi-device' || true), disabled: $(uci -q show wireless | grep -c "disabled='1'" || true)"

echo
echo "---- Verdict ----"
case "$ov" in *tmpfs*) state=memory ;; esac
if [ "$state" = 2 ]; then
  echo "  READY: settings are kept on flash; changes made now survive a reboot."
  [ "$pw" = "NOT set" ] && echo "  root has no password yet: set one first (passwd)."
  st="READY"; rc=0
else
  echo "  NOT READY: the settings storage is not marked ready${state:+ ($state)}. Wait 2 minutes and run this again;"
  echo "  do not change settings and never unplug the router's power meanwhile."
  st="NOT READY"; rc=1
fi
echo
echo "Status:     $st"
echo "==== END ===="
exit "$rc"
