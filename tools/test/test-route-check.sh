#!/usr/bin/env bash
# Test for mac/route-check.sh, run by the bash macOS ships. dig, curl, route, ps, scutil are stubs first on PATH;
# --scripts-root points at a copy whose mac/run-on-router.sh is a stub router (mode, pause, list). Cases: ROUTED,
# ROUTED with the server's address, ROUTED NO SERVER (listed times out), NOT ROUTED (same address), BYPASSES PODKOP
# (a real address for the listed name), REFUSED (router paused; not split; a VPN app), the marker not on the list noted.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin" "$tmp/root/mac"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
stub dig 'echo "${FAKE_DNS:-198.18.0.7}"'
stub curl 'u="${@: -1}"; case "$u" in *amazonaws*) [ -n "${FAKE_AWSDOWN:-}" ] && exit 28; printf "%s" "${FAKE_DIRECT:-192.0.2.50}" ;; *ipify*) printf "192.0.2.51" ;; *ifconfig*) [ "${FAKE_LISTED:-}" = timeout ] && exit 28; printf "%s" "${FAKE_LISTED:-198.51.100.9}" ;; esac'
stub route 'case "$*" in *default*) echo "  gateway: 192.0.2.1" ;; *) echo "  interface: ${FAKE_IF:-en0}" ;; esac'
stub ps 'echo "  101 /usr/sbin/syslogd"'
stub scutil 'echo "  nameserver[0] : 192.0.2.1"'
cat > "$tmp/root/mac/run-on-router.sh" <<'EOF'
#!/bin/bash
echo "MODE ${FAKE_MODE:-split}"; echo "PAUSED ${FAKE_PAUSED:-no}"; echo "COMMUNITY youtube"
echo "FILE /etc/podkop/vpn-domains.lst"; echo "LIST ${FAKE_LISTNAME:-ifconfig.me}"; [ -n "${FAKE_AWSLISTED:-}" ] && echo "LIST amazonaws.com"; echo "Status:     SHOWN"
EOF
chmod +x "$tmp/root/mac/run-on-router.sh"

rc() {   # name [env...] -- [args]
  local name="$1"; shift; local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done; [ $# -gt 0 ] && shift
  mkdir -p "$tmp/$name"
  env PATH="$tmp/bin:$PATH" "${envs[@]}" bash "$root/mac/route-check.sh" --router 192.0.2.1 --log-dir "$tmp/$name" --scripts-root "$tmp/root" "$@" \
    > "$tmp/$name/out" 2>&1 < /dev/null || echo "rc=$?" >> "$tmp/$name/out"
}
st() { grep -q "^Status:     $2\$" "$tmp/$1/out" && ok "$1: $2" || bad "$1: want $2, got $(grep -E '^Status|rc=' "$tmp/$1/out" | tr '\n' ' ')"; }

rc routed X=1; st routed ROUTED
grep -q "in Podkop's fake range" "$tmp/routed/out" && ok "routed: the fake range proves the router answers lookups" || bad "routed: names"
rc withsrv X=1 -- --server-ip 198.51.100.9; st withsrv ROUTED
rc othersrv X=1 -- --server-ip 198.51.100.8; st othersrv "NOT ROUTED (unexpected exit)"
rc noserver FAKE_LISTED=timeout; st noserver "ROUTED, NO SERVER"
rc same FAKE_LISTED=192.0.2.50; st same "NOT ROUTED"
rc v6 FAKE_LISTED=2001:db8::7; st v6 ROUTED
grep -q "https://ifconfig.me/ip -> 2001:db8::7" "$tmp/v6/out" && ok "an IPv6 answer counts (alwaysdata)" || bad "v6: $(grep ifconfig "$tmp/v6/out")"
rc v6l FAKE_LISTED=fe80::1; st v6l "ROUTED, NO SERVER"
rc loop FAKE_DIRECT=127.0.0.1 -- --direct-url https://checkip.amazonaws.com; st loop "NO DIRECT ANSWER"
grep -q "not a public address (127.0.0.1)" "$tmp/loop/out" && ok "loopback from an echo is not an address (L87)" || bad "loop: $(grep marker -A1 "$tmp/loop/out")"
rc bypass FAKE_DNS=203.0.113.5; st bypass "BYPASSES PODKOP"
rc awsl FAKE_AWSLISTED=1; st awsl ROUTED
grep -q "checkip.amazonaws.com: skipped (its name is on the router's list: amazonaws.com)" "$tmp/awsl/out" && grep -q "api.ipify.org -> 192.0.2.51" "$tmp/awsl/out" && ok "a listed echo is skipped, the next one used" || bad "awsl: $(grep -A3 'direct marker' "$tmp/awsl/out")"
rc awsdown FAKE_AWSDOWN=1; st awsdown ROUTED
grep -q "api.ipify.org -> 192.0.2.51" "$tmp/awsdown/out" && ok "an echo that times out: the next one used" || bad "awsdown"
rc paused FAKE_PAUSED=yes; st paused "REFUSED (router paused)"
rc full FAKE_MODE=everything; st full "REFUSED (not split)"
rc tun FAKE_IF=utun3; st tun "REFUSED (VPN app)"
rc nomark FAKE_LISTNAME=other.example; grep -q "NOTE: ifconfig.me is not on the router's list" "$tmp/nomark/out" && ok "the marker missing from the list is noted" || bad "nomark"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
