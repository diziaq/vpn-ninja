#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# syn-watch.sh v1.1 - do connection attempts from a given network reach this server, and does it answer them?
#
# Server C's address went dark on Russian networks on 2026-12-10 while it served fine from abroad. A capture here,
# while mac/path-compare.sh sends attempts from the Russian line, tells where they die:
#   NONE ARRIVE        no attempt from --src reached the server: dropped on the way here;
#   ARRIVE, ANSWERED   they arrive and the server answers (SYN-ACK): the answers are dropped on the way back;
#   ARRIVE, NO ANSWER  they arrive and nothing answers: the server itself (firewall, service) refuses.
# Two steps, because the capture must outlast the SSH session that starts it (the user then switches networks):
#   --start   capture connection attempts (SYN) and answers (SYN-ACK) on --ports for --minutes, in the background
#             (tcpdump, headers only, at most 20000 packets), into --dir; returns at once;
#   --report  stop a capture still running, then count attempts and answers per source; --src picks one network.
# Changes nothing on the server except files in --dir. Needs root (tcpdump) and tcpdump installed (not installed
# here: install it with apt-get install tcpdump, or let it be).
# Writes --dir/EVIDENCE-syn-watch-<time>.txt for each step.
#
# Usage:  bash syn-watch.sh --start [--minutes 6] [--ports 22,443,8443] [--dir /root/syn-watch]
#         bash syn-watch.sh --report [--src 198.51.100.7] [--dir /root/syn-watch]
# Exit: 0 done, 1 failed, 2 wrong usage.
# v1.1: the capture's end time read from its last complete line (2026-12-10: a line cut by the stop left it blank).
set -u
here=$(cd "$(dirname "$0")" && pwd)
params="$here/params.sh"; [ -f "$params" ] || params="$here/../lib/params.sh"
# shellcheck source=lib/params.sh
. "$params"
p_def start   --start   bool -        -               "start a capture in the background"
p_def report  --report  bool -        -               "stop the capture and report"
p_def minutes --minutes opt  int:1-30 6               "how long the capture runs"
p_def seconds --seconds opt  int:0-1800 0             "length in seconds instead (tests)"
p_def ports   --ports   opt  str      22,443,8443     "ports to watch, comma-separated"
p_def from_ip --src     opt  ip       -               "the network's address to look for (what websites see from it)"
p_def dir     --dir     opt  str      /root/syn-watch "folder for the capture and the logs"
p_parse "$@"
p_complete
[ "$start$report" = 10 ] || [ "$start$report" = 01 ] || { echo "give exactly one of --start, --report" >&2; exit 2; }
case "$ports" in *[!0-9,]*|,*|*,|*,,*|"") echo "--ports: numbers separated by commas" >&2; exit 2 ;; esac
mkdir -p -- "$dir" && chmod 700 "$dir" || { echo "cannot use --dir $dir" >&2; exit 1; }

log="$dir/EVIDENCE-syn-watch-$(date -u +%Y%m%d-%H%M%S).txt"
exec > >(tee "$log") 2>&1
echo "==== EVIDENCE ===="
echo "Script:     syn-watch.sh v1.1 ($([ "$start" = 1 ] && echo start || echo report))"
echo "Run ID:     $(date -u +%Y%m%d-%H%M%S)"
echo "Machine:    $(hostname | sha256sum | cut -c1-12)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
echo "$P_SUMMARY"
finish() { echo; echo "Status:     $1"; echo "==== END ===="; echo "EVIDENCE FILE: $log"; exit "$2"; }
cap="$dir/capture.txt"; pidf="$dir/capture.pid"
running() { [ -s "$pidf" ] && kill -0 "$(cat "$pidf")" 2>/dev/null; }

if [ "$start" = 1 ]; then
  command -v tcpdump > /dev/null || { echo "tcpdump is not installed (apt-get install tcpdump)"; finish "FAILED (no tcpdump)" 1; }
  running && { echo "a capture is already running (pid $(cat "$pidf")); --report stops it"; finish "FAILED (already running)" 1; }
  len=$((seconds > 0 ? seconds : minutes * 60))
  pf=""; for p in $(echo "$ports" | tr ',' ' '); do pf="${pf:+$pf or }port $p"; done
  filter="tcp and ($pf) and (tcp[tcpflags] & tcp-syn != 0)"
  : > "$cap"
  setsid timeout "$len" tcpdump -n -l -tttt -i any -c 20000 "$filter" > "$cap" 2> "$dir/tcpdump.err" < /dev/null &
  echo $! > "$pidf"
  sleep 2
  if running; then
    echo "  capturing: $filter"
    echo "  for $len s, until about $(date -u -d "+$len seconds" +%H:%M:%S 2>/dev/null) UTC; then run --report"
    finish "STARTED" 0
  fi
  sed 's/^/  /' "$dir/tcpdump.err"; finish "FAILED (tcpdump did not start)" 1
fi

# --report
if running; then kill "$(cat "$pidf")" 2>/dev/null; sleep 1; echo "  the capture was still running: stopped"; fi
rm -f -- "$pidf"
[ -f "$cap" ] || { echo "  no capture in $dir: run --start first"; finish "FAILED (no capture)" 1; }
echo "  capture: $(wc -l < "$cap") packets, $(awk 'NF >= 2 {print $1, $2; exit}' "$cap") to $(awk 'NF >= 2 {l = $1 " " $2} END {print l}' "$cap")"
# Lines: "DATE TIME IFACE In|Out IP SRC.PORT > DST.PORT: Flags [S] ..." (any interface adds In/Out; plain lines lack it).
awk '{ for (i = 1; i <= NF; i++) if ($i == ">") { s = $(i - 1); d = $(i + 1); sub(/:$/, "", d) }
       f = ($0 ~ /Flags \[S\.\]/) ? "answer" : (($0 ~ /Flags \[S\]/) ? "attempt" : "")
       if (f == "") next
       sip = s; sub(/\.[0-9]+$/, "", sip); dip = d; sub(/\.[0-9]+$/, "", dip)
       if (f == "attempt") att[sip]++; else ans[dip]++ }
     END { for (a in att) printf "%s %d %d\n", a, att[a], ans[a] + 0 }' "$cap" | sort -k2,2nr > "$dir/sources.txt"
echo
echo "  attempts and answers per source (top 15): address attempts answers"
head -n 15 "$dir/sources.txt" | sed 's/^/    /'
if [ -n "$from_ip" ]; then
  line=$(awk -v s="$from_ip" '$1 == s' "$dir/sources.txt")
  att=$(echo "$line" | awk '{print $2 + 0}'); ans=$(echo "$line" | awk '{print $3 + 0}')
  echo; echo "  from $from_ip: $att attempts, $ans answers"
  grep -F " $from_ip." "$cap" | head -n 6 | sed 's/^/    /'
  if [ "$att" -eq 0 ]; then echo "  NONE ARRIVE: nothing from $from_ip reached this server: dropped on the way here."; finish "NONE ARRIVE" 0
  elif [ "$ans" -gt 0 ]; then echo "  ARRIVE, ANSWERED: the server answered $ans times: the answers die on the way back."; finish "ARRIVE, ANSWERED" 0
  else echo "  ARRIVE, NO ANSWER: attempts arrive and nothing answers: look at this server (firewall, service)."; finish "ARRIVE, NO ANSWER" 0
  fi
fi
finish "REPORTED (no --src given)" 0
