#!/bin/sh
# set-lan.sh v1.2 - move the router's LAN to its own address, only when the change will survive, then reboot.
# POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 192.168.1.1 --script router/set-lan.sh -- --ip 10.77.0.1
#
# Router setup step 2 ("own address range"). On 2026-12-06 the first try was lost: it was made before OpenWrt had
# marked its settings storage ready, and the run ended uncleanly. This refuses unless /overlay/.fs_state is 2 (ready),
# sets network.lan.ipaddr (keeping the /24 mask), commits, writes everything to flash (sync), then reboots after a
# confirmation (or --yes). After it: replug the network cable at the computer's adapter (never the router's power), then on
# the computer  bash mac/router-reach.sh --router <ip>. The SSH host key stays the same when the settings survived.
# v1.2: refuses unapplied LuCI changes in network instead of committing them with its own.
# v1.1: reads the ready mark as the symbolic link fstools writes (v1.0 read it as a file and would always refuse).
# Usage: sh set-lan.sh --ip 10.77.0.1 [--yes]
# Exit: 0 changed and rebooting (or already set), 1 refused (storage not ready, not confirmed), 2 wrong usage.

ip=""; yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    --ip) ip="${2:-}"; shift 2 ;;
    --yes) yes=1; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --ip ADDRESS, --yes)"; exit 2 ;;
  esac
done
echo "$ip" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || { echo "error: --ip ADDRESS is required, like 10.77.0.1"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/set-lan.sh v1.2"
echo "Parameters: --ip=$ip --yes=$yes"
cur=$(uci -q get network.lan.ipaddr)
echo "Current LAN address: ${cur:-?}"
case "$cur" in "$ip"|"$ip"/*) echo; echo "Status:     ALREADY SET: the LAN address is $ip"; echo "==== END ===="; exit 0 ;; esac
# fstools keeps the mark as a symbolic link whose target is the number (2 = ready); a plain file is read too
state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
if [ "$state" != 2 ]; then
  echo "The settings storage is not marked ready (.fs_state $state): a change now could be discarded at the next start."
  echo "Wait 2 minutes, then run this again (router/state.sh shows the state). Never unplug the power meanwhile."
  echo; echo "Status:     REFUSED: storage not ready"; echo "==== END ===="; exit 1
fi
if [ -n "$(uci changes network 2>/dev/null)" ]; then
  echo; echo "Status:     REFUSED: unapplied changes in network (a LuCI page saved without Save & Apply): apply or revert them there first"; echo "==== END ===="; exit 1
fi
case "$cur" in */*) mask="/${cur#*/}" ;; *) mask="" ;; esac
if [ "$yes" -ne 1 ]; then
  printf 'Change the LAN address from %s to %s%s and reboot the router? [yes/no] ' "$cur" "$ip" "$mask"
  read -r answer
  [ "$answer" = yes ] || { echo; echo "Status:     NOT CHANGED: not confirmed"; echo "==== END ===="; exit 1; }
fi
if ! { uci set network.lan.ipaddr="$ip$mask" && uci commit network; }; then echo "Status:     FAILED: uci could not write the change"; exit 1; fi
sync
echo "Written to flash: network.lan.ipaddr=$(uci -q get network.lan.ipaddr)"
echo
echo "The router reboots in 5 seconds; this session then ends. Do NOT touch the router's power."
echo "In about 1 minute: replug the network cable at the computer's adapter, then on the computer:"
echo "  bash mac/router-reach.sh --router $ip"
echo
echo "Status:     CHANGED: LAN $cur -> $ip$mask, rebooting"
echo "==== END ===="
sleep 5
reboot
exit 0
