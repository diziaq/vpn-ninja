#!/usr/bin/env bash
# journal-report.sh v1.2 - read-only report of what fills the systemd journal and what a cleanup would free.
# Changes nothing (no vacuum, no rotation). Prints the report and saves it as /root/EVIDENCE-journal-<time>.txt.
#
# Sections: disk use and the configured caps; each journal file with its size and the time span it covers
# (a cleanup deletes whole archived files only, so this is exactly what "--vacuum-time" can free); entries and
# text size per day; top sources (service or program) with their priority mix and message kinds; entries per
# priority.
# Text size is the size of each entry as JSON, a proxy: the disk share of a source is estimated from it.
#
# Usage (as root):  bash journal-report.sh [--top N] [--since "YYYY-MM-DD"] [--sieve WINDOW [--source NAME] [--max-lines N]]
#   --top N          how many sources to list (default 15)
#   --since DATE     only count entries from DATE on (the file list always shows every file)
#   --sieve WINDOW   add a sieved timeline: per time window (e.g. 10m, 1h, 1d), one line per source and message
#                    kind with its count and first and last time. A view only: the journal is not changed.
#   --source NAME    sieved timeline for one source only (e.g. sshd, kernel, xray)
#   --max-lines N    at most N lines in the sieved timeline (default 500); the cut is reported
# From the Mac:     bash mac/run-on-server.sh <name> <ip> server/journal-report.sh [options]
# v1.1: sizes are disk space used; unreadable files show "unknown" (v1.0 shifted their columns); the most
#       common message kinds of the top sources.
# v1.2: --sieve, --source, --max-lines: a read-only sieved timeline (similar events folded per window).
set -uo pipefail
# Not -e: a probe that fails on a given system must not stop the report.

SCRIPT_VERSION="1.2"
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-journal-$STAMP.txt"
TOP=15; SINCE=""; SIEVE=""; SOURCE=""; MAX_LINES=500
STATUS="INCOMPLETE (interrupted)"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --top) TOP="${2:-}"; shift ;;
    --since) SINCE="${2:?--since needs a date like 2026-11-01}"; shift ;;
    --sieve) SIEVE="${2:-}"; shift ;;
    --source) SOURCE="${2:?--source needs a source name like sshd}"; shift ;;
    --max-lines) MAX_LINES="${2:-}"; shift ;;
    *) echo "error: unknown option '$1' (accepted: --top --since --sieve --source --max-lines)" >&2; exit 2 ;;
  esac
  shift
done
[[ "$TOP" =~ ^[1-9][0-9]{0,2}$ ]] || { echo "error: --top needs a number 1-999, got '$TOP'" >&2; exit 2; }
[[ "$MAX_LINES" =~ ^[1-9][0-9]{0,5}$ ]] || { echo "error: --max-lines needs a number 1-999999, got '$MAX_LINES'" >&2; exit 2; }
SIEVE_S=0
if [[ -n "$SIEVE" ]]; then
  [[ "$SIEVE" =~ ^([1-9][0-9]{0,3})([smhd])$ ]] || { echo "error: --sieve needs a window like 30s, 10m, 1h or 1d, got '$SIEVE'" >&2; exit 2; }
  case "${BASH_REMATCH[2]}" in s) unit=1 ;; m) unit=60 ;; h) unit=3600 ;; d) unit=86400 ;; esac
  SIEVE_S=$((BASH_REMATCH[1] * unit))
fi
[[ -z "$SOURCE" || -n "$SIEVE" ]] || { echo "error: --source works with --sieve only" >&2; exit 2; }
[[ "$(id -u)" -eq 0 ]] || { echo "error: run as root (the journal of the whole system is readable by root)" >&2; exit 2; }
command -v journalctl >/dev/null 2>&1 || { echo "error: journalctl not found" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "error: python3 not found (needed to count entries)" >&2; exit 2; }
OUT=$(mktemp) || { echo "error: mktemp failed" >&2; exit 2; }

finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     journal-report.sh v$SCRIPT_VERSION"
    echo "Run ID:     $STAMP"
    echo "Machine:    $(sha256sum /etc/machine-id 2>/dev/null | cut -c1-12)"
    echo "Host:       $(hostname -s 2>/dev/null)"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC (server zone: $(date +%Z))"
    echo "Status:     $STATUS"
    echo "Parameters: top=$TOP since=${SINCE:-all} sieve=${SIEVE:-off} source=${SOURCE:-all} max-lines=$MAX_LINES"
    cat "$OUT"
    echo "==== END ===="
  } > "$EVIDENCE.tmp" 2>/dev/null && mv "$EVIDENCE.tmp" "$EVIDENCE"
  cat "$EVIDENCE" 2>/dev/null || cat "$OUT"
  echo
  echo "EVIDENCE FILE: $EVIDENCE"
  rm -f -- "$OUT"
}
trap finish EXIT
trap 'exit 130' INT TERM

sec()  { printf '\n---- %s ----\n' "$1" >> "$OUT"; }
line() { echo "$*" >> "$OUT"; }

sec "Disk use and caps"
line "$(journalctl --disk-usage 2>&1)"
caps=$(cat /etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf 2>/dev/null \
  | grep -E '^(SystemMaxUse|SystemMaxFileSize|SystemKeepFree|MaxRetentionSec)=' | tr '\n' ' ')
line "Configured: ${caps:-defaults only (SystemMaxUse = 10 % of the file system, at most 4G)}"
line "journald removes the oldest archived files itself when a cap is reached; the active file is never removed."

sec "Journal files (oldest first; size = disk space used; a cleanup removes whole archived files)"
# --header gives each file's first and last entry time without reading the entries. A file whose header
# cannot be read (a leftover, a damaged file) shows "unknown" and is left out of the cleanup estimate.
rows=$(mktemp) || exit 2
while read -r f; do
  hdr=$(journalctl --file "$f" --header 2>/dev/null)
  head_ts=$(sed -nE 's/^Head realtime timestamp: *//p' <<< "$hdr" | head -n 1)
  tail_ts=$(sed -nE 's/^Tail realtime timestamp: *//p' <<< "$hdr" | head -n 1)
  head_s=0; [[ -n "$head_ts" ]] && head_s=$(date -d "$head_ts" +%s 2>/dev/null || echo 0)
  tail_s=0; [[ -n "$tail_ts" ]] && tail_s=$(date -d "$tail_ts" +%s 2>/dev/null || echo 0)
  used_kb=$(du -k -- "$f" 2>/dev/null | cut -f1)
  base=$(basename "$f"); kind=archived
  [[ "$base" == system.journal || "$base" =~ ^user-[0-9]+\.journal$ ]] && kind=ACTIVE
  # '|' separates the fields: a whitespace separator would merge empty fields.
  echo "$head_s|$tail_s|${used_kb:-0}|$kind|${f#/var/log/journal/}"
done < <(find /var/log/journal /run/log/journal -name '*.journal' -type f 2>/dev/null) | sort -t '|' -k1,1n > "$rows"
when() { if [[ "$1" -gt 0 ]]; then date -d "@$1" '+%Y-%m-%d %H:%M'; else echo "unknown         "; fi; }
while IFS='|' read -r head_s tail_s used_kb kind path; do
  printf '%8.1f MB  %-8s Head: %s  Tail: %s  %s\n' "$(awk -v k="$used_kb" 'BEGIN {print k / 1024}')" "$kind" \
    "$(when "$head_s")" "$(when "$tail_s")" "$path" >> "$OUT"
done < "$rows"

line ""
line "What a time-based cleanup would free (archived files whose newest entry is older than the limit):"
now=$(date +%s)
for days in 7 14 30 60 90; do
  freed=$(awk -F '|' -v lim=$((now - days * 86400)) '$4 == "archived" && $2 > 0 && $2 < lim {s += $3} END {printf "%.1f", s / 1024}' "$rows")
  line "  older than ${days} days: ${freed} MB"
done
rm -f -- "$rows"

# One pass over the entries: per day, per source, per priority. JSON line length is the size proxy.
journal_args=(-o json --no-pager)
[[ -n "$SINCE" ]] && journal_args+=(--since "$SINCE")
journalctl "${journal_args[@]}" 2>/dev/null | TOP="$TOP" SIEVE_S="$SIEVE_S" SIEVE="$SIEVE" SOURCE="$SOURCE" MAX_LINES="$MAX_LINES" python3 -c '
import json, os, re, sys, time
from collections import Counter, defaultdict
top = int(os.environ["TOP"])
sieve, sieve_label, only_src, max_lines = int(os.environ["SIEVE_S"]), os.environ["SIEVE"], os.environ["SOURCE"], int(os.environ["MAX_LINES"])
# Sieve: (window, source, kind) -> [count, first, last]. Windows are aligned to the server local clock.
sieved = {}
names = {"0": "emerg", "1": "alert", "2": "crit", "3": "err", "4": "warning", "5": "notice", "6": "info", "7": "debug"}
day_n, day_b, src_n, src_b, pri_n = Counter(), Counter(), Counter(), Counter(), Counter()
src_pri = defaultdict(Counter)
kinds = defaultdict(Counter)
def kind_of(m):
    # Blank out what varies (addresses, numbers, hex IDs) so lines of one kind group together.
    m = re.sub(r"\b[0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5,}\b", "#", m)
    m = re.sub(r"[0-9a-fA-F]{8,}", "#", m)
    m = re.sub(r"\d+", "#", m)
    m = re.sub(r"#(?:[.:]#)+", "#", m)
    return m.strip()[:70]
total_n = total_b = 0
for raw in sys.stdin.buffer:
    try:
        e = json.loads(raw)
    except ValueError:
        continue
    size = len(raw)
    ts = int(e.get("__REALTIME_TIMESTAMP", "0")) // 1000000
    day = time.strftime("%Y-%m-%d", time.localtime(ts))
    if e.get("_TRANSPORT") == "kernel":
        src = "kernel"
    else:
        src = e.get("SYSLOG_IDENTIFIER") or e.get("_SYSTEMD_UNIT") or e.get("_COMM") or "unknown"
    if not isinstance(src, str):
        src = "unknown"
    pri = names.get(str(e.get("PRIORITY", "6")), "info")
    msg = e.get("MESSAGE", "")
    if isinstance(msg, list):
        msg = bytes(b for b in msg if isinstance(b, int) and 0 <= b < 256).decode("utf-8", "replace")
    if not isinstance(msg, str):
        msg = ""
    kind = kind_of(msg)
    kinds[src][kind] += 1
    if sieve and (not only_src or src == only_src):
        win = (ts + time.localtime(ts).tm_gmtoff) // sieve
        slot = sieved.get((win, src, kind))
        if slot is None:
            sieved[(win, src, kind)] = [1, ts, ts]
        else:
            slot[0] += 1; slot[1] = min(slot[1], ts); slot[2] = max(slot[2], ts)
    day_n[day] += 1; day_b[day] += size
    src_n[src] += 1; src_b[src] += size; src_pri[src][pri] += 1
    pri_n[pri] += 1
    total_n += 1; total_b += size
mb = lambda b: "%.1f MB" % (b / 1048576)
pct = lambda b: "%4.1f %%" % (100.0 * b / total_b if total_b else 0)
print("\n---- Per day (entries, text size, share) ----")
for d in sorted(day_n):
    print("%s  %9d entries  %10s  %s" % (d, day_n[d], mb(day_b[d]), pct(day_b[d])))
print("Total: %d entries, %s of text" % (total_n, mb(total_b)))
print("\n---- Top sources (by text size; priority mix) ----")
for s, b in src_b.most_common(top):
    mix = ", ".join("%s %d" % (p, n) for p, n in src_pri[s].most_common(3))
    print("%-28s %9d entries  %10s  %s  (%s)" % (s[:28], src_n[s], mb(b), pct(b), mix))
rest = total_b - sum(b for _, b in src_b.most_common(top))
print("%-28s %9s          %10s  %s" % ("all other sources", "", mb(rest), pct(rest)))
print("\n---- Message kinds of the top 5 sources (numbers and addresses blanked as #) ----")
for s, _ in src_b.most_common(5):
    print("%s:" % s)
    for k, n in kinds[s].most_common(5):
        print("  %8d  %s" % (n, k))
print("\n---- Per priority ----")
for p in ["emerg", "alert", "crit", "err", "warning", "notice", "info", "debug"]:
    if pri_n[p]:
        print("%-8s %9d entries" % (p, pri_n[p]))
if sieve:
    print("\n---- Sieved timeline (window %s; %s; one line per source and message kind: count, first-last time) ----"
          % (sieve_label, "source " + only_src if only_src else "all sources"))
    fmt = "%H:%M:%S" if sieve < 86400 else "%m-%d %H:%M:%S"
    per_win = defaultdict(list)
    for (win, src, kind), (n, first, last) in sieved.items():
        per_win[win].append((first, n, last, src, kind))
    shown = cut = 0
    for win in sorted(per_win):
        rows = sorted(per_win[win])
        if shown >= max_lines:
            cut += len(rows); continue
        start = time.strftime("%Y-%m-%d %H:%M", time.gmtime(win * sieve))
        print("%s  (%d entries, %d kinds)" % (start, sum(r[1] for r in rows), len(rows)))
        for first, n, last, src, kind in rows:
            if shown >= max_lines:
                cut += 1; continue
            print("  %7d  %s-%s  %s: %s" % (n, time.strftime(fmt, time.localtime(first)), time.strftime(fmt, time.localtime(last)), src, kind))
            shown += 1
    if not sieved:
        print("(no entries%s)" % (" from source " + only_src if only_src else ""))
    if cut:
        print("... %d more lines not shown (narrow with --since or --source, or raise --max-lines)" % cut)
' >> "$OUT" 2>&1 || line "(counting failed)"

STATUS="OK (read-only report)"
