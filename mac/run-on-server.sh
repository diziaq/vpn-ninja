#!/usr/bin/env bash
# run-on-server.sh v1.0 - run one of the repository's server scripts on a server, from the Mac.
# Uploads the script to /root/vpn-ninja/ on the server (kept there, so it can also be re-run
# locally), runs it with the given options in an interactive session (questions such as "Reboot
# now?" reach you), and saves the whole session to one log:
#   .private/evidence-raw/EVIDENCE-run-<name>-<script>-<time>.txt
# Server scripts never print secrets; links stay in /root/vpn-links.txt on the server.
#
# Usage (from the repository root):
#   bash mac/run-on-server.sh <name> <server-ip> server/<script>.sh [script options...]
# Example:  bash mac/run-on-server.sh B 203.0.113.7 server/harden-server.sh --reboot-time 04:00
# Needs the key in the agent:  ssh-add --apple-use-keychain .private/secrets/vpn_servers
set -euo pipefail

SCRIPT_VERSION="1.0"
# shellcheck source=mac/lib-ssh.sh
. "$(dirname "$0")/lib-ssh.sh"
name="${1:?usage: bash mac/run-on-server.sh <name> <server-ip> server/<script>.sh [options...]}"
ip="${2:?usage: bash mac/run-on-server.sh <name> <server-ip> server/<script>.sh [options...]}"
script="${3:?usage: bash mac/run-on-server.sh <name> <server-ip> server/<script>.sh [options...]}"
shift 3
vpn_check_name "$name"
vpn_check_ip "$ip"
case "$script" in server/*.sh) ;; *) echo "error: '$script' is not a server/*.sh script of this repository" >&2; exit 2 ;; esac
[[ -f "$VPN_ROOT/$script" ]] || { echo "error: $VPN_ROOT/$script not found" >&2; exit 2; }
base=$(basename -- "$script" .sh)
stamp=$(date -u +%Y%m%d-%H%M%S)
mkdir -p -- "$VPN_LOG_DIR"
log="$VPN_LOG_DIR/EVIDENCE-run-$name-$base-$stamp.txt"
remote_path="/root/vpn-ninja/$base.sh"

# Arguments are quoted for the remote shell one by one (no string is evaluated locally).
remote_args=""
for a in "$@"; do remote_args+=" $(printf '%q' "$a")"; done

{
  echo "==== EVIDENCE ===="
  echo "Script:     mac/run-on-server.sh v$SCRIPT_VERSION -> $script"
  echo "Run ID:     $stamp"
  echo "Machine:    $(hostname -s | shasum -a 256 | cut -c1-12)"
  echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
  echo "Parameters: name=$name ip=$ip script=$script options:$remote_args"
  echo
} > "$log"

rc=0
# 1) Upload (no terminal needed). The remote side writes to a temp file and moves it into place.
# shellcheck disable=SC2016  # expanded by the server's shell, not here
upload='mkdir -p /root/vpn-ninja && f=$(mktemp) && cat > "$f" && chmod 700 "$f" && mv -f "$f" '"$remote_path"
ssh "${VPN_SSH_OPTS[@]}" -o BatchMode=yes "root@$ip" "$upload" < "$VPN_ROOT/$script" >> "$log" 2>&1 || rc=$?
if [[ "$rc" -ne 0 ]]; then
  echo "Upload failed (exit $rc). Status: FAILED (upload)" | tee -a "$log"
  echo "LOG FILE: $log"
  exit 4
fi

# 2) Run with a terminal, so the script can ask questions; tee shows and records the session.
set +e
ssh "${VPN_SSH_OPTS[@]}" -tt "root@$ip" "bash $remote_path$remote_args" 2>&1 | tee -a "$log"
rc=${PIPESTATUS[0]}
set -e
# The terminal session adds carriage returns; strip them from the saved copy.
tmp=$(mktemp) && tr -d '\r' < "$log" > "$tmp" && mv -f "$tmp" "$log"
{ echo; echo "Remote exit code: $rc"; echo "==== END ===="; } >> "$log"
echo
echo "Remote exit code: $rc"
echo "LOG FILE: $log"
exit "$rc"
