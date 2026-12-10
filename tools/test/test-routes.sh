#!/usr/bin/env bash
# Test for mac/routes.sh, run by the bash macOS ships. curl, route and ps are stubs first on PATH; --scripts-root points
# at a copy whose mac/run-on-router.sh is a stub router (its list, mode and pause mark in files). Cases: --check of ok,
# slow (stalled; under --min-kbps), blocked sites from --site and --file, the state file written with a header, a second
# check replacing lines and keeping a hand-set want, a bad want refused, a tunnel refused, the router's VPN on refused
# and paused accepted; --compare (add, remove; in step); --push (exactly the VPN set, want direct never). No network.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin" "$tmp/root/mac" "$tmp/rt"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
stub curl 'u="${@: -1}"; case "$*" in *ipify*|*amazonaws*) printf 192.0.2.50; exit 0 ;; esac
h="${u#*://}"; h="${h%%/*}"
case "$h" in
  ok.example) printf "200 524288 0.5 1048576 0.05 0.1"; exit 0 ;;
  small.example) printf "200 9000 0.2 45000 0.05 0.1"; exit 0 ;;
  crawl.example) printf "200 524288 9.0 58000 0.05 0.1"; exit 0 ;;
  stall.example) printf "200 16384 12.0 1365 0.05 0.1"; exit 28 ;;
  refused.example) printf "000 0 0.1 0 0 0"; exit 7 ;;
  notls.example) printf "000 0 12.0 0 0.05 0"; exit 28 ;;
  *) printf "000 0 0 0 0 0"; exit 6 ;;
esac'
stub route 'case "$*" in *default*) echo "  gateway: 192.0.2.1" ;; *) echo "  interface: ${FAKE_IF:-en0}" ;; esac'
stub ps 'echo "  101 /usr/sbin/syslogd"'
# the stub router: --show prints its files; --apply records the call and sets the list
cat > "$tmp/root/mac/run-on-router.sh" <<EOF
#!/bin/bash
rt="$tmp/rt"; args="\$*"
echo "\$args" >> "\$rt/calls"
case "\$args" in
  *--show*) echo "MODE \$(cat "\$rt/mode")"; echo "PAUSED \$(cat "\$rt/paused")"; echo "COMMUNITY youtube"
            echo "FILE /etc/podkop/vpn-domains.lst"; sed 's/^/LIST /' "\$rt/list"; echo "Status:     SHOWN" ;;
  *--apply*) d=\$(printf '%s' "\$args" | sed -n 's/.*--domains \(.*\) --community.*/\1/p'); printf '%s\n' \$d > "\$rt/list"
             echo split > "\$rt/mode"; echo "Status:     APPLIED (\$(grep -c . "\$rt/list") domains; community: youtube)" ;;
esac
EOF
chmod +x "$tmp/root/mac/run-on-router.sh"
echo everything > "$tmp/rt/mode"; echo yes > "$tmp/rt/paused"; printf 'old.example\nstall.example\n' > "$tmp/rt/list"

st="$tmp/routes.tsv"
r() {   # name [env...] -- args
  local name="$1"; shift; local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done; [ $# -gt 0 ] && shift
  mkdir -p "$tmp/$name"
  env PATH="$tmp/bin:$PATH" "${envs[@]}" bash "$root/mac/routes.sh" --state "$st" --log-dir "$tmp/$name" --scripts-root "$tmp/root" \
    --timeout 3 "$@" > "$tmp/$name/out" 2>&1 < /dev/null || echo "rc=$?" >> "$tmp/$name/out"
}
has() { grep -q -- "$2" "$tmp/$1/out" && ok "$1: $3" || bad "$1: $3 ($(grep -E '^Status|rc=' "$tmp/$1/out" | tr '\n' ' '))"; }
line() { grep -P "^$(printf '%s' "$1" | sed 's/\./\\./g')\t" "$st" 2>/dev/null || awk -F '\t' -v s="$1" '$1 == s' "$st"; }

printf '# sites\nrefused.example\nnotls.example  # comment\n\n' > "$tmp/sites.txt"
r c1 X=1 -- --check --site ok.example --site small.example --site crawl.example --site stall.example --file "$tmp/sites.txt"
has c1 '^Status:     CHECKED 6: 2 ok, 2 slow, 2 blocked' "6 sites: 2 ok, 2 slow, 2 blocked"
[ "$(head -n 1 "$st" | cut -c1-7)" = "# site	" ] && ok "state: header line" || bad "state header: $(head -n 1 "$st")"
[ "$(line crawl.example | cut -f2,3)" = "auto	slow" ] && ok "crawl: slow (under --min-kbps on a full read)" || bad "crawl: $(line crawl.example)"
[ "$(line small.example | cut -f3)" = ok ] && ok "small page: ok (too short to judge speed)" || bad "small: $(line small.example)"
[ "$(line notls.example | cut -f3,4)" = "blocked	connected, no TLS answer in 3s" ] && ok "notls: blocked, no TLS answer" || bad "notls: $(line notls.example)"
has c1 'NOTE: no --router' "says the router's pause was not checked"

# a hand-set want survives a re-check; no duplicate lines
awk -F '\t' -v OFS='\t' '$1 == "crawl.example" {$2 = "direct"} {print}' "$st" > "$st.e" && mv "$st.e" "$st"
r c2 X=1 -- --check --site crawl.example --site ok.example
[ "$(grep -c '^crawl.example	' "$st")" = 1 ] && [ "$(line crawl.example | cut -f2)" = direct ] && ok "re-check: one line, want direct kept" || bad "re-check: $(grep crawl "$st")"
[ "$(grep -vc '^#' "$st")" = 6 ] && ok "re-check: still 6 sites" || bad "re-check count $(grep -vc '^#' "$st")"

r tun FAKE_IF=utun4 -- --check --site ok.example; has tun '^Status:     REFUSED (VPN tunnel)' "a tunnel is refused"
echo no > "$tmp/rt/paused"
r von X=1 -- --check --site ok.example --router 192.0.2.1; has von '^Status:     REFUSED (router VPN on)' "the router's VPN on is refused"
echo yes > "$tmp/rt/paused"
r vok X=1 -- --check --site ok.example --router 192.0.2.1; has vok "the router's VPN is paused" "the router's pause is read and accepted"

r cmp X=1 -- --compare --router 192.0.2.1
has cmp 'to add (needed, not on the router): notls.example refused.example' "compare: to add"
has cmp 'to remove (on the router, not needed): old.example' "compare: to remove"
has cmp '^Status:     DIFFERS' "compare: DIFFERS"

r push X=1 -- --push --router 192.0.2.1
has push '^Status:     PUSHED: APPLIED (3 domains' "push: applied 3 domains"
[ "$(sort "$tmp/rt/list" | tr '\n' ' ')" = "notls.example refused.example stall.example " ] && ok "push: exactly the VPN set (slow, blocked; not want direct)" || bad "push list: $(tr '\n' ' ' < "$tmp/rt/list")"
r cmp2 X=1 -- --compare --router 192.0.2.1; has cmp2 '^Status:     IN STEP' "compare after push: IN STEP"

printf '# h\nbad.example\tmaybe\tok\tx\tt\n' > "$st"
r badw X=1 -- --check --site ok.example; has badw "want 'maybe' is not auto, vpn or direct" "a bad want is named"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/routes.sh" --check --push --state "$st" --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "two actions: exit 2" || bad "two actions: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
