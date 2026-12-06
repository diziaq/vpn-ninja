#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# speed-compare.sh v1.2 - one table from the CSVs of mac/speed-test.sh: the median of each measurement per mode, in
# the order the modes were measured (docs/SPEED.md). Read-only; prints to the screen and writes
# <log-dir>/EVIDENCE-speed-compare-<time>.txt, and for charts <log-dir>/EVIDENCE-speed-summary-<time>.csv:
# mode,order,metric,median,min,max,count (one row per mode and measurement; reach_<host> values 0/1).
# v1.2: the latest run of each mode only (a rerun replaces a failed or broken one); --all merges every run.
# Usage:  bash mac/speed-compare.sh [--from DIR] [--all] [--log-dir DIR]   (--from: where the CSVs are; default the log folder)
# Time: a second. Works with the bash macOS ships (3.2). Exit: 0 table printed, 1 no CSV found, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir --log-dir req logdir - "folder for the log"
p_def from    --from    opt dir    - "folder with EVIDENCE-speed-*.csv (default: the log folder)"
p_def all     --all     bool -     - "merge every run of a mode (default: its latest run only)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
[ -n "$from" ] || from="$out_dir"
# in the order measured: by the time at the end of each name (EVIDENCE-speed-<mode>-YYYYMMDD-HHMMSS.csv)
files=$(find "$from" -maxdepth 1 -name 'EVIDENCE-speed-*-[0-9]*-[0-9]*.csv' ! -name 'EVIDENCE-speed-summary-*' | while IFS= read -r f; do echo "${f: -19:15} $f"; done | sort | cut -d' ' -f2-)
[ -n "$files" ] || { echo "error: no EVIDENCE-speed-*.csv in $from (run mac/speed-test.sh first)" >&2; exit 1; }
older=""
if [ "$all" -eq 0 ]; then   # keep the latest file per mode (the mode is the label in each file's rows), in time order
  keep=$(while IFS= read -r f; do echo "$(sed -n '2s/,.*//p' "$f") $f"; done <<< "$files" \
    | awk '{ last[$1] = $2; order[$1] = NR } END { for (m in last) print order[m] " " last[m] }' | sort -n | cut -d' ' -f2-)
  older=$(grep -vxF -f <(echo "$keep") <<< "$files" || true)
  files="$keep"
fi
log="$out_dir/EVIDENCE-speed-compare-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin speed-compare.sh 1.2 "$log"
echo
# shellcheck disable=SC2086  # the file list splits on purpose (names have no spaces)
awk -F, 'FNR == 1 {next} $4 != "" { k = $1 SUBSEP $3; v[k] = v[k] " " $4; if (!($1 in seen)) {seen[$1] = 1; order[++n] = $1} m[$3] = 1 }
  function med(s,   a, c, i, j, t) { c = split(s, a, " "); for (i = 1; i <= c; i++) for (j = i + 1; j <= c; j++) if (a[j] + 0 < a[i] + 0) {t = a[i]; a[i] = a[j]; a[j] = t}; return c ? a[int((c + 1) / 2)] : "-" }
  END {
    nm = 0; for (x in m) names[++nm] = x
    for (i = 1; i <= nm; i++) for (j = i + 1; j <= nm; j++) if (names[j] < names[i]) {t = names[i]; names[i] = names[j]; names[j] = t}
    printf "%-26s", "measurement \\ mode"; for (o = 1; o <= n; o++) printf " %14s", order[o]; printf "\n"
    for (i = 1; i <= nm; i++) { printf "%-26s", names[i]; for (o = 1; o <= n; o++) { k = order[o] SUBSEP names[i]; printf " %14s", (k in v) ? med(v[k]) : "-" }; printf "\n" }
  }' $files
sum="${log%.txt}.csv"; sum="${sum/EVIDENCE-speed-compare-/EVIDENCE-speed-summary-}"
# shellcheck disable=SC2086  # the file list splits on purpose (names have no spaces)
awk -F, 'FNR == 1 {next} $4 != "" { k = $1 SUBSEP $3; v[k] = v[k] " " $4; if (!($1 in seen)) {seen[$1] = ++n; order[n] = $1} if (!(k in km)) {km[k] = 1; keys[++nk] = k} }
  END { print "mode,order,metric,median,min,max,count"
    for (i = 1; i <= nk; i++) { split(keys[i], p, SUBSEP); c = split(v[keys[i]], a, " ")
      for (x = 1; x <= c; x++) for (y = x + 1; y <= c; y++) if (a[y] + 0 < a[x] + 0) {t = a[x]; a[x] = a[y]; a[y] = t}
      printf "%s,%d,%s,%s,%s,%s,%d\n", p[1], seen[p[1]], p[2], a[int((c + 1) / 2)], a[1], a[c], c } }' $files > "$sum"
echo
echo "Summary for charts (mode, order, metric, median, min, max, count): $sum"
[ -n "$older" ] && echo "Earlier runs left out (--all merges them): $(xargs -n 1 basename <<< "$older" | tr '\n' ' ')"
echo "Medians; down_/up_ in Mbit/s (higher is better), _ms in milliseconds (lower is better). Files: $(grep -c . <<< "$files")"
f_end "COMPARED: $(grep -c . <<< "$files") run(s)" 0
