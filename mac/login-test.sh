#!/usr/bin/env bash
# shellcheck disable=SC2154  # name, ip, key, ... are set by p_def/p_complete (lib/params.sh)
# login-test.sh v1.1 - prove how a server accepts SSH logins, from the computer.
# 1) Key login: the --key file logs in without a question.
# 2) Password login, with every other way in removed (LESSONS L2):
#    --password off  the server must not offer password or keyboard-interactive login (nothing to type);
#    --password on   you type the root password once; the login must succeed (proves the password).
# Writes one log: <log-dir>/EVIDENCE-login-<name>-<time>.txt (no secrets).
#
# Usage (missing values are asked; VPN_<FLAG> variables also supply them):
#   bash mac/login-test.sh --name C --ip 203.0.113.10 --password on|off --key KEY --known-hosts FILE --log-dir DIR
# Exit: 0 all checks passed, 1 a check failed, 2 wrong usage.
# v1.1: parameters via lib/params.sh; no defaults into .private/.
set -euo pipefail

SCRIPT_VERSION="1.1"
# shellcheck source=mac/lib-ssh.sh
. "$(dirname "$0")/lib-ssh.sh"
vpn_ssh_params
p_def want --password req enum:on\|off - "expected password login over SSH: on (you type it once) or off (nothing to type)"
p_parse "$@"
p_complete
VPN_SSH_NO_REUSE=1   # a login test: every login fresh, never a reused connection (lib-ssh.sh v2.1)
vpn_ssh_setup
stamp=$(date -u +%Y%m%d-%H%M%S)
mkdir -p -- "$VPN_LOG_DIR"
log="$VPN_LOG_DIR/EVIDENCE-login-$name-$stamp.txt"
lines=(); fails=0
say() { lines+=("$*"); echo "$*"; }
finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     mac/login-test.sh v$SCRIPT_VERSION"
    echo "Run ID:     $stamp"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $([[ "$fails" -eq 0 ]] && echo "PASS" || echo "FAIL ($fails check(s))")"
    echo "$P_SUMMARY"
    echo
    for l in "${lines[@]}"; do echo "$l"; done
    echo "==== END ===="
  } > "$log"
  echo "LOG: $log"
}
trap finish EXIT

# 1. Key login, no questions allowed.
if ssh "${VPN_SSH_OPTS[@]}" -o BatchMode=yes "root@$ip" true 2>/dev/null; then
  say "PASS key login"
else
  say "FAIL key login (is the key loaded? ssh-add --apple-use-keychain $key)"; fails=$((fails + 1))
fi

# 2. Password login with key, agent and config removed.
nokey=(-F /dev/null -o IdentityAgent=none -o PubkeyAuthentication=no -o ConnectTimeout=10
       -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$known_hosts")
if [[ "$want" == off ]]; then
  # BatchMode: never prompt. The refusal names the methods the server still offers.
  out=$(ssh "${nokey[@]}" -o BatchMode=yes -o PreferredAuthentications=password,keyboard-interactive "root@$ip" true 2>&1 || true)
  methods=$(sed -nE 's/.*Permission denied \(([^)]*)\).*/\1/p' <<< "$out" | head -n 1)
  if [[ -z "$methods" ]]; then
    say "FAIL password check: no refusal message (unexpected answer: ${out:0:120})"; fails=$((fails + 1))
  elif [[ ",$methods," == *,password,* || ",$methods," == *,keyboard-interactive,* ]]; then
    say "FAIL password login is still offered (methods: $methods)"; fails=$((fails + 1))
  else
    say "PASS password login is off (server offers only: $methods)"
  fi
else
  echo "Type the server's root password once (from the password manager):"
  if ssh "${nokey[@]}" -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 "root@$ip" true; then
    say "PASS password login works"
  else
    say "FAIL password login (wrong password, or password login already off)"; fails=$((fails + 1))
  fi
fi
[[ "$fails" -eq 0 ]] || exit 1
