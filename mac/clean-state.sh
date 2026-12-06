#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2001  # parameters are set by p_def/p_complete (lib/params.sh); sed indents multi-line lists
# clean-state.sh v1.2 - after quitting every VPN client: did anything stay behind, and does the Wi-Fi reach the internet
# directly? Read-only.
#
# Run it with every VPN client quit (v2rayN: menu bar icon -> Quit; Terminal sing-box: Ctrl+C), 10 seconds later.
# Checks: VPN processes still running (with the command that stops each), tunnel interfaces with an address, routes
# that still send traffic into a tunnel (the split routes a Tun client sets: 1, 2/7, ... 128.0/1, or 0/1), the system
# proxy, the DNS setting and where lookups go, then the direct path: the router answers ping, and an HTTPS request to
# 1.1.1.1 by address (no DNS involved) leaves through the physical interface. Verdict:
#   CLEAN             nothing left; the direct path works: the next client starts from a clean state;
#   LEFTOVERS         a process, tunnel or route stayed: the fix is printed (or restart the computer);
#   NO DIRECT INTERNET  nothing left, but the Wi-Fi does not reach the internet: the network itself, not a VPN.
# v1.2: direct to Cloudflare and Google (this network blocks Cloudflare at times), the address websites see.
# v1.1: the direct path layer by layer (ping beyond the router, DNS through the router, new TCP connections, HTTPS):
#       on 2026-12-05 the router answered while HTTPS failed with no VPN running.
# Writes <log-dir>/EVIDENCE-clean-state-<time>.txt.
#
# Usage:  bash mac/clean-state.sh [--log-dir DIR]   (VPN_LOG_DIR supplies --log-dir)
# Time: about 20 seconds, at most about 40.
# Works with the bash macOS ships (3.2); built-in tools only.
# Exit: 0 CLEAN, 1 LEFTOVERS or NO DIRECT INTERNET, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def out_dir --log-dir req logdir - "folder for the log"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
log="$out_dir/EVIDENCE-clean-state-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin clean-state.sh 1.2 "$log"
echo "Expected time: about 20 seconds."
sec() { printf '\n---- %s ----\n' "$1"; }
left=""

sec "VPN processes (none should run)"
procs=$(ps -axo pid=,ppid=,user=,comm= | awk '{ c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c) } tolower(c) ~ /(^|\/)(xray|sing-box|mihomo|v2rayn)$/')
if [ -z "$procs" ]; then echo "  none"
else
  while read -r p pp u c; do
    echo "  pid $p  user $u  parent $pp  $c"
    if [ "$u" = root ]; then left="$left
  - process $p ($(basename "$c")) still runs as root: sudo kill $p"
    else left="$left
  - process $p ($(basename "$c")) still runs: kill $p   (or quit the app that owns it)"; fi
  done <<< "$procs"
fi

sec "Tunnel interfaces with an address (a Tun client's interface should be gone)"
tuns=$(ifconfig 2>/dev/null | awk '/^utun[0-9]+:/ {u = $1; sub(/:$/, "", u)} u && /inet / {print u " " $2; u = ""}')
if [ -z "$tuns" ]; then echo "  none (the system's own utun interfaces without an IPv4 address are normal)"
else echo "$tuns" | sed 's/^/  /'; left="$left
  - tunnel interface left: $(echo "$tuns" | tr '\n' ' ')"; fi

sec "Routes into a tunnel (none should be left)"
troutes=$(netstat -rn -f inet 2>/dev/null | awk '$NF ~ /^utun/ && $1 ~ /^(default|0\/1|1|2\/7|4\/6|8\/5|16\/4|32\/3|64\/2|128\.0\/1)$/ {print $1 " via " $NF}')
if [ -z "$troutes" ]; then echo "  none"
else echo "$troutes" | sed 's/^/  /'; left="$left
  - routes still send traffic into a tunnel: $(echo "$troutes" | awk '{print $1}' | tr '\n' ' ')(fix: Wi-Fi off and on; if they stay, restart the computer)"; fi
echo "  default route: $(route -n get default 2>/dev/null | awk '/gateway:/ {g = $2} /interface:/ {i = $2} END {print g " via " i}')"

sec "System proxy (should be off)"
if scutil --proxy 2>/dev/null | grep -q 'HTTPEnable : 1\|HTTPSEnable : 1\|SOCKSEnable : 1'; then
  scutil --proxy | grep -E 'Enable : 1|Proxy :|Port :' | sed 's/^ */  /'
  left="$left
  - a system proxy is still set (fix: System Settings -> Network -> Wi-Fi -> Details -> Proxies: all off)"
else echo "  off"; fi

sec "DNS (recorded, not judged)"
f_dns_settings
echo "  resolvers in use, and where lookups to each go: $(f_resolver_routes | tr '\n' ';' | sed 's/;$//; s/;/; /g')"

sec "The direct path"
ifc=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}'); case "$ifc" in utun*|"") ifc=en0 ;; esac
gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
if [ -n "$gw" ]; then
  pg=$(ping -c 3 -t 6 "$gw" 2>&1 | grep -E 'packets transmitted' || true)   # 100% loss exits non-zero
  echo "  router $gw: ${pg:-no answer}"
fi
# layer by layer, so "the internet is down" and "new connections are refused" can be told apart
pi=$(ping -c 3 -t 6 1.1.1.1 2>&1 | grep -E 'packets transmitted' || true)
echo "  ping 1.1.1.1 (ICMP): ${pi:-no answer}"
dn=$(dig +short +time=4 +tries=1 A example.com ${gw:+"@$gw"} 2>/dev/null | grep -E '^[0-9.]+$' | head -n 1)
echo "  DNS lookup through the router (UDP): ${dn:-no answer}"
tcp=0
for i in 1 2 3; do nc -z -G 5 1.1.1.1 443 2>/dev/null && tcp=$((tcp + 1)); done
echo "  new TCP connections to 1.1.1.1:443: $tcp/3"
direct=0; cfok=0
for i in 1 2 3; do
  out=$(f_direct "$ifc")
  echo "  HTTPS by address via $ifc, try $i: $out"
  case "$out" in *" ok "*) direct=$((direct + 1)) ;; esac
  case "$out" in *"Cloudflare ok"*) cfok=$((cfok + 1)) ;; esac
done
echo "  the address websites see: $(f_public_ip_timed --interface "$ifc")"

sec "Verdict"
if [ -n "$left" ]; then
  echo "  LEFTOVERS:$left"
  verdict="LEFTOVERS"
elif [ "$direct" -eq 0 ]; then
  echo "  NO DIRECT INTERNET: nothing from a VPN is left, but HTTPS over the Wi-Fi does not get through."
  case "$pi" in *" 0 packets received"*|"") icmp=0 ;; *) icmp=1 ;; esac
  if [ "$icmp" -eq 1 ] && [ "$tcp" -eq 0 ]; then
    echo "  The internet answers ping${dn:+ and DNS}, but new TCP connections are refused or dropped: the router or provider"
    echo "  stops new connections (a full connection table, or a limit). Restart the router to confirm; fewer parallel"
    echo "  connections (XHTTP rather than Vision, no load tests) make it rarer."
  elif [ "$icmp" -eq 0 ] && [ -z "$dn" ]; then
    echo "  Beyond the router nothing answers (no ping, no DNS): the provider's line or the router's uplink is down."
  else
    echo "  Mixed: ping ${pi:+answers}${pi:-does not answer}, DNS ${dn:+answers}${dn:-does not answer}, TCP $tcp/3; see the lines above."
  fi
  echo "  Wi-Fi off and on, another network, or restart the router."
  verdict="NO DIRECT INTERNET"
else
  echo "  CLEAN: no VPN process, tunnel or route left; the direct path works ($direct/3)."
  [ "$cfok" -lt 3 ] && echo "  Note: Cloudflare (1.1.1.1) answered $cfok/3 while Google answered: this network blocks Cloudflare at times."
  verdict="CLEAN"
fi
echo
f_end "$verdict" "$([ "$verdict" = CLEAN ] && echo 0 || echo 1)"
