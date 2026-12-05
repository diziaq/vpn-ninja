#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2119  # parameters are set by p_def/p_complete (lib/params.sh); f_public_ip takes optional curl options
# field-client-check.sh v1.2 - is the VPN client that "shows connected" really carrying this Mac's traffic and DNS?
# Steps 3 and 4 of the field check (docs/FIELD-CHECK.md); also the quick check after every server switch.
#
# Run it while v2rayN (Tun on) or a Terminal sing-box is connected. Compares with the baseline of step 1
# (<log-dir>/baseline.env: own address and resolver without VPN) and ends with one verdict:
#   VPN OK            traffic leaves from another address and DNS is answered through the tunnel;
#   NOT VPN           websites see your own address although the client shows connected (cause and fix printed);
#   NO INTERNET       nothing gets through: server unreachable from this network, or the client is stuck;
#   DNS LEAK          traffic is tunnelled, but lookups leave outside it: measured by the route to each resolver in
#                     use (no DNS setting is assumed), and against step 1's resolver when step 1 ran.
# v1.2: full mode tests DNS by each path (UDP, TCP, DoH to 1.1.1.1, the system resolver): v2rayN on port 443
#       was reported to lose the internet while traffic still showed (2026-12-05).
# v1.1: DNS leak measured from the route to each resolver in use, also without step 1.
# Full mode adds the sites through the VPN, DNS answers, the download speed and a proxy-state.sh snapshot.
# Writes <log-dir>/EVIDENCE-field-check-<label>-<time>.txt (and the proxy-state log in full mode). Changes nothing.
#
# Usage:  bash mac/field-client-check.sh --log-dir DIR --label "v2rayN C-443" [--quick] [--sites ...] [--bytes 10M]
# Time:   --quick about 15 seconds; full about 1 minute, at most about 4 when everything times out.
# Works with the bash macOS ships (3.2); built-in tools only.
# Exit: 0 VPN OK, 1 NOT VPN / NO INTERNET / DNS LEAK, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir   --log-dir   req  logdir -                      "folder for all field-check logs (the one step 1 used)"
p_def label     --label     req  name   -                      "what is being tested, e.g. v2rayN-C-443 (letters, digits, - _ .)"
p_def quick     --quick     bool -      -                      "only the verdict (about 15 seconds)"
p_def sites     --sites     opt  text   "$FIELD_SITES_DEFAULT" "sites to open (space-separated)"
p_def bytes_arg --bytes     opt  size   10M                    "download through the VPN for the speed line (K or M)"
p_def probe_url --probe-url opt  url    "$FIELD_PROBE_DEFAULT" "file to download a range of"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
case "$bytes_arg" in *K) bytes=$(( ${bytes_arg%K} * 1000 )) ;; *M) bytes=$(( ${bytes_arg%M} * 1000000 )) ;;
  *) echo "error: --bytes '$bytes_arg' is not like 500K or 10M" >&2; exit 2 ;; esac
stamp=$(date -u +%Y%m%d-%H%M%S)
log="$out_dir/EVIDENCE-field-check-$label-$stamp.txt"
exec > >(tee "$log") 2>&1   # written line by line: Ctrl+C keeps everything so far
sec() { printf '\n---- %s ----\n' "$1"; }
echo "$P_SUMMARY"
echo "field-client-check.sh v1.2  $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  macOS $(sw_vers -productVersion 2>/dev/null)  test: $label"
[ "$quick" -eq 1 ] && echo "Expected time: about 15 seconds." || echo "Expected time: about 1 minute (at most about 4)."

base_own=""; base_res=""
if [ -f "$out_dir/baseline.env" ]; then   # parsed, not sourced: it is data
  base_own=$(sed -n 's/^BASE_OWN=//p' "$out_dir/baseline.env" | head -n 1)
  base_res=$(sed -n 's/^BASE_RESOLVER=//p' "$out_dir/baseline.env" | head -n 1)
fi

sec "VPN client"
cores=$(ps -axo pid=,ppid=,etime=,comm= | awk 'function cmd() { c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c); return c } cmd() ~ /(^|\/)(xray|sing-box|mihomo)$/')   # paths may hold spaces (Application Support)
if [ -z "$cores" ]; then echo "  no VPN core running"; else
  while read -r p pp et c; do echo "  $p  parent $pp ($(ps -o comm= -p "$pp" 2>/dev/null | sed 's|.*/||'))  running $et  $c"; done <<< "$cores"
fi
apps=$(awk 'function cmd() { c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c); return c } { d = cmd(); sub(/\/bin\/.*$/, "", d); sub(/\/[^\/]*$/, "", d); print d }' <<< "$cores" | sed '/^$/d' | sort -u | wc -l | tr -d ' ')
orphans=$(awk '$2 == 1 {print $1}' <<< "$cores" | tr '\n' ' ')
tunroute=$(netstat -rn -f inet 2>/dev/null | awk '/^0\/1|^128\.0\/1/ && $NF ~ /^utun/ {print $NF}' | sort -u | tr '\n' ' ')
sysproxy=0; scutil --proxy 2>/dev/null | grep -q 'HTTPSEnable : 1\|SOCKSEnable : 1' && sysproxy=1
echo "  tunnel route (Tun): ${tunroute:-none}; system proxy: $([ "$sysproxy" -eq 1 ] && echo set || echo not set)"

sec "Addresses"
exit_ip=$(f_public_ip)
res=$(f_resolver_seen)
res8=$(f_resolver_seen @8.8.8.8)
echo "  without VPN (step 1): own address ${base_own:-unknown (step 1 not run)}, resolver ${base_res:-unknown}"
echo "  now: websites see $exit_ip; resolver Google sees $res; a lookup sent to 8.8.8.8 is answered by $res8"
echo "  DNS setting: $(f_dns_settings | tr '\n' ';' | sed 's/  */ /g')"
rroutes=$(f_resolver_routes)
echo "  resolvers in use, and where lookups to each go (measured): $(tr '\n' ';' <<< "$rroutes" | sed 's/;$//; s/;/; /g')"
outside=$(awk '$3 !~ /^utun/ {print $1 " via " $3}' <<< "$rroutes" | paste -sd ',' - | sed 's/,/, /g')   # lookups that leave outside any tunnel

sec "Verdict"
verdict=""
if [ "$exit_ip" = "no answer" ]; then
  verdict="NO INTERNET"
  echo "  NO INTERNET: nothing gets through the default route."
  echo "  Likely: the server or port is blocked from this network, or the client is stuck after a switch."
  echo "  Do: v2rayN -> Tun off, then on; still nothing: the next link; then the Stuck table of docs/FIELD-CHECK.md."
elif [ -n "$base_own" ] && [ "$exit_ip" = "$base_own" ]; then
  verdict="NOT VPN"
  echo "  NOT VPN: websites see your own address ($exit_ip) although the client may show connected."
  [ -z "$cores" ] && echo "  Cause: no VPN core is running. Start the connection again."
  [ -n "$cores" ] && [ -z "$tunroute" ] && [ "$sysproxy" -eq 0 ] && echo "  Cause: Tun is off and no system proxy is set, so apps go direct. Fix: v2rayN -> Tun on."
  [ "${apps:-0}" -gt 1 ] && echo "  Cause: VPN cores of $apps different programs run at once. Fix: quit all but one (Terminal sing-box: Ctrl+C)."
  [ -n "$orphans" ] && echo "  Cause: a core left over from an earlier start (pid $orphans, parent gone). Fix: sudo kill $orphans"
  [ -n "$tunroute" ] && echo "  A tunnel route exists but traffic goes around it: quit v2rayN (Cmd+Q), Wi-Fi off and on, start again."
elif [ -n "$tunroute" ] && [ -n "$outside" ]; then
  verdict="DNS LEAK"
  echo "  DNS LEAK (measured): a tunnel carries the traffic (websites see $exit_ip), but lookups go to $outside, outside the tunnel."
  echo "  The local network and provider see every name and can fake answers. Fix (docs/MAC-SETTINGS.md):"
  echo "  networksetup -setdnsservers Wi-Fi 1.1.1.1   then run this check again."
elif [ -z "$base_own" ]; then
  verdict="UNSURE"
  echo "  UNSURE: websites see $exit_ip, but step 1 (the address without VPN) was not run in this log folder."
  echo "  Compare $exit_ip with the server address in the link; better: run step 1 with the VPN off."
fi
if [ -z "$verdict" ]; then
  if [ "$res" != "no answer" ] && [ -n "$base_res" ] && f_same16 "$res" "$base_res"; then
    verdict="DNS LEAK"
    echo "  DNS LEAK: traffic is tunnelled (websites see $exit_ip), but Google sees the same resolver network as without VPN ($res vs $base_res)."
    echo "  Fix: networksetup -setdnsservers Wi-Fi 1.1.1.1   (docs/MAC-SETTINGS.md), then run this check again."
  else
    verdict="VPN OK"
    echo "  VPN OK: websites see $exit_ip (not your own ${base_own}); lookups answered by $res (not the local ${base_res:-?})."
  fi
fi

if [ "$quick" -eq 0 ]; then
  sec "Sites, through the VPN"
  for s in $sites; do f_site "$s"; done
  sec "DNS lookups by each path (a NO ANSWER here with websites working = names fail once they enter the tunnel)"
  f_dns_paths
  sec "DNS answers: system resolver vs DNS over HTTPS"
  for s in $sites; do f_dns_compare "$s"; done
  sec "Download speed through the VPN"
  echo "  $bytes_arg from the probe file: $(f_speed "$probe_url" "$bytes")"
  sec "Snapshot (proxy-state.sh, its own log)"
  bash "$root/mac/proxy-state.sh" --log-dir "$out_dir" 2>&1 | sed -n '/^---- Reading/,$p' | sed 's/^/  /'
fi
echo
echo "Result: $verdict ($label)"
echo "LOG: $log"
[ "$verdict" = "VPN OK" ]
