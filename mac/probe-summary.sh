#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# probe-summary.sh v1.1 - one line per test of the Russian-PC kit from the newest evidence files of a folder, written
# as SUMMARY-<time>.txt into that folder (and shown), so the person at the probe machine sends one folder.
# Reads (newest of each): EVIDENCE-smoke-*.txt (test 0, smoke-links.sh), EVIDENCE-phase2b-tunnel-*.txt (tests 1 and
# 2, diagnose-links.sh --name phase2b-tunnel: its "Criterion" lines), EVIDENCE-phase2c-monitor-*.txt (test 3,
# link-monitor.sh --name phase2c-monitor). A test without an evidence file is NOT RUN. Read-only apart from the summary.
# v1.1: the test 1 and 2 criteria of the Windows kit (diagnose-links.sh v1.6).
# Usage:  bash mac/probe-summary.sh --log-dir DIR
# Exit: 0 summary written, 2 wrong usage.
set -u

SCRIPT_VERSION="1.1"
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-links.sh
. "$root/mac/lib-links.sh"
p_def dir --log-dir req dir - "folder with the evidence files; the summary is written there"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete

newest() { find "$dir" -maxdepth 1 -name "EVIDENCE-$1-*.txt" 2>/dev/null | sort | tail -n 1; }   # names end in yyyyMMdd-HHmmss
field() { sed -n "s/^$1//p" "$2" | head -n 1; }   # PREFIX FILE -> the rest of the first line with that prefix
word() { echo "$1" | awk '{ print ($1 == "NOT") ? "NOT RUN" : $1 }'; }

stamp=$(date +%Y%m%d-%H%M%S)
out="$dir/SUMMARY-$stamp.txt"
smoke=$(newest smoke); tunnel=$(newest phase2b-tunnel); mon=$(newest phase2c-monitor)
line() {   # LABEL FILE STATUSWORD DETAIL
  if [ -z "$2" ]; then printf '%-44s NOT RUN\n' "$1"; else printf '%-44s %-10s %s  [%s]\n' "$1" "$3" "$4" "$(basename "$2")"; fi
}
{
  echo "==== SUMMARY ===="
  echo "Script:     mac/probe-summary.sh v$SCRIPT_VERSION"
  echo "Run ID:     summary-$stamp"
  echo "Machine:    $(links_machine) (hash of the computer name)"
  echo "Written:    $(date '+%Y-%m-%d %H:%M:%S %z')"
  echo
  if [ -n "$smoke" ]; then s=$(field 'Status:     ' "$smoke"); v=$(grep '^SMOKE: ' "$smoke" | tail -n 1); fi
  line "Test 0 smoke (under 2 minutes)" "$smoke" "$(word "${s:-}")" "${v:-}"
  if [ -n "$tunnel" ]; then
    cx=$(field 'Criterion xray-vision: ' "$tunnel"); cs=$(field 'Criterion sing-box-vision: ' "$tunnel"); ts=$(field 'Status:     ' "$tunnel")
    case "$ts" in INCOMPLETE*) cx="INCOMPLETE (${cx:-run ended early})"; cs="INCOMPLETE (${cs:-run ended early})" ;; esac
  fi
  line "Test 1 tunnel, Xray (Vision)" "$tunnel" "$(word "${cx:-INCOMPLETE}")" "${cx:-} | run: ${ts:-}"
  line "Test 2 router engine, sing-box (Vision)" "$tunnel" "$(word "${cs:-INCOMPLETE}")" "${cs:-}"
  if [ -n "$mon" ]; then ms=$(field 'Status:     ' "$mon"); mv=$(grep 'VERDICT:' "$mon" | sed 's/^ *VERDICT: //' | tr '\n' ';' | sed 's/;$//'); fi
  line "Test 3 monitor (>= 3 h incl. 19:00-23:00)" "$mon" "$(word "${ms:-}")" "${ms:-}${mv:+ | per link: $mv}"
  echo
  echo "Pass criteria:"
  echo "  Test 1: at least one Xray Vision variant PASS: exit address = the server, blocked-site series >= 5 of 6,"
  echo "          20 MB download complete, >= 80 % of the blocked sites (group A) open through the tunnel."
  echo "  Test 2: at least one sing-box Vision variant PASS (same checks), any fingerprint."
  echo "  Test 3: at least 3 h including the evening (19:00-23:00 local), >= 97 % OK cycles per link."
  echo "  Test 0 only decides whether the full test is worth running."
  echo "==== END ===="
} > "$out"
cat "$out"
echo "SUMMARY: $out"
