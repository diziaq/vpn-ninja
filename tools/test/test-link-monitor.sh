#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2329  # "check && ok || bad": ok never fails; cleanup runs from the EXIT trap
# Test for mac/link-monitor.sh, run by the bash macOS ships (3.2), against a throwaway Xray server (lib-test-xray.sh)
# with short cycles: pass with the large download, second start refused, --stop, server down and back, a crashed
# local client restarted, Ctrl+C, kill, closed window (HUP), a monitor killed hard (-9) and its PID file taken over,
# no links, no secrets in output or evidence. The "direct" control is a local web server (no request leaves this Mac
# without the tunnel). Needs Docker, internet (through the test server) and .private/work/downloads/macos/.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
web=""; mon=""; rs=""
# shellcheck source=tools/test/lib-test-xray.sh
. "$root/tools/test/lib-test-xray.sh"
cleanup() {
  set +e   # clean up everything, whatever fails
  [[ -n "$mon" ]] && kill -KILL "$mon" 2>/dev/null
  pkill -f '^/tmp/monitor\.[A-Za-z0-9]*/xray/xray run' 2>/dev/null || true   # clients of a monitor this test killed hard
  [[ -n "$xs_cid" ]] && docker rm -f "$xs_cid" >/dev/null 2>&1; [[ -n "$web" ]] && kill "$web" 2>/dev/null; [[ -n "$rs" ]] && kill "$rs" 2>/dev/null; rm -rf -- "$tmp"; true
}
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
bin="$root/.private/work/downloads/macos"
M="$root/mac/link-monitor.sh"

echo "Throwaway Xray server..."
xs_start 20643 28643
rs=$(xs_range_server 20690); export VPN_PROBE_URL="http://host.docker.internal:20690/1Gb.dat"   # not a public test file (HTTP 429)
printf '# list\nX https://www.wikipedia.org/\nA https://www.example.com/\nA https://www.wikipedia.org/\n' > "$tmp/services.txt"
mkdir -p "$tmp/www"; echo hello > "$tmp/www/index.html"
python3 -m http.server 20680 --bind 127.0.0.1 --directory "$tmp/www" >/dev/null 2>&1 & web=$!
common=(--bin-dir "$bin" --services "$tmp/services.txt" --interval 5 --small-bytes 100K --big-bytes 500K --big-every 2
        --direct-url http://127.0.0.1:20680/ --name phase2c-monitor)
start() {   # LOGDIR [more options] -> starts the monitor in the background; mon = its PID
  local d="$1"; shift
  /bin/bash "$M" "$tmp/links.txt" --log-dir "$tmp/$d" "${common[@]}" "$@" > "$tmp/$d.out" 2>&1 &
  mon=$!
}
evid() { find "$tmp/$1" -name 'EVIDENCE-phase2c-monitor-*.txt' 2>/dev/null | head -n 1; }
wait_cycles() {   # LOGDIR N -> waits (90 s at most) until the evidence lists N cycles
  local e
  for _ in $(seq 1 90); do e=$(evid "$1"); [[ -n "$e" ]] && [[ "$(grep -c '^20[0-9-]*T[0-9:]* #' "$e")" -ge "$2" ]] && return 0; sleep 1; done
  return 1
}
gone() { for _ in $(seq 1 30); do kill -0 "$1" 2>/dev/null || return 0; sleep 1; done; return 1; }
nosecret() { ! grep -q "$xs_uuid\|$xs_pub" "$@"; }
clients_left() { pgrep -f '^/tmp/monitor\.[A-Za-z0-9]*/xray/xray run' >/dev/null; }

# 1. pass, large download, second start refused, --stop; verdict PASS with the thresholds set to 0
start a --need-minutes 0 --need-evening-minutes 0
wait_cycles a 4 && ok "4 cycles of 5 s" || { bad "cycles"; tail -n 20 "$tmp/a.out"; }
e=$(evid a)
grep -q '^Status:     INCOMPLETE (RUNNING' "$e" && grep -q '^Keep-awake: yes (caffeinate -i)' "$e" && ok "evidence rewritten while running, Mac kept awake" || bad "running evidence"
pgrep -f "caffeinate -i -w $mon" >/dev/null && ok "caffeinate runs for the monitor's PID" || bad "no caffeinate"
rc=0; /bin/bash "$M" "$tmp/links.txt" --log-dir "$tmp/a" "${common[@]}" > "$tmp/a2.out" 2>&1 || rc=$?
[[ "$rc" -eq 5 ]] && grep -q 'ALREADY RUNNING' "$tmp/a2.out" && [[ "$(find "$tmp/a" -name 'EVIDENCE-*' | wc -l)" -eq 1 ]] \
  && ok "second start refused (exit 5), no second evidence file" || { bad "second start (exit $rc)"; cat "$tmp/a2.out"; }
rc=0; /bin/bash "$M" --stop --log-dir "$tmp/a" > "$tmp/stop.out" 2>&1 || rc=$?
gone "$mon" && [[ "$rc" -eq 0 ]] && grep -q 'Stopped. Its evidence file is complete.' "$tmp/stop.out" && ok "--stop: monitor ended, says the evidence is complete" || { bad "--stop (exit $rc)"; cat "$tmp/stop.out"; }
grep -q '^Status:     PASS (STOPPED (by the stop command) after' "$e" && grep -q '^==== END ====' "$e" && ok "final evidence: PASS, stopped by the stop command" || { bad "final status"; grep '^Status' "$e"; }
[[ "$(grep -c 'VERDICT: PASS' "$e")" -eq 2 ]] && grep -q 'large download (500K every 2th cycle): OK [1-9]' "$e" && grep -q '\[big ok ' "$e" \
  && grep -q 'test-vision=ok/ok/ok' "$e" && grep -q 'test-xhttp=ok/ok/ok' "$e" && grep -q 'exit address = server (OK)\|exit address is NOT the server' "$e" \
  && ok "both links OK each cycle; large download counted separately" || { bad "per-link results"; sed -n '/---- Results/,/---- Events/p' "$e"; }
[[ ! -f "$tmp/a/link-monitor.pid" ]] && ! clients_left && nosecret "$e" "$tmp/a.out" && ok "PID file removed, no client left, no secrets" || bad "cleanup or secrets"
rc=0; /bin/bash "$M" --stop --log-dir "$tmp/a" > "$tmp/stop2.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'not running' "$tmp/stop2.out" && ok "--stop when nothing runs: says so" || bad "second --stop"

# 2. server down and back, a crashed local client, then Ctrl+C (default thresholds: verdict not yet)
set -m
start b
wait_cycles b 1 || bad "first cycle (b)"
xs_down; wait_cycles b 3 || true
xs_up
cl=$(pgrep -f '^/tmp/monitor\.[A-Za-z0-9]*/xray/xray run' | head -n 1)
[[ -n "$cl" ]] && kill "$cl"
wait_cycles b 6 || true
kill -INT "$mon" 2>/dev/null; gone "$mon" || bad "Ctrl+C did not end the monitor"
set +m
e=$(evid b)
grep -q '^Status:     INCOMPLETE (STOPPED (Ctrl+C) after' "$e" && grep -q 'VERDICT: NOT YET' "$e" && ok "Ctrl+C: evidence complete, verdict NOT YET (under 3 h)" || { bad "Ctrl+C evidence"; grep '^Status' "$e"; }
grep -q 'test-vision=e[0-9]*h[0-9]*/e' "$e" && grep -Eq 'failed [1-9]' "$e" && ok "server down: failed cycles recorded" || { bad "server down"; sed -n '/---- Cycles/,$p' "$e"; }
tail -n 3 "$e" | grep -q 'test-vision=ok/ok/ok' && ok "server back: OK again" || { bad "recovery"; sed -n '/---- Cycles/,$p' "$e"; }
grep -q 'the local client had exited; restarted' "$e" && grep -q 'client restarts 1' "$e" && ok "crashed local client restarted and counted" || bad "client restart"
! clients_left && [[ ! -f "$tmp/b/link-monitor.pid" ]] && ok "after Ctrl+C: no client, no PID file" || bad "Ctrl+C cleanup"

# 3. kill (TERM) and a closed window (HUP)
start c; wait_cycles c 1 || true; kill -TERM "$mon"; gone "$mon" || true
grep -q '^Status:     INCOMPLETE (STOPPED (killed) after' "$(evid c)" && ok "kill: evidence complete" || bad "TERM"
start d; wait_cycles d 1 || true; kill -HUP "$mon"; gone "$mon" || true
grep -q '^Status:     INCOMPLETE (STOPPED (window closed) after' "$(evid d)" && ok "closed window: evidence complete" || bad "HUP"

# 4. killed hard (-9): PID file and clients left; the next start takes over and cleans up
start e; wait_cycles e 1 || true; kill -KILL "$mon"; gone "$mon" || true
clients_left && [[ -f "$tmp/e/link-monitor.pid" ]] && ok "after kill -9: PID file and client left behind (as expected)" || bad "kill -9 setup"
grep -q '^Status:     INCOMPLETE (RUNNING' "$(evid e)" && ok "after kill -9 the evidence still holds the last cycle" || bad "evidence after kill -9"
sleep 1; start e
for _ in $(seq 1 60); do [[ "$(grep -l ' #1 direct=' "$tmp"/e/EVIDENCE-*.txt 2>/dev/null | wc -l | tr -d ' ')" -eq 2 ]] && break; sleep 1; done   # the new one's first cycle
[[ "$(find "$tmp/e" -name 'EVIDENCE-*' | wc -l)" -eq 2 ]] && grep -q 'had ended without cleanup' "$tmp/e.out" && ok "next start takes the stale PID file over" || { bad "stale takeover"; cat "$tmp/e.out"; }
[[ "$(pgrep -f '^/tmp/monitor\.[A-Za-z0-9]*/xray/xray run' | wc -l | tr -d ' ')" -eq 2 ]] && ok "the old client was stopped (2 clients: the new monitor's)" || bad "leftover clients"
/bin/bash "$M" --stop --log-dir "$tmp/e" > /dev/null 2>&1; gone "$mon" || true; mon=""
! clients_left && ok "stopped: no client left" || bad "clients after stop"

# 5. no links: ends at once with an evidence file that says why
printf '# nothing yet\n' > "$tmp/empty.txt"
rc=0; /bin/bash "$M" "$tmp/empty.txt" --log-dir "$tmp/f" "${common[@]}" > "$tmp/f.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'FAILED: no links' "$(evid f)" && [[ ! -f "$tmp/f/link-monitor.pid" ]] && ok "no links: exit 1, evidence says so" || bad "no links (exit $rc)"
rc=0; P_NONINTERACTIVE=1 /bin/bash "$M" "$tmp/links.txt" > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "missing --bin-dir/--log-dir without a terminal: exit 2" || bad "missing parameters (exit $rc)"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; exit 0; else echo "$fails FAILED"; exit 1; fi
