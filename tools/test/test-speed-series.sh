#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stand-in bodies expand when they run
# Test for mac/speed-series.sh with stand-in scripts and a stub ssh (no router, no network): --list prints all 8 mode
# cards with PREPARE and EXPECTED; one mode runs the speed test with its label; beryl-nopodkop stops and starts Podkop
# over the one shared connection and runs the router measurement; an unknown mode is refused. Answers on standard input.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
fake="$tmp/repo"; mkdir -p "$fake/mac" "$fake/router" "$tmp/bin"
for s in speed-test speed-compare run-on-router; do printf '#!/bin/bash\necho "stand-in %s $*"\n' "$s" > "$fake/mac/$s.sh"; done
for s in perf uplink wan-mac podkop-check join-wifi; do echo "# $s" > "$fake/router/$s.sh"; done
printf '#!/bin/bash\necho "ssh $*" >> "%s/ssh.calls"\ncat > /dev/null\ncase "$*" in *podkop-check*) echo "Status:     ALL PASSED" ;; *perf.sh*) echo "perf ran" ;; esac\nexit 0\n' "$tmp" > "$tmp/bin/ssh"; chmod +x "$tmp/bin/ssh"
run() { local l="$1" rc=0; shift; GUIDE_NO_TTY=1 PATH="$tmp/bin:$PATH" /bin/bash "$root/mac/speed-series.sh" "$@" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }

run list --list < /dev/null
[[ "$(cat "$tmp/list.rc")" -eq 0 ]] && [[ "$(grep -c '^MODE ' "$tmp/list.out")" -eq 8 ]] && [[ "$(grep -c 'EXPECTED:' "$tmp/list.out")" -eq 8 ]] && grep -q "blue WAN socket" "$tmp/list.out" \
  && ok "--list: 8 mode cards with prepare and expected, cables named" || { bad "--list"; head -20 "$tmp/list.out"; }
printf '\n' | run one --only tplink-wifi --log-dir "$tmp/l1" --scripts-root "$fake"
grep -q 'stand-in speed-test --label tplink-wifi --runs 3' "$tmp/one.out" && grep -q 'Measured: tplink-wifi' "$tmp/one.out" && grep -q 'stand-in speed-compare' "$tmp/one.out" \
  && ok "--only tplink-wifi: measured with its label, then the comparison" || { bad "only tplink-wifi"; tail -n 12 "$tmp/one.out"; }
printf '\n' | run np --only beryl-nopodkop --log-dir "$tmp/l2" --scripts-root "$fake"
grep -q 'ControlMaster=yes' "$tmp/ssh.calls" && grep -q 'podkop stop' "$tmp/ssh.calls" && grep -q 'podkop start' "$tmp/ssh.calls" && grep -q 'perf.sh --sample 30' "$tmp/ssh.calls" \
  && grep -q 'stand-in speed-test --label beryl-nopodkop' "$tmp/np.out" && ok "beryl-nopodkop: one shared connection, Podkop stopped and started, router measured" || { bad "beryl-nopodkop"; cat "$tmp/ssh.calls"; tail -n 12 "$tmp/np.out"; }
run bad --only nonsense --log-dir "$tmp/l3" < /dev/null
[[ "$(cat "$tmp/bad.rc")" -eq 2 ]] && ok "an unknown mode is refused" || bad "bad mode"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
