#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2034,SC2154,SC2001  # params.sh is found at run time and sets config, tmo, P_SUMMARY_QUIET; sed indents lists
# reality-check.sh v1.2 - read-only check of why a server's VPN handshake may hang although Xray "is active".
# Changes nothing. Prints the report and saves it as /root/EVIDENCE-reality-check-<time>.txt.
#
# Xray's Reality contacts its camouflage site ("dest") for every incoming connection; when the server cannot
# reach that site, every client times out ("context deadline exceeded") while ports stay open and Xray logs
# nothing (server C, 2026-12-05, LESSONS L55). For each Reality inbound of the config this checks:
#   the camouflage name lookup on the server (IPv4 and IPv6 answers, the resolvers it uses), the camouflage site
#   from the server over IPv4 and over IPv6, the internet in general over IPv4 and IPv6, the neighbour when the
#   camouflage sits in the server's own /24, and the relay itself: a plain TLS visit to the inbound's port on this
#   server must be passed on to the camouflage site (what a censor's probe and every client handshake see).
# Then the open and half-open connections per port, Xray's service state and its last log lines, and a verdict.
#
# v1.2: waits for its log copy before exiting (the verdict could be cut over SSH).
# v1.1: the ping line no longer adds "no result" after a real result (100% loss exits non-zero).
#
# Usage (as root):  bash reality-check.sh [--config FILE] [--timeout SECONDS]
# From the Mac:     bash mac/run-on-server.sh --name C --ip <ip> --script server/reality-check.sh
# Time: about 20 seconds when everything answers; at most about 2 minutes when every probe times out.
# Exit: 0 every relay works, 1 a relay hangs or fails (causes listed), 2 wrong usage or no Reality inbound.
set -uo pipefail
# Not -e: a probe that fails is a result, not a reason to stop.

here=$(cd "$(dirname "$0")" && pwd)
if [ -f "$here/params.sh" ]; then . "$here/params.sh"; else . "$here/../lib/params.sh"; fi   # uploaded beside it, or the repo
p_def config  --config  opt file           /usr/local/etc/xray/config.json "Xray config to read the inbounds from"
p_def tmo     --timeout opt int:2-30       8                               "seconds per probe"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
SCRIPT_VERSION="1.2"
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-reality-check-$STAMP.txt"
[ -w /root ] || EVIDENCE="/tmp/EVIDENCE-reality-check-$STAMP.txt"
exec > >(tee "$EVIDENCE") 2>&1   # written line by line: Ctrl+C keeps what was found
TEE_PID=$!   # waited for at the end: over SSH the session closes when this script exits, cutting tee's last lines
echo "==== EVIDENCE ===="
echo "Script:     reality-check.sh v$SCRIPT_VERSION"
echo "Run ID:     $STAMP"
echo "Host:       $(hostname -s)  ($(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown OS}"))"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
echo "$P_SUMMARY"
echo "Expected time: about 20 seconds (at most about 2 minutes)."
sec() { printf '\n---- %s ----\n' "$1"; }
probe() {   # label, curl options... -> one line: HTTP code, TLS time, or the failure
  local label="$1" out rc=0; shift
  out=$(curl -s -o /dev/null --connect-timeout "$tmo" --max-time "$((tmo + 2))" -w '%{http_code} %{time_connect} %{time_appconnect}' "$@" 2>/dev/null) || rc=$?
  # shellcheck disable=SC2086  # split curl's three fields on purpose
  set -- $out
  if [ "$rc" -eq 0 ]; then printf '  %-44s ok   HTTP %s, connect %ss, TLS %ss\n' "$label" "$1" "$2" "$3"; return 0; fi
  case "$rc" in 6) r="name not resolved" ;; 7) r="connection refused" ;; 28) r="no answer within ${tmo}s" ;; 35) r="TLS failed" ;;
    56) r="connection reset" ;; *) r="curl error $rc" ;; esac
  printf '  %-44s FAIL %s\n' "$label" "$r"; return 1
}

# --- inbounds: port, dest, first server name (Reality only) ---
inb=$(python3 - "$config" <<'PY' 2>/dev/null
import json, sys
c = json.load(open(sys.argv[1]))
for i in c.get("inbounds", []):
    r = i.get("streamSettings", {}).get("realitySettings")
    if r and (r.get("dest") or r.get("target")):
        print(i.get("port"), r.get("dest") or r.get("target"), (r.get("serverNames") or ["?"])[0])
PY
)
[ -n "$inb" ] || { echo "error: no Reality inbound found in $config" >&2; exit 2; }

sec "Xray"
if command -v systemctl >/dev/null 2>&1; then echo "  service: $(systemctl is-active xray 2>/dev/null), restarts: $(systemctl show -p NRestarts --value xray 2>/dev/null)"; fi
echo "  process: $(pgrep -x xray >/dev/null && echo "running (pid $(pgrep -x xray | head -n 1))" || echo 'NOT running')"
echo "  listening: $(ss -Hltn 2>/dev/null | awk '{print $4}' | grep -oE '[0-9]+$' | sort -un | tr '\n' ' ')"
echo "  Reality inbounds (port, camouflage target, name):"
echo "$inb" | sed 's/^/    /'

sec "This server's addresses and routes"
ip -br addr show scope global 2>/dev/null | sed 's/^/  /'
echo "  IPv4 default: $(ip route show default 2>/dev/null | head -n 1)"
echo "  IPv6 default: $(ip -6 route show default 2>/dev/null | head -n 1)"
myv4=$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n 1)

sec "Internet in general, from this server"
probe "IPv4 (1.1.1.1)" -4 https://1.1.1.1/; v4net=$?
probe "IPv6 (Cloudflare 2606:4700:4700::1111)" -6 "https://[2606:4700:4700::1111]/"; v6net=$?

sec "Resolvers this server uses"
if command -v resolvectl >/dev/null 2>&1; then resolvectl status 2>/dev/null | grep -E 'Current DNS Server|DNS Servers' | sed 's/^ */  /' | sort -u
else grep '^nameserver' /etc/resolv.conf | sed 's/^/  /'; fi

problems=""
seen=""
while read -r port dest sni; do
  host="${dest%:*}"; dport="${dest##*:}"
  case " $seen " in *" $dest "*) ;; *)
    seen="$seen $dest"
    sec "Camouflage target $dest (from this server)"
    a4=$(getent ahostsv4 "$host" 2>/dev/null | awk '{print $1}' | sort -u | tr '\n' ' ')
    a6=$(getent ahostsv6 "$host" 2>/dev/null | awk '{print $1}' | grep ':' | sort -u | tr '\n' ' ')
    case "$host" in *[a-zA-Z]*) echo "  lookup: IPv4 ${a4:-none}; IPv6 ${a6:-none}" ;; *) echo "  target is an address, no lookup" ;; esac
    t4=1; t6=1
    if [ -n "$a4" ] || [[ "$host" =~ ^[0-9.]+$ ]]; then probe "over IPv4" -4 "https://$host:$dport/"; t4=$?; else echo "  over IPv4: no IPv4 address"; fi
    if [ -n "$a6" ]; then probe "over IPv6" -6 "https://$host:$dport/"; t6=$?; fi
    [ -z "$a4" ] && [ -z "$a6" ] && [[ "$host" =~ [a-zA-Z] ]] && problems="$problems
  - the camouflage name $host does not resolve on this server (check the resolvers above)"
    if [ -n "$a4" ] && [ -n "$myv4" ]; then
      first=$(echo "$a4" | awk '{print $1}')
      if [ "${first%.*}" = "${myv4%.*}" ]; then
        echo "  the target $first is a neighbour in this server's /24 ($myv4)"
        if command -v ping >/dev/null 2>&1; then pg=$(ping -4 -c 3 -W 2 "$first" 2>&1 | grep -E 'packets transmitted' || true)   # 100% loss also exits non-zero
        echo "  ping neighbour: ${pg:-no result}"
        else echo "  ping: not installed"; fi
      fi
    fi
    if [ "$t4" -ne 0 ] && { [ -z "$a6" ] || [ "$t6" -ne 0 ]; }; then
      if [ "$v4net" -eq 0 ]; then problems="$problems
  - the camouflage target $dest cannot be reached from this server, although the internet can (IPv4 works): the site is down or blocks this server; pick another camouflage site"
      else problems="$problems
  - this server reaches neither the camouflage target nor the internet over IPv4: outgoing traffic is broken (hoster)"; fi
    elif [ "$t4" -eq 0 ] && [ -n "$a6" ] && [ "$t6" -ne 0 ]; then problems="$problems
  - $host answers over IPv4 but not over IPv6, and its name has an IPv6 address: Xray may try IPv6 first and stall; use the target's IPv4 address in the config"
    fi ;;
  esac
done <<< "$inb"

sec "The relay itself: a plain TLS visit to each port must reach the camouflage site"
while read -r port dest sni; do
  probe "port $port, name $sni" --resolve "$sni:$port:127.0.0.1" "https://$sni:$port/" || { problems="$problems
  - port $port does not pass a TLS visit on to $dest: every client handshake on this port hangs or fails"; }
done <<< "$inb"

sec "Connections now"
while read -r port _ _; do
  echo "  port $port: established $(ss -Htn state established "( sport = :$port )" 2>/dev/null | wc -l), half-open $(ss -Htn state syn-recv "( sport = :$port )" 2>/dev/null | wc -l)"
done <<< "$inb"

sec "Xray log, last 3 hours (last 15 lines)"
if command -v journalctl >/dev/null 2>&1; then journalctl -u xray --since '-3h' --no-pager 2>/dev/null | tail -n 15 | sed 's/^/  /'
else echo "  journalctl not available"; fi

sec "Verdict"
if [ -z "$problems" ]; then
  echo "  OK: every Reality port passes a TLS visit on to its camouflage site; the server side of the handshake works."
  status="OK"; rc=0
else
  echo "  PROBLEM:$problems"
  [ "$v6net" -ne 0 ] && echo "  (IPv6 from this server does not work at all: harmless unless a target is reached over IPv6.)"
  status="PROBLEM"; rc=1
fi
echo
echo "Status: $status"
echo "==== END ===="
echo "EVIDENCE FILE: $EVIDENCE"
exec >&- 2>&-; wait "$TEE_PID" 2>/dev/null
exit "$rc"
