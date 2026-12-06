#!/usr/bin/env bash
# shellcheck disable=SC2015  # "check && ok || bad": ok never fails
# Test for docs/src/gen_speed.py with made-up CSVs (no network): the latest run of a mode is charted and the earlier
# one named as left out; medians as speed-compare.sh (the lower middle); a source never reachable is shown "blocked";
# the trend chart lists every repeater run; the committed data builds a page with every mode.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
d="$tmp/data"; mkdir -p "$d"
printf 'label,round,metric,value\nberyl-lan,1,down_mbit_dl.google.com,10\n' > "$d/EVIDENCE-speed-beryl-lan-20261206-100000.csv"
printf 'label,round,metric,value\nberyl-lan,1,down_mbit_dl.google.com,60\nberyl-lan,2,down_mbit_dl.google.com,40\nberyl-lan,1,reach_proof.ovh.net,0\nberyl-lan,2,reach_proof.ovh.net,0\n' > "$d/EVIDENCE-speed-beryl-lan-20261206-110000.csv"
printf 'label,round,metric,value\nrepeater,1,down_mbit_dl.google.com,2\n' > "$d/EVIDENCE-speed-repeater-20261206-120000.csv"
printf 'label,round,metric,value\nrepeater,1,down_mbit_dl.google.com,50\n' > "$d/EVIDENCE-speed-repeater-20261206-130000.csv"
python3 -I -c "import sys; sys.path.insert(0, sys.argv[1]); import gen_speed; print(gen_speed.build(sys.argv[2]))" "$root/docs/src" "$d" > "$tmp/p.html"
grep -q 'BERYL cable - Google CDN: median 40.0 Mbit/s (min 40.0, max 60.0, 2 rounds)' "$tmp/p.html" && ! grep -q 'median 10.0' "$tmp/p.html" \
  && grep -q 'earlier runs left out: beryl-lan 10:00 UTC, repeater 12:00 UTC' "$tmp/p.html" \
  && ok "the latest run per mode, lower-middle median, earlier runs named" || bad "latest run / median"
grep -q 'OVH: blocked' "$tmp/p.html" && ok "a source unreachable in every round shows as blocked" || bad "blocked"
grep -q 'run at 12:00 UTC' "$tmp/p.html" && grep -q 'run at 13:00 UTC' "$tmp/p.html" && ok "the trend lists every repeater run" || bad "trend"
python3 -I -c "import sys; sys.path.insert(0, sys.argv[1]); import gen_speed; print(gen_speed.build())" "$root/docs/src" > "$tmp/real.html"
[[ "$(grep -o 'class="lab">BERYL on the line<' "$tmp/real.html" | wc -l)" -ge 2 ]] && grep -q '<svg' "$tmp/real.html" && ! grep -q '<script' "$tmp/real.html" \
  && ok "the committed data builds the page: every chart, no script" || bad "real data page"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
