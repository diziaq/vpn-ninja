#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2329  # "check && ok || bad": ok never fails; cleanup runs from the EXIT trap
# End-to-end test of the macOS probe package: builds the zip with tools/build-mac-probe.sh, unpacks it with ditto (as
# Finder does), marks it as downloaded (quarantine), pastes the links of a throwaway Xray server (lib-test-xray.sh)
# into links.txt, and runs the .command files in order with the bash macOS ships: 0 smoke, 1 tunnel test, 2 monitor
# (one cycle), 3 stop + summary. The service list of the unpacked copy is shortened to two sites (time); "open" is a
# stub (no Finder windows). Needs Docker, internet (through the test server) and the client archives in --cache
# (VPN_CACHE, default .private/work/downloads/macos).
# Usage: bash tools/test/test-mac-probe-package.sh [PACKAGE]   (default phase2b2c-c-READY-NOT-RUN)
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
pkg="${1:-phase2b2c-c-READY-NOT-RUN}"
cache="${VPN_CACHE:-$root/.private/work/downloads/macos}"
tmp=$(mktemp -d) || exit 2
mon=""; rs=""
# shellcheck source=tools/test/lib-test-xray.sh
. "$root/tools/test/lib-test-xray.sh"
cleanup() { set +e; [[ -n "$mon" ]] && kill "$mon" 2>/dev/null; [[ -n "$rs" ]] && kill "$rs" 2>/dev/null; [[ -n "$xs_cid" ]] && docker rm -f "$xs_cid" >/dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

echo "Build..."
rc=0; bash "$root/tools/build-mac-probe.sh" "$pkg" --cache "$cache" --dist-dir "$tmp/dist" > "$tmp/build.out" 2>&1 || rc=$?
zip=$(find "$tmp/dist" -name 'probe-*-mac-ru.zip' | head -n 1)
[[ "$rc" -eq 0 && -n "$zip" ]] && [[ "$(grep -c '^verified: ' "$tmp/build.out")" -eq 4 ]] && ok "zip built, 4 archives verified" || { bad "build (exit $rc)"; cat "$tmp/build.out"; exit 1; }
ditto -x -k "$zip" "$tmp/u"
p="$tmp/u/mac-probe"
(cd "$p/bin" && shasum -a 256 -c SHA256SUMS >/dev/null) && ok "unpacked: bin/SHA256SUMS matches" || bad "SHA256SUMS"
[[ -x "$p/0-SMOKE-TEST.command" && -x "$p/3-STOP-MONITOR.command" ]] && ok ".command files keep their execute bit" || bad "execute bits"
find "$p" -exec xattr -w com.apple.quarantine '0083;00000000;Safari;' {} \;
xattr -p com.apple.quarantine "$p/bin/SHA256SUMS" >/dev/null 2>&1 && ok "folder marked as downloaded (quarantine) for the test" || bad "could not set quarantine"
mkdir -p "$tmp/stub"; printf '#!/bin/sh\necho "open $*" >> "%s/open.calls"\n' "$tmp" > "$tmp/stub/open"; chmod 755 "$tmp/stub/open"
run() { (cd "$tmp" && PATH="$tmp/stub:$PATH" /bin/bash "$p/$1" < /dev/null > "$tmp/$1.out" 2>&1); }

rc=0; run 0-SMOKE-TEST.command || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'links.txt has no vless:// line yet' "$tmp/0-SMOKE-TEST.command.out" && ok "no links yet: says so, runs nothing" || bad "empty links.txt (exit $rc)"
xattr -r "$p" > "$tmp/xattr.txt" 2>/dev/null || true
! grep -q quarantine "$tmp/xattr.txt" && ok "quarantine removed from the whole folder by the first step" || bad "quarantine left"

echo "Throwaway Xray server..."
xs_start 20743 28743
rs=$(xs_range_server 20790)   # the .command files take VPN_PROBE_URL like any parameter: not a public test file (HTTP 429)
export VPN_PROBE_URL="http://host.docker.internal:20790/__down?bytes={bytes}"   # the {bytes} form the kit uses (Cloudflare)
export VPN_SERIES=2 VPN_SERIES_GAP=1 VPN_SERIES_URL=https://www.wikipedia.org/   # step 1's series, shortened (time)
export VPN_EXIT_CHECK=off   # the test server's exit address is this Mac's, not 127.0.0.1
grep -v '^#' "$tmp/links.txt" >> "$p/links.txt"
printf 'X https://www.wikipedia.org/\nA https://www.example.com/\n' > "$p/services.txt"

t0=$(date +%s); run 0-SMOKE-TEST.command || true; el=$(( $(date +%s) - t0 ))
grep -q '^SMOKE: GO' "$tmp/0-SMOKE-TEST.command.out" && [[ "$el" -lt 120 ]] && ok "step 0: GO in ${el} s" || { bad "step 0 (${el} s)"; tail -n 15 "$tmp/0-SMOKE-TEST.command.out"; }
grep -q "open evidence" "$tmp/open.calls" && ok "the evidence folder is opened for the user" || bad "open evidence"

echo "Step 1 (several minutes)..."
run 1-RUN-TUNNEL-TEST.command || true
grep -q '^Criterion xray-vision: PASS' "$tmp/1-RUN-TUNNEL-TEST.command.out" && grep -q '^Criterion sing-box-vision: PASS' "$tmp/1-RUN-TUNNEL-TEST.command.out" \
  && grep -q 'download 20M' "$tmp/1-RUN-TUNNEL-TEST.command.out" && grep -q 'series to https://www.wikipedia.org/: 2/2 OK' "$tmp/1-RUN-TUNNEL-TEST.command.out" && [[ -n "$(find "$p/evidence" -name 'EVIDENCE-phase2b-tunnel-*.txt')" ]] \
  && ok "step 1: Xray and sing-box Vision PASS, 20 MB downloads, EVIDENCE-phase2b-tunnel-*" || { bad "step 1"; tail -n 30 "$tmp/1-RUN-TUNNEL-TEST.command.out"; }

(cd "$tmp" && PATH="$tmp/stub:$PATH" /bin/bash "$p/2-START-MONITOR.command" < /dev/null > "$tmp/2.out" 2>&1) & mon=$!
for _ in $(seq 1 90); do e=$(find "$p/evidence" -name 'EVIDENCE-phase2c-monitor-*.txt' | head -n 1); [[ -n "$e" ]] && grep -q ' #1 ' "$e" && break; sleep 1; done
[[ -f "$p/evidence/link-monitor.pid" ]] && grep -q ' #1 direct=' "${e:-/dev/null}" && ok "step 2: monitor running, first cycle in its evidence" || { bad "step 2"; cat "$tmp/2.out"; }
run 3-STOP-MONITOR.command || true
for _ in $(seq 1 30); do kill -0 "$mon" 2>/dev/null || break; sleep 1; done; mon=""
s=$(find "$p/evidence" -name 'SUMMARY-*.txt' | head -n 1)
grep -q 'Stopped. Its evidence file is complete.' "$tmp/3-STOP-MONITOR.command.out" && grep -q '^Status:     INCOMPLETE (STOPPED (by the stop command)' "$e" \
  && ok "step 3: monitor stopped, evidence complete" || { bad "step 3 stop"; cat "$tmp/3-STOP-MONITOR.command.out"; }
[[ -n "$s" ]] && grep -q '^Test 0 smoke .* PASS ' "$s" && grep -q '^Test 1 tunnel, Xray (Vision) .* PASS ' "$s" && grep -q '^Test 2 router engine, sing-box (Vision) .* PASS ' "$s" \
  && grep -q '^Test 3 monitor .* INCOMPLETE ' "$s" && grep -q 'Pass criteria' "$s" && grep -q '>= 80 % of the blocked sites (group A)' "$s" && ok "SUMMARY: tests 0-2 PASS, test 3 INCOMPLETE (one cycle), criteria listed" || { bad "summary"; cat "${s:-/dev/null}"; }
[[ "$(grep -lF -- '--probe-url=http://host.docker.internal:20790/__down?bytes={bytes}(env)' "$p"/evidence/EVIDENCE-*.txt | wc -l | tr -d ' ')" -eq 3 ]] \
  && ok "all three scripts took the download source from VPN_PROBE_URL ({bytes} form)" || bad "download source"
! grep -rq "$xs_uuid\|$xs_pub" "$p/evidence" && ok "no id or public key anywhere in evidence/" || bad "secret in evidence"
[[ ! -f "$p/evidence/link-monitor.pid" ]] && ! pgrep -f "$p/mac/" >/dev/null && ok "nothing of the package left running" || bad "leftovers"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; exit 0; else echo "$fails FAILED"; exit 1; fi
