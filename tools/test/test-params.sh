#!/usr/bin/env bash
# Test for lib/params.sh with a demo script, under macOS's /bin/bash 3.2 and the bash on PATH. Needs no network;
# writes only under a temporary directory. The interactive case runs in a pseudo-terminal (script(1)).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
cat > "$tmp/demo.sh" <<EOF
set -euo pipefail
. "$root/lib/params.sh"
p_def name  --name   pos1 name    -    "server name"
p_def ip    --ip     pos2 ip      -    "server IPv4"
p_def bytes --bytes  opt  size    200M "amount"
p_def mode  --mode   opt  enum:a\|b a  "mode"
p_def direct --direct bool -      -    "also direct"
p_def url   --url    list url     https://example.org/x "source"
p_def key   --key    req  file    -    "SSH key" secret
p_def xbin  --xray   opt  file    -    "xray zip"
p_rest
p_parse "\$@"
[ "\$(p_value --mode)" = b ] && p_kind --xray req
p_complete
echo "name=\$name ip=\$ip bytes=\$bytes mode=\$mode direct=\$direct url=\$(echo "\$url" | tr '\n' ' ')key=\$key rest=\${P_REST[*]:-}"
EOF
touch "$tmp/k"
for sh in /bin/bash "$(command -v bash)"; do
  v=$("$sh" -c 'echo ${BASH_VERSINFO[0]}')
  run() { P_NONINTERACTIVE=1 "$sh" "$tmp/demo.sh" "$@" > "$tmp/out" 2> "$tmp/err"; }
  rc=0; run C 192.0.2.10 --key "$tmp/k" --direct --url https://a.example/1 --url https://b.example/2 -- --x 1 || rc=$?
  { [ "$rc" -eq 0 ] && grep -q "name=C ip=192.0.2.10 bytes=200M mode=a direct=1 url=https://a.example/1 https://b.example/2 key=$tmp/k rest=--x 1" "$tmp/out"; } \
    && ok "bash $v: positionals, defaults, bool, list, rest" || { bad "bash $v: full run (rc $rc)"; cat "$tmp/err" "$tmp/out"; }
  grep -q 'Parameters: --name=C --ip=192.0.2.10 --bytes=200M(default) --mode=a(default) --direct=yes --url=https://a.example/1,https://b.example/2 --key=\*\*\*\* --xray=(none)(default) -- --x 1' "$tmp/err" \
    && ok "bash $v: one summary line, sources marked, secret masked" || { bad "bash $v: summary"; cat "$tmp/err"; }
  rc=0; run --name C || rc=$?
  { [ "$rc" -eq 2 ] && grep -q 'missing required parameter(s): --ip --key' "$tmp/err"; } && ok "bash $v: missing required without a terminal: exit 2, names" || { bad "bash $v: missing (rc $rc)"; cat "$tmp/err"; }
  rc=0; VPN_IP=192.0.2.11 VPN_KEY="$tmp/k" run --name=C || rc=$?
  { [ "$rc" -eq 0 ] && grep -q -- '--ip=192.0.2.11(env)' "$tmp/err"; } && ok "bash $v: environment supplies values, marked (env)" || { bad "bash $v: env (rc $rc)"; cat "$tmp/err"; }
  rc=0; run C 300.1 --key "$tmp/k" || rc=$?
  { [ "$rc" -eq 2 ] && grep -q "'300.1' is not valid (IPv4 address)" "$tmp/err"; } && ok "bash $v: bad value: exit 2 with the check" || bad "bash $v: bad value (rc $rc)"
  rc=0; run C 192.0.2.10 --key "$tmp/k" --nope || rc=$?
  [ "$rc" -eq 0 ] && grep -q 'rest=--nope' "$tmp/out" && ok "bash $v: unknown flag after positionals goes to the rest" || bad "bash $v: rest flag"
  rc=0; P_NONINTERACTIVE=1 "$sh" "$tmp/demo.sh" --bogus > /dev/null 2> "$tmp/err" || rc=$?
  { [ "$rc" -eq 2 ] && grep -q "unknown option '--bogus'" "$tmp/err"; } && ok "bash $v: unknown option before positionals: exit 2" || bad "bash $v: unknown option (rc $rc)"
  "$sh" "$tmp/demo.sh" --help > "$tmp/help" 2>&1 && grep -q -- '--bytes .*default 200M' "$tmp/help" && grep -q -- '--key .*required' "$tmp/help" \
    && ok "bash $v: --help generated" || bad "bash $v: help"
  # interactive: ip missing; first answer invalid, second valid; key typed (not echoed)
  # answers come one by one after a pause, as typed by a person (script(1) would otherwise send end-of-input first)
  { sleep 1; printf '300.1\n'; sleep 1; printf '192.0.2.12\n'; sleep 1; printf '%s\n' "$tmp/k"; sleep 2; } | script -q /dev/null "$sh" "$tmp/demo.sh" --name C > "$tmp/tty" 2>&1 || true
  tr -d '\r' < "$tmp/tty" > "$tmp/tty2"
  grep -q 'not valid: IPv4 address' "$tmp/tty2" && grep -q 'name=C ip=192.0.2.12' "$tmp/tty2" && grep -q -- '--ip=192.0.2.12(asked)' "$tmp/tty2" \
    && ok "bash $v: pre-flight questions, re-asked after a bad answer" || { bad "bash $v: interactive"; cat "$tmp/tty2"; }
  rc=0; run C 192.0.2.10 --key "$tmp/k" --mode b || rc=$?
  { [ "$rc" -eq 2 ] && grep -q 'missing required parameter(s): --xray' "$tmp/err"; } && ok "bash $v: p_kind makes a parameter required depending on another" || { bad "bash $v: p_kind (rc $rc)"; cat "$tmp/err"; }
  rc=0; run C 192.0.2.10 --key "$tmp/k" || rc=$?
  [ "$rc" -eq 0 ] && ok "bash $v: ... and stays optional otherwise" || bad "bash $v: p_kind optional"
done
rc=0; bash -c '. "$1/lib/params.sh"; p_def src --src opt ip - "x"; p_parse --src 192.0.2.1; p_complete; echo "src=$src"' _ "$root" > "$tmp/res" 2>&1 < /dev/null || rc=$?
{ [ "$rc" -eq 2 ] && grep -q "used inside params.sh" "$tmp/res"; } && ok "a variable name used inside params.sh is refused" || { bad "reserved name (rc $rc)"; cat "$tmp/res"; }
if [ "$fails" -eq 0 ]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
