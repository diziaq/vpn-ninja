#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stand-in bodies expand when they run
# Test for mac/router-guide.sh with stand-in check scripts (a fake scripts root; no router, no network): --list prints
# all 13 step cards with their five parts; a step whose check passes is counted as passed; a failing check offers
# help (h) and quits (q) with the step named; --from resumes at a step; an unknown step is refused. Answers come on
# standard input (GUIDE_NO_TTY=1). Runs with the bash macOS ships.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
fake="$tmp/repo"; mkdir -p "$fake/mac" "$fake/router"
for s in router-reach run-on-router router-vpn-check router-kit-install; do
  printf '#!/bin/bash\necho "stand-in %s $*"\n[ -n "${FAKE_OUT:-}" ] && printf "%%s\\n" "$FAKE_OUT"\nexit "${FAKE_RC:-0}"\n' "$s" > "$fake/mac/$s.sh"
done
run() { local l="$1" rc=0; shift; GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" "$@" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }
has() { grep -qE -- "$2" "$tmp/$1.out"; }

run list --list < /dev/null
[[ "$(cat "$tmp/list.rc")" -eq 0 ]] && [[ "$(grep -c '^STEP ' "$tmp/list.out")" -eq 13 ]] && for k in PREPARE ACT CHECK EXPECTED 'IF UNEXPECTED'; do [[ "$(grep -c "^  $k:" "$tmp/list.out")" -ge 13 ]] || exit 9; done \
  && ok "--list: 13 step cards, each with prepare, act, check, expected, if unexpected" || { bad "--list"; head -20 "$tmp/list.out"; }
has list 'NEVER UNPLUG' && has list 'LINE TIED TO ANOTHER DEVICE' && has list 'fp=firefox' && has list 'Settings made before READY are discarded' \
  && ok "--list: the cases met on unit 1 are in the cards" || bad "--list cases"
printf '\n' | { GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from uplink --log-dir "$tmp/l1" --scripts-root "$fake" > "$tmp/r1.out" 2>&1 || true; }
grep -q 'stand-in run-on-router --router 10.77.0.1 --script router/uplink.sh' "$tmp/r1.out" && grep -qE 'Passed: +uplink' "$tmp/r1.out" \
  && ok "--from uplink: the uplink check ran and the step passed" || { bad "from uplink"; tail -n 15 "$tmp/r1.out"; }
printf '\nh\nq\n' | { FAKE_RC=1 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from uplink --log-dir "$tmp/l2" --scripts-root "$fake" > "$tmp/r2.out" 2>&1 || echo "rc=$?" >> "$tmp/r2.out"; }
grep -q 'CHECK FAILED' "$tmp/r2.out" && grep -q 'Follow the verdict above' "$tmp/r2.out" && grep -q 'QUIT at uplink' "$tmp/r2.out" && grep -q 'rc=1' "$tmp/r2.out" \
  && ok "a failing check: help shown, quit names the step, exit 1" || { bad "failing check"; tail -n 15 "$tmp/r2.out"; }
grep -q '^uplink ' "$tmp/l1/router-guide.state" && ok "progress file records the step" || bad "progress file"
printf '\n' | { GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from tools --log-dir "$tmp/l4" --scripts-root "$fake" > "$tmp/r4.out" 2>&1 || true; }
grep -q 'stand-in run-on-router --router 10.77.0.1 --script router/wan-mac.sh --log-dir .* -- --install' "$tmp/r4.out" && grep -q 'script router/wan-mac.sh --log-dir .* -- --show' "$tmp/r4.out" \
  && grep -qE 'Passed: +tools' "$tmp/r4.out" && ok "--from tools: wan-mac installed, then shown; the step passed" || { bad "tools step"; tail -n 12 "$tmp/r4.out"; }
printf '\n' | { FAKE_RC=1 GUIDE_TICK=0 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from lan --log-dir "$tmp/l5" --scripts-root "$fake" > "$tmp/r5.out" 2>&1 || true; }
grep -q 'set-lan did not change the address (exit 1' "$tmp/r5.out" && ! grep -q 'waiting 60s' "$tmp/r5.out" && grep -qE 'Skipped: +lan' "$tmp/r5.out" \
  && ok "lan step: set-lan refused -> said so, no 60-second wait, step skipped" || { bad "lan refused"; tail -n 15 "$tmp/r5.out"; }
printf '\n' | { FAKE_OUT="Status:     ALREADY SET: the LAN address is 10.77.0.1
  root password: set" GUIDE_TICK=0 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from lan --log-dir "$tmp/l6" --scripts-root "$fake" > "$tmp/r6.out" 2>&1 || true; }
grep -q 'Already at 10.77.0.1: no reboot' "$tmp/r6.out" && ! grep -q 'waiting 60s' "$tmp/r6.out" && grep -qE 'Passed: +lan' "$tmp/r6.out" \
  && ok "lan step: already set -> no reboot wait; checked at the new address and passed" || { bad "lan already set"; tail -n 15 "$tmp/r6.out"; }
printf '\nnot-an-ip\n203.0.113.7\n' | { GUIDE_TICK=0 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from verify --log-dir "$tmp/l8" --scripts-root "$fake" > "$tmp/r8.out" 2>&1 || true; }
grep -q "'not-an-ip' is not an IPv4 address" "$tmp/r8.out" && grep -q 'router-vpn-check --server-ip 203.0.113.7' "$tmp/r8.out" \
  && ok "a typed server address is checked: a wrong one asked again, the right one used" || { bad "ask_value ip"; tail -n 12 "$tmp/r8.out"; }
run badfrom --from nonsense --log-dir "$tmp/l3" < /dev/null
[[ "$(cat "$tmp/badfrom.rc")" -eq 2 ]] && ok "--from with an unknown step: exit 2" || bad "bad --from"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
