#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2329  # "check && ok || bad": ok never fails; cleanup runs from the EXIT trap
# Test for mac/smoke-links.sh, run by the bash macOS ships (3.2), against a throwaway Xray server (lib-test-xray.sh):
# pass (GO), one link down (PARTIAL), server down / closed port / silent server (STOP), each within the 2-minute limit,
# the watchdog on a run that would take longer, Ctrl+C, no secrets in output or log. Needs Docker, internet, and the
# macOS client programs in .private/work/downloads/macos/.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
silent=""; rs=""
# shellcheck source=tools/test/lib-test-xray.sh
. "$root/tools/test/lib-test-xray.sh"
cleanup() { set +e; [[ -n "$xs_cid" ]] && docker rm -f "$xs_cid" >/dev/null 2>&1; [[ -n "$silent" ]] && kill "$silent" 2>/dev/null; [[ -n "$rs" ]] && kill "$rs" 2>/dev/null; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
bin="${VPN_DOWNLOADS:-$root/.private/work/downloads}/macos"   # VPN_DOWNLOADS: another checkout's folder (a worktree has none)
smoke() {   # NAME LINKS [more options] -> runs the script; sets rc, el (seconds), out, slog
  local name="$1" links="$2" t0; shift 2
  t0=$(date +%s); rc=0
  /bin/bash "$root/mac/smoke-links.sh" "$links" --bin-dir "$bin" --log-dir "$tmp/$name" "$@" > "$tmp/$name.out" 2>&1 || rc=$?
  el=$(( $(date +%s) - t0 )); out="$tmp/$name.out"
  slog=$(find "$tmp/$name" -name 'EVIDENCE-smoke-*.txt' 2>/dev/null | head -n 1)
}
nosecret() { ! grep -q "$xs_uuid\|$xs_pub" "$out" ${slog:+"$slog"}; }

echo "Throwaway Xray server..."
xs_start 20543 28543
rs=$(xs_range_server 20590); export VPN_PROBE_URL="http://host.docker.internal:20590/1Gb.dat"   # not a public test file (HTTP 429)

smoke pass "$tmp/links.txt"
[[ "$rc" -eq 0 && "$el" -lt 120 ]] && grep -qx 'SMOKE: GO - at least one link carries traffic; run the full test (step 1).' "$out" \
  && ok "two links: GO in ${el} s" || { bad "pass run (exit $rc, ${el} s)"; tail -n 20 "$out"; }
[[ "$(grep -c 'OK    xray fp=firefox' "$out")" -eq 2 && "$(grep -c 'OK    sing-box fp=firefox' "$out")" -eq 1 ]] \
  && ok "Xray firefox for both links, sing-box only for Vision" || bad "client lines"
[[ -n "$slog" ]] && grep -q '^Status:     PASS' "$slog" && grep -q '^Script:     mac/smoke-links.sh v1.2' "$slog" && grep -q '^Machine:    [0-9a-f]\{12\}' "$slog" \
  && grep -q '^Parameters:' "$slog" && nosecret && ok "evidence EVIDENCE-smoke-*: header, PASS, no secrets" || bad "pass evidence"

{ cat "$tmp/links.txt"; xs_link vision 127.0.0.1 20599 closed-port; } > "$tmp/mixed.txt"
smoke mixed "$tmp/mixed.txt"
[[ "$rc" -eq 1 && "$el" -lt 120 ]] && grep -q '^SMOKE: PARTIAL - failed: link 3 closed-port (no TCP); run the full test, it tells why.$' "$out" \
  && ok "one link on a closed port: PARTIAL naming it, ${el} s" || { bad "partial (exit $rc, ${el} s)"; cat "$out"; }

xs_down
smoke down "$tmp/links.txt"
[[ "$rc" -eq 4 && "$el" -lt 120 ]] && grep -qx 'SMOKE: STOP - no link carries traffic; send the evidence file now, do not run the full test.' "$out" \
  && grep -q '^Status:     FAIL' "$slog" && nosecret && ok "server down: STOP in ${el} s" || { bad "server down (exit $rc, ${el} s)"; tail -n 12 "$out"; }
xs_up

silent=$(xs_silent 20998)
{ xs_link vision 127.0.0.1 20998 silent-vision; xs_link xhttp 127.0.0.1 20998 silent-xhttp; } > "$tmp/silent.txt"
smoke silent "$tmp/silent.txt"
[[ "$rc" -eq 4 && "$el" -lt 120 ]] && grep -q '^SMOKE: STOP' "$out" && [[ "$(grep -c 'FAIL  .*no tunnel within 20 s' "$out")" -eq 3 ]] \
  && ok "silent server: STOP in ${el} s, three tunnels tried, 20 s each at most" || { bad "silent server (exit $rc, ${el} s)"; tail -n 12 "$out"; }

# more silent links than fit into the limit: the time limit ends the tunnels, the run still ends under 2 minutes
for i in 1 2 3 4 5 6; do xs_link vision 127.0.0.1 20998 "silent-$i"; done > "$tmp/many.txt"
smoke many "$tmp/many.txt"
[[ "$rc" -eq 4 && "$el" -lt 120 ]] && grep -q 'time limit' "$out" && grep -q '^SMOKE: STOP' "$out" && [[ -n "$slog" ]] \
  && ok "six silent links: time limit reached, STOP in ${el} s" || { bad "six silent links (exit $rc, ${el} s)"; tail -n 8 "$out"; }
smoke dog "$tmp/many.txt" --budget 30
[[ "$el" -lt 45 && -n "$slog" ]] && grep -q '^SMOKE: STOP' "$slog" && ok "--budget 30: over in ${el} s with a verdict in the log ($(sed -n 's/^Status:     //p' "$slog"))" \
  || { bad "budget 30 (exit $rc, ${el} s)"; tail -n 8 "$out"; }

# Ctrl+C: the log is written, marked INCOMPLETE, no client left
set -m
/bin/bash "$root/mac/smoke-links.sh" "$tmp/many.txt" --bin-dir "$bin" --log-dir "$tmp/int" > "$tmp/int.out" 2>&1 &
ipid=$!; sleep 8; kill -INT "$ipid" 2>/dev/null; wait "$ipid" 2>/dev/null || true
set +m
ilog=$(find "$tmp/int" -name 'EVIDENCE-smoke-*.txt' | head -n 1)
[[ -n "$ilog" ]] && grep -q '^Status:     INCOMPLETE (interrupted' "$ilog" && grep -q '^SMOKE: STOP' "$ilog" && ok "Ctrl+C: log written, INCOMPLETE, with a verdict" \
  || { bad "Ctrl+C log"; tail -n 5 "$tmp/int.out"; }
pgrep -f '/tmp/smoke\.' >/dev/null && bad "a client process survived" || ok "no client process left"

rc=0; P_NONINTERACTIVE=1 /bin/bash "$root/mac/smoke-links.sh" "$tmp/links.txt" > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "missing --bin-dir/--log-dir without a terminal: exit 2" || bad "missing parameters (exit $rc)"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; exit 0; else echo "$fails FAILED"; exit 1; fi
