#!/usr/bin/env bash
# Test for mac/alw-guide.sh, run by the bash macOS ships. ssh, scp, curl, route, ps and sleep are stubs first on PATH,
# and --scripts-root points at a copy whose mac/smoke-links.sh is a stub: a full run (port asked, install, site 404,
# link written mode 600 and never shown, test GO), the site answering 200 (quit), a tunnel at the test (skipped),
# --list (cards only, no SSH), --off (files removed on the account and here), a bad --from. No network.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin" "$tmp/root/mac" "$tmp/root/server" "$tmp/root/lib" "$tmp/bins" "$tmp/priv"
cp "$root/server/user-xray.sh" "$tmp/root/server/"; cp "$root/lib/params.sh" "$tmp/root/lib/"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
calls="$tmp/calls"
stub ssh 'echo "ssh $*" >> "'"$calls"'"
case "$*" in *"-O exit"*) exit 0 ;; *"bash user-xray.sh"*) printf "Status:     DONE\r\n---- 4. Website command ----\r\n  /home/acc/xray/xray run -c /home/acc/xray/config.json\r\n" ;; *"rm -rf"*) exit 0 ;; esac; exit 0'
stub scp 'echo "scp $*" >> "'"$calls"'"; dst="${@: -1}"
case "$*" in *":vpn-links.txt "*) echo "vless://SECRET-ID@acc.example.net:443?security=tls&type=xhttp&mode=packet-up#ALW-xhttp" > "$dst" ;; esac; exit 0'
stub curl 'case "$*" in *ipify*|*amazonaws*) printf 192.0.2.50 ;; *alwaysdata.net/*) printf "${FAKE_FRONT:-404}" ;; esac'
stub route 'echo "  gateway: 192.0.2.1"; echo "  interface: ${FAKE_IF:-en0}"'
stub ps 'echo "  101 /usr/sbin/syslogd"'
stub sleep 'exit 0'
printf '#!/bin/bash\necho "SMOKE: GO - stub"; exit 0\n' > "$tmp/root/mac/smoke-links.sh"

guide() {   # name answers [env...] -- [args]
  local name="$1" ans="$2"; shift 2; local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done; [ $# -gt 0 ] && shift
  mkdir -p "$tmp/$name"; : > "$calls"
  printf '%b' "$ans" | env PATH="$tmp/bin:$PATH" GUIDE_NO_TTY=1 "${envs[@]}" bash "$root/mac/alw-guide.sh" --account acc \
    --links-out "$tmp/priv/alw-links.txt" --bin-dir "$tmp/bins" --known-hosts "$tmp/priv/known_hosts" --log-dir "$tmp/$name" \
    --scripts-root "$tmp/root" "$@" > "$tmp/$name/out" 2>&1 || echo "rc=$?" >> "$tmp/$name/out"
  cp "$calls" "$tmp/$name/calls"
}
st() { grep -q "^Status:     $2\$" "$tmp/$1/out" && ok "$1: Status $2" || bad "$1: want $2, got $(grep '^Status' "$tmp/$1/out") $(tail -n 3 "$tmp/$1/out")"; }

guide full '8100\ny\ny\n' X=1; st full DONE
grep -q "bash user-xray.sh --listen-ip '::' --listen-port '8100' --host 'acc.alwaysdata.net'" "$tmp/full/calls" && ok "full: install with the asked port" || bad "full: install call: $(grep user-xray "$tmp/full/calls")"
grep -q "the website command: /home/acc/xray/xray run -c /home/acc/xray/config.json" "$tmp/full/out" && ok "full: website command shown" || bad "full: command"
[ "$(stat -f %Lp "$tmp/priv/alw-links.txt")" = 600 ] && ok "full: link file mode 600" || bad "full: mode $(stat -f %Lp "$tmp/priv/alw-links.txt")"
grep -q "SECRET-ID" "$tmp/full/out" "$tmp/full"/EVIDENCE-alw-guide-*.txt && bad "full: the link was shown" || ok "full: the link never shown"
grep -q "mode packet-up" "$tmp/full/out" && ok "full: link mode reported" || bad "full: mode line"
grep -c "ControlPath=" "$tmp/full/calls" | grep -qv '^0$' && ok "full: one shared SSH connection" || bad "full: no ControlPath"
grep -q "WARNING: a proxy on alwaysdata breaks its rules" "$tmp/full/out" && ok "full: warning shown" || bad "full: warning"

guide front200 'y\nq\n' FAKE_FRONT=200 -- --port 8100 --from site; st front200 "QUIT at site"
grep -q "alwaysdata's own page: the command was not saved" "$tmp/front200/out" && ok "front200: names the cause" || bad "front200: cause"

guide tunnel 's\n' FAKE_IF=utun3 -- --from test; st tunnel "DONE with skips: test"
grep -q "THROUGH A TUNNEL" "$tmp/tunnel/out" && ok "tunnel: refused to test" || bad "tunnel: no refusal"

guide list '' X=1 -- --list
[ "$(grep -c '^STEP ' "$tmp/list/out")" = 6 ] && ok "list: 6 cards" || bad "list: $(grep -c '^STEP ' "$tmp/list/out") cards"
[ -s "$tmp/list/calls" ] && bad "list: ran something" || ok "list: nothing run"

echo x > "$tmp/priv/alw-links.txt"
guide off 'y\n' X=1 -- --off; st off OFF
grep -q "rm -rf ~/xray" "$tmp/off/calls" && ok "off: files removed on the account" || bad "off: no rm"
[ -e "$tmp/priv/alw-links.txt" ] && bad "off: link file left" || ok "off: link file removed here"

rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/alw-guide.sh" --account acc --links-out "$tmp/priv/l" --bin-dir "$tmp/bins" \
  --known-hosts "$tmp/priv/k" --log-dir "$tmp/u" --from nosuch > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "bad --from: exit 2" || bad "bad --from: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
