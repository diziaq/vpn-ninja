#!/usr/bin/env bash
# lib-field.sh v1.0 - shared checks for the field scripts (sourced, not run): field-baseline.sh, field-client-check.sh.
# Works with the bash macOS ships (3.2). Every network call has its own time limit, so no check can hang.
# Each function prints one result; none changes a setting.
# no test of its own: covered by tools/test/test-field-scripts.sh (stubbed network tools).
# shellcheck disable=SC2034,SC2086,SC2120  # defaults are read by the sourcing scripts; curl's fields split on purpose; options optional

f_begin() {   # SCRIPT VERSION LOGFILE [NOTE] - the evidence header (CLAUDE.md convention 1); output also goes to LOGFILE
  F_LOG="$3"; F_STATUS_SET=0
  exec > >(tee "$F_LOG") 2>&1   # written line by line: whatever happens, the log keeps what was found
  echo "==== EVIDENCE ===="
  echo "Script:     mac/$1 v$2${4:+  ($4)}"
  echo "Run ID:     $(basename "$F_LOG" .txt | grep -oE '[0-9]{8}-[0-9]{6}$')"
  echo "Machine:    $(hostname -s | shasum -a 256 | cut -c1-12)"
  echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  (macOS $(sw_vers -productVersion 2>/dev/null) $(uname -m))"
  echo "$P_SUMMARY"
  trap 'f_end "INCOMPLETE (interrupted)" interrupt' INT
}
f_end() {   # STATUS EXITCODE|interrupt - the closing lines, then exit (Ctrl+C ends with the signal, as a terminal expects)
  echo
  echo "Status:     $1"
  echo "==== END ===="
  echo "LOG: $F_LOG"
  if [ "$2" = interrupt ]; then trap - INT; kill -INT $$; fi
  exit "$2"
}
FIELD_SITES_DEFAULT="www.instagram.com"   # one site is enough to show the path works (user, 2026-12-05)
FIELD_PROBE_DEFAULT="https://proof.ovh.net/files/1Gb.dat"

# Address services on different networks: some networks block Cloudflare at times (2026-12-05: ipify and 1.1.1.1
# failed for minutes while other sites worked), so one Cloudflare-hosted service is no yardstick for "the internet".
FIELD_IP_SERVICES="https://api.ipify.org https://checkip.amazonaws.com"   # Cloudflare, then Amazon
FIELD_DIRECT_TARGETS="1.1.1.1=Cloudflare 8.8.8.8=Google"                  # HTTPS by address: no DNS involved
f_public_ip_timed() {   # [curl options...] -> "ADDRESS (N.Ns ipify|amazonaws)" or "FAIL (reason)", first service that answers
  local u out rc=0 last=0
  for u in $FIELD_IP_SERVICES; do
    rc=0; out=$(curl -s --max-time 6 -w ' %{time_total}' "$@" "$u" 2>/dev/null) || rc=$?
    local ip="${out%% *}" t="${out##* }"
    ip=$(printf '%s' "$ip" | tr -d '[:space:]')
    if [ "$rc" -eq 0 ] && [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
      u="${u#https://}"; u="${u#api.}"; u="${u#checkip.}"; printf '%s (%.1fs %s)' "$ip" "$t" "${u%%.*}"; return 0
    fi
    last=$rc
  done
  printf 'FAIL (%s)' "$(f_curl_reason "$last")"; return 1
}
f_public_ip() {   # [curl options...] -> the public address websites see (first service that answers), or "no answer"
  local r; r=$(f_public_ip_timed "$@") && echo "${r%% *}" || echo "no answer"
}
f_direct() {   # INTERFACE -> "Cloudflare ok 0.2s, Google FAIL": HTTPS by address over the physical interface
  local x out sep=""
  for x in $FIELD_DIRECT_TARGETS; do
    if out=$(curl -s -o /dev/null --interface "$1" --max-time 6 -w '%{time_total}' "https://${x%%=*}/" 2>/dev/null); then printf '%s%s ok %.1fs' "$sep" "${x#*=}" "$out"
    else printf '%s%s FAIL' "$sep" "${x#*=}"; fi
    sep=", "
  done
}
f_resolver_seen() {   # [@server] -> the address of the resolver that asked Google on our behalf, or "no answer"
  local a; a=$(dig +short +time=4 +tries=1 TXT o-o.myaddr.l.google.com ${1:+"$1"} 2>/dev/null | tr -d '"' | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' | head -n 1)
  echo "${a:-no answer}"
}
f_resolver_akamai() {   # -> the resolver Akamai sees (second opinion), or "no answer"
  local a; a=$(dig +short +time=4 +tries=1 whoami.akamai.net 2>/dev/null | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' | head -n 1)
  echo "${a:-no answer}"
}
f_dns_settings() {   # one line per network service: its manual DNS setting ("Empty" = the network's own resolver)
  local svc
  networksetup -listallnetworkservices 2>/dev/null | tail -n +2 | grep -v '^\*' | while IFS= read -r svc; do
    echo "  $svc: $(networksetup -getdnsservers "$svc" 2>/dev/null | tr '\n' ' ' | sed 's/There aren.t any DNS Servers set on [^.]*\./Empty/; s/ *$//')"
  done
}
f_system_resolvers() {   # the resolvers macOS uses now
  scutil --dns 2>/dev/null | awk '/nameserver\[/ {print $3}' | sort -u | tr '\n' ' '
}
f_curl_reason() {   # curl exit code -> words
  case "$1" in
    0) echo "ok" ;; 6) echo "name not resolved" ;; 7) echo "connection refused" ;; 28) echo "timeout" ;;
    35) echo "TLS handshake failed" ;; 52) echo "empty reply" ;; 56) echo "connection reset" ;;
    60) echo "certificate not trusted (substituted?)" ;; *) echo "curl error $1" ;;
  esac
}
f_site() {   # host -> "host: HTTP code, connect s, TLS s, total s" or the failure reason (10 s limit)
  local out rc=0
  out=$(curl -s -o /dev/null --max-time 10 -w '%{http_code} %{time_connect} %{time_appconnect} %{time_total}' "https://$1/" 2>/dev/null) || rc=$?
  if [ "$rc" -eq 0 ]; then
    set -- "$1" $out
    printf '  %-20s ok   HTTP %s, connect %.2f s, TLS %.2f s, total %.2f s\n' "$1" "$2" "$3" "$4" "$5"
  else
    printf '  %-20s FAIL %s\n' "$1" "$(f_curl_reason "$rc")"
  fi
}
f_dns_compare() {   # host -> system answer vs DNS over HTTPS (1.1.1.1); flags answers that look substituted
  local sys doh flag=""
  sys=$(dig +short +time=4 +tries=1 A "$1" 2>/dev/null | grep -E '^[0-9.]+$' | head -n 3 | tr '\n' ' ')
  doh=$(curl -s --max-time 8 -H 'accept: application/dns-json' "https://1.1.1.1/dns-query?name=$1&type=A" 2>/dev/null \
        | grep -oE '"data":"[0-9.]+"' | sed 's/"data":"//; s/"//' | head -n 3 | tr '\n' ' ')
  case " $sys" in *" 0.0.0.0 "*|*" 127."*|*" 10."*|*" 192.168."*) flag="  <- private or empty address: looks substituted" ;; esac
  [ -z "$sys" ] && [ -n "$doh" ] && flag="  <- no answer from the system resolver, DoH has one: looks blocked"
  printf '  %-20s system: %-34s DoH 1.1.1.1: %s%s\n' "$1" "${sys:-none}" "${doh:-no answer}" "$flag"
}
f_speed() {   # url bytes [curl options...] -> "N MB in T s, M Mbit/s" or a failure (60 s limit)
  local url="$1" n="$2" out rc=0; shift 2
  out=$(curl -s -r "0-$((n - 1))" --max-time 60 -o /dev/null -w '%{http_code} %{size_download} %{time_total}' "$@" "$url" 2>/dev/null) || rc=$?
  set -- $out
  if [ "$rc" -eq 0 ] && { [ "${1:-}" = 206 ] || [ "${1:-}" = 200 ]; }; then
    awk -v b="$2" -v t="$3" 'BEGIN { printf "%.1f MB in %.1f s, %.1f Mbit/s\n", b / 1e6, t, (t > 0 ? b * 8 / t / 1e6 : 0) }'
  else
    echo "FAIL ($(f_curl_reason "$rc"), HTTP ${1:-000}, ${2:-0} bytes)"
  fi
}
f_resolver_routes() {   # each resolver macOS uses now -> "address via interface" (measured with route, not assumed)
  local r ifc
  for r in $(f_system_resolvers); do
    case "$r" in *:*) ifc=$(route -n get -inet6 "$r" 2>/dev/null | awk '/interface:/ {print $2}') ;;
      *) ifc=$(route -n get "$r" 2>/dev/null | awk '/interface:/ {print $2}') ;; esac
    echo "$r via ${ifc:-unknown}"
  done
}
f_dns_paths() {   # one line per way a lookup can travel; through a Tun each goes into the tunnel
  local u t h
  u=$(dig +short +time=4 +tries=1 A example.com @1.1.1.1 2>/dev/null | grep -E '^[0-9.]+$' | head -n 1)
  t=$(dig +tcp +short +time=4 +tries=1 A example.com @1.1.1.1 2>/dev/null | grep -E '^[0-9.]+$' | head -n 1)
  h=$(curl -s --max-time 8 -H 'accept: application/dns-json' 'https://1.1.1.1/dns-query?name=example.com&type=A' 2>/dev/null | grep -oE '"data":"[0-9.]+"' | head -n 1 | sed 's/"data":"//; s/"//')
  echo "  UDP to 1.1.1.1: ${u:-NO ANSWER}"
  echo "  TCP to 1.1.1.1: ${t:-NO ANSWER}"
  echo "  HTTPS (DoH) to 1.1.1.1: ${h:-NO ANSWER}"
  echo "  the system resolver: $(dig +short +time=4 +tries=1 A example.com 2>/dev/null | grep -E '^[0-9.]+$' | head -n 1 || true)"
}
f_same16() {   # a b -> true when both addresses share the first two numbers (same provider network, roughly)
  [ "${1%.*.*}" = "${2%.*.*}" ]
}
