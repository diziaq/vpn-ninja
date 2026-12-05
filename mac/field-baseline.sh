#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2119  # parameters are set by p_def/p_complete (lib/params.sh); f_public_ip takes optional curl options
# field-baseline.sh v1.1 - step 1 of the field check (docs/FIELD-CHECK.md): this network WITHOUT any VPN.
#
# Records what the later steps compare against: the Mac's own public address, the DNS resolver websites see, the DNS
# settings, which sites open directly (and how), whether DNS answers look substituted (system resolver vs DNS over
# HTTPS), and the direct download speed. Writes <log-dir>/EVIDENCE-field-1-baseline-<time>.txt and
# <log-dir>/baseline.env (own address and resolver, read by field-client-check.sh). Changes nothing on the Mac.
# Refuses to write baseline.env while a VPN client runs (the baseline would be the server's address).
#
# Usage:  bash mac/field-baseline.sh --log-dir DIR [--sites "a.com b.com"] [--bytes 10M] [--probe-url URL]
# Time:   about 1 minute; at most about 4 minutes on a network where everything times out.
# Works with the bash macOS ships (3.2); needs only built-in tools (curl, dig, networksetup, scutil).
# v1.1: no baseline saved when the network does not answer (v1.0 saved "no answer" as the own address).
# Exit: 0 baseline written, 1 a VPN client is running (quit it, run again), 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir   --log-dir   req logdir -                      "folder for all field-check logs"
p_def sites     --sites     opt text   "$FIELD_SITES_DEFAULT" "sites to open (space-separated)"
p_def bytes_arg --bytes     opt size   10M                    "direct download for the speed line (K or M)"
p_def probe_url --probe-url opt url    "$FIELD_PROBE_DEFAULT" "file to download a range of"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
case "$bytes_arg" in *K) bytes=$(( ${bytes_arg%K} * 1000 )) ;; *M) bytes=$(( ${bytes_arg%M} * 1000000 )) ;;
  *) echo "error: --bytes '$bytes_arg' is not like 500K or 10M" >&2; exit 2 ;; esac
stamp=$(date -u +%Y%m%d-%H%M%S)
log="$out_dir/EVIDENCE-field-1-baseline-$stamp.txt"
exec > >(tee "$log") 2>&1   # written line by line: Ctrl+C keeps everything so far
sec() { printf '\n---- %s ----\n' "$1"; }
echo "$P_SUMMARY"
echo "field-baseline.sh v1.1  $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  macOS $(sw_vers -productVersion 2>/dev/null) $(uname -m)"
echo "Expected time: about 1 minute (at most about 4)."

sec "Is any VPN running? (must not be, for a baseline)"
cores=$(ps -axo pid=,comm= | awk '{ c = $0; sub(/^ *[0-9]+ +/, "", c) } tolower(c) ~ /(^|\/)(xray|sing-box|mihomo|v2rayn)$/ {print "  " $1 " " c}')   # paths may hold spaces
tunroute=$(netstat -rn -f inet 2>/dev/null | awk '/^0\/1|^128\.0\/1/ && $NF ~ /^utun/ {print $NF}' | sort -u | tr '\n' ' ')
vpn=0
[ -n "$cores" ] && { echo "  VPN programs running:"; echo "$cores"; vpn=1; }
[ -n "$tunroute" ] && { echo "  a tunnel holds the default route: $tunroute"; vpn=1; }
[ "$vpn" -eq 0 ] && echo "  none: good"
if [ "$vpn" -ne 0 ]; then
  echo "  NOT A BASELINE: a VPN is running. Quit v2rayN (Cmd+Q) and any Terminal sing-box (Ctrl+C), then run this again."
  echo "LOG: $log"; exit 1
fi

sec "This network"
own=$(f_public_ip)
echo "  own public address (what websites see): $own"
echo "  default route via: $(route -n get default 2>/dev/null | awk '/interface:/ {print $2} /gateway:/ {print "gateway " $2}' | tr '\n' ' ')"

sec "DNS"
echo "  manual DNS setting per network service (Empty = the network's own resolver):"
f_dns_settings
echo "  resolvers macOS uses now, and where lookups to each go: $(f_resolver_routes | tr '\n' ';' | sed 's/;$//; s/;/; /g')"
res=$(f_resolver_seen)
echo "  resolver Google sees for this Mac's lookups: $res"
echo "  resolver Akamai sees: $(f_resolver_akamai)"
echo "  a lookup sent to 8.8.8.8 directly is answered by: $(f_resolver_seen @8.8.8.8)"

sec "Sites, opened directly"
for s in $sites; do f_site "$s"; done

sec "DNS answers: system resolver vs DNS over HTTPS"
for s in $sites; do f_dns_compare "$s"; done

sec "Direct download speed"
echo "  $bytes_arg from the probe file: $(f_speed "$probe_url" "$bytes")"

sec "Result"
if [ "$own" = "no answer" ]; then
  echo "  NOT A BASELINE: this network did not answer (own address unknown). Wait 10 seconds, check Wi-Fi, run again."
  echo "LOG: $log"; exit 1
fi
umask 077
{ echo "# written by field-baseline.sh $stamp; read by field-client-check.sh"
  echo "BASE_OWN=$own"; echo "BASE_RESOLVER=$res"; echo "BASE_TIME=$stamp"; } > "$out_dir/baseline.env"
echo "  baseline saved: own address $own, resolver $res -> $out_dir/baseline.env"
echo "LOG: $log"
