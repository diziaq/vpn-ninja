#!/usr/bin/env bash
# Test for mac/alw-switch.sh, run by the bash macOS ships. ssh is a stub that runs the remote part locally with HOME
# set to a fake account (its ~/xray/run.sh present or not); pgrep and pkill are stubs driven by marker files that
# stand for a running Xray or 404 responder; curl answers the front page. Cases: off (flag set, Xray stopped), status
# (nothing changed), on (flag removed, responder stopped), not set up, a failing ssh, wrong usage. No network.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin" "$tmp/home/xray" "$tmp/run"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
stub ssh '[ -n "${FAKE_SSH_FAIL:-}" ] && { echo "ssh: connect timed out" >&2; exit 255; }
echo "ssh $*" >> "'"$tmp"'/ssh.calls"; case " $* " in *" -O check "*) [ -e "'"$tmp"'/master" ]; exit ;; *" -fN "*) touch "'"$tmp"'/master"; exit 0 ;; esac   # the session check and open
while [ $# -gt 0 ] && [ "$1" != sh ]; do shift; done; shift; [ "$1" = -s ] && shift
HOME="'"$tmp"'/home" exec sh -s "$@"'
stub pgrep 'last="${@: -1}"; case "$last" in xray) f=xray ;; *) f=responder ;; esac; [ -e "'"$tmp"'/run/$f" ]'
stub pkill '[ -n "${FAKE_STUCK:-}" ] && exit 1; last="${@: -1}"; case "$last" in xray) f=xray ;; *) f=responder ;; esac; [ -e "'"$tmp"'/run/$f" ] || exit 1; rm -f "'"$tmp"'/run/$f"; echo "$f" >> "'"$tmp"'/killed"'
stub curl 'printf 200'
printf '#!/bin/sh\n' > "$tmp/home/xray/run.sh"; chmod +x "$tmp/home/xray/run.sh"

sw() {   # name action [env...]
  local name="$1" a="$2"; shift 2; mkdir -p "$tmp/$name"
  env PATH="$tmp/bin:$PATH" VPN_SSH_SESSION_DIR="$tmp/sess" "$@" bash "$root/mac/alw-switch.sh" "$a" --account acc --known-hosts "$tmp/kh" \
    --log-dir "$tmp/$name" > "$tmp/$name/out" 2>&1 < /dev/null || echo "rc=$?" >> "$tmp/$name/out"
}
st() { grep -q "^Status:     $2" "$tmp/$1/out" && ok "$1: Status $2" || bad "$1: want $2, got $(grep -E '^Status|rc=' "$tmp/$1/out" | tr '\n' ' ')"; }

touch "$tmp/run/xray"
sw off off; st off OFF
[ -f "$tmp/home/xray/OFF" ] && ok "off: flag set" || bad "off: no flag"
grep -qx xray "$tmp/killed" && [ ! -e "$tmp/run/xray" ] && ok "off: running Xray stopped" || bad "off: Xray not stopped"
grep -q "now running: nothing" "$tmp/off/out" && ok "off: nothing runs until the next request" || bad "off: running line"
grep -q "answered HTTP 200 (the game: 200)" "$tmp/off/out" && ok "off: front page checked" || bad "off: front page"

: > "$tmp/killed"; touch "$tmp/run/responder"
sw stat status; st stat OFF
[ -s "$tmp/killed" ] && bad "status: something was stopped" || ok "status: nothing changed"
grep -q "now running: responder" "$tmp/stat/out" && ok "status: the running responder reported" || bad "status: running line"

sw on on; st on ON
[ -f "$tmp/home/xray/OFF" ] && bad "on: flag still there" || ok "on: flag removed"
grep -qx responder "$tmp/killed" && ok "on: running responder stopped" || bad "on: responder not stopped"

# a process this session cannot stop: pkill fails, the process stays
touch "$tmp/run/xray"
sw stuck off FAKE_STUCK=1; rm -f "$tmp/run/xray"; st stuck "FAILED (off, but Xray still runs"
grep -q "processes of this account this session can see" "$tmp/off/out" && ok "the visible processes are counted" || bad "no visible count"
[ "$(grep -c -- "-o ControlMaster=yes -fN" "$tmp/ssh.calls")" = 1 ] && grep -q "ControlPath=$tmp/sess/%C" "$tmp/ssh.calls" && ok "the session connection: opened once over four runs, then reused" || bad "session: $(head -n 2 "$tmp/ssh.calls")"
rm -f "$tmp/home/xray/run.sh"
sw none status; st none "NOT SET UP"
rm -f "$tmp/master"; sw sshfail status FAKE_SSH_FAIL=1; st sshfail "FAILED (no SSH connection"
rc=0; VPN_SSH_SESSION_DIR="$tmp/sess" PATH="$tmp/bin:$PATH" bash "$root/mac/alw-switch.sh" sideways --account acc --known-hosts "$tmp/kh" --log-dir "$tmp/u" > /dev/null 2>&1 < /dev/null || rc=$?
[ "$rc" = 2 ] && ok "a wrong action: exit 2" || bad "a wrong action: exit $rc"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
