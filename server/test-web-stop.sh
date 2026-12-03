#!/usr/bin/env bash
# test-web-stop.sh v2.0 - stop the Phase 2a test web server started by test-web-start.sh and undo its changes:
# stops the two systemd services, closes exactly the firewall rules the start script opened, removes /root/probe,
# and checks that ports 80 and 443 are free (Xray needs 443).
# Idempotent: when nothing is running and nothing is left, it changes nothing.
# Evidence: /root/EVIDENCE-phase2a-testweb-stop-<time>.txt
#
# Usage (as root):  bash test-web-stop.sh
# From the Mac:     bash mac/run-on-server.sh <name> <ip> server/test-web-stop.sh
# v2.0: stops services by name (v1 used pkill patterns, LESSONS L22/L36); removes the firewall rules the start
#       script added (v1 left port 80 open); evidence.
set -uo pipefail
# Not -e: every step reports its own failure through fail().

SCRIPT_VERSION="2.0"
STAMP=$(date -u +%Y%m%d-%H%M%S)
DIR=/root/probe
EVIDENCE="/root/EVIDENCE-phase2a-testweb-stop-$STAMP.txt"
UNITS=(vpn-ninja-probe-http vpn-ninja-probe-tls)
EV=(); STATUS="INCOMPLETE (interrupted)"
[[ $# -eq 0 ]] || { echo "error: no options accepted, got '$1'" >&2; exit 2; }

ev() { EV+=("$*"); echo "  $*"; }
finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     test-web-stop.sh v$SCRIPT_VERSION"
    echo "Run ID:     $STAMP"
    echo "Machine:    $(sha256sum /etc/machine-id 2>/dev/null | cut -c1-12)"
    echo "Host:       $(hostname -s 2>/dev/null)"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $STATUS"
    echo
    for l in "${EV[@]}"; do echo "$l"; done
    echo "==== END ===="
  } > "$EVIDENCE" 2>/dev/null
  echo
  echo "Status: $STATUS"
  echo "EVIDENCE FILE: $EVIDENCE"
}
trap finish EXIT
trap 'exit 130' INT TERM
fail() { STATUS="FAILED: $*"; echo "ERROR: $*" >&2; exit 1; }

[[ "$(id -u)" -eq 0 ]] || fail "run as root"

running=0
for u in "${UNITS[@]}"; do
  if systemctl is-active --quiet "$u"; then
    systemctl stop "$u" || fail "could not stop $u"
    running=1
  fi
  systemctl reset-failed "$u" >/dev/null 2>&1 || true   # a stopped transient service may stay listed as failed
done
if [[ "$running" -eq 1 ]]; then ev "Services ${UNITS[*]}: stopped"; else ev "Test web server: not running"; fi

if [[ -s "$DIR/ufw-added" ]]; then
  while read -r rule; do
    [[ "$rule" =~ ^[0-9]+/tcp$ ]] || continue
    ufw delete allow "$rule" >/dev/null || fail "ufw delete allow $rule"
    ev "Firewall: $rule closed again"
  done < "$DIR/ufw-added"
fi
if [[ -d "$DIR" ]]; then rm -rf -- "$DIR" && ev "Removed $DIR"; fi

for port in 80 443; do
  ss -Hltn "sport = :$port" 2>/dev/null | grep -q . && fail "port $port is still in use"
done
ev "Ports 80 and 443: free"
STATUS="OK (test server stopped)"
echo "TEST SERVER STOPPED"
