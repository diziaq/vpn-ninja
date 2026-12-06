#!/bin/sh
# cleanup.sh v1.1 - remove what the setup left on the router; nothing else. POSIX sh, runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/cleanup.sh            (shows what it would remove)
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/cleanup.sh -- --apply  (removes it)
# Removes: the offline kit copy (/tmp/kit), copies of this repository's router scripts and their logs in /tmp, a
# backup archive left in /tmp, the package manager's download cache, and the shell histories (they can hold passwords
# typed in the manual path, e.g. a uci ... key= line), and what mac/speed-series.sh left in /tmp (logs of detached
# actions, a Wi-Fi key file if a join was cut off). Never touches settings (/etc/config), installed packages, the
# router's own tools (/usr/bin/wan-mac and its backup /etc/wan-mac.backup) or the system. /tmp is memory: a reboot clears it too; the histories and cache are on flash. Shows space before and after.
# Exit: 0 done (or listed with --dry-run, the default), 2 wrong usage.

apply=0
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) apply=1; shift ;;
    --dry-run) apply=0; shift ;;
    *) echo "error: unknown option $1 (accepted: --apply, --dry-run)"; exit 2 ;;
  esac
done
echo "==== EVIDENCE ===="
echo "Script:     router/cleanup.sh v1.1"
echo "Mode:       $([ "$apply" -eq 1 ] && echo 'apply: removing' || echo 'dry run: listing only (add -- --apply to remove)')"
space() { echo "  flash (/overlay): $(df -k /overlay 2>/dev/null | awk 'NR == 2 {printf "%d MB free of %d MB", $4/1024, $2/1024}'); memory (/tmp): $(df -k /tmp 2>/dev/null | awk 'NR == 2 {printf "%d MB free of %d MB", $4/1024, $2/1024}')"; }
echo; echo "---- Space before ----"; space
echo; echo "---- Leftovers ----"
n=0
for f in /tmp/kit /tmp/kit-install.log /tmp/backup.tar.gz /tmp/state.sh /tmp/set-lan.sh /tmp/uplink.sh /tmp/wifi.sh \
         /tmp/join-wifi.sh /tmp/kit-install.sh /tmp/podkop-check.sh /tmp/perf.sh /tmp/cleanup.sh /tmp/podkop-engine_*.apk \
         /tmp/luci-i18n-podkop-*.apk /tmp/wan-mac.sh /tmp/snapshot.sh /tmp/.wwan-key /tmp/wanmac.out /tmp/forget.out /tmp/repair.out \
         /tmp/join.out /root/.ash_history /root/.bash_history /tmp/apk-cache /var/cache/apk; do
  [ -e "$f" ] || continue
  sz=$(du -sk "$f" 2>/dev/null | awk '{print $1}')
  echo "  $f (${sz:-?} KB)"; n=$((n + 1))
  # this very script is kept until it ends; the rest goes
  [ "$apply" -eq 1 ] && [ "$f" != "/tmp/cleanup.sh" ] && rm -rf -- "$f"
done
[ "$n" -eq 0 ] && echo "  none"
if [ "$apply" -eq 1 ]; then
  sync
  echo; echo "---- Space after ----"; space
  echo; echo "Status:     CLEANED: $n item(s) removed"
else
  echo; echo "Status:     LISTED: $n item(s) would be removed (run with -- --apply)"
fi
echo "==== END ===="
[ "$apply" -eq 1 ] && rm -f /tmp/cleanup.sh
exit 0
