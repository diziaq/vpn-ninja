#!/usr/bin/env bash
# test-web-start.sh v2.0 - Phase 2a helper: a temporary test web server on ports 80 (HTTP) and 443 (HTTPS,
# self-signed) serving an 8 MB /test.bin, so the Russian PC can check this server's address before the VPN.
#
# Runs the two web servers as transient systemd services (vpn-ninja-probe-http, vpn-ninja-probe-tls), so they
# outlive the SSH session and stop exactly with test-web-stop.sh. Opens 80 and 443 in ufw when it is active and
# remembers which rules it added (/root/probe/ufw-added), so the stop script removes exactly those.
# Refuses when another program holds 80 or 443. Checks the download locally before reporting success.
# Idempotent: when both services already run, it changes nothing.
# Evidence: /root/EVIDENCE-phase2a-testweb-start-<time>.txt
#
# Usage (as root):  bash test-web-start.sh
# From the Mac:     bash mac/run-on-server.sh <name> <ip> server/test-web-start.sh
# Stop before setup-server.sh (Xray needs 443):  bash mac/run-on-server.sh <name> <ip> server/test-web-stop.sh
# v2.0: systemd services instead of background processes; firewall rules tracked and removed by the stop
#       script (v1 left port 80 open); port check; local download check; evidence.
set -uo pipefail
# Not -e: every step reports its own failure through fail().

SCRIPT_VERSION="2.0"
STAMP=$(date -u +%Y%m%d-%H%M%S)
DIR=/root/probe
EVIDENCE="/root/EVIDENCE-phase2a-testweb-start-$STAMP.txt"
UNITS=(vpn-ninja-probe-http vpn-ninja-probe-tls)
EV=(); STATUS="INCOMPLETE (interrupted)"
[[ $# -eq 0 ]] || { echo "error: no options accepted, got '$1'" >&2; exit 2; }

ev() { EV+=("$*"); echo "  $*"; }
finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     test-web-start.sh v$SCRIPT_VERSION"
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
# Same parse as setup-server.sh (LESSONS L44).
holder() { ss -Hltnp "sport = :$1" 2>/dev/null | grep -oE 'users:\(\("[^"]+"' | head -n 1 | sed -E 's/^users:\(\("([^"]+)"$/\1/'; }
size_of() { curl -s"$2" --max-time 20 -o /dev/null -w '%{size_download}' "$1" 2>/dev/null; }

[[ "$(id -u)" -eq 0 ]] || fail "run as root"
for cmd in python3 openssl curl systemd-run ss; do command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is missing"; done

if systemctl is-active --quiet "${UNITS[0]}" && systemctl is-active --quiet "${UNITS[1]}"; then
  ev "Test web server: already running (nothing changed)"
  STATUS="OK (already running)"
  echo "TEST SERVER RUNNING"
  exit 0
fi
for port in 80 443; do
  h=$(holder "$port")
  [[ -z "$h" ]] || fail "port $port is held by '$h': stop it first (test-web-stop.sh stops an earlier test server)"
done

mkdir -p "$DIR" || fail "could not create $DIR"
[[ -s "$DIR/test.bin" ]] || head -c 8000000 /dev/urandom > "$DIR/test.bin" || fail "could not write test.bin"
[[ -s "$DIR/cert.pem" ]] || openssl req -x509 -newkey rsa:2048 -nodes -keyout "$DIR/key.pem" -out "$DIR/cert.pem" \
  -days 7 -subj "/CN=probe" >/dev/null 2>&1 || fail "could not make the test certificate"
cat > "$DIR/tls.py" <<'PYEOF'
import http.server, ssl
s = http.server.ThreadingHTTPServer(("0.0.0.0", 443), http.server.SimpleHTTPRequestHandler)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("cert.pem", "key.pem")
s.socket = c.wrap_socket(s.socket, server_side=True)
s.serve_forever()
PYEOF
ev "Files in $DIR: 8 MB test.bin, self-signed certificate (7 days)"

if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
  for port in 80 443; do
    if ufw status | awk '/ALLOW/ {print $1}' | grep -qx "$port/tcp"; then
      ev "Firewall: $port/tcp already allowed (left as is)"
    else
      ufw allow "$port/tcp" >/dev/null || fail "ufw allow $port/tcp"
      echo "$port/tcp" >> "$DIR/ufw-added"
      ev "Firewall: $port/tcp opened for the test (the stop script closes it)"
    fi
  done
else
  ev "Firewall: ufw not active (nothing to open)"
fi

for u in "${UNITS[@]}"; do systemctl reset-failed "$u" >/dev/null 2>&1 || true; done   # leftovers of a failed run
systemd-run --quiet --unit="${UNITS[0]}" --property=WorkingDirectory="$DIR" python3 -m http.server 80 \
  || fail "could not start the HTTP test service"
systemd-run --quiet --unit="${UNITS[1]}" --property=WorkingDirectory="$DIR" python3 "$DIR/tls.py" \
  || fail "could not start the HTTPS test service"
sleep 2
http=$(size_of http://127.0.0.1/test.bin "")
https=$(size_of https://127.0.0.1/test.bin k)
[[ "$http" == 8000000 && "$https" == 8000000 ]] || fail "local download check: HTTP $http bytes, HTTPS $https bytes (want 8000000)"
ev "Services ${UNITS[*]}: active; local download 8 MB over HTTP and HTTPS"
STATUS="OK (test server running)"
echo "TEST SERVER RUNNING"
