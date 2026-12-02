#!/usr/bin/env bash
# xray-access-log-off.sh v1.0 - switch off Xray's access log on a server set up before setup-server.sh v1.5.
#
# Why: with "access" unset, Xray writes every connection (client address, destination site) to standard
# output, which systemd keeps in the journal (LESSONS L43). The error log ("loglevel") is not touched.
# Changes only log.access to "none"; keys, clients, ports and the camouflage site stay as they are.
#
# Safe: backs up the config, validates the new one with 'xray run -test', restarts Xray and checks that the
# service is active and Xray itself listens on 443 and 8443; on any failure it puts the old config back.
# Idempotent: when the access log is already off it changes nothing.
# Evidence (no secrets): /root/EVIDENCE-xray-access-log-<time>.txt
#
# Usage (as root):  bash xray-access-log-off.sh
# From the Mac:     bash mac/run-on-server.sh <name> <ip> server/xray-access-log-off.sh
# Lines already in the journal stay until journald removes their file (cap and age in harden-server.sh).
set -uo pipefail
# Not -e: every step reports its own failure through fail().

SCRIPT_VERSION="1.0"
STAMP=$(date -u +%Y%m%d-%H%M%S)
CONF="${CONF:-/usr/local/etc/xray/config.json}"
XRAY="${XRAY:-/usr/local/bin/xray}"
EVIDENCE="/root/EVIDENCE-xray-access-log-$STAMP.txt"
BACKUP="$CONF.bak-accesslog-$STAMP"
TMP="${CONF%.json}.new-$STAMP.json"   # xray picks the format from the .json extension (LESSONS L5)
EV=(); STATUS="INCOMPLETE (interrupted)"; [[ $# -eq 0 ]] || { echo "error: no options accepted, got '$1'" >&2; exit 2; }

ev()  { EV+=("$*"); echo "  $*"; }
finish() {
  rm -f -- "$TMP"
  {
    echo "==== EVIDENCE ===="
    echo "Script:     xray-access-log-off.sh v$SCRIPT_VERSION"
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
access_value() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("log", {}).get("access", "unset"))' "$1"; }
# Same parse as setup-server.sh (a looser sed once left a trailing quote: "xray\"" is not "xray").
listener() { ss -Hltnp "sport = :$1" 2>/dev/null | grep -oE 'users:\(\("[^"]+"' | head -n 1 | sed -E 's/^users:\(\("([^"]+)"$/\1/'; }
restore() {
  ev "Restoring the previous configuration from $BACKUP"
  cp -p -- "$BACKUP" "$CONF" && systemctl restart xray
  sleep 2
  ev "Xray after restore: $(systemctl is-active xray 2>/dev/null)"
}

[[ "$(id -u)" -eq 0 ]] || fail "run as root"
[[ -s "$CONF" ]] || fail "no Xray config at $CONF (run setup-server.sh first)"
[[ -x "$XRAY" ]] || fail "no xray binary at $XRAY"
command -v python3 >/dev/null 2>&1 || fail "python3 is missing"

before=$(access_value "$CONF") || fail "could not read $CONF as JSON"
ev "Access log setting before: $before"
if [[ "$before" == none ]]; then
  STATUS="OK (access log already off; nothing changed)"
  ev "Access log: already off"
  exit 0
fi

cp -p -- "$CONF" "$BACKUP" || fail "could not back up $CONF"
python3 - "$CONF" "$TMP" <<'PY' || fail "could not build the new configuration"
import json, sys
src, dst = sys.argv[1], sys.argv[2]
c = json.load(open(src))
c.setdefault("log", {})["access"] = "none"
json.dump(c, open(dst, "w"), indent=2)
PY
chown --reference="$BACKUP" "$TMP" && chmod --reference="$BACKUP" "$TMP" || fail "could not copy owner and permissions"
"$XRAY" run -test -c "$TMP" >/dev/null 2>&1 || fail "Xray rejected the new configuration (old one untouched)"
mv -f -- "$TMP" "$CONF" || fail "could not install the new configuration"
ev "New configuration validated by 'xray run -test' and installed (backup: $BACKUP)"

systemctl restart xray
sleep 3
ok=1
[[ "$(systemctl is-active xray 2>/dev/null)" == active ]] || ok=0
for port in 443 8443; do [[ "$(listener "$port")" == xray ]] || ok=0; done
if [[ "$ok" -ne 1 ]]; then
  journalctl -u xray -n 20 --no-pager 2>/dev/null
  restore
  fail "Xray did not come up with the new configuration; previous configuration restored"
fi
[[ "$(access_value "$CONF")" == none ]] || fail "access log setting not 'none' after the change"
ev "Xray: active; Xray itself listens on 443 and 8443; access log switched off"
STATUS="OK (access log switched off)"
