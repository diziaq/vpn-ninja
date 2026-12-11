#!/usr/bin/env bash
# Test for mac/alw-guide.sh (v1.1: two sites, the path-bound address, the game at the front, a short control path), run by the bash macOS ships. ssh, scp, curl, route, ps and sleep are stubs first on PATH,
# and --scripts-root points at a copy whose mac/smoke-links.sh is a stub: a full run (port asked, install, site 404,
# link written mode 600 and never shown, test GO), the site answering 200 (quit), a tunnel at the test (skipped),
# --list (cards only, no SSH), --off (files removed on the account and here), a bad --from. No network.
set -euo pipefail
d=""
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
case "$*" in *"-O check"*) [ -e "'"$tmp"'/master" ]; exit ;; *"-fN"*) touch "'"$tmp"'/master" ;; *"-O exit"*) exit 0 ;; *"bash user-xray.sh"*) printf -- "---- 4. The site command (run.sh) ----\r\n  site command:  /home/acc/xray/run.sh xhttp\r\n  site address:  acc.alwaysdata.net/0123abcd   (a site bound to this path)\r\n\r\nStatus:     DONE\r\n" ;; *"rm -rf"*) exit 0 ;; esac; exit 0'   # user-xray.sh v1.2's real lines
stub scp 'echo "scp $*" >> "'"$calls"'"; dst="${@: -1}"
case "$*" in *":vpn-links.txt "*) echo "vless://SECRET-ID@acc.example.net:443?security=tls&type=xhttp&mode=packet-up#ALW-xhttp" > "$dst" ;; esac; exit 0'
stub curl 'o=""; prev=""; for x in "$@"; do [ "$prev" = -o ] && o="$x"; prev="$x"; done; u="${@: -1}"
case "$u" in *ipify*|*amazonaws*) printf 192.0.2.50 ;;
  https://acc.alwaysdata.net/) printf "<html><head><title>Snake</title></head></html>" > "${o:-/dev/null}"; printf "${FAKE_FRONT:-200}" ;;
  https://acc.alwaysdata.net/0123abcd) if [ "${FAKE_SITE:-xray}" = html ]; then printf "<html><body>Not Found</body></html>" > "${o:-/dev/null}"; else : > "${o:-/dev/null}"; fi; printf 404 ;;
esac'
stub route 'echo "  gateway: 192.0.2.1"; echo "  interface: ${FAKE_IF:-en0}"'
stub ps 'echo "  101 /usr/sbin/syslogd"'
stub sleep 'exit 0'
printf '#!/bin/bash\necho "SMOKE: GO - stub"; exit 0\n' > "$tmp/root/mac/smoke-links.sh"

guide() {   # name answers [env...] -- [args]
  local name="$1" ans="$2"; shift 2; local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done; [ $# -gt 0 ] && shift
  mkdir -p "$tmp/$name"; : > "$calls"
  printf '%b' "$ans" | env PATH="$tmp/bin:$PATH" GUIDE_NO_TTY=1 VPN_SSH_SESSION_DIR="$tmp/sess" "${envs[@]}" bash "$root/mac/alw-guide.sh" --account acc \
    --links-out "$tmp/priv/alw-links.txt" --bin-dir "$tmp/bins" --known-hosts "$tmp/priv/known_hosts" --log-dir "$tmp/$name" \
    --scripts-root "$tmp/root" "$@" > "$tmp/$name/out" 2>&1 || echo "rc=$?" >> "$tmp/$name/out"
  cp "$calls" "$tmp/$name/calls"
}
st() { grep -q "^Status:     $2\$" "$tmp/$1/out" && ok "$1: Status $2" || bad "$1: want $2, got $(grep '^Status' "$tmp/$1/out") $(tail -n 3 "$tmp/$1/out")"; }

guide full '8100\ny\ny\n' X=1; st full DONE
grep -q "bash user-xray.sh --listen-ip '::' --listen-port '8100' --host 'acc.alwaysdata.net'" "$tmp/full/calls" && ok "full: install with the asked port" || bad "full: install call: $(grep user-xray "$tmp/full/calls")"
grep -q "site command: /home/acc/xray/run.sh xhttp" "$tmp/full/out" && grep -q "site address: acc.alwaysdata.net/0123abcd" "$tmp/full/out" && ok "full: run.sh command and the path-bound address shown" || bad "full: command/address"
grep -q "www/index.html" "$tmp/full/calls" && ok "full: the game uploaded into www/" || bad "full: no game upload"
grep -q "the game is there" "$tmp/full/out" && ok "full: front page checked (200, the game)" || bad "full: front"
cp=$(grep -o 'ControlPath=[^ ]*' "$tmp/full/calls" | head -n 1 | cut -d= -f2-); [ "$cp" = "$tmp/sess/%C" ] && ok "full: calls go through the session's control path" || bad "full: control path $cp"
grep -q 'SSH_SESSION_DIR="${VPN_SSH_SESSION_DIR:-/tmp/vpnn-ssh-$(id -u)}"' "$root/mac/lib-ssh-session.sh" && [ $(( ${#d} + 0 )) -ge 0 ] \
  && d="/tmp/vpnn-ssh-$(id -u)/" && [ $(( ${#d} + 40 )) -lt 104 ] && ok "the default session path is short ($(( ${#d} + 40 )) characters with the hash; ssh refuses 104+)" || bad "default session path"
[ "$(grep -c -- '-o ControlMaster=yes -fN' "$tmp/full/calls")" = 1 ] && ok "full: one session connection opened, once (the only password prompt)" || bad "full: opened $(grep -c -- '-fN' "$tmp/full/calls") times"
[ "$(stat -f %Lp "$tmp/priv/alw-links.txt")" = 600 ] && ok "full: link file mode 600" || bad "full: mode $(stat -f %Lp "$tmp/priv/alw-links.txt")"
grep -q "SECRET-ID" "$tmp/full/out" "$tmp/full"/EVIDENCE-alw-guide-*.txt && bad "full: the link was shown" || ok "full: the link never shown"
grep -q "mode packet-up" "$tmp/full/out" && ok "full: link mode reported" || bad "full: mode line"
grep -c "ControlPath=" "$tmp/full/calls" | grep -qv '^0$' && ok "full: every call through the session connection" || bad "full: no ControlPath"
grep -q "WARNING: a proxy on alwaysdata breaks its rules" "$tmp/full/out" && ok "full: warning shown" || bad "full: warning"

guide sitehtml 'acc.alwaysdata.net/0123abcd\ny\nq\n' FAKE_SITE=html -- --port 8100 --from site; st sitehtml "QUIT at site"
grep -q "the default site answered: the address is not bound" "$tmp/sitehtml/out" && ok "sitehtml: a web page at the address is named (not bound)" || bad "sitehtml: cause"
guide sitexray 'acc.alwaysdata.net/0123abcd\ny\nq\n' X=1 -- --port 8100 --from site
grep -q "OK: site" "$tmp/sitexray/out" && ok "site: a short reply without a page passes (typed address after --from)" || bad "sitexray: $(tail -n 4 "$tmp/sitexray/out")"
guide front404 'q\n' FAKE_FRONT=404 -- --from front; st front404 "QUIT at front"
guide tunnel 's\n' FAKE_IF=utun3 -- --from test; st tunnel "DONE with skips: test"
grep -q "THROUGH A TUNNEL" "$tmp/tunnel/out" && ok "tunnel: refused to test" || bad "tunnel: no refusal"

guide list '' X=1 -- --list
[ "$(grep -c '^STEP ' "$tmp/list/out")" = 7 ] && ok "list: 7 cards" || bad "list: $(grep -c '^STEP ' "$tmp/list/out") cards"
[ -s "$tmp/list/calls" ] && bad "list: ran something" || ok "list: nothing run"

echo x > "$tmp/priv/alw-links.txt"
guide off 'y\n' X=1 -- --off; st off OFF
grep -q "rm -rf ~/xray" "$tmp/off/calls" && ok "off: files removed on the account" || bad "off: no rm"
[ -e "$tmp/priv/alw-links.txt" ] && bad "off: link file left" || ok "off: link file removed here"

rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/alw-guide.sh" --account acc --links-out "$tmp/priv/l" --bin-dir "$tmp/bins" \
  --known-hosts "$tmp/priv/k" --log-dir "$tmp/u" --from nosuch > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "bad --from: exit 2" || bad "bad --from: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
