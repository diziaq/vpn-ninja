#!/bin/sh
# cleanup.sh v1.4 - remove what the setup left on the router; nothing else. POSIX sh, runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/cleanup.sh            (shows what it would remove)
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/cleanup.sh -- --apply  (removes it)
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/cleanup.sh -- --apply --configs  (also package defaults)
# Package defaults: an update leaves the package's new default config beside yours (/etc/config/<name>.apk-new or
#   <name>-opkg); yours stays in force. They are listed with whether they differ from yours (and how); --configs removes
#   them, after you looked at the difference. Your configs are never touched.
# v1.4: package defaults are compared by their settings: quotes, spacing and comments ignored (on BERYL-150F the
#   two defaults differed only in formatting, which v1.3 listed as differences).
# v1.3: the newer script copies (button-probe.sh, podkop-set.sh); package defaults listed with their difference and
#   removed with --configs (the BERYL-150F snapshot of 2026-12-09 listed two).
# Removes: the offline kit copy (/tmp/kit), copies of this repository's router scripts and their logs in /tmp, a
# backup archive left in /tmp, the package manager's download cache, and the shell histories (they can hold passwords
# typed in the manual path, e.g. a uci ... key= line), and what mac/speed-series.sh left in /tmp (logs of detached
# actions, a Wi-Fi key file if a join was cut off). Never touches settings (/etc/config), installed packages, the
# router's own tools (/usr/bin/wan-mac and its backup /etc/wan-mac.backup) or the system. /tmp is memory: a reboot clears it too; the histories and cache are on flash. Shows space before and after.
# Exit: 0 done (or listed with --dry-run, the default), 2 wrong usage.

apply=0; configs=0
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) apply=1; shift ;;
    --dry-run) apply=0; shift ;;
    --configs) configs=1; shift ;;
    *) echo "error: unknown option $1 (accepted: --apply, --dry-run, --configs)"; exit 2 ;;
  esac
done
echo "==== EVIDENCE ===="
echo "Script:     router/cleanup.sh v1.4"
echo "Mode:       $([ "$apply" -eq 1 ] && echo 'apply: removing' || echo 'dry run: listing only (add -- --apply to remove)')"
space() { echo "  flash (/overlay): $(df -k /overlay 2>/dev/null | awk 'NR == 2 {printf "%d MB free of %d MB", $4/1024, $2/1024}'); memory (/tmp): $(df -k /tmp 2>/dev/null | awk 'NR == 2 {printf "%d MB free of %d MB", $4/1024, $2/1024}')"; }
echo; echo "---- Space before ----"; space
echo; echo "---- Leftovers ----"
n=0
for f in /tmp/kit /tmp/kit-install.log /tmp/backup.tar.gz /tmp/state.sh /tmp/set-lan.sh /tmp/uplink.sh /tmp/wifi.sh \
         /tmp/join-wifi.sh /tmp/kit-install.sh /tmp/podkop-check.sh /tmp/perf.sh /tmp/podkop-engine_*.apk \
         /tmp/luci-i18n-podkop-*.apk /tmp/wan-mac.sh /tmp/mode-switch.sh /tmp/snapshot.sh /tmp/button-probe.sh /tmp/podkop-set.sh /tmp/.wwan-key /tmp/wanmac.out /tmp/forget.out /tmp/repair.out \
         /tmp/join.out /root/.ash_history /root/.bash_history /tmp/apk-cache /var/cache/apk; do
  [ -e "$f" ] || continue
  sz=$(du -sk "$f" 2>/dev/null | awk '{print $1}')
  echo "  $f (${sz:-?} KB)"; n=$((n + 1))
  [ "$apply" -eq 1 ] && rm -rf -- "$f"
done
[ "$n" -eq 0 ] && echo "  none"
echo; echo "---- Package defaults beside your configs (removed only with --configs) ----"
norm() {   # a config file -> its settings, one per line: comments, blank lines, quotes and extra spacing removed
  sed -e 's/#.*$//' -e "s/['\"]//g" -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//' "$1" | grep -v '^$'
}
k=0
for f in /etc/config/*.apk-new /etc/config/*-opkg; do
  [ -f "$f" ] || continue
  live="${f%.apk-new}"; live="${live%-opkg}"; k=$((k + 1))
  if [ ! -f "$live" ]; then echo "  $f: no $live beside it (yours was removed?): kept for you to decide"
  elif cmp -s "$f" "$live"; then echo "  $f: the same as $live"
  else
    norm "$live" > /tmp/.cleanup.live; norm "$f" > /tmp/.cleanup.pkg
    if cmp -s /tmp/.cleanup.live /tmp/.cleanup.pkg; then echo "  $f: the same settings as $live (only quotes, spacing or comments differ)"
    else echo "  $f: differs from $live in its settings (+ only in the package default, - only in yours):"
      grep -Fxv -f /tmp/.cleanup.pkg /tmp/.cleanup.live | sed 's/^/    -/'   # BusyBox has no diff
      grep -Fxv -f /tmp/.cleanup.live /tmp/.cleanup.pkg | sed 's/^/    +/'
    fi
    rm -f /tmp/.cleanup.live /tmp/.cleanup.pkg
  fi
  [ "$apply" -eq 1 ] && [ "$configs" -eq 1 ] && [ -f "$live" ] && rm -f -- "$f" && n=$((n + 1))
done
[ "$k" -eq 0 ] && echo "  none"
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
