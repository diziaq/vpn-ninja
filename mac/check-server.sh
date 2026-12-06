#!/usr/bin/env bash
# shellcheck disable=SC2154  # name, ip, key, ... are set by p_def/p_complete (lib/params.sh)
# check-server.sh v1.4 - connection and health check of one VPN server, run on the computer.
# 1) Route (LESSONS L14): records the interface to the server; warns if it is a tunnel (utun*).
# 2) TCP reachability of ports 22, 443 and 8443 from this network, 3 tries each.
# 3) Runs server/health-check.sh on the server over SSH (read-only; options passed through).
# Writes one log: <log-dir>/EVIDENCE-check-<name>-<time>.txt (contains login addresses: redact before committing).
#
# Usage (from the repository root; missing values are asked, VPN_<FLAG> variables also supply them):
#   bash mac/check-server.sh --name C --ip 203.0.113.10 --key KEY --known-hosts FILE --log-dir DIR [-- health options]
# Load the key once per login (it has a passphrase):  ssh-add --apple-use-keychain <key>
# v1.1: tunnel route only warns (no GlobalProtect on this computer); first-contact host keys accepted;
#       key and known_hosts in .private/, not in HOME.
# v1.2: SSH settings shared with run-on-server.sh (mac/lib-ssh.sh); health-check options pass through.
# v1.3: server warnings counted from the report's status line (each warning appears twice in the report).
# v1.4: parameters via lib/params.sh: --name --ip (or the first two arguments) --key --known-hosts --log-dir are
#       required (asked when missing), health-check options after --; one summary line in the log.
set -euo pipefail

SCRIPT_VERSION="1.4"
# shellcheck source=mac/lib-ssh.sh
. "$(dirname "$0")/lib-ssh.sh"
vpn_ssh_params
p_rest
P_USAGE_EXTRA="Arguments after -- go to server/health-check.sh (e.g. -- --expect-ports \"22 443\")."
p_parse "$@"
p_complete
vpn_ssh_setup
set -- "${P_REST[@]+"${P_REST[@]}"}"
health="$VPN_ROOT/server/health-check.sh"
[[ -f "$health" ]] || { echo "error: $health not found" >&2; exit 2; }
stamp=$(date -u +%Y%m%d-%H%M%S)
mkdir -p -- "$VPN_LOG_DIR"
log="$VPN_LOG_DIR/EVIDENCE-check-$name-$stamp.txt"
status="INCOMPLETE (interrupted)"
note=""
body=$(mktemp) || { echo "error: mktemp failed" >&2; exit 2; }
health_args=""
for a in "$@"; do health_args+=" $(printf '%q' "$a")"; done

finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     mac/check-server.sh v$SCRIPT_VERSION"
    echo "Run ID:     $stamp"
    echo "Machine:    $(hostname -s | shasum -a 256 | cut -c1-12)"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $status"
    echo "$P_SUMMARY"
    echo
    cat "$body"
    echo "==== END ===="
  } > "$log"
  rm -f -- "$body"
  echo
  echo "Status: $status"
  echo "LOG FILE: $log"
}
trap finish EXIT
trap 'exit 130' INT TERM

say() { echo "$*" | tee -a "$body"; }

say "---- 1. Route ----"
route_out=$(route -n get "$ip" 2>&1) || true   # route prints an error for unreachable hosts; read below
iface=$(printf '%s\n' "$route_out" | awk '/interface:/ {print $2}')
say "Interface to $ip: ${iface:-unknown}"
if [[ -z "$iface" ]]; then
  say "STOP: no route found. Output: $route_out"
  status="STOPPED: no route"; exit 3
fi
if [[ "$iface" == utun* ]]; then
  say "WARNING: the route goes through a tunnel ($iface); the server sees that tunnel's address, not this network's."
  note=", route via tunnel $iface"
fi

say ""
say "---- 2. TCP reachability (5 s timeout, 3 tries per port) ----"
open=0
for port in 22 443 8443; do
  ok=0
  for _ in 1 2 3; do
    if nc -z -G 5 "$ip" "$port" >/dev/null 2>&1; then ok=$((ok + 1)); fi
  done
  say "Port $port: $ok/3 connected"
  if [[ "$ok" -gt 0 ]]; then open=$((open + 1)); fi
done

say ""
say "---- 3. Server health (over SSH) ----"
ssh_rc=0
# The script is saved to a temp file first and then run: with 'bash -s', any command inside that
# reads standard input would swallow the rest of the script.
# shellcheck disable=SC2016  # expanded by the server's shell, not here
remote='f=$(mktemp) && cat > "$f" && bash "$f"'"$health_args"' < /dev/null; rc=$?; rm -f -- "$f"; exit $rc'
ssh "${VPN_SSH_OPTS[@]}" -o BatchMode=yes "root@$ip" "$remote" < "$health" >> "$body" 2>&1 || ssh_rc=$?
if [[ "$ssh_rc" -ne 0 ]]; then
  say "SSH/health step exit code: $ssh_rc (255 = SSH failed: see the message above; key $key loaded with ssh-add?)"
  status="PARTIAL: ports open $open/3$note, health check failed (exit $ssh_rc)"
  exit 4
fi
# The report repeats each warning (summary and section), so take the count from its own status line.
warnings=$(sed -nE 's/^Status: .*; ([0-9]+) warning\(s\)\)$/\1/p' "$body" | head -n 1)
warnings=${warnings:-unknown}
status="OK: ports open $open/3$note, health snapshot taken, server warnings: $warnings"
