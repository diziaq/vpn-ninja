#!/usr/bin/env bash
# setup-server.sh v1.5 - Phase 2b of the gated rollout plan.
# 1) Needs the OS baseline first: server/harden-server.sh (SSH key-only, firewall, updates, logs).
# 2) Installs Xray-core and configures two VPN entry points:
#      VLESS + Reality + Vision on TCP 443
#      VLESS + Reality + XHTTP  on TCP 8443
#    The Reality camouflage site is picked automatically from TLS 1.3 sites in this
#    server's own /24 network; if none is found, the site given with --fallback-sni.
# 3) Writes the client links to /root/vpn-links.txt (SECRET; never printed) and an evidence file
#    without secrets to /root/EVIDENCE-phase2b-server-<time>.txt
#
# Run as root:   bash /root/setup-server.sh [--fallback-sni <domain>]
#   --camouflage DOMAIN    use this camouflage site and skip the neighbour scan (e.g. an own domain
#                          for self-steal later; must answer TLS 1.3 + h2)
#   --fallback-sni DOMAIN  camouflage site when no neighbour qualifies (e.g. the hoster's own
#                          looking-glass site; must answer TLS 1.3 + h2). No default: none is hard-coded.
# From the Mac:  bash mac/run-on-server.sh <name> <ip> server/setup-server.sh [--fallback-sni <domain>]
# v1.2: config group follows the Xray service user (newer installer runs as 'xray',
#       v1.1 assumed nogroup and Xray failed with 'permission denied').
# v1.3: version variable renamed; sourcing /etc/os-release overwrote VERSION, so the
#       evidence header showed the Ubuntu version instead of the script version.
# v1.4: OS hardening moved to harden-server.sh (required, checked by its marker); refuses to start
#       when another program holds 443/8443 and checks that the listeners are Xray (LESSONS L27);
#       fallback camouflage site is an option instead of a hard-coded hoster site; links are no
#       longer printed (read them on the server: cat /root/vpn-links.txt); --camouflage skips the scan.
# v1.5: Xray access log off ("access": "none"); unset, Xray writes every connection with its
#       destination to the journal (LESSONS L43). Existing servers: xray-access-log-off.sh.
# Re-run safely: shows the existing result. To regenerate keys: FORCE=1 bash /root/setup-server.sh

set -uo pipefail
SCRIPT_VERSION="1.5"
FALLBACK_SNI=""
CAMOUFLAGE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --fallback-sni) FALLBACK_SNI="${2:?--fallback-sni needs a domain}"; shift ;;
    --camouflage) CAMOUFLAGE="${2:?--camouflage needs a domain}"; shift ;;
    *) echo "error: unknown option '$1' (accepted: --camouflage --fallback-sni)" >&2; exit 2 ;;
  esac
  shift
done
for d in "$FALLBACK_SNI" "$CAMOUFLAGE"; do
  case "$d" in ""|*.*) ;; *) echo "error: '$d' is not a domain" >&2; exit 2 ;; esac
done
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-phase2b-server-$STAMP.txt"
LINKS="/root/vpn-links.txt"
CONF="/usr/local/etc/xray/config.json"
XRAY="/usr/local/bin/xray"
LOG="/root/setup-server-$STAMP.log"
exec > >(tee -a "$LOG") 2>&1

say()  { printf '\n=== %s ===\n' "$*"; }
fail() { echo "ERROR: $*"; echo "Status: FAILED at: $*" >> "$EVIDENCE.partial"; finish "FAILED: $*"; exit 1; }
EV=()
ev()   { EV+=("$*"); echo "  $*"; }

finish() {
  {
    echo "==== RU-PROBE EVIDENCE ===="
    echo "Script:     setup-server.sh v$SCRIPT_VERSION"
    echo "Host:       $(hostname -s)  ($(. /etc/os-release; echo "$PRETTY_NAME"))"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $1"
    echo
    echo "---- Results (no secrets) ----"
    for l in "${EV[@]}"; do echo "$l"; done
    echo
    echo "---- Listening ports ----"
    ss -ltnup 2>/dev/null | awk 'NR==1 || /:(22|443|8443) /'
    echo
    echo "---- Firewall ----"
    ufw status 2>/dev/null
    echo "==== END ===="
  } > "$EVIDENCE"
  rm -f "$EVIDENCE.partial"
  echo
  echo "EVIDENCE FILE: $EVIDENCE   (show it with: cat $EVIDENCE)"
}

[ "$(id -u)" -eq 0 ] || { echo "Run as root."; exit 1; }
. /etc/os-release
case "$ID" in ubuntu|debian) ;; *) echo "Ubuntu or Debian only (found $ID)."; exit 1;; esac

if [ -s "$LINKS" ] && [ "${FORCE:-0}" != "1" ]; then
  say "Already set up"
  ev "Existing setup kept (links in $LINKS). To regenerate keys: FORCE=1 bash $0"
  ev "Xray service: $(systemctl is-active xray 2>/dev/null)"
  finish "ALREADY-SET-UP"
  exit 0
fi

PUBIP=$(curl -4 -s --max-time 10 https://api.ipify.org || true)
[ -n "$PUBIP" ] || PUBIP=$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')
echo "$PUBIP" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || fail "could not detect the public IPv4"
ev "Public IPv4: $PUBIP"

say "1. Baseline, ports, packages"
[ -f /etc/vpn-ninja/baseline ] || fail "OS baseline missing: run server/harden-server.sh first"
ev "Baseline: $(tr '\n' ';' < /etc/vpn-ninja/baseline)"
# Ports 443 and 8443 must be free or already Xray's (LESSONS L27: a web server image holds 443).
for port in 443 8443; do
  holder=$(ss -Hltnp "sport = :$port" 2>/dev/null | grep -oE 'users:\(\("[^"]+"' | head -n 1 | sed -E 's/^users:\(\("([^"]+)"$/\1/')
  case "$holder" in ""|xray) ;; *) fail "port $port is held by '$holder': remove it first (a clean OS image has nothing there)";; esac
done
ev "Ports 443/8443: free or Xray"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y >/dev/null || fail "apt-get update"
apt-get install -y curl unzip openssl ufw ca-certificates >/dev/null || fail "apt-get install"
ev "Packages: OK"

say "2. Firewall: open the VPN ports"
ufw status | grep -q '^Status: active' || fail "firewall inactive: run server/harden-server.sh first"
ufw allow 443/tcp >/dev/null || fail "ufw allow 443/tcp"
ufw allow 8443/tcp >/dev/null || fail "ufw allow 8443/tcp"
ev "Firewall: active, open TCP $(ufw status | awk '/ALLOW/ {print $1}' | sort -u | tr '\n' ' ')"

say "3. Xray-core (official installer)"
bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install >/dev/null || fail "Xray install"
[ -x "$XRAY" ] || fail "xray binary missing after install"
ev "Xray: $($XRAY version | head -1)"

say "4. Reality camouflage site"
check_target() {   # TLS 1.3 + HTTP/2 with this name as SNI
  local out
  out=$(echo | timeout 8 openssl s_client -connect "$1:443" -servername "$1" -tls1_3 -alpn h2 2>/dev/null) || return 1
  echo "$out" | grep -q "ALPN protocol: h2" || return 1
  echo "$out" | grep -q "TLSv1.3" || return 1
}
if [ -n "$CAMOUFLAGE" ]; then
  check_target "$CAMOUFLAGE" || fail "camouflage site $CAMOUFLAGE does not answer TLS 1.3 + h2"
  TARGET="$CAMOUFLAGE"
  ev "Camouflage site: $TARGET (given with --camouflage; no scan)"
else
  cat > /tmp/scan1.sh <<'EOF'
#!/bin/bash
ip=$1
out=$(echo | timeout 4 openssl s_client -connect "$ip:443" -tls1_3 -alpn h2 2>/dev/null) || exit 0
echo "$out" | grep -q "ALPN protocol: h2" || exit 0
cn=$(printf '%s\n' "$out" | openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null | sed -n 's/.*CN=\([^,]*\).*/\1/p')
case "$cn" in ""|\**|*" "*|localhost*) exit 0;; esac
echo "$cn" | grep -q '\.' || exit 0
res=" $(getent ahostsv4 "$cn" | awk '{print $1}' | sort -u | tr '\n' ' ')"
case "$res" in *" $ip "*) echo "$ip $cn";; esac
EOF
  chmod +x /tmp/scan1.sh
  NET=${PUBIP%.*}
  echo "Scanning $NET.0/24 for TLS 1.3 sites hosted next to this server (about 1 minute)..."
  CANDS=$(for i in $(seq 1 254); do [ "$NET.$i" != "$PUBIP" ] && echo "$NET.$i"; done | xargs -P 8 -n 1 /tmp/scan1.sh 2>/dev/null)
  TARGET=""
  while read -r ip cn; do
    [ -n "${cn:-}" ] || continue
    if check_target "$cn" && curl -s -o /dev/null --max-time 8 -w '%{http_code}' "https://$cn/" | grep -Eq '^[23]'; then TARGET="$cn"; TARGET_IP="$ip"; break; fi
  done <<< "$CANDS"
  if [ -n "$TARGET" ]; then
    ev "Camouflage site: $TARGET (same /24 network, $TARGET_IP)"
  else
    [ -n "$FALLBACK_SNI" ] || fail "no neighbour camouflage site found: rerun with --fallback-sni <domain> (e.g. the hoster's looking-glass site)"
    check_target "$FALLBACK_SNI" || fail "fallback site $FALLBACK_SNI does not answer TLS 1.3 + h2"
    TARGET="$FALLBACK_SNI"
    ev "Camouflage site: $TARGET (fallback from --fallback-sni; no neighbour site found)"
  fi
  ev "Neighbour candidates found: $(echo "$CANDS" | grep -c . || true)"
fi

say "5. Keys and configuration"
KEYS=$($XRAY x25519)
PRIV=$(echo "$KEYS" | awk -F': *' 'tolower($1) ~ /private/ {print $2; exit}' | tr -d '[:space:]')
PUB=$(echo "$KEYS" | awk -F': *' 'tolower($1) ~ /public|password/ {print $2; exit}' | tr -d '[:space:]')
[ -n "$PRIV" ] && [ -n "$PUB" ] || fail "could not read keys from 'xray x25519'"
UUID=$($XRAY uuid | tr -d '[:space:]')
SID=$(openssl rand -hex 8)
XPATH="/$(openssl rand -hex 6)"
[ -f "$CONF" ] && cp "$CONF" "$CONF.bak-$STAMP"
cat > "$CONF" <<EOF
{
  "log": { "loglevel": "warning", "access": "none" },
  "inbounds": [
    {
      "tag": "vless-vision", "listen": "0.0.0.0", "port": 443, "protocol": "vless",
      "settings": { "clients": [ { "id": "$UUID", "flow": "xtls-rprx-vision", "email": "owner-vision" } ], "decryption": "none" },
      "streamSettings": {
        "network": "tcp", "security": "reality",
        "realitySettings": { "show": false, "dest": "$TARGET:443", "xver": 0,
          "serverNames": [ "$TARGET" ], "privateKey": "$PRIV", "shortIds": [ "$SID" ] }
      },
      "sniffing": { "enabled": true, "destOverride": [ "http", "tls", "quic" ] }
    },
    {
      "tag": "vless-xhttp", "listen": "0.0.0.0", "port": 8443, "protocol": "vless",
      "settings": { "clients": [ { "id": "$UUID", "email": "owner-xhttp" } ], "decryption": "none" },
      "streamSettings": {
        "network": "xhttp", "xhttpSettings": { "path": "$XPATH", "mode": "auto" },
        "security": "reality",
        "realitySettings": { "show": false, "dest": "$TARGET:443", "xver": 0,
          "serverNames": [ "$TARGET" ], "privateKey": "$PRIV", "shortIds": [ "$SID" ] }
      },
      "sniffing": { "enabled": true, "destOverride": [ "http", "tls", "quic" ] }
    }
  ],
  "outbounds": [ { "protocol": "freedom", "tag": "direct" }, { "protocol": "blackhole", "tag": "block" } ],
  "routing": { "rules": [ { "type": "field", "ip": [ "geoip:private" ], "outboundTag": "block" } ] }
}
EOF
# The Xray service user differs between installer versions (nobody, xray): give the
# config to that user's group, then verify the user can actually read it (v1.2).
XUSER=$(systemctl show -p User --value xray 2>/dev/null)
XUSER=${XUSER:-root}
XGROUP=$(id -gn "$XUSER" 2>/dev/null) || fail "Xray service user '$XUSER' does not exist"
chown root:"$XGROUP" "$CONF" && chmod 640 "$CONF" || fail "could not set permissions on $CONF"
runuser -u "$XUSER" -- test -r "$CONF" || fail "Xray service user '$XUSER' cannot read $CONF"
ev "Xray runs as user '$XUSER'; config readable by it (root:$XGROUP 640)"
$XRAY run -test -c "$CONF" >/dev/null 2>&1 || { $XRAY run -test -c "$CONF"; fail "Xray rejected the configuration"; }
systemctl enable xray >/dev/null 2>&1
systemctl restart xray
sleep 3
[ "$(systemctl is-active xray)" = "active" ] || { journalctl -u xray -n 20 --no-pager; fail "Xray service did not start"; }
for port in 443 8443; do
  ss -Hltnp "sport = :$port" 2>/dev/null | grep -q '"xray"' || fail "port $port is not served by Xray (LESSONS L27)"
done
ev "Xray service: active; Xray itself listens on 443 (Vision) and 8443 (XHTTP)"

say "6. Client links"
NAME=$(hostname -s)
L1="vless://$UUID@$PUBIP:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$TARGET&fp=chrome&pbk=$PUB&sid=$SID&type=tcp#$NAME-vision"
L2="vless://$UUID@$PUBIP:8443?encryption=none&security=reality&sni=$TARGET&fp=chrome&pbk=$PUB&sid=$SID&type=xhttp&path=%2F${XPATH#/}&mode=auto#$NAME-xhttp"
umask 077
printf '%s\n%s\n' "$L1" "$L2" > "$LINKS"
chmod 600 "$LINKS"
ev "Client links written to $LINKS (2 links; secret, not included here)"
ev "Client ID ends with: ...${UUID: -4}"

finish "COMPLETED"
echo
echo "Your two VPN links are in $LINKS on this server (SECRET, not printed here)."
echo "Show them in an interactive SSH session with: cat $LINKS"
echo "Save both lines in your password manager. Do not post them in chats."
