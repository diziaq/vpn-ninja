#!/usr/bin/env bash
# Test for mac/login-test.sh: a stub ssh on PATH plays the server; needs no network or credentials and writes
# only under a temporary directory. Cases: password off proven, password still offered, keyboard-interactive
# still offered, key login failing, password on (typed) working, bad usage.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
script="$root/mac/login-test.sh"
tmp=$(mktemp -d) || { echo "error: mktemp failed" >&2; exit 2; }
export VPN_SSH_SESSION_DIR="$tmp/sess"   # the session connection folder (lib-ssh-session.sh), not the real /tmp
trap 'rm -rf -- "$tmp"' EXIT
fails=0
mkdir -p "$tmp/bin"
touch "$tmp/key"   # stand-in key file

stub() {   # $1 = methods the server offers, $2 = key login exit code
  cat > "$tmp/bin/ssh" <<EOF
#!/bin/sh
echo "ssh \$*" >> "$tmp/calls"
case "\$*" in
  *PubkeyAuthentication=no*BatchMode=yes*|*BatchMode=yes*PubkeyAuthentication=no*)
    echo "root@192.0.2.10: Permission denied ($1)." >&2; exit 255 ;;
  *PubkeyAuthentication=no*) exit 0 ;;
  *) exit $2 ;;
esac
EOF
  chmod +x "$tmp/bin/ssh"; : > "$tmp/calls"
}

run_case() {   # $1 = label, $2 = expected exit, $3 = expected text in the log, rest = args
  local label="$1" want_rc="$2" want_text="$3" rc=0 logf
  shift 3
  rm -rf -- "$tmp/logs"
  PATH="$tmp/bin:$PATH" P_NONINTERACTIVE=1 bash "$script" --key "$tmp/key" --known-hosts "$tmp/kh" --log-dir "$tmp/logs" "$@" > "$tmp/out" 2>&1 || rc=$?
  if [[ "$rc" -ne "$want_rc" ]]; then echo "FAIL $label: exit $rc, want $want_rc"; cat "$tmp/out"; fails=$((fails + 1)); return 0; fi
  if [[ -n "$want_text" ]]; then
    logf=$(find "$tmp/logs" -name 'EVIDENCE-login-*.txt' | head -n 1)
    if [[ -z "$logf" ]] || ! grep -q -- "$want_text" "$logf"; then echo "FAIL $label: log lacks '$want_text'"; fails=$((fails + 1)); return 0; fi
  fi
  echo "ok   $label"
}

stub publickey 0
run_case "password off proven" 0 "PASS password login is off (server offers only: publickey)" t 192.0.2.10 --password off
if grep -q 'IdentityAgent=none' "$tmp/calls" && grep -q -- '-F /dev/null' "$tmp/calls"; then echo "ok   other ways in removed (L2)"
else echo "FAIL password check did not remove the agent and config"; fails=$((fails + 1)); fi
stub publickey,password 0
run_case "password still offered fails" 1 "FAIL password login is still offered" t 192.0.2.10 --password off
stub publickey,keyboard-interactive 0
run_case "keyboard-interactive still offered fails" 1 "FAIL password login is still offered" t 192.0.2.10 --password off
stub publickey 255
run_case "key login failing is reported" 1 "FAIL key login" t 192.0.2.10 --password off
stub publickey,password 0
run_case "password on, typed password works" 0 "PASS password login works" t 192.0.2.10 --password on
run_case "bad usage rejected" 2 "" t 192.0.2.10 --password maybe

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
