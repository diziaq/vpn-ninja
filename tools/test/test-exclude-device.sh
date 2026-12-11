#!/usr/bin/env bash
# Test for router/exclude-device.sh (POSIX sh) in an OpenWrt 25.12.6 container (real uci, real busybox sh). Podkop's
# command, Podkop's and dnsmasq's services are stubs that record calls; LAN 10.77.0.1/24. Cases: --show lists leases,
# reservations, exclusions; --add (MAC in another written form) reserves and excludes, restarts Podkop once; the same
# --add again is UNCHANGED; an address taken by another device, outside the LAN, or the router's own: refused; storage
# not ready refused; --remove takes both away; paused by the MODE switch: written, not restarted; bad MAC: exit 2.
# MACs are the allowlisted test forms only. Needs Docker and the image (no download if cached).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
img=openwrt/rootfs:aarch64_generic-25.12.6
cid=""; tmpd=$(mktemp -d) || exit 2; out="$tmpd/o"; rcf="$tmpd/rc"
cleanup() { [[ -n "$cid" ]] && docker rm -f "$cid" > /dev/null 2>&1; rm -rf -- "$tmpd"; true; }
trap cleanup EXIT
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
cid=$(docker run -d "$img" /bin/sh -c 'sleep 600')
ict() { docker exec "$cid" /bin/sh -c "$1"; }
docker cp "$root/router/exclude-device.sh" "$cid:/tmp/ex.sh" > /dev/null
ict 'mkdir -p /overlay /etc/init.d && ln -sf 2 /overlay/.fs_state
printf "#!/bin/sh\necho podkop \"\$@\" >> /tmp/calls\n" > /usr/bin/podkop; chmod +x /usr/bin/podkop
printf "#!/bin/sh\necho podkop-init \"\$@\" >> /tmp/calls\n" > /etc/init.d/podkop; chmod +x /etc/init.d/podkop
printf "#!/bin/sh\necho dnsmasq-init \"\$@\" >> /tmp/calls\n" > /etc/init.d/dnsmasq; chmod +x /etc/init.d/dnsmasq
touch /etc/config/network; uci -q get network.lan > /dev/null || uci set network.lan=interface; uci set network.lan.ipaddr=10.77.0.1/24; uci commit network
printf "config settings settings\n\toption dns_type udp\n" > /etc/config/podkop
[ -f /etc/config/dhcp ] || : > /etc/config/dhcp
uci set dhcp.other=host; uci set dhcp.other.mac=02:00:00:00:00:09; uci set dhcp.other.ip=10.77.0.60; uci commit dhcp
echo "1700000000 02:00:00:00:00:01 10.77.0.123 worklaptop 01:02" > /tmp/dhcp.leases
: > /tmp/calls'
run() { local rc=0; ict "sh /tmp/ex.sh $1" > "$out" 2>&1 || rc=$?; echo "$rc" > "$rcf"; }
st() { grep -q "^Status:     $1" "$out" && ok "$2" || bad "$2: $(grep Status "$out") rc $(cat "$rcf")"; }
restarts() { ict 'grep -c "podkop-init restart" /tmp/calls || true'; }

run --show; st SHOWN "show: shown"
grep -q '10.77.0.123  02:00:00:00:00:01  worklaptop' "$out" && ok "show: the device on the router listed (address, MAC, name)" || bad "show: lease $(cat "$out")"
run '--add --mac 02-00-00-00-00-01 --ip 10.77.0.50 --name worklaptop'; st "ADDED: 10.77.0.50 always direct" "add: reserved and excluded"
[ "$(ict 'uci -q get dhcp.vpnx_worklaptop.mac')" = 02:00:00:00:00:01 ] && [ "$(ict 'uci -q get dhcp.vpnx_worklaptop.ip')" = 10.77.0.50 ] && ok "add: reservation with the MAC normalised" || bad "add: dhcp $(ict 'uci show dhcp.vpnx_worklaptop')"
[ "$(ict 'uci -q get podkop.settings.routing_excluded_ips')" = 10.77.0.50 ] && ok "add: Podkop excludes the address" || bad "add: podkop $(ict 'uci show podkop')"
[ "$(restarts)" = 1 ] && ict 'grep -q "dnsmasq-init reload" /tmp/calls' && ok "add: Podkop restarted once, the address server reloaded" || bad "add: calls $(ict 'cat /tmp/calls')"
run '--add --mac 02:00:00:00:00:01 --ip 10.77.0.50 --name worklaptop'; st "UNCHANGED" "add again: UNCHANGED"
[ "$(restarts)" = 1 ] && ok "add again: no restart" || bad "add again: restarts $(restarts)"
run '--add --mac 02:00:00:00:00:02 --ip 10.77.0.60 --name tablet'; st "REFUSED (address taken)" "an address reserved for another device: refused"
run '--add --mac 02:00:00:00:00:02 --ip 192.0.2.5 --name tablet'; st "REFUSED (address outside the LAN)" "outside the LAN: refused"
run '--add --mac 02:00:00:00:00:02 --ip 10.77.0.1 --name tablet'; st "REFUSED (the router's address)" "the router's own address: refused"
run '--add --mac zz --ip 10.77.0.51'; [ "$(cat "$rcf")" = 2 ] && ok "a bad MAC: exit 2" || bad "bad MAC: rc $(cat "$rcf")"
ict 'ln -sf 1 /overlay/.fs_state'; run '--add --mac 02:00:00:00:00:03 --ip 10.77.0.52 --name x'; st "REFUSED (storage not ready)" "storage not ready: refused"
ict 'ln -sf 2 /overlay/.fs_state; date > /etc/mode-switch.paused'
run '--add --mac 02:00:00:00:00:03 --ip 10.77.0.52 --name phone2'; st "ADDED" "paused: added"
[ "$(restarts)" = 1 ] && grep -q "paused by the MODE switch" "$out" && ok "paused: written, not restarted" || bad "paused: restarts $(restarts)"
ict 'rm -f /etc/mode-switch.paused'
run '--remove --mac 02:00:00:00:00:01'; st "REMOVED: vpnx_worklaptop" "remove: removed"
[ -z "$(ict 'uci -q get dhcp.vpnx_worklaptop || true')" ] && ! ict 'uci -q get podkop.settings.routing_excluded_ips | grep -qw 10.77.0.50' && ok "remove: reservation and exclusion gone" || bad "remove: left $(ict 'uci show podkop')"
[ "$(ict 'uci -q get dhcp.other.ip')" = 10.77.0.60 ] && ok "remove: another device's reservation untouched" || bad "remove: touched another"
run '--remove --mac 02:00:00:00:00:01'; st "UNCHANGED" "remove again: UNCHANGED"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
