#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# speed-compare.sh v1.0 - one table from the CSVs of mac/speed-test.sh: the median of each measurement per mode, in
# the order the modes were measured (docs/SPEED.md). Read-only; prints to the screen and writes
# <log-dir>/EVIDENCE-speed-compare-<time>.txt.
# Usage:  bash mac/speed-compare.sh [--from DIR] [--log-dir DIR]   (--from: where the CSVs are; default the log folder)
# Time: a second. Works with the bash macOS ships (3.2). Exit: 0 table printed, 1 no CSV found, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir --log-dir req logdir - "folder for the log"
p_def from    --from    opt dir    - "folder with EVIDENCE-speed-*.csv (default: the log folder)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
[ -n "$from" ] || from="$out_dir"
files=$(find "$from" -maxdepth 1 -name 'EVIDENCE-speed-*.csv' | sort)
[ -n "$files" ] || { echo "error: no EVIDENCE-speed-*.csv in $from (run mac/speed-test.sh first)" >&2; exit 1; }
log="$out_dir/EVIDENCE-speed-compare-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin speed-compare.sh 1.0 "$log"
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
echo
echo "Medians; down_/up_ in Mbit/s (higher is better), _ms in milliseconds (lower is better). Files: $(grep -c . <<< "$files")"
f_end "COMPARED: $(grep -c . <<< "$files") run(s)" 0
