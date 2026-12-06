#!/bin/sh
# shellcheck disable=SC2046  # df fields split on purpose (numbers only)
# snapshot.sh v1.0 - the router's storage and memory as they are now: what uses space and memory, anything unusual,
# and what could be removed (optionally). Read-only: it changes nothing, so it is safe on a working router.
# POSIX sh, runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/snapshot.sh
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/snapshot.sh -- --top 25
# Sections: storage (flash, the settings layer /overlay, memory disk /tmp; the largest folders and files of what was
# added or changed since flashing), memory (available, the largest processes, stuck "zombie" processes), packages
# (how many, which were asked for), the log buffer, ANOMALIES (each with its threshold), and COULD BE CLEANED
# (by router/cleanup.sh, by a reboot, or by hand after checking). Time: a few seconds.
# Exit: 0 no anomaly, 1 anomalies listed (nothing was changed), 2 wrong usage.

top=15
while [ $# -gt 0 ]; do
  case "$1" in
    --top) top="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --top N)"; exit 2 ;;
  esac
done
case "$top" in ''|*[!0-9]*) echo "error: --top needs a number (e.g. 15)"; exit 2 ;; esac
echo "==== EVIDENCE ===="
echo "Script:     router/snapshot.sh v1.0"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC (router clock); up $(awk '{printf "%d h %d min", $1/3600, ($1%3600)/60}' /proc/uptime 2>/dev/null)"
echo "Parameters: --top $top"
anom=0
A=""; addA() { A="$A
$*"; }   # anomalies collected while measuring, printed together
kb() { awk -v k="$1" 'BEGIN { if (k >= 1024) printf "%.1f MB", k / 1024; else printf "%d KB", k }'; }
use() {   # MOUNTPOINT -> "used of total (pct %)"
  set -- $(df -k "$1" 2>/dev/null | awk 'NR == 2 {print $2, $3, $5}')
  echo "$(kb "${2:-0}") used of $(kb "${1:-0}") (${3:-?})"
}
pctof() { df -k "$1" 2>/dev/null | awk 'NR == 2 { sub(/%/, "", $5); print $5 + 0 }'; }   # MOUNTPOINT -> percent used

echo; echo "---- Storage ----"
echo "  flash, settings layer (/overlay): $(use /overlay)"; ov=$(pctof /overlay); ov=${ov:-0}
[ "$ov" -ge 80 ] && addA "settings layer /overlay ${ov} % full (threshold 80 %): little room for packages and settings"
mnt=$(mount 2>/dev/null | awk '$3 == "/overlay" {print $5; exit}')
echo "  /overlay filesystem: ${mnt:-?} (ubifs = on flash; tmpfs = settings in memory, lost at a reboot: router/state.sh)"
[ "$mnt" = tmpfs ] && addA "/overlay is tmpfs: settings live in memory and vanish at a reboot (storage not ready, L61)"
echo "  root as seen (/): $(use /)"
echo "  memory disk (/tmp): $(use /tmp)"; tp=$(pctof /tmp); tp=${tp:-0}
[ "$tp" -ge 50 ] && addA "/tmp ${tp} % full (threshold 50 %): it is memory; files there take RAM from everything else"
up=/overlay/upper; [ -d "$up" ] || up=/overlay
echo "  added or changed since flashing ($up): $(du -sk "$up" 2>/dev/null | awk '{print $1}' | while read -r k; do kb "$k"; done)"
echo "  largest folders there (2 levels):"
du -k -d 2 "$up" 2>/dev/null | sort -rn | awk -v u="$up" -v n="$top" 'NR > 1 && NR <= n + 1 { p = $2; sub("^" u, "", p); printf "    %8d KB  %s\n", $1, (p == "" ? "/" : p) }'
echo "  largest files there:"
find "$up" -xdev -type f -size +64k 2>/dev/null | while read -r f; do echo "$(du -k "$f" | awk '{print $1}') $f"; done | sort -rn | head -n "$top" \
  | awk -v u="$up" '{ p = $2; sub("^" u, "", p); printf "    %8d KB  %s\n", $1, p }'
big=$(find "$up" -xdev -type f -size +5120k 2>/dev/null | sed "s#^$up##" | grep -v -e '^/usr/' -e '^/lib/' | head -n 5)
[ -n "$big" ] && addA "files over 5 MB in the settings layer outside /usr and /lib: $(echo "$big" | tr '\n' ' ')"
echo "  largest items in /tmp:"
du -k -d 1 /tmp 2>/dev/null | sort -rn | awk -v n="$top" 'NR > 1 && NR <= n + 1 { printf "    %8d KB  %s\n", $1, $2 }'

echo; echo "---- Memory ----"
mt=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo); ma=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
sh_=$(awk '/^Shmem:/ {print $2}' /proc/meminfo); ca=$(awk '/^Cached:/ {print $2}' /proc/meminfo)
echo "  total $(kb "${mt:-0}"), available $(kb "${ma:-0}"), cache $(kb "${ca:-0}"), shared/tmpfs $(kb "${sh_:-0}")"
if [ -n "$mt" ] && [ -n "$ma" ] && [ "$mt" -gt 0 ]; then
  ap=$((ma * 100 / mt)); echo "  available: $ap % of total"
  [ "$ap" -lt 20 ] && addA "memory available ${ap} % (threshold 20 %): the router may start dropping connections"
fi
echo "  largest processes (resident memory):"
for d in /proc/[0-9]*; do
  r=$(awk '/^VmRSS:/ {print $2}' "$d/status" 2>/dev/null); [ -n "$r" ] || continue
  n=$(awk '/^Name:/ {print $2}' "$d/status" 2>/dev/null); echo "$r ${d#/proc/} $n"
done | sort -rn | head -n "$top" | awk '{ printf "    %8d KB  pid %-6s %s\n", $1, $2, $3 }'
hog=$(for d in /proc/[0-9]*; do awk '/^Name:/ {n = $2} /^VmRSS:/ {if ($2 > 102400) print n " " int($2 / 1024) " MB"}' "$d/status" 2>/dev/null; done)
[ -n "$hog" ] && addA "a process over 100 MB resident: $(echo "$hog" | tr '\n' ';')"
z=$(grep -l '^State:.*Z' /proc/[0-9]*/status 2>/dev/null | wc -l)
echo "  zombie processes: $z"
[ "$z" -gt 0 ] && addA "$z zombie process(es): a program did not collect its finished children"

echo; echo "---- Packages ----"
if command -v apk >/dev/null 2>&1; then
  echo "  installed: $(apk info 2>/dev/null | wc -l) packages (apk)"
  [ -f /etc/apk/world ] && echo "  asked for (/etc/apk/world): $(wc -l < /etc/apk/world | tr -d ' '); the rest came as their dependencies or with the firmware"
  echo "  package cache: $(du -sk /var/cache/apk /tmp/apk-cache 2>/dev/null | awk '{s += $1} END {print s + 0}') KB"
elif command -v opkg >/dev/null 2>&1; then
  echo "  installed: $(opkg list-installed 2>/dev/null | wc -l) packages (opkg)"
else echo "  no package manager found"; fi

echo; echo "---- Log buffer ----"
if command -v logread >/dev/null 2>&1; then
  ll=$(logread 2>/dev/null | wc -l); echo "  lines in the log buffer (memory, cleared at a reboot): $ll"
  er=$(logread 2>/dev/null | grep -ciE 'out of memory|oom-killer|ubifs.*error|i/o error|segfault')
  echo "  serious lines (out of memory, flash or I/O errors, crashes): $er"
  [ "$er" -gt 0 ] && addA "$er serious line(s) in the log: logread | grep -iE 'out of memory|oom-killer|ubifs.*error|i/o error|segfault'"
fi
cores=$(find / -xdev \( -name 'core' -o -name '*.core' \) -type f 2>/dev/null | head -n 5)
[ -n "$cores" ] && addA "crash dump files: $(echo "$cores" | tr '\n' ' ')"

echo; echo "---- ANOMALIES ----"
if [ -n "$A" ]; then echo "$A" | sed '/^$/d' | while read -r l; do echo "  ! $l"; done; anom=$(echo "$A" | sed '/^$/d' | wc -l)
else echo "  none (thresholds: settings layer 80 %, /tmp 50 %, memory available 20 %, one process 100 MB, zombies, log errors)"; fi

echo; echo "---- COULD BE CLEANED (optional; nothing was removed) ----"
echo "  1. Setup leftovers: script copies and logs in /tmp, the kit, the package cache, shell histories."
echo "     router/cleanup.sh removes the known ones (it lists first; then -- --apply). Present now:"
n=0
for f in /tmp/kit /tmp/*.sh /tmp/*.out /tmp/*.log /tmp/.wwan-key /tmp/backup.tar.gz /tmp/*.apk /tmp/apk-cache /var/cache/apk /root/.ash_history /root/.bash_history; do
  [ -e "$f" ] || continue; n=$((n + 1)); echo "     $(du -sk "$f" 2>/dev/null | awk '{print $1}') KB  $f"
done
[ "$n" -eq 0 ] && echo "     none"
echo "  2. Cleared by a reboot anyway (memory): /tmp and the log buffer."
echo "  3. By hand, only after checking what it is (in the settings layer, outside the system's own folders):"
m=0
for f in /root/* /root/.[!.]* /overlay/upper/root/* /www/*.tar* /etc/*.bak /etc/*.old /etc/*-opkg /etc/*.apk-new /etc/config/*-opkg /etc/config/*.apk-new; do
  [ -e "$f" ] || continue
  case "$f" in /root/.ash_history|/root/.bash_history|/root/.ssh) continue ;; esac
  m=$((m + 1)); echo "     $(du -sk "$f" 2>/dev/null | awk '{print $1}') KB  $f"
done
[ "$m" -eq 0 ] && echo "     none"
echo "     (*-opkg / *.apk-new: a package's new default config left beside yours at an upgrade: compare, then remove.)"

echo
if [ "$anom" -eq 0 ]; then echo "Status:     SNAPSHOT: no anomaly"; echo "==== END ===="; exit 0; fi
echo "Status:     SNAPSHOT: $anom anomaly(ies), listed above (nothing was changed)"; echo "==== END ===="; exit 1
