#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329,SC2004,SC2046,SC2086  # parameters set by lib/params.sh, link fields by links_parse; trap handlers;
#   array indexes written as [$k] for bash 3.2 readers; curl's fields ($BC) are split on purpose
# link-monitor.sh v1.0 - long-running monitor of every vless:// link of a file from the network this Mac is on.
# The macOS port of the Windows kit's phase2c-monitor.ps1 (v1.1 behaviour plus the v1.2 large download).
#
# Every --interval seconds (one "cycle", default 2.5 min), for every link, through its own local Xray client:
#   - a tiny test page (--test-url)            is the tunnel alive?
#   - one blocked site of services.txt group A  does it reach what is needed? (any HTTP answer counts; filtering
#                                               shows as a timeout or a reset; the sites take turns)
#   - a download of --small-bytes               catches the ~16 KB freeze
# and, without the tunnel, --direct-url as a control (was this network itself up?). Every --big-every-th cycle also a
# download of --big-bytes per link: OK count and median Mbit/s, reported separately (the cycle verdict stays on the
# small checks). One short line per cycle on the screen; the evidence file is rewritten after every cycle, so it is
# useful even if the window is closed or the Mac sleeps; it is completed on --stop, Ctrl+C, a closed window or kill.
# links.txt is re-read every cycle: new or changed links are picked up without a restart.
# Per-link verdict: PASS after --need-minutes of cycles on a working network (default 3 h) including
# --need-evening-minutes between 19:00 and 23:00 local (default 1 h), with >= 97 % OK cycles and no outage of an hour.
# Never runs twice: a PID file in --log-dir (link-monitor.pid); a second start says so and exits 5.
# Keeps the Mac awake while it runs (caffeinate -i, built into macOS, no admin); the display may sleep.
# Stop: bash mac/link-monitor.sh --stop --log-dir DIR (asks the monitor to finish and waits), or Ctrl+C in its window.
# Works with the bash macOS ships (3.2) and built-in tools (curl, nc, unzip, shasum, caffeinate, perl).
# Usage:  bash mac/link-monitor.sh [--links] links.txt --bin-dir DIR --log-dir DIR [--services FILE] [--name NAME] [--interval 150]
#                                  [--hours 0] [--big-every 6] [--big-bytes 20M] [--small-bytes 1M] [--probe-url URL] ...
#         bash mac/link-monitor.sh --stop --log-dir DIR
# Exit: 0 stopped or completed (the verdict is in the log), 1 could not start (no links, ...), 2 wrong usage,
#       3 programs missing, 5 already running.
set -u

SCRIPT_VERSION="1.0"
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-links.sh
. "$root/mac/lib-links.sh"
p_def input      --links        pos1 file   -   "file with vless:// links, one per line (re-read every cycle)"
p_def bin_dir    --bin-dir      req  dir    -   "folder with the client programs: release archives with SHA256SUMS, or v2rayN's bin folder"
p_def out_dir    --log-dir      req  logdir -   "folder for the evidence file and the PID file"
p_def svc_file   --services     opt  file   -   "service list (lines 'GROUP URL'); the group A sites take turns"
p_def name       --name         opt  name   link-monitor "evidence file name: EVIDENCE-<name>-<time>.txt"
p_def interval   --interval     opt  int:5-3600 150 "seconds from one cycle to the next"
p_def hours      --hours        opt  int:0-240 0 "stop by itself after this many hours (0: run until stopped)"
p_def big_every  --big-every    opt  int:0-1000 6 "a large download every N-th cycle (0: never)"
p_def big_arg    --big-bytes    opt  size   20M "size of the large download"
p_def small_arg  --small-bytes  opt  size   1M  "size of the download in every cycle"
p_def probe_url  --probe-url    opt  url    https://proof.ovh.net/files/1Gb.dat "download source: a large file (a range is asked), or a URL with {bytes}"
p_def test_url   --test-url     opt  url    https://www.gstatic.com/generate_204 "tiny page that shows the tunnel is alive"
p_def direct_url --direct-url   opt  url    https://ya.ru/ "page opened without the tunnel (is this network up?)"
p_def need_min   --need-minutes opt  int:0-100000 180 "minutes of cycles a link needs for its verdict"
p_def need_eve   --need-evening-minutes opt int:0-240 60 "of which minutes between 19:00 and 23:00 local"
p_def stop_mode  --stop         bool -      -   "stop the running monitor of --log-dir and wait until its evidence is complete"
p_parse "$@"
if [ "$stop_mode" = 1 ]; then p_kind --links opt; p_kind --bin-dir opt; fi
P_SUMMARY_QUIET=1
p_complete
tobytes() { case "$1" in *K) echo $(( ${1%K} * 1000 )) ;; *M) echo $(( ${1%M} * 1000000 )) ;; *G) echo $(( ${1%G} * 1000000000 )) ;; *) echo "$1" ;; esac; }
big=$(tobytes "$big_arg"); small=$(tobytes "$small_arg")
pidfile="$out_dir/link-monitor.pid"; stopfile="$out_dir/link-monitor.stop"
kv() { sed -n "s/^$1=//p" "$2" 2>/dev/null | head -n 1; }   # KEY FILE -> value of a key=value line

is_monitor() {   # PID -> 0 when that process is a running link-monitor.sh
  [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ps -o command= -p "$1" 2>/dev/null | grep -q 'link-monitor\.sh'
}
leftovers() {   # WORKDIR -> stops clients a killed monitor left behind and removes its work folder (client configs)
  local w="$1"
  case "$w" in /tmp/monitor.*) ;; *) return 0 ;; esac   # only our own work folders
  pkill -f "^$w/" 2>/dev/null; rm -rf "$w"
}

# ---------------- --stop ----------------
if [ "$stop_mode" = 1 ]; then
  mpid=$(kv pid "$pidfile"); mev=$(kv evidence "$pidfile")
  if ! is_monitor "$mpid"; then
    [ -f "$pidfile" ] && { leftovers "$(kv work "$pidfile")"; rm -f "$pidfile"; }
    rm -f "$stopfile"; echo "The monitor is not running. Nothing to stop."; exit 0
  fi
  echo "Asking the monitor (PID $mpid) to stop and complete its evidence ..."
  date > "$stopfile"; kill -TERM "$mpid" 2>/dev/null
  for _ in $(seq 1 90); do is_monitor "$mpid" || break; sleep 1; done
  if is_monitor "$mpid"; then
    kill -KILL "$mpid" 2>/dev/null; sleep 1; leftovers "$(kv work "$pidfile")"; rm -f "$pidfile"
    echo "It did not stop within 90 seconds: stopped by force. Its evidence file has the results up to the last cycle."
  else echo "Stopped. Its evidence file is complete."; fi
  rm -f "$stopfile"
  [ -n "$mev" ] && echo "Evidence: $mev"
  exit 0
fi

# ---------------- single instance ----------------
stale=""
if [ -f "$pidfile" ]; then
  opid=$(kv pid "$pidfile")
  if is_monitor "$opid" && [ "$opid" != $$ ]; then
    echo "================================================================="
    echo " THE MONITOR IS ALREADY RUNNING. A second copy will not start."
    echo "================================================================="
    echo "  Process ID:  $opid"; echo "  Started:     $(kv started "$pidfile")"; echo "  Writing to:  $(kv evidence "$pidfile")"
    echo "  To restart it: stop it first (3-STOP-MONITOR.command, or: bash mac/link-monitor.sh --stop --log-dir $out_dir)."
    exit 5
  fi
  stale="the previous monitor (PID $opid, started $(kv started "$pidfile")) had ended without cleanup"
  leftovers "$(kv work "$pidfile")"; rm -f "$pidfile"
fi
rm -f "$stopfile"
stamp=$(date +%Y%m%d-%H%M%S); t_start=$(date +%s); started="$(date '+%Y-%m-%d %H:%M:%S %z')"
log="$out_dir/EVIDENCE-$name-$stamp.txt"
work=$(mktemp -d /tmp/monitor.XXXXXX) || exit 3
chmod 700 "$work"
if ! ( set -o noclobber; printf 'pid=%s\nstarted=%s\nevidence=%s\nwork=%s\n' $$ "$started" "$log" "$work" > "$pidfile" ) 2>/dev/null; then
  rm -rf "$work"; echo "The monitor is already starting in another window (PID file $pidfile). A second copy will not start."; exit 5
fi

# ---------------- state ----------------
S_NAME=(); S_DESC=(); S_IP=(); S_N=(); S_OK=(); S_PART=(); S_FAIL=(); S_NADJ=(); S_OKADJ=(); S_EVEN=(); S_EVEOK=()
S_STREAK=(); S_WORST=(); S_RESTARTS=(); S_MBPS=(); S_BIGN=(); S_BIGOK=(); S_BIGMBPS=()
L_LINE=(); L_STAT=(); C_PID=(); C_PORT=()
links_hash=""; cycles=0; direct_ok=0; eve_cycles=0; gaps=0; gap_sec=0; last_t=0
xray=""; xray_version="n/a"; awake="no"; cpid=""; spid=""; awpid=""; ending=""; group_a=()
: > "$work/events"; : > "$work/cycles"
event() { echo "$(date '+%Y-%m-%d %H:%M:%S')  $*" >> "$work/events"; }
[ -n "$stale" ] && event "Start: $stale; its PID file was taken over"
dur() { printf '%dh%02dm' $(( $1 / 3600 )) $(( $1 % 3600 / 60 )); }
pct() { if [ "$2" -gt 0 ]; then echo "$1 $2" | awk '{ printf "%.1f", 100 * $1 / $2 }'; else echo 0; fi; }
# shellcheck disable=SC2086  # $1 is a space-separated list of numbers
median() { [ -z "$1" ] && { echo "-"; return; }; local v; v=$(printf '%s\n' $1 | sort -n); echo "$v" | sed -n "$(( $(echo "$v" | wc -l) / 2 + 1 ))p"; }
evening() { local h; h=$(date +%H); h=${h#0}; [ "$h" -ge 19 ] && [ "$h" -lt 23 ]; }

bcurl() {   # MAXTIME OUTFILE [curl options...] URL -> sets BC="exit http size speed"; curl runs in the background and the
            # shell waits for it (never inside $(...)), so a stop signal is handled at once
  local m="$1" o="$2" rc=0; shift 2
  curl -s -o "$o" --connect-timeout 10 --max-time "$m" -w '%{http_code} %{size_download} %{speed_download}' "$@" > "$work/curl.out" 2>/dev/null &
  cpid=$!; wait "$cpid" || rc=$?; cpid=""
  BC="$rc $(cat "$work/curl.out" 2>/dev/null)"; [ "$(echo "$BC" | wc -w)" -eq 4 ] || BC="$rc 000 0 0"
}
mbit() { echo "$1" | awk '{ printf "%.1f", $1 * 8 / 1000000 }'; }

start_client() {   # J -> starts the Xray client of current link J; sets C_PID[J], C_PORT[J]; returns 1 if its port does not open
  local j="$1" port cfg
  links_parse "${L_LINE[$j]}"
  port=$(links_free_port $((21300 + 10 * j))); cfg="$work/c-$j.json"
  ( umask 077; links_xray_config "$port" "$lfp" > "$cfg" )
  "$xray" run -c "$cfg" > "$work/x-$j.log" 2>&1 &
  C_PID[$j]=$!; C_PORT[$j]=$port
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.5; done
  rm -f "$cfg"   # the config holds the client ID: gone as soon as Xray has read it
  nc -z 127.0.0.1 "$port" 2>/dev/null
}
stop_clients() { local p; for p in "${C_PID[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null; done; C_PID=(); }

stat_index() {   # NAME -> sets SI to the index of the link's statistics (kept across links.txt changes), created when new
  local i                # (sets a variable, not printed: a $(...) call would run in a subshell and lose the new entry)
  for i in "${!S_NAME[@]}"; do [ "${S_NAME[$i]}" = "$1" ] && { SI=$i; return; }; done
  i=${#S_NAME[@]}; S_NAME[$i]="$1"
  S_N[$i]=0; S_OK[$i]=0; S_PART[$i]=0; S_FAIL[$i]=0; S_NADJ[$i]=0; S_OKADJ[$i]=0; S_EVEN[$i]=0; S_EVEOK[$i]=0
  S_STREAK[$i]=0; S_WORST[$i]=0; S_RESTARTS[$i]=0; S_MBPS[$i]=""; S_BIGN[$i]=0; S_BIGOK[$i]=0; S_BIGMBPS[$i]=""
  S_DESC[$i]=""; S_IP[$i]=""; SI=$i
}
load_links() {   # -> 0 when links.txt changed (clients restarted), 1 when unchanged
  local h line j=0 k ip nm
  h=$(shasum -a 256 < "$input" 2>/dev/null | cut -c1-16)
  [ "$h" = "$links_hash" ] && return 1
  links_hash="$h"; stop_clients; L_LINE=(); L_STAT=(); C_PORT=()
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(links_trim "$line")
    case "$line" in vless://*) ;; *) continue ;; esac
    links_parse "$line" || continue
    if [ "$lsec" != reality ] || [ -z "$lpbk" ]; then event "links.txt: a line that is not a Reality link was skipped"; continue; fi
    nm="${lname:-link-$lport}"; stat_index "$nm"; k=$SI
    L_LINE[$j]="$line"; L_STAT[$j]=$k
    S_DESC[$k]="server port $lport, type $ltype, flow ${lflow:-none}, fp $lfp, camouflage $lsni, id $(links_mask "$luuid")"
    if start_client "$j"; then
      rm -f "$work/ip"; bcurl 15 "$work/ip" -x "socks5h://127.0.0.1:${C_PORT[$j]}" https://api.ipify.org
      ip=$(tr -d '[:space:]' < "$work/ip" 2>/dev/null)
      if [ -n "$ip" ] && [ "$ip" = "$lhostaddr" ]; then S_IP[$k]="exit address = server (OK)"
      elif [ -n "$ip" ]; then S_IP[$k]="exit address is NOT the server ($(links_mask "$ip"))"; else S_IP[$k]="exit address: no answer"; fi
    else S_IP[$k]="local client did not start"; fi
    event "Link loaded: $nm (${S_DESC[$k]}); ${S_IP[$k]}"
    j=$((j + 1))
  done < "$input"
  return 0
}

verdict() {   # K -> the verdict of link statistics K
  local k="$1" pa
  pa=$(pct "${S_OKADJ[$k]}" "${S_NADJ[$k]}")
  if [ $(( S_NADJ[k] * interval )) -ge $(( need_min * 60 )) ] && [ $(( eve_cycles * interval )) -ge $(( need_eve * 60 )) ]; then
    if awk -v p="$pa" 'BEGIN { exit !(p >= 97) }' && [ $(( S_WORST[k] * interval )) -lt 3600 ]; then echo PASS; else echo FAIL; fi
  elif [ "${S_NADJ[$k]}" -ge 8 ] && awk -v p="$pa" 'BEGIN { exit !(p < 50) }'; then echo "NOT YET (FAILING: under 50 % so far)"
  else echo "NOT YET (needs $(dur $((need_min * 60))) of cycles including $(dur $((need_eve * 60))) of evening)"; fi
}
overall() {   # -> PASS | PARTIAL | FAIL | INCOMPLETE over all links
  local k v p=0 f=0 y=0
  [ "${#S_NAME[@]}" -eq 0 ] && { echo INCOMPLETE; return; }
  for k in "${!S_NAME[@]}"; do v=$(verdict "$k"); case "$v" in PASS) p=$((p + 1)) ;; FAIL) f=$((f + 1)) ;; *) y=$((y + 1)) ;; esac; done
  if [ "$y" -gt 0 ]; then echo INCOMPLETE; elif [ "$f" -eq 0 ]; then echo PASS; elif [ "$p" -gt 0 ]; then echo PARTIAL; else echo FAIL; fi
}
write_evidence() {   # STATUS -> the evidence file, replaced as a whole (readers never see half a file)
  local k now span
  now=$(date +%s); span=$((now - t_start))
  {
    echo "==== EVIDENCE ===="
    echo "Script:     mac/link-monitor.sh v$SCRIPT_VERSION"
    echo "Run ID:     $name-$stamp"
    echo "Machine:    $(links_machine) (hash of the computer name)"
    echo "Started:    $started"
    echo "Updated:    $(date '+%Y-%m-%d %H:%M:%S %z') ($(dur "$span") running)"
    echo "Status:     $1"
    echo "$P_SUMMARY"
    echo "Keep-awake: $awake; client: $xray_version; links: ${#L_LINE[@]}; group A sites: ${#group_a[@]}"
    echo
    echo "---- Results ----"
    echo "Cycles: $cycles. This network (direct $direct_url) OK in $direct_ok of $cycles ($(pct "$direct_ok" "$cycles") %)."
    echo "Gaps (no cycle for over $(( interval * 5 / 2 )) s: Mac asleep or frozen): $gaps, total $(dur "$gap_sec")"
    echo "Evening coverage (19:00-23:00 local): about $(dur $((eve_cycles * interval)))"
    echo
    echo "Per link (OK = test page + blocked site + $small_arg download all passed in that cycle;"
    echo "\"network-adjusted\" leaves out cycles in which this network itself was down):"
    for k in "${!S_NAME[@]}"; do
      echo "  ${S_NAME[$k]}"
      echo "     ${S_DESC[$k]:-}; ${S_IP[$k]:-}"
      echo "     cycles ${S_N[$k]}: OK ${S_OK[$k]}, partial ${S_PART[$k]}, failed ${S_FAIL[$k]} -> $(pct "${S_OK[$k]}" "${S_N[$k]}") % (network-adjusted $(pct "${S_OKADJ[$k]}" "${S_NADJ[$k]}") %), evening $(pct "${S_EVEOK[$k]}" "${S_EVEN[$k]}") %"
      echo "     longest outage $(dur $((S_WORST[k] * interval))); client restarts ${S_RESTARTS[$k]}; median speed ($small_arg) $(median "${S_MBPS[$k]}") Mbit/s"
      echo "     large download ($big_arg every ${big_every}th cycle): OK ${S_BIGOK[$k]} of ${S_BIGN[$k]}, median $(median "${S_BIGMBPS[$k]}") Mbit/s"
      echo "     VERDICT: $(verdict "$k")"
    done
    echo
    echo "---- Events ----"; if [ -s "$work/events" ]; then cat "$work/events"; else echo "(none)"; fi
    echo
    echo "---- Cycles (time, cycle, direct, then per link: test page/blocked site/download,Mbit/s [large download]) ----"
    cat "$work/cycles"
    echo "==== END ===="
  } > "$log.tmp" 2>/dev/null && mv -f "$log.tmp" "$log" || echo "WARNING: could not write the evidence file $log" >&2
}

check_link() {   # J BIGCYCLE AURL DIRECTOK -> one cycle's checks of current link J; appends to the cycle and screen lines
  local j="$1" bigc="$2" aurl="$3" dok="$4" k="${L_STAT[$1]}" r1 r2 r3 rb ok1=0 ok2=0 ok3=0 nok mark px bnote="" m3
  if [ -z "${C_PID[$j]:-}" ] || ! kill -0 "${C_PID[$j]}" 2>/dev/null; then
    S_RESTARTS[$k]=$((S_RESTARTS[k] + 1)); event "${S_NAME[$k]}: the local client had exited; restarted"; start_client "$j"
  fi
  px="socks5h://127.0.0.1:${C_PORT[$j]}"
  bcurl 15 /dev/null -x "$px" "$test_url"; set -- $BC; r1="e$1h$2"; [ "$1" = 0 ] && case "$2" in 200|204) ok1=1 ;; esac
  bcurl 15 /dev/null -x "$px" -A 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15' "$aurl"; set -- $BC; r2="e$1h$2"
  [ "$1" = 0 ] && case "$2" in [1-5][0-9][0-9]) ok2=1 ;; esac   # any HTTP answer: the site was reached
  bcurl 40 /dev/null -x "$px" $(links_dl_range "$small" "$probe_url") "$(links_dl_url "$small" "$probe_url")"; set -- $BC; m3=$(mbit "$4"); r3="${3%.*}B"
  [ "$1" = 0 ] && [ "${3%.*}" -eq "$small" ] && { ok3=1; r3=ok; S_MBPS[$k]="${S_MBPS[$k]} $m3"; }
  if [ "$bigc" = 1 ]; then
    bcurl 180 /dev/null -x "$px" $(links_dl_range "$big" "$probe_url") "$(links_dl_url "$big" "$probe_url")"; set -- $BC; S_BIGN[$k]=$((S_BIGN[k] + 1))
    if [ "$1" = 0 ] && [ "${3%.*}" -eq "$big" ]; then S_BIGOK[$k]=$((S_BIGOK[k] + 1)); rb="$(mbit "$4")"; S_BIGMBPS[$k]="${S_BIGMBPS[$k]} $rb"; bnote=" [big ok $rb]"
    else bnote=" [big FAIL ${3%.*}B e$1]"; fi
  fi
  nok=$((ok1 + ok2 + ok3)); S_N[$k]=$((S_N[k] + 1))
  if [ "$nok" -eq 3 ]; then mark="+"; S_OK[$k]=$((S_OK[k] + 1)); elif [ "$nok" -gt 0 ]; then mark="~"; S_PART[$k]=$((S_PART[k] + 1)); else mark="x"; S_FAIL[$k]=$((S_FAIL[k] + 1)); fi
  if [ "$dok" = 1 ]; then S_NADJ[$k]=$((S_NADJ[k] + 1)); [ "$nok" -eq 3 ] && S_OKADJ[$k]=$((S_OKADJ[k] + 1)); fi
  if evening; then S_EVEN[$k]=$((S_EVEN[k] + 1)); [ "$nok" -eq 3 ] && S_EVEOK[$k]=$((S_EVEOK[k] + 1)); fi
  if [ "$nok" -eq 0 ] && [ "$dok" = 1 ]; then S_STREAK[$k]=$((S_STREAK[k] + 1)); [ "${S_STREAK[$k]}" -gt "${S_WORST[$k]}" ] && S_WORST[$k]=${S_STREAK[$k]}
  elif [ "$nok" -gt 0 ]; then S_STREAK[$k]=0; fi
  [ "$ok1" = 1 ] && r1=ok; [ "$ok2" = 1 ] && r2=ok
  cyc_line="$cyc_line ${S_NAME[$k]}=$r1/$r2/$r3,$m3$bnote"
  scr_line="$scr_line  $(printf '%.12s' "${S_NAME[$k]}") $mark $(pct "${S_OK[$k]}" "${S_N[$k]}" | cut -d. -f1)%${bnote}"
}
one_cycle() {
  local t0 j dok=0 aurl bigc=0
  cycles=$((cycles + 1)); t0=$(date +%s)
  if [ "$last_t" -gt 0 ] && [ $((t0 - last_t)) -gt $((interval * 5 / 2)) ]; then gaps=$((gaps + 1)); gap_sec=$((gap_sec + t0 - last_t)); fi
  last_t=$t0
  if load_links && [ "$cycles" -gt 1 ]; then echo "$(date +%H:%M)  links.txt changed: now ${#L_LINE[@]} link(s)"; fi
  bcurl 12 /dev/null "$direct_url"; set -- $BC
  [ "$1" = 0 ] && case "$2" in [1-5][0-9][0-9]) dok=1 ;; esac
  [ "$dok" = 1 ] && direct_ok=$((direct_ok + 1)); evening && eve_cycles=$((eve_cycles + 1))
  aurl="${group_a[$(( (cycles - 1) % ${#group_a[@]} ))]}"
  [ "$big_every" -gt 0 ] && [ $((cycles % big_every)) -eq 0 ] && bigc=1
  cyc_line="$(date '+%Y-%m-%dT%H:%M:%S') #$cycles direct=$([ "$dok" = 1 ] && echo ok || echo "e$1h$2")"; scr_line=""
  for j in "${!L_LINE[@]}"; do check_link "$j" "$bigc" "$aurl" "$dok"; done
  echo "$cyc_line" >> "$work/cycles"
  printf '%s  #%-4s%s  network %s  | up %s\n' "$(date -r "$t0" +%H:%M)" "$cycles" "$scr_line" "$([ "$dok" = 1 ] && echo + || echo x)" "$(dur $(( $(date +%s) - t_start )))"
  write_evidence "INCOMPLETE (RUNNING: rewritten after every cycle; if Updated is old, the monitor was closed or the Mac slept)"
}

end_run() {   # REASON [EXITCODE] - completes the evidence, cleans up, exits
  [ -n "$ending" ] && return; ending="$1"
  [ -n "$cpid" ] && kill "$cpid" 2>/dev/null; [ -n "$spid" ] && kill "$spid" 2>/dev/null
  stop_clients; [ -n "$awpid" ] && kill "$awpid" 2>/dev/null
  event "Monitor ended: $1"
  write_evidence "$(overall) ($1 after $(dur $(( $(date +%s) - t_start ))))"
  rm -rf "$work"; rm -f "$pidfile" "$stopfile"
  echo; echo "Status: $(overall) ($1)"; echo "EVIDENCE FILE TO SEND BACK: $log"
}
on_term() { if [ -f "$stopfile" ]; then end_run "STOPPED (by the stop command)"; else end_run "STOPPED (killed)"; fi; trap - TERM EXIT; exit 0; }
trap 'end_run "STOPPED (Ctrl+C)"; trap - INT EXIT; kill -INT $$' INT
trap on_term TERM
trap 'end_run "STOPPED (window closed)"; trap - HUP EXIT; exit 0' HUP
trap 'end_run "ENDED (unexpected exit)"' EXIT

# ---------------- run ----------------
if ! links_clients "$bin_dir" xray "$work"; then end_run "FAILED: no Xray client in $bin_dir"; trap - EXIT; exit 3; fi
xray="$LINKS_XRAY"; xray_version=$("$xray" version 2>/dev/null | head -n 1 | cut -d' ' -f1-2)
if [ -n "$svc_file" ]; then
  while read -r g u _; do [ "$g" = A ] && case "$u" in http://*|https://*) group_a[${#group_a[@]}]="$u" ;; esac; done < <(tr -d '\r' < "$svc_file")
fi
[ "${#group_a[@]}" -gt 0 ] || group_a=(https://www.youtube.com/)
if command -v caffeinate >/dev/null 2>&1; then caffeinate -i -w $$ & awpid=$!; awake="yes (caffeinate -i)"; else event "Could not keep the Mac awake (no caffeinate)"; fi
load_links
if [ "${#L_LINE[@]}" -eq 0 ]; then
  echo "No vless:// Reality links in $input. Paste the lines from your password manager, save, start again."
  end_run "FAILED: no links"; trap - EXIT; exit 1
fi
echo "================================================================="
echo " LINK MONITOR v$SCRIPT_VERSION   started $(date '+%Y-%m-%d %H:%M')"
echo "================================================================="
echo " Evidence file (updated every cycle): $log"
echo " One line every $interval s:  + all OK   ~ partly   x failed;  [big ...] the large download"
echo " To stop: 3-STOP-MONITOR.command, or Ctrl+C here. Leave Remote Desktop by closing it, do NOT log out."
[ -n "$stale" ] && echo " Note: $stale."
echo
event "Monitor started. Keep-awake: $awake"
write_evidence "INCOMPLETE (RUNNING: starting)"
while :; do
  one_cycle
  if [ "$hours" -gt 0 ] && [ $(( $(date +%s) - t_start )) -ge $((hours * 3600)) ]; then end_run "COMPLETED (planned duration reached)"; trap - EXIT; exit 0; fi
  next=$(( last_t + interval - $(date +%s) )); [ "$next" -lt 1 ] && next=1
  sleep "$next" & spid=$!; wait "$spid"; spid=""
done
