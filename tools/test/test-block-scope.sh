#!/usr/bin/env bash
# Test for mac/block-scope.sh, run by the bash macOS ships. nc, ping, curl, traceroute, route and ps are stubs first on
# PATH, driven by FAKE_* variables, so each verdict is reached on purpose: NO INTERNET HERE, SERVER ANSWERS,
# ADDRESS ONLY (also with refused ports), RANGE /24, WIDER NETWORK, VIA A TUNNEL (no verdict even when all is
# "open", as through v2rayN's Tun on 2026-12-10), and wrong usage.
# No network; writes only under a temporary folder.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }

# nc -z -G 3 -w 3 HOST PORT. FAKE_SERVER: open|refused|silent for 203.0.113.7; FAKE_N24 / FAKE_N16: up|down for
# the /24 neighbours (only .1 and .17 answer when up) and the nearby ranges (only .10 answers when up).
stub nc 'h="${@: -2:1}"; p="${@: -1}"; echo "$h $p" >> "'"$tmp"'/nc.calls"
answer() { case "$1" in open) exit 0 ;; refused) echo "nc: connectx to $h port $p (tcp) failed: Connection refused" >&2; exit 1 ;; *) echo "nc: connectx to $h port $p (tcp) failed: Operation timed out" >&2; exit 1 ;; esac; }
case "$h" in
  203.0.113.7) answer "${FAKE_SERVER:-silent}" ;;
  203.0.113.1|203.0.113.17) [ "${FAKE_N24:-down}" = up ] && answer open; answer silent ;;
  203.0.11[0-9].10|203.0.10[0-9].10) [ "${FAKE_N16:-down}" = up ] && answer refused; answer silent ;;
  *) answer silent ;;
esac'
stub ping 'echo "3 packets transmitted, 0 packets received, 100.0% packet loss"; exit 2'
stub curl '[ "${FAKE_CTL:-ok}" = ok ] || exit 28; printf 301'
stub traceroute 'echo " 1  192.0.2.1  1.0 ms"; echo " 2  *"'
stub route 'echo "  gateway: 192.0.2.1"; echo "  interface: ${FAKE_IF:-en0}"'
stub ps 'echo "  101 /usr/sbin/syslogd"'

run() {   # name expected-exit expected-verdict [env...]
  local name="$1" want="$2" verdict="$3"; shift 3
  local d="$tmp/$name" rc=0
  mkdir -p "$d"
  env PATH="$tmp/bin:$PATH" "$@" bash "$root/mac/block-scope.sh" 203.0.113.7 --log-dir "$d" > "$d/out" 2>&1 < /dev/null || rc=$?
  local log; log=$(ls "$d"/EVIDENCE-block-scope-*.txt 2>/dev/null | head -n 1)
  [ "$rc" = "$want" ] && ok "$name: exit $rc" || bad "$name: exit $rc, want $want ($(tail -n 3 "$d/out"))"
  [ -n "$log" ] && grep -q "^Status:     $verdict\$" "$log" && ok "$name: Status $verdict" || bad "$name: no Status $verdict"
  [ -n "$log" ] && grep -q '^Script:     mac/block-scope.sh v1.2' "$log" && ok "$name: evidence header" || bad "$name: header"
}

run no-internet   1 "NO INTERNET HERE" FAKE_CTL=fail
run server-open   0 "SERVER ANSWERS"   FAKE_SERVER=open
run address-only  1 "ADDRESS ONLY"     FAKE_N24=up FAKE_N16=up
run refused       1 "ADDRESS ONLY"     FAKE_SERVER=refused FAKE_N24=up
grep -q "nothing listens" "$tmp/refused/out" && ok "refused: names a reached server with nothing listening" || bad "refused: no note"
run range24       1 "RANGE /24"        FAKE_N16=up
grep -q "answered: 0 of 16 addresses" "$tmp/range24/out" && ok "range24: 16 neighbours tried" || bad "range24: neighbour count"
grep -q "answered: 8 of 24 addresses" "$tmp/range24/out" && ok "range24: refusals count as answers (8 of 24)" || bad "range24: /16 count"
run wider         1 "WIDER NETWORK"
run tunnel        1 "VIA A TUNNEL"     FAKE_IF=utun4 FAKE_SERVER=open FAKE_N24=up FAKE_N16=up
grep -q "gateway: 192.0.2.1" "$tmp/wider/out" && ok "names the gateway" || bad "no gateway line"
grep -q "WARNING: through a tunnel (utun4)" "$tmp/tunnel/out" && ok "tunnel: warned" || bad "tunnel: no warning"

# The server's own address is never counted as a neighbour.
n=$(grep -c '^203\.0\.113\.7 ' "$tmp/nc.calls" || true)
[ "$n" -eq $((7 * 3)) ] && ok "the server probed only on its 3 ports in each of 7 runs" || bad "server probed $n times"

# Wrong usage: bad ports, bad sample, missing log folder without a terminal.
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/block-scope.sh" 203.0.113.7 --ports 443,x --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "bad --ports: exit 2" || bad "bad --ports: exit $rc"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/block-scope.sh" 203.0.113.7 --sample 99 --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "bad --sample: exit 2" || bad "bad --sample: exit $rc"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/block-scope.sh" 203.0.113.7 > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "missing --log-dir without a terminal: exit 2" || bad "missing --log-dir: exit $rc"

echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
