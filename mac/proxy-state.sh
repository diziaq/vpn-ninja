#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# proxy-state.sh v1.6 - read-only snapshot of how this computer sends traffic: system proxy, VPN client processes and
# their local ports, tunnel (utun) interfaces and the default route, DNS, and what address websites see with and
# without the local proxy. Changes nothing. Use it when a VPN client "is on" but websites see your own address.
# Prints to the screen and to one log without secrets in --log-dir.
#
# Usage:  bash mac/proxy-state.sh --log-dir DIR [--port 10808]   (missing values are asked; VPN_LOG_DIR also works)
# v1.2: parameters via lib/params.sh; --log-dir required (no default into .private/).
# v1.3: one client's core pair (v2rayN: Xray + TUN helper) is normal; warns about cores of different programs,
#       duplicates, leftovers without a parent, and a TUN helper older than the core.
# v1.6: the address from a second service (Amazon) when Cloudflare's fails (this network blocks Cloudflare at times).
# v1.5: finds cores whose path holds a space (v2rayN's Application Support folder): v1.4 missed them.
# v1.4: clearer labels (own address, what browsers see); warns when the VPN works but browsers go direct (no
#       system proxy, no TUN): the cause of v2rayN "showing my own address" in 13 snapshots on 2026-12-05.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir --log-dir req logdir -       "folder for this run's log"
p_def port    --port    opt int:1-65535 10808 "local proxy port of the VPN client (v2rayN: 10808)"
p_parse "$@"
P_SUMMARY_QUIET=1   # printed below, once, into the log as well
p_complete
log="$out_dir/EVIDENCE-proxy-state-$(date -u +%Y%m%d-%H%M%S).txt"
exec > >(tee "$log") 2>&1
echo "$P_SUMMARY"
sec() { printf '\n---- %s ----\n' "$1"; }

echo "proxy-state.sh v1.6  $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  macOS $(sw_vers -productVersion)"
sec "System proxy as apps see it (scutil --proxy)"
scutil --proxy | grep -E 'Enable|Proxy |Port|ExceptionsList' | sed 's/^ */  /'
sec "Proxy settings per network service"
networksetup -listallnetworkservices 2>/dev/null | tail -n +2 | grep -v '^\*' | while IFS= read -r svc; do
  w=$(networksetup -getwebproxy "$svc" 2>/dev/null | awk -F': ' '/^Enabled/ {e=$2} /^Server/ {s=$2} /^Port/ {p=$2} END {print e" "s":"p}')
  sw=$(networksetup -getsecurewebproxy "$svc" 2>/dev/null | awk -F': ' '/^Enabled/ {e=$2} /^Server/ {s=$2} /^Port/ {p=$2} END {print e" "s":"p}')
  so=$(networksetup -getsocksfirewallproxy "$svc" 2>/dev/null | awk -F': ' '/^Enabled/ {e=$2} /^Server/ {s=$2} /^Port/ {p=$2} END {print e" "s":"p}')
  echo "  $svc: http=[$w] https=[$sw] socks=[$so]"
done
sec "VPN client processes"
# with the parent process: shows which app started each core, and leftovers whose parent is gone (parent 1 = launchd)
ps -axo pid,ppid,etime,user,comm | awk 'NR == 1 || tolower($0) ~ /v2rayn|xray|sing-box|mihomo/' | grep -v awk | while read -r p pp et u c; do
  [ "$p" = PID ] && { echo "  PID     PARENT   RUNNING  USER  PROGRAM"; continue; }
  pc=$(ps -o comm= -p "$pp" 2>/dev/null | sed 's|.*/||'); echo "  $p  $pp(${pc:-gone})  $et  $u  $c"
done
sec "Listening local proxy ports"
lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR == 1 || /xray|sing-box|v2rayN|mihomo/' || true
lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 && echo "  port $port: listening" || echo "  port $port: NOT listening"
sec "Tunnel interfaces and the default route"
ifconfig | awk '/^utun[0-9]+:/ {u=$1} u && /inet / {print "  " u " " $2; u=""}'
netstat -rn -f inet | awk 'NR <= 4 || /^default|^0\/1|^128\.0\/1/' | sed 's/^/  /'
sec "DNS resolvers in use"
scutil --dns | awk '/resolver #/ {r=$0} /nameserver\[/ {print "  " r ": " $3}' | head -n 8
sec "What websites see"
# "direct" must bypass a TUN route too: bind to the interface of the default route (e.g. en0, Wi-Fi)
ifc=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
direct=$(f_public_ip --noproxy '*' --interface "${ifc:-en0}")   # Cloudflare's service, then Amazon's (lib-field.sh)
via=$(f_public_ip -x "socks5h://127.0.0.1:$port")
sys=$(f_public_ip)
echo "  your own address (via ${ifc:-en0}, bypassing the VPN on purpose): $direct"
echo "  through 127.0.0.1:$port (SOCKS):     $via"
echo "  what browsers see without a proxy setting (default route): $sys"
sec "Reading"
if [ "$via" = "no answer" ]; then echo "  The local proxy does not answer: the client's core is not running or uses another port."
elif [ "$via" = "$direct" ]; then echo "  Traffic through the local proxy leaves from your own address: the client is in direct mode or its tunnel is down."
else echo "  The client's tunnel works (exit $via)."; fi
sysproxy=1; scutil --proxy | grep -q 'HTTPSEnable : 1\|SOCKSEnable : 1' || sysproxy=0
if [ "$sysproxy" -eq 0 ] && [ "$sys" = "$direct" ] && [ "$via" != "no answer" ] && [ "$via" != "$direct" ]; then
  echo "  WARNING: the VPN works (exit $via) but browsers go direct (your own address): no system proxy and no TUN."
  echo "           In v2rayN: System proxy -> Set system proxy, or turn Tun on."
elif [ "$sysproxy" -eq 0 ]; then echo "  No system proxy is set: browsers use the TUN if one is up, else go direct."; fi
[ "$sys" != "$direct" ] && [ "$sys" != "no answer" ] && echo "  Plain traffic leaves from $sys, not from your own address: a TUN route is active."
# Cores: one app may run a pair (v2rayN in TUN mode: Xray plus a root sing-box helper from its own folder).
# Warn about cores from different programs, two copies of one core, a core left over after its app quit, and a
# TUN helper running longer than the core (not restarted when the server or core was switched).
secs() { awk -F'[-:]' '{ if (NF == 4) print $1*86400 + $2*3600 + $3*60 + $4; else if (NF == 3) print $1*3600 + $2*60 + $3; else print $1*60 + $2 }' <<< "$1"; }
cores=$(ps -axo pid=,ppid=,etime=,comm= | awk 'function cmd() { c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c); return c } cmd() ~ /(^|\/)(xray|sing-box|mihomo)$/')   # paths may hold spaces (Application Support)
if [ -n "$cores" ]; then
  apps=$(awk 'function cmd() { c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c); return c } { d = cmd(); sub(/\/bin\/.*$/, "", d); sub(/\/[^\/]*$/, "", d); print d }' <<< "$cores" | sort -u | wc -l | tr -d ' ')
  dups=$(awk 'function cmd() { c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c); return c } { n = cmd(); sub(/.*\//, "", n); print n }' <<< "$cores" | sort | uniq -d | tr '\n' ' ')
  [ "$apps" -gt 1 ] && echo "  WARNING: VPN cores from $apps different programs are running: they compete for routes, DNS and the system proxy. Run one client."
  [ -n "$dups" ] && echo "  WARNING: more than one copy of: $dups(a leftover from an earlier start?)"
  while read -r p pp et c; do
    if [ "$pp" = 1 ]; then echo "  WARNING: $(basename "$c") (pid $p) has no parent app any more: left over after quitting; stop it (sudo kill $p)."; fi
  done <<< "$cores"
  core_age=$(awk '/xray$/ { print $3; exit }' <<< "$cores"); tun_age=$(awk '/sing-box$/ { print $3; exit }' <<< "$cores")
  if [ -n "$core_age" ] && [ -n "$tun_age" ] && [ "$(secs "$tun_age")" -gt $(( $(secs "$core_age") + 30 )) ]; then
    echo "  WARNING: the TUN helper (sing-box) runs longer ($tun_age) than the core (xray, $core_age): it was not restarted with it."
  elif [ "$apps" -eq 1 ] && [ -z "$dups" ]; then
    echo "  Cores: $(wc -l <<< "$cores" | tr -d ' ') process(es) of one client (e.g. v2rayN: Xray plus its TUN helper): normal."
  fi
fi
echo
echo "LOG: $log"
