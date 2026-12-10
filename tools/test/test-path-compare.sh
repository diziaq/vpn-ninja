#!/usr/bin/env bash
# Test for mac/path-compare.sh, run by the bash macOS ships. traceroute, nc, curl, route and ps are stubs first on PATH:
# the server's trace dies at hop 4 while the neighbour's reaches it (DIES AT HOP 4), both reach (REACHED), neither
# (NO COMPARISON), a tunnel (refused), and the blocklist search (address listed, in a range, absent) without network.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin" "$tmp/reg"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }

stub traceroute 't="${@: -1}"; echo "$*" >> "'"$tmp"'/tr.calls"
[ -n "${FAKE_TRFAIL:-}" ] && { echo "traceroute: pcap_activate() failed: " >&2; exit 0; }
echo "traceroute to $t ($t), 25 hops max" >&2
echo " 1  router.lan (192.0.2.1)  1.1 ms"; echo " 2  gw.isp.example (192.0.2.2)  3.0 ms"; echo " 3  core.isp.example (192.0.2.3)  5.0 ms"
echo " 4  border.isp.example (192.0.2.4)  9.0 ms"
if [ "$t" = 203.0.113.7 ] && [ "${FAKE_SRV:-dies}" = dies ]; then for h in 5 6 7; do echo " $h  *"; done; exit 0; fi
if [ "${FAKE_REF:-reaches}" = dies ] && [ "$t" != 203.0.113.7 ]; then for h in 5 6 7; do echo " $h  *"; done; exit 0; fi
echo " 5  transit.example.net (198.51.100.5)  40 ms"; echo " 6  $t ($t)  45 ms"'
stub nc 'exit 1'
stub route 'echo "  gateway: 192.0.2.1"; echo "  interface: ${FAKE_IF:-en0}"'
stub ps 'echo "  101 /usr/sbin/syslogd"'
stub curl 'a="$*"; case "$a" in *ipify*|*amazonaws*) printf 192.0.2.50; exit 0 ;; esac
o=""; prev=""; for x in "$@"; do [ "$prev" = -o ] && o="$x"; prev="$x"; done
u="${@: -1}"; f="'"$tmp"'/reg/$(basename "$u")"; [ -f "$f" ] || exit 22; cp "$f" "$o"'
printf '192.0.2.99\n203.0.113.9\n' > "$tmp/reg/ip.lst"
printf '198.51.100.0/24\n203.0.113.0/28\n' > "$tmp/reg/subnet.lst"

run() {   # name ip [env...] -- [extra args]
  local name="$1" ip="$2"; shift 2; local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done; [ $# -gt 0 ] && shift
  mkdir -p "$tmp/$name"
  env PATH="$tmp/bin:$PATH" VPN_REGISTRY_BASE=https://reg.example/list "${envs[@]}" \
    bash "$root/mac/path-compare.sh" "$ip" --ref 203.0.113.8 --log-dir "$tmp/$name" "$@" > "$tmp/$name/out" 2>&1 < /dev/null || true
}
st() { grep -q "^Status:     $2\$" "$tmp/$1/out" && ok "$1: Status $2" || bad "$1: want $2, got $(grep '^Status' "$tmp/$1/out")"; }

run dies 203.0.113.7 FAKE_X=1 -- --registry; st dies "DIES AT HOP 4"
grep -q "last answer is hop 4: border.isp.example (192.0.2.4)" "$tmp/dies/out" && ok "dies: names the last hop" || bad "dies: hop name"
grep -q "First hop that answers the neighbour but not the server: 5: transit.example.net (198.51.100.5)" "$tmp/dies/out" && ok "dies: names the first hop where they part" || bad "dies: split hop: $(grep First "$tmp/dies/out")"
grep -q "203.0.113.7 IS in 203.0.113.0/28" "$tmp/dies/out" && ok "registry: address inside a listed range" || bad "registry range: $(grep subnet.lst "$tmp/dies/out")"
grep -q "203.0.113.7 is not on it" "$tmp/dies/out" && ok "registry: address not in ip.lst" || bad "registry ip"
grep -q "Script:     mac/path-compare.sh v1.2" "$tmp/dies/out" && ok "evidence header" || bad "header"
run listed 203.0.113.9 FAKE_SRV=reaches -- --registry; st listed REACHED
grep -q "203.0.113.9 IS on it" "$tmp/listed/out" && ok "registry: listed address found" || bad "registry listed"
run outside 203.0.113.77 FAKE_SRV=reaches -- --registry
grep -q "is in none of them" "$tmp/outside/out" && ok "registry: address outside every range" || bad "registry outside: $(grep subnet.lst "$tmp/outside/out")"
run nocmp 203.0.113.7 FAKE_REF=dies; st nocmp "NO COMPARISON"
run trfail 203.0.113.7 FAKE_TRFAIL=1; st trfail "TRACE FAILED"
grep -q "pcap_activate" "$tmp/trfail/out" && ok "trfail: the tool's message shown" || bad "trfail: no message"
grep -q -- "-P icmp" "$tmp/tr.calls" && ok "icmp trace by default" || bad "default proto: $(head -n 1 "$tmp/tr.calls")"
run tcp 203.0.113.7 FAKE_X=1 -- --proto tcp; grep -q -- "-P tcp -p 443" "$tmp/tr.calls" && ok "--proto tcp traces to the port" || bad "tcp trace call"
run tunnel 203.0.113.7 FAKE_IF=utun4; st tunnel "VIA A TUNNEL"
grep -q "traceroute" "$tmp/tunnel/out" && grep -q "1. TCP traceroute" "$tmp/tunnel/out" && bad "tunnel: traced anyway" || ok "tunnel: no trace"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/path-compare.sh" 203.0.113.7 --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "missing --ref without a terminal: exit 2" || bad "missing --ref: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
