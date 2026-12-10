#!/usr/bin/env bash
# Test for mac/range-scan.sh, run by the bash macOS ships. curl, nc, route and ps are stubs first on PATH, driven by
# FAKE_* variables: a direct run (TCP results shown), a run through a tunnel (every TCP connection "open" as a tunnel
# app fakes it, yet only real answers count), --compare between the two, and wrong usage. No network; temp folder only.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }

# Live hosts: FAKE_LIVE (space-separated last numbers); in a tunnel every TCP connect "succeeds" but only live hosts send data.
stub curl 'a="$*"
case "$a" in *ipify*|*amazonaws*) printf 192.0.2.50; exit 0 ;; esac
h=$(echo "$a" | sed -nE "s#.*https?://([0-9.]+)/.*#\1#p"); n=${h##*.}
for l in ${FAKE_LIVE:-}; do [ "$n" = "$l" ] && { printf 200; exit 0; }; done
printf 000; exit 28'
stub nc 'h="${@: -2:1}"; p="${@: -1}"; n=${h##*.}
for l in ${FAKE_LIVE:-}; do [ "$n" = "$l" ] && { case "$*" in *-z*) exit 0 ;; *) [ "$p" = 22 ] && echo "SSH-2.0-OpenSSH_9"; exit 0 ;; esac; }; done
[ "${FAKE_IF:-en0}" != en0 ] && case "$*" in *-z*) exit 0 ;; *) exit 0 ;; esac
for r in ${FAKE_REFUSE:-}; do [ "$n" = "$r" ] && { echo "nc: connectx to $h port $p (tcp) failed: Connection refused" >&2; exit 1; }; done
echo "nc: connectx to $h port $p (tcp) failed: Operation timed out" >&2; exit 1'
stub route 'echo "  gateway: 192.0.2.1"; echo "  interface: ${FAKE_IF:-en0}"'
stub ps 'echo "  101 /usr/sbin/syslogd"'

scan() {   # name [env...]
  local name="$1"; shift; mkdir -p "$tmp/$name"
  env PATH="$tmp/bin:$PATH" "$@" bash "$root/mac/range-scan.sh" 203.0.113.7 --first 1 --last 20 --timeout 1 --log-dir "$tmp/$name" \
    ${CMP:+--compare "$CMP"} > "$tmp/$name/out" 2>&1 < /dev/null
}

scan home FAKE_LIVE="3 9" FAKE_REFUSE="7" && ok "home run: exit 0" || bad "home run: $(tail -n 3 "$tmp/home/out")"
grep -q "answering (any port, real data): 2 of 20 addresses" "$tmp/home/out" && ok "home: 2 of 20 answer" || bad "home count: $(grep answering "$tmp/home/out")"
grep -q "203.0.113.7 80=no 443=no 22=no tcp 80:refused" "$tmp/home/out" && ok "home: the server shown, refused at TCP" || bad "home: server line"
grep -q "^R 203.0.113.3 22 ok$" "$tmp/home/out" && ok "home: machine-readable line" || bad "home: R line"
grep -q "^Status:     DONE$" "$tmp/home/out" && grep -q "^Script:     mac/range-scan.sh v1.0" "$tmp/home/out" && ok "home: evidence header and status" || bad "home: header"
homelog=$(ls "$tmp/home"/EVIDENCE-range-scan-*.txt)

scan abroad FAKE_IF=utun4 FAKE_LIVE="3 7 9" && ok "tunnel run: exit 0" || bad "tunnel run"
grep -q "answering (any port, real data): 3 of 20 addresses" "$tmp/abroad/out" && ok "tunnel: faked connections not counted (3 of 20)" || bad "tunnel count: $(grep answering "$tmp/abroad/out")"
grep -q " tcp 80:" "$tmp/abroad/out" && bad "tunnel: TCP results shown" || ok "tunnel: no TCP results"

CMP="$homelog" scan cmp FAKE_IF=utun4 FAKE_LIVE="3 7 9" && ok "compare run: exit 0" || bad "compare run"
sed -n '/answer there, not here/,/answer here, not there/p' "$tmp/cmp/out" | grep -q "203.0.113.7" && bad "compare: wrong side" || ok "compare: the server not under 'there, not here'"
sed -n '/answer here, not there/,/only addresses/p' "$tmp/cmp/out" | grep -q "203.0.113.7:443" && ok "compare: the server answers here (abroad), not at home" || bad "compare: $(sed -n '/Compared/,$p' "$tmp/cmp/out")"

rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/range-scan.sh" 203.0.113.7 --first 9 --last 3 --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "first above last: exit 2" || bad "first above last: exit $rc"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/range-scan.sh" 203.0.113.7 --compare /no/such --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "missing compare file: exit 2" || bad "missing compare file: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
