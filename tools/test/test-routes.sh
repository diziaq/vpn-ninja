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
cp "$root/mac/routes-russian.txt" "$tmp/root/mac/"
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
  blocked.ru) printf "000 0 0.1 0 0 0"; exit 7 ;;
  ruca.example) printf "000 0 0.2 0 0.05 0"; exit 60 ;;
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
            echo "FILE /etc/podkop/vpn-domains.lst"; sed 's/^/LIST /' "\$rt/list"; [ -f "\$rt/direct" ] && sed 's/^/DIRECT /' "\$rt/direct"; echo "Status:     SHOWN" ;;
  *--apply*) d=\$(printf '%s' "\$args" | sed -n 's/.*--domains \(.*\) --direct-domains.*/\1/p'); printf '%s\n' \$d > "\$rt/list"
             x=\$(printf '%s' "\$args" | sed -n 's/.*--direct-domains \(.*\) --community.*/\1/p'); printf '%s\n' \$x | grep -v '^\$' > "\$rt/direct" || true
             echo split > "\$rt/mode"; echo "Status:     APPLIED (\$(grep -c . "\$rt/list") domains, \$(grep -c . "\$rt/direct") direct; community: youtube)" ;;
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

printf '# sites\nrefused.example\nnotls.example  # comment\nruca.example\nnosuch.example\n\n' > "$tmp/sites.txt"
r c1 X=1 -- --check --site ok.example --site small.example --site crawl.example --site stall.example --file "$tmp/sites.txt"
has c1 '^Status:     CHECKED 8: 3 ok, 2 slow, 2 blocked, 1 unknown' "8 sites: 3 ok, 2 slow, 2 blocked, 1 unknown"
[ "$(line ruca.example | cut -f3)" = ok ] && ok "an untrusted certificate (curl 60) is ok, not blocked (L86)" || bad "ruca: $(line ruca.example)"
[ "$(line nosuch.example | cut -f3)" = unknown ] && ok "a name that does not resolve is unknown" || bad "nosuch: $(line nosuch.example)"
[ "$(head -n 1 "$st" | cut -c1-7)" = "# site	" ] && ok "state: header line" || bad "state header: $(head -n 1 "$st")"
[ "$(line crawl.example | cut -f2,3)" = "auto	slow" ] && ok "crawl: slow (under --min-kbps on a full read)" || bad "crawl: $(line crawl.example)"
[ "$(line small.example | cut -f3)" = ok ] && ok "small page: ok (too short to judge speed)" || bad "small: $(line small.example)"
[ "$(line notls.example | cut -f3,4)" = "blocked	connected, no TLS answer in 3s" ] && ok "notls: blocked, no TLS answer" || bad "notls: $(line notls.example)"
has c1 'NOTE: no --router' "says the router's pause was not checked"

# a hand-set want survives a re-check; no duplicate lines
awk -F '\t' -v OFS='\t' '$1 == "crawl.example" {$2 = "direct"} {print}' "$st" > "$st.e" && mv "$st.e" "$st"
r c2 X=1 -- --check --site crawl.example --site ok.example
[ "$(grep -c '^crawl.example	' "$st")" = 1 ] && [ "$(line crawl.example | cut -f2)" = direct ] && ok "re-check: one line, want direct kept" || bad "re-check: $(grep crawl "$st")"
[ "$(grep -vc '^#' "$st")" = 8 ] && ok "re-check: still 8 sites" || bad "re-check count $(grep -vc '^#' "$st")"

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

r set1 X=1 -- --set vpn --site amazonaws.com --site stall.example
has set1 "amazonaws.com: added, vpn" "--set: a new site added as vpn, unchecked"
has set1 "stall.example: auto -> vpn" "--set: an existing site's want changed"
[ "$(line amazonaws.com | cut -f2,3)" = "vpn	-" ] && ok "--set: no verdict invented" || bad "set: $(line amazonaws.com)"
grep -q "would go through the VPN: .*amazonaws.com" "$tmp/set1/out" && ok "--set: vpn sites go into the VPN set" || bad "set: vpn set"
# Russian sites only deliberately (v1.4)
r ru1 X=1 -- --set vpn --site shop.ru; has ru1 "REFUSED (Russian sites need --set vpn-ru)" "--set vpn refuses a .ru site"
r ru2 X=1 -- --set vpn --site vk.com; has ru2 "REFUSED (Russian sites need --set vpn-ru)" "--set vpn refuses vk.com (routes-russian.txt)"
r ru3 X=1 -- --set vpn-ru --site example.org; has ru3 "REFUSED (vpn-ru is for Russian sites)" "--set vpn-ru refuses a site that is not Russian"
r ru4 X=1 -- --set vpn-ru --site shop.ru; has ru4 "Russian sites among them (deliberate, want vpn-ru): shop.ru" "--set vpn-ru: routed and named as deliberate"
r ru5 X=1 -- --check --site blocked.ru
has ru5 "Russian sites found blocked or slow, NOT routed" "a blocked .ru site found by a check is a decision, not routed"
grep -q "would go through the VPN:.*blocked.ru" "$tmp/ru5/out" && bad "blocked.ru routed automatically" || ok "blocked.ru not in the VPN set"
printf 'old.example\nsneaky.ru\n' > "$tmp/rt/list"
r ru6 X=1 -- --compare --router 192.0.2.1
has ru6 "sneaky.ru: on the router, NOT DELIBERATE" "compare: a .ru domain on the router without vpn-ru is named"
has ru6 "^Status:     FAILED: Russian sites on the router not set deliberately: sneaky.ru" "compare: it fails the compare"
has ru6 "shop.ru: deliberate (want vpn-ru), not on the router yet" "compare: a deliberate one is shown"
r ru7 X=1 -- --set direct --site shop.ru; r ru8 X=1 -- --push --router 192.0.2.1
grep -q "shop.ru\|sneaky.ru" "$tmp/rt/list" && bad "push left a Russian site: $(tr '\n' ' ' < "$tmp/rt/list")" || ok "--set direct then --push: no Russian site left on the router"
r only1 X=1 -- --push --router 192.0.2.1 --site notls.example --community none
grep -q -- "--community  \|--community ''\|--community $" "$tmp/rt/calls" && ok "--community none: no Podkop list sent" || bad "community none: $(tail -n 1 "$tmp/rt/calls")"
[ "$(tr '\n' ' ' < "$tmp/rt/list")" = "notls.example " ] && ok "--push --site: only the named site pushed" || bad "only: $(tr '\n' ' ' < "$tmp/rt/list")"
r only2 X=1 -- --push --router 192.0.2.1 --site nothere.example; has only2 "REFUSED (nothere.example is not in the VPN set" "--push --site refuses a site not in the VPN set"
# v1.6: white and black list
r bw1 X=1 -- --set vpn --site com
r bw2 X=1 -- --push --router 192.0.2.1
grep -qx com "$tmp/rt/list" && grep -qx vk.com "$tmp/rt/direct" && ok "com on the white list: vk.com (a Russian service) on the black list by itself" || bad "bw: list $(tr '\n' ' ' < "$tmp/rt/list") direct $(tr '\n' ' ' < "$tmp/rt/direct" 2>/dev/null)"
r bw3 X=1 -- --set vpn-ru --site vk.com; r bw4 X=1 -- --push --router 192.0.2.1
grep -qx vk.com "$tmp/rt/direct" && bad "vpn-ru vk.com still on the black list" || ok "--set vpn-ru vk.com: off the black list (deliberately through the VPN)"
r bw5 X=1 -- --compare --router 192.0.2.1; has bw5 "black list (always direct)" "compare shows the black list"
printf '# h\nbad.example\tmaybe\tok\tx\tt\n' > "$st"
r badw X=1 -- --check --site ok.example; has badw "want 'maybe' is not auto, vpn, direct or vpn-ru" "a bad want is named"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/routes.sh" --check --push --state "$st" --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "two actions: exit 2" || bad "two actions: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
