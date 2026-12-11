#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stub bodies expand where they run
# Test for router/state.sh and router/set-lan.sh (POSIX sh) in an OpenWrt 25.12.6 container, and for
# mac/run-on-router.sh with a stub ssh. Router-only commands (mount, logread, reboot) are stubs that record calls.
# The ready mark is a symbolic link to its number, as fstools writes it (a plain file in v1.0 hid a bug).
# wan-mac.sh v2.0: show, set in any form, factory, restore (newest or line N), a history of 10, refusals, install.
# mode-switch.sh: learn, pause and resume once each, install and remove idempotent, a foreign handler refused.
# perf.sh: processor, radio, channel load, a device; snapshot.sh: read-only, anomaly; cleanup.sh: list, apply, settings untouched.
# podkop-set.sh: apply (link hidden, fp=firefox), second run unchanged, bad links refused, DNS fallback, paused; v1.1:
# a TLS link (XHTTP/WS) accepted, split routing kept, --routing everything.
# wifi.sh: check of a fresh config, apply (key hidden, never in the output), short key, storage not ready, CN, --ssid, --width.
# uplink.sh: ONLINE, NO WAN ADDRESS, NO INTERNET, a WAN/LAN range clash (ifstatus, ping, nslookup stubbed).
# Cases: state READY / NOT READY with an unclean last start, root password not set; set-lan refuses while the storage
# is not ready, changes and "reboots" when ready (mask kept), says ALREADY SET, does nothing unconfirmed; run-on-router
# copies, runs, logs and passes the exit code, and fails with exit 4 when the copy fails. Needs Docker.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
img=openwrt/rootfs:aarch64_generic-25.12.6
tmp=$(mktemp -d) || exit 2
export VPN_SSH_SESSION_DIR="$tmp/sess"   # the session connection folder (lib-ssh-session.sh), not the real /tmp
cid=""
cleanup() { [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }

cid=$(docker run -d --label vpn-ninja-test=1 "$img" sleep 600 2>/dev/null)
inct() { docker exec "$cid" sh -c "$1"; }
docker cp "$root/router/state.sh" "$cid:/tmp/state.sh" >/dev/null
docker cp "$root/router/set-lan.sh" "$cid:/tmp/set-lan.sh" >/dev/null
docker cp "$root/router/uplink.sh" "$cid:/tmp/uplink.sh" >/dev/null
docker cp "$root/router/wifi.sh" "$cid:/tmp/wifi.sh" >/dev/null
docker cp "$root/router/join-wifi.sh" "$cid:/tmp/join-wifi.sh" >/dev/null
docker cp "$root/router/perf.sh" "$cid:/tmp/perf.sh" >/dev/null
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null
docker cp "$root/router/snapshot.sh" "$cid:/tmp/snapshot.sh" >/dev/null
docker cp "$root/router/wan-mac.sh" "$cid:/tmp/wan-mac.sh" >/dev/null
docker cp "$root/router/podkop-check.sh" "$cid:/tmp/podkop-check.sh" >/dev/null
docker cp "$root/router/kit-install.sh" "$cid:/tmp/kit-install.sh" >/dev/null
inct 'mkdir -p /stub /overlay && touch /etc/config/network /etc/config/dhcp
uci -q get network.lan >/dev/null || { uci set network.lan=interface; uci set network.lan.ipaddr=192.168.1.1/24; uci commit network; }
printf "#!/bin/sh\necho \"/dev/ubi0_2 on /overlay type ubifs (rw,noatime)\"\n" > /stub/mount
printf "#!/bin/sh\necho \"kernel: UBIFS (ubi0:2): recovery needed\"\necho \"mount_root: overlay filesystem has not been fully initialized yet\"\n" > /stub/logread
printf "#!/bin/sh\necho reboot >> /tmp/reboot.calls\n" > /stub/reboot
printf "#!/bin/sh\n:\n" > /stub/sleep
chmod +x /stub/*
sed -i "s|^root:[^:]*:|root::|" /etc/shadow'
run() { local label="$1" rc=0; shift; docker exec "$cid" sh -c "PATH=/stub:\$PATH $*" < /dev/null > "$tmp/$label.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$label.rc"; }
has() { grep -qE -- "$2" "$tmp/$1.out"; }

inct 'rm -f /overlay/.fs_state; ln -s 1 /overlay/.fs_state'
run s1 sh /tmp/state.sh
[[ "$(cat "$tmp/s1.rc")" -eq 1 ]] && has s1 'Status: +NOT READY' && has s1 'being prepared \(.fs_state 1\)' && has s1 'ended uncleanly' && has s1 'settings written before it were discarded' \
  && ok "state: NOT READY with the unclean start and discarded settings named" || { bad "state not ready (exit $(cat "$tmp/s1.rc"))"; cat "$tmp/s1.out"; }
inct 'rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state'
run s2 sh /tmp/state.sh
[[ "$(cat "$tmp/s2.rc")" -eq 0 ]] && has s2 'Status: +READY' && has s2 'ubifs on /dev/ubi0_2' && has s2 'root password: NOT set' && has s2 'set one first \(passwd\)' \
  && ok "state: READY, storage on flash, root without password named" || { bad "state ready (exit $(cat "$tmp/s2.rc"))"; cat "$tmp/s2.out"; }

inct 'rm -f /overlay/.fs_state; ln -s 1 /overlay/.fs_state; rm -f /tmp/reboot.calls'
run l1 sh /tmp/set-lan.sh --ip 10.77.0.1 --yes
[[ "$(cat "$tmp/l1.rc")" -eq 1 ]] && has l1 'REFUSED: storage not ready' && [[ "$(inct 'uci -q get network.lan.ipaddr')" == 192.168.1.1/24 ]] && ! inct 'test -f /tmp/reboot.calls' \
  && ok "set-lan: refused while the storage is not ready, nothing changed, no reboot" || { bad "set-lan refused (exit $(cat "$tmp/l1.rc"))"; cat "$tmp/l1.out"; }
inct 'rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state'
run l0 sh /tmp/set-lan.sh --ip 10.77.0.1
[[ "$(cat "$tmp/l0.rc")" -eq 1 ]] && has l0 'NOT CHANGED: not confirmed' && [[ "$(inct 'uci -q get network.lan.ipaddr')" == 192.168.1.1/24 ]] \
  && ok "set-lan: without a yes nothing changes" || { bad "set-lan unconfirmed (exit $(cat "$tmp/l0.rc"))"; cat "$tmp/l0.out"; }
run l2 sh /tmp/set-lan.sh --ip 10.77.0.1 --yes
[[ "$(cat "$tmp/l2.rc")" -eq 0 ]] && has l2 'CHANGED: LAN 192.168.1.1/24 -> 10.77.0.1/24, rebooting' && [[ "$(inct 'uci -q get network.lan.ipaddr')" == 10.77.0.1/24 ]] && inct 'grep -q reboot /tmp/reboot.calls' \
  && has l2 'router-reach.sh --router 10.77.0.1' && ok "set-lan: changed (mask kept), written, rebooted, next step named" || { bad "set-lan change (exit $(cat "$tmp/l2.rc"))"; cat "$tmp/l2.out"; }
run l3 sh /tmp/set-lan.sh --ip 10.77.0.1 --yes
[[ "$(cat "$tmp/l3.rc")" -eq 0 ]] && has l3 'ALREADY SET' && ok "set-lan: second run says ALREADY SET" || bad "set-lan again (exit $(cat "$tmp/l3.rc"))"
run l4 sh /tmp/set-lan.sh --ip nonsense
[[ "$(cat "$tmp/l4.rc")" -eq 2 ]] && ok "set-lan: a bad address is refused (exit 2)" || bad "set-lan bad address (exit $(cat "$tmp/l4.rc"))"

# uplink.sh: WAN up and online; no WAN address; WAN address but no internet; WAN in the LAN's range
inct 'cat > /stub/ifstatus <<"EOF"
#!/bin/sh
[ -n "$FAKE_WAN_ADDR" ] || { echo "{ \"up\": false }"; exit 0; }
printf "{ \"up\": true, \"l3_device\": \"eth1\", \"ipv4-address\": [ { \"address\": \"%s\", \"mask\": 24 } ], \"route\": [ { \"target\": \"0.0.0.0\", \"mask\": 0, \"nexthop\": \"%s\" } ] }\n" "$FAKE_WAN_ADDR" "${FAKE_WAN_GW:-192.0.2.1}"
EOF
cat > /stub/ping <<"EOF"
#!/bin/sh
for a in "$@"; do t="$a"; done
case "${FAKE_NET:-ok}" in ok) echo "3 packets transmitted, 3 packets received, 0% packet loss" ;; *) case "$t" in 192.0.2.*) echo "2 packets transmitted, 2 packets received, 0% packet loss" ;; *) echo "3 packets transmitted, 0 packets received, 100% packet loss"; exit 1 ;; esac ;; esac
EOF
cat > /stub/nslookup <<"EOF"
#!/bin/sh
[ "${FAKE_NET:-ok}" = ok ] || exit 1
printf "Server:\t\t127.0.0.1\nAddress:\t127.0.0.1#53\n\nName:\texample.com\nAddress: 198.51.100.80\n"
EOF
cat > /stub/wget <<"EOF"
#!/bin/sh
[ "${FAKE_TCP:-${FAKE_NET:-ok}}" = ok ]
EOF
chmod +x /stub/ifstatus /stub/ping /stub/nslookup /stub/wget'
run u1 FAKE_WAN_ADDR=192.0.2.105 sh /tmp/uplink.sh
[[ "$(cat "$tmp/u1.rc")" -eq 0 ]] && has u1 'Status: +ONLINE' && has u1 'address 192.0.2.105, gateway 192.0.2.1' && has u1 'name lookup through the router: 198.51.100.80' \
  && ok "uplink: ONLINE with the WAN address, gateway and a name resolved" || { bad "uplink online (exit $(cat "$tmp/u1.rc"))"; cat "$tmp/u1.out"; }
run u2 FAKE_WAN_ADDR= sh /tmp/uplink.sh
[[ "$(cat "$tmp/u2.rc")" -eq 1 ]] && has u2 'Status: +NO WAN ADDRESS' && has u2 'socket marked WAN' && ok "uplink: NO WAN ADDRESS names the cable and PPPoE" || { bad "uplink no wan (exit $(cat "$tmp/u2.rc"))"; cat "$tmp/u2.out"; }
run u3 FAKE_WAN_ADDR=192.0.2.105 FAKE_NET=down sh /tmp/uplink.sh
[[ "$(cat "$tmp/u3.rc")" -eq 1 ]] && has u3 'Status: +NO INTERNET' && has u3 'gateway 192.0.2.1: 2 packets transmitted, 2 packets received' && ok "uplink: NO INTERNET with the gateway answering" || { bad "uplink no internet (exit $(cat "$tmp/u3.rc"))"; cat "$tmp/u3.out"; }
run u4 FAKE_WAN_ADDR=10.77.0.2 FAKE_WAN_GW=10.77.0.1 sh /tmp/uplink.sh
run u5 FAKE_WAN_ADDR=192.0.2.105 FAKE_NET=ok FAKE_TCP=down sh /tmp/uplink.sh
[[ "$(cat "$tmp/u5.rc")" -eq 1 ]] && has u5 'LINE TIED TO ANOTHER DEVICE' && has u5 "ITS LAN sockets to this router's WAN" \
  && ok "uplink: names answer, nothing connects: a line tied to another device, with the fix" || { bad "uplink tied line (exit $(cat "$tmp/u5.rc"))"; cat "$tmp/u5.out"; }
has u4 'WARNING: WAN and LAN are in the same range \(10.77.0.x\)' && ok "uplink: WAN in the LAN's range warned" || { bad "uplink range clash"; cat "$tmp/u4.out"; }

# wifi.sh: a fresh OpenWrt wireless config (two radios off, two open access points), stubs for iw, iwinfo, wifi
inct 'cat > /etc/config/wireless <<"EOF"
config wifi-device "radio0"
	option type "mac80211"
	option band "2g"
	option channel "1"
	option htmode "HE20"
	option disabled "1"
config wifi-device "radio1"
	option type "mac80211"
	option band "5g"
	option channel "36"
	option htmode "HE80"
	option disabled "1"
config wifi-iface "default_radio0"
	option device "radio0"
	option network "lan"
	option mode "ap"
	option ssid "OpenWrt"
	option encryption "none"
config wifi-iface "default_radio1"
	option device "radio1"
	option network "lan"
	option mode "ap"
	option ssid "OpenWrt"
	option encryption "none"
EOF
printf "#!/bin/sh\necho \"country \${FAKE_REG:-GE}: DFS-ETSI\"\n" > /stub/iw
printf "#!/bin/sh\nfor r in 0 1; do echo \"phy\$r-ap0 ESSID: \\\"WORK\\\"\"; echo \"  Mode: Master  Channel: 3\$r\"; echo \"  Tx-Power: 20 dBm\"; done\n" > /stub/iwinfo
printf "#!/bin/sh\necho wifi \$* >> /tmp/wifi.calls\n" > /stub/wifi
chmod +x /stub/iw /stub/iwinfo /stub/wifi'
run w1 sh /tmp/wifi.sh --check
[[ "$(cat "$tmp/w1.rc")" -eq 0 ]] && has w1 'radio0: band 2g, country not set, channel 1, width HE20, OFF' && has w1 'default_radio1: name OpenWrt on radio1' \
  && ok "wifi --check: radios and networks of a fresh config listed, OFF shown" || { bad "wifi check (exit $(cat "$tmp/w1.rc"))"; cat "$tmp/w1.out"; }
inct 'rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state'
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country ge' <<< "secretkey-123" > "$tmp/w2.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'APPLIED: 2 access points running' "$tmp/w2.out" && [[ "$(inct 'uci -q get wireless.radio1.country')" == GE ]] \
  && [[ "$(inct 'uci -q get wireless.default_radio0.ssid')" == WORK ]] && [[ "$(inct 'uci -q get wireless.default_radio1.encryption')" == sae-mixed ]] \
  && ! inct 'uci -q get wireless.radio0.disabled' >/dev/null && inct 'grep -q reload /tmp/wifi.calls' \
  && ok "wifi --apply: country, channels, WORK with WPA2/WPA3, radios on, reloaded" || { bad "wifi apply (exit $rc)"; cat "$tmp/w2.out"; }
! grep -q 'secretkey-123' "$tmp/w2.out" && ok "wifi --apply: the key never appears in the output" || bad "wifi key shown"
inct 'rm -f /tmp/wifi.calls'
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country GE' <<< "secretkey-123" > "$tmp/w2b.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'already in place: nothing written, Wi-Fi not reloaded' "$tmp/w2b.out" && ! inct 'grep -q reload /tmp/wifi.calls 2>/dev/null' \
  && ok "wifi --apply again with the same values: nothing written, no Wi-Fi reload" || { bad "wifi apply again (exit $rc)"; cat "$tmp/w2b.out"; }
inct 'uci set wireless.radio0.channel=11'   # staged, not committed: a LuCI page saved without Save & Apply
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country GE' <<< "secretkey-123" > "$tmp/w2c.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'REFUSED: unapplied changes in wireless' "$tmp/w2c.out" && [[ "$(inct 'uci -q get wireless.radio0.channel')" == 11 ]] && inct 'uci changes wireless | grep -q channel' \
  && ok "wifi --apply: unapplied LuCI changes refused, left as they are" || { bad "wifi unapplied (exit $rc)"; cat "$tmp/w2c.out"; }
inct 'uci revert wireless'
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country GE' <<< "short" > "$tmp/w3.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'REFUSED: key length' "$tmp/w3.out" && ok "wifi --apply: a key under 8 characters refused" || bad "wifi short key (exit $rc)"
inct 'rm -f /overlay/.fs_state; ln -s 1 /overlay/.fs_state'
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country GE' <<< "secretkey-123" > "$tmp/w4.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'REFUSED: storage not ready' "$tmp/w4.out" && ok "wifi --apply: refused while the storage is not ready" || bad "wifi not ready (exit $rc)"
inct 'rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state'
run w5 FAKE_REG=CN sh /tmp/wifi.sh --check
has w5 'still CN: on a CN unit keep it as SPARE' && ok "wifi --check: a CN region still in force is flagged (W1)" || { bad "wifi CN"; cat "$tmp/w5.out"; }
# --ssid: the everyday name (router-guide.sh step final): set with a new key; again: nothing written, no reload
inct 'rm -f /tmp/wifi.calls'
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country GE --ssid "Travel Net"' <<< "newkey-4567" > "$tmp/w6.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && [[ "$(inct 'uci -q get wireless.default_radio0.ssid')" == "Travel Net" ]] && [[ "$(inct 'uci -q get wireless.default_radio1.key')" == newkey-4567 ]] \
  && inct 'grep -q reload /tmp/wifi.calls' && ! grep -q 'newkey-4567' "$tmp/w6.out" \
  && ok "wifi --apply --ssid: the new name and key on both access points, reloaded, key not shown" || { bad "wifi ssid (exit $rc)"; cat "$tmp/w6.out"; }
inct 'rm -f /tmp/wifi.calls'
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/wifi.sh --apply --country GE --ssid "Travel Net"' <<< "newkey-4567" > "$tmp/w7.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'already in place: nothing written, Wi-Fi not reloaded' "$tmp/w7.out" && ! inct 'grep -q reload /tmp/wifi.calls 2>/dev/null' \
  && ok "wifi --apply --ssid again with the same name and key: nothing written, no reload" || { bad "wifi ssid again (exit $rc)"; cat "$tmp/w7.out"; }
# --width 160 (router-guide.sh step wifi160): HE160 on the 5 GHz radio only; again: unchanged; --width 80 reverts
wapply() { local l="$1" rc=0; shift; inct 'rm -f /tmp/wifi.calls'; docker exec -i "$cid" sh -c "PATH=/stub:\$PATH sh /tmp/wifi.sh --apply --country GE --ssid 'Travel Net' $*" <<< "newkey-4567" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }
wapply w8 --width 160; wapply w9 --width 160
[[ "$(cat "$tmp/w8.rc")" -eq 0 ]] && [[ "$(inct 'uci -q get wireless.radio1.htmode')" == HE160 ]] && [[ "$(inct 'uci -q get wireless.radio0.htmode')" == HE20 ]] && has w8 'waiting 75 seconds' \
  && has w8 '5 GHz channel 36 / 160 MHz' && [[ "$(cat "$tmp/w9.rc")" -eq 0 ]] && has w9 'already in place: nothing written, Wi-Fi not reloaded' \
  && ok "wifi --apply --width 160: HE160 on 5 GHz only, the longer wait; again: nothing written, no reload" || { bad "wifi width 160"; cat "$tmp/w8.out" "$tmp/w9.out"; }
wapply w10 --width 80; wapply w11 --width 120
[[ "$(cat "$tmp/w10.rc")" -eq 0 ]] && [[ "$(inct 'uci -q get wireless.radio1.htmode')" == HE80 ]] && has w10 'waiting 15 seconds' && [[ "$(cat "$tmp/w11.rc")" -eq 2 ]] \
  && ok "wifi --apply --width 80: back to HE80; a width other than 80 or 160 refused (exit 2)" || { bad "wifi width 80"; cat "$tmp/w10.out" "$tmp/w11.out"; }

# --set-width (v1.4, the 160 MHz trial): only the 5 GHz width changes; name, key, security, channels and country stay;
# no key is asked; again: nothing written, no reload (BERYL-7C95 2026-12-08: --apply in the trial changed the key)
inct 'uci set wireless.default_radio1.key=keep-this-key-1; uci set wireless.radio0.channel=6; uci set wireless.radio1.country=RU; uci commit wireless; rm -f /tmp/wifi.calls'
before=$(inct 'uci -q show wireless | grep -v htmode | sort')
run w12 sh /tmp/wifi.sh --set-width 160
after=$(inct 'uci -q show wireless | grep -v htmode | sort')
[[ "$(cat "$tmp/w12.rc")" -eq 0 ]] && [[ "$(inct 'uci -q get wireless.radio1.htmode')" == HE160 ]] && [[ "$before" == "$after" ]] && ! has w12 'Wi-Fi key' \
  && has w12 'waiting 75 seconds' && inct 'grep -q reload /tmp/wifi.calls' && has w12 'Status: +WIDTH SET: 5 GHz at 160 MHz' \
  && ok "wifi --set-width 160: only the 5 GHz width changed (name, key, security, channels, country kept), no key asked" || { bad "wifi set-width 160 (exit $(cat "$tmp/w12.rc"))"; cat "$tmp/w12.out"; }
inct 'rm -f /tmp/wifi.calls'; run w13 sh /tmp/wifi.sh --set-width 160
has w13 'already 160 MHz: nothing written, Wi-Fi not reloaded' && ! inct 'grep -q reload /tmp/wifi.calls 2>/dev/null' && ok "wifi --set-width again: nothing written, no reload" || { bad "wifi set-width again"; cat "$tmp/w13.out"; }
run w14 sh /tmp/wifi.sh --set-width 80
[[ "$(inct 'uci -q get wireless.radio1.htmode')" == HE80 ]] && [[ "$(inct 'uci -q get wireless.default_radio1.key')" == keep-this-key-1 ]] && has w14 'waiting 15 seconds' \
  && ok "wifi --set-width 80: back to HE80, the key untouched" || { bad "wifi set-width 80"; cat "$tmp/w14.out"; }
run w15 sh /tmp/wifi.sh --set-width 40
[[ "$(cat "$tmp/w15.rc")" -eq 2 ]] && ok "wifi --set-width: only 80 or 160" || bad "wifi set-width 40"

# kit-install.sh: the real kit's checksums are checked for real; apk and sing-box are stand-ins (the container is not
# the router's package set; the real offline install of this kit was proven by tools/fetch-router-kit.sh's own test)
kitdir="$root/.private/work/downloads/router-kit/apk-25.12.6"
if [[ -f "$kitdir/SHA256SUMS" ]]; then
  kc=$(docker run -d --network none --label vpn-ninja-test=1 "$img" sleep 600 2>/dev/null)
  docker cp "$kitdir" "$kc:/tmp/kit" >/dev/null; docker cp "$root/router/kit-install.sh" "$kc:/tmp/kit-install.sh" >/dev/null
  docker exec "$kc" sh -c 'mkdir -p /stub
printf "#!/bin/sh\ncase \"\$1\" in add) touch /tmp/apk.installed; echo \"OK: 52 packages\" ;; info) [ -f /tmp/apk.installed ] && echo \"\$3\" ;; esac; exit 0\n" > /stub/apk
printf "#!/bin/sh\necho \"sing-box version \${FAKE_SB:-1.14.6-pdk-r30}\"\n" > /stub/sing-box
mkdir -p /etc/init.d; printf "#!/bin/sh\necho \"\$1\" >> /tmp/rpcd.calls\n" > /etc/init.d/rpcd
chmod +x /stub/apk /stub/sing-box /etc/init.d/rpcd'
  krun() { local l="$1" rc=0; shift; docker exec "$kc" sh -c "PATH=/stub:\$PATH $*" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }
  krun k1 sh /tmp/kit-install.sh --kit /tmp/kit
  [[ "$(cat "$tmp/k1.rc")" -eq 0 ]] && grep -q 'Status:     INSTALLED: sing-box version 1.14.6-pdk' "$tmp/k1.out" && grep -q 'all [0-9]* files match' "$tmp/k1.out" \
    && ok "kit-install: real kit checksums all match; installed; podkop-engine version proven" || { bad "kit-install (exit $(cat "$tmp/k1.rc"))"; tail -n 20 "$tmp/k1.out"; }
  r1=$(docker exec "$kc" sh -c 'grep -c restart /tmp/rpcd.calls 2>/dev/null || true')
  krun k1b sh /tmp/kit-install.sh --kit /tmp/kit
  r2=$(docker exec "$kc" sh -c 'grep -c restart /tmp/rpcd.calls 2>/dev/null || true')
  [[ "$r1" -eq 1 ]] && [[ "$r2" -eq 1 ]] && grep -q 'Status:     INSTALLED' "$tmp/k1b.out" \
    && ok "kit-install again: installed, the web interface restarted only the first time (no logout on a second run)" || { bad "kit-install second run (rpcd restarts $r1 then $r2)"; tail -n 8 "$tmp/k1b.out"; }
  krun k3 FAKE_SB=1.13.21 sh /tmp/kit-install.sh --kit /tmp/kit
  [[ "$(cat "$tmp/k3.rc")" -eq 1 ]] && grep -q 'not podkop-engine 1.14.6-pdk' "$tmp/k3.out" && ok "kit-install: OpenWrt's own sing-box 1.13 is refused (L50)" || { bad "kit-install old sing-box (exit $(cat "$tmp/k3.rc"))"; tail -n 6 "$tmp/k3.out"; }
  docker exec "$kc" sh -c 'f=$(ls /tmp/kit/*.apk | head -n 1); printf x >> "$f"'
  krun k2 sh /tmp/kit-install.sh --kit /tmp/kit
  [[ "$(cat "$tmp/k2.rc")" -eq 1 ]] && grep -q 'FAILED: kit files do not match their checksums' "$tmp/k2.out" && ok "kit-install: a damaged kit file stops it before installing" || { bad "kit-install damaged (exit $(cat "$tmp/k2.rc"))"; tail -n 8 "$tmp/k2.out"; }
  docker rm -f "$kc" >/dev/null 2>&1
else
  echo "skip kit-install: no kit in .private/work/downloads/router-kit/apk-25.12.6"
fi

# join-wifi.sh: scan, join (password hidden, wwan in the wan zone, online), status, forget, a missing network
inct 'cat > /etc/config/firewall <<"EOF"
config zone "lan_zone"
	option name "lan"
	list network "lan"
config zone "wan_zone"
	option name "wan"
	list network "wan"
EOF
cat > /stub/iwinfo <<"EOF"
#!/bin/sh
case "$2" in
  scan) case "$1" in
    phy0-ap0) printf "Cell 01 - Address: 02:00:00:00:00:01\n          ESSID: \"Hotel WiFi\"\n          Mode: Master  Channel: 6\n          Signal: -61 dBm  Quality: 49/70\n          Encryption: WPA2 PSK (CCMP)\nCell 02 - Address: 02:00:00:00:00:02\n          ESSID: \"Cafe\"\n          Mode: Master  Channel: 11\n          Signal: -75 dBm  Quality: 35/70\n          Encryption: none\n" ;;
    phy1-ap0) printf "Cell 01 - Address: 02:00:00:00:00:03\n          ESSID: \"Hotel WiFi\"\n          Mode: Master  Channel: 44\n          Signal: -70 dBm  Quality: 40/70\n          Encryption: WPA2 PSK (CCMP)\nCell 02 - Address: 02:00:00:00:00:04\n          ESSID: \"Old Net\"\n          Mode: Master  Channel: 36\n          Signal: -60 dBm  Quality: 50/70\n          Encryption: WEP Open System (WEP-40)\nCell 03 - Address: 02:00:00:00:00:05\n          ESSID: \"Free OWE\"\n          Mode: Master  Channel: 40\n          Signal: -58 dBm  Quality: 52/70\n          Encryption: OWE (CCMP)\n" ;;
  esac ;;
esac
EOF
printf "#!/bin/sh\ncat <<J\n{ \"radio0\": { \"interfaces\": [ { \"ifname\": \"phy0-ap0\" } ] }, \"radio1\": { \"interfaces\": [ { \"ifname\": \"phy1-ap0\" } ] } }\nJ\n" > /stub/ubus
cat > /stub/jsonfilter <<"EOF"
#!/bin/sh
case "$2" in *section=*) sec=$(echo "$2" | sed -n "s/.*section=.\([^]'\'']*\).*/\1/p"); [ -n "$FAKE_STA_SECT" ] && [ "$sec" = "$FAKE_STA_SECT" ] && echo phy0-sta1; exit 0 ;; esac
r=$(echo "$2" | sed -n "s/^@\.\([a-z0-9]*\)\..*/\1/p"); [ "$r" = radio0 ] && echo phy0-ap0; [ "$r" = radio1 ] && echo phy1-ap0; true
EOF
cat > /stub/ifstatus <<"EOF"
#!/bin/sh
if [ "$1" = wwan ]; then [ -n "$FAKE_WWAN_ADDR" ] || { [ -n "$(uci -q get network.wwan)" ] && echo "{ \"up\": false }" && exit 0; exit 1; }
  printf "{ \"up\": true, \"l3_device\": \"%s\", \"ipv4-address\": [ { \"address\": \"%s\" } ], \"route\": [ { \"nexthop\": \"192.0.2.1\" } ] }\n" "${FAKE_WWAN_L3:-phy0-sta0}" "$FAKE_WWAN_ADDR"; exit 0; fi
[ -n "$FAKE_WAN_ADDR" ] || { echo "{ \"up\": false }"; exit 0; }
printf "{ \"up\": true, \"l3_device\": \"eth1\", \"ipv4-address\": [ { \"address\": \"%s\", \"mask\": 24 } ], \"route\": [ { \"target\": \"0.0.0.0\", \"mask\": 0, \"nexthop\": \"%s\" } ] }\n" "$FAKE_WAN_ADDR" "${FAKE_WAN_GW:-192.0.2.1}"
EOF
chmod +x /stub/iwinfo /stub/ubus /stub/jsonfilter /stub/ifstatus
rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state'
inct 'printf "#!/bin/sh\ncase \"\$*\" in \"route get\"*) echo \"8.8.8.8 via 192.0.2.1 dev \${FAKE_DEFAULT_DEV:-\${FAKE_WWAN_L3:-phy0-sta0}} src 192.0.2.50\" ;; esac\n" > /stub/ip; chmod +x /stub/ip'
run j1 sh /tmp/join-wifi.sh --scan
[[ "$(cat "$tmp/j1.rc")" -eq 0 ]] && has j1 'Hotel WiFi +channel 6 +signal -61' && has j1 'Cafe +channel 11' && has j1 'Hotel WiFi +channel 44' \
  && ok "join-wifi --scan: networks per band with channel, signal, security" || { bad "join-wifi scan (exit $(cat "$tmp/j1.rc"))"; cat "$tmp/j1.out"; }
docker cp "$root/router/join-wifi.sh" "$cid:/tmp/join-wifi.sh" >/dev/null
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH FAKE_WWAN_ADDR=192.0.2.50 sh /tmp/join-wifi.sh --join --ssid "Hotel WiFi"' <<< "hotelpass1" > "$tmp/j2.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'JOINED AND ONLINE: "Hotel WiFi" on radio0' "$tmp/j2.out" && [[ "$(inct 'uci -q get wireless.wwan.mode')" == sta ]] \
  && [[ "$(inct 'uci -q get wireless.wwan.encryption')" == psk2 ]] && inct "uci -q get firewall.wan_zone.network | grep -qw wwan" && [[ "$(inct 'uci -q get network.wwan.proto')" == dhcp ]] \
  && ok "join-wifi --join: the strongest band chosen, sta + psk2, dhcp, in the wan zone, online" || { bad "join-wifi join (exit $rc)"; cat "$tmp/j2.out"; }
! grep -q hotelpass1 "$tmp/j2.out" && ok "join-wifi --join: the password never appears in the output" || bad "join-wifi password shown"
run j3 FAKE_WWAN_ADDR=192.0.2.50 sh /tmp/join-wifi.sh --status
has j3 'Status: +ONLINE through the Wi-Fi uplink' && ok "join-wifi --status: online" || { bad "join-wifi status"; cat "$tmp/j3.out"; }
run j3b FAKE_WWAN_ADDR=192.0.2.50 FAKE_DEFAULT_DEV=eth1 sh /tmp/join-wifi.sh --status
[[ "$(cat "$tmp/j3b.rc")" -eq 1 ]] && has j3b 'goes out through eth1 \(the WAN cable\), not the Wi-Fi uplink' && ok "join-wifi --status: internet through the WAN cable is not counted as the Wi-Fi uplink" || { bad "join-wifi status via cable"; cat "$tmp/j3b.out"; }
run j6b FAKE_WAN_ADDR= FAKE_WWAN_ADDR=192.0.2.50 FAKE_NET=ok FAKE_TCP=down sh /tmp/uplink.sh
has j6b 'LOGIN PAGE \(likely\)' && ! has j6b 'LINE TIED' && ok "uplink: on the Wi-Fi uplink, names without connections = a login page" || { bad "uplink login page"; cat "$tmp/j6b.out"; }
run j6 FAKE_WAN_ADDR= FAKE_WWAN_ADDR=192.0.2.50 sh /tmp/uplink.sh
has j6 'uplink: wwan \(Wi-Fi' && has j6 'Status: +ONLINE' && ok "uplink --iface auto: no cable, the Wi-Fi uplink checked" || { bad "uplink wwan"; cat "$tmp/j6.out"; }
rc=0; docker exec -i "$cid" sh -c 'PATH=/stub:$PATH sh /tmp/join-wifi.sh --join --ssid "Nowhere"' <<< "x" > "$tmp/j4.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'NOT FOUND: no network named "Nowhere"' "$tmp/j4.out" && ok "join-wifi --join: a network not in range is named" || bad "join-wifi not found (exit $rc)"
run j5 sh /tmp/join-wifi.sh --forget
run j5b sh /tmp/join-wifi.sh --forget
[[ "$(cat "$tmp/j5.rc")" -eq 0 ]] && ! inct 'uci -q get wireless.wwan' >/dev/null && ! inct "uci -q get firewall.wan_zone.network | grep -qw wwan" \
  && ok "join-wifi --forget: wwan removed from wireless, network and the firewall" || { bad "join-wifi forget (exit $(cat "$tmp/j5.rc"))"; cat "$tmp/j5.out"; }
[[ "$(cat "$tmp/j5b.rc")" -eq 0 ]] && has j5b 'UNCHANGED: no Wi-Fi uplink' && ok "join-wifi --forget again: unchanged, nothing reloaded" || { bad "join-wifi forget twice"; cat "$tmp/j5b.out"; }
# two client entries on one radio (one made in the web page, L64): status names both, repair keeps the one in use
two_stas() { inct 'uci set wireless.wifinet2=wifi-iface; uci set wireless.wifinet2.device=radio0; uci set wireless.wifinet2.mode=sta
uci set wireless.wifinet2.network=wwan; uci set wireless.wifinet2.ssid="Other Net"; uci set wireless.wifinet2.encryption=psk2; uci set wireless.wifinet2.key=otherpass2
uci set wireless.wwan=wifi-iface; uci set wireless.wwan.device=radio0; uci set wireless.wwan.mode=sta; uci set wireless.wwan.network=wwan
uci set wireless.wwan.ssid="Hotel WiFi"; uci set wireless.wwan.encryption=psk2; uci set wireless.wwan.key=hotelpass1
uci set network.wwan=interface; uci set network.wwan.proto=dhcp; uci add_list firewall.wan_zone.network=wwan
uci commit wireless; uci commit network; uci commit firewall'; }
nsta() { inct "uci -q show wireless | grep -c \"mode='sta'\"" || true; }
two_stas
run j7 sh /tmp/join-wifi.sh --status
[[ "$(cat "$tmp/j7.rc")" -eq 1 ]] && has j7 'client entry wifinet2: network "Other Net" on radio0' && has j7 'client entry wwan: network "Hotel WiFi"' \
  && has j7 'Status: +NOT ONLINE: 2 client entries' && ! has j7 'hotelpass1|otherpass2' \
  && ok "join-wifi --status: every client entry listed, two on the radios named as the cause, no password shown" || { bad "join-wifi status two entries"; cat "$tmp/j7.out"; }
run j8 FAKE_WWAN_ADDR=192.0.2.50 FAKE_WWAN_L3=phy0-sta1 FAKE_STA_SECT=wwan sh /tmp/join-wifi.sh --repair
[[ "$(cat "$tmp/j8.rc")" -eq 0 ]] && has j8 'REPAIRED AND ONLINE: one client entry, "Hotel WiFi" on radio0' && [[ "$(nsta)" -eq 1 ]] \
  && [[ "$(inct 'uci -q get wireless.wwan.key')" == hotelpass1 ]] && inct "uci -q get firewall.wan_zone.network | grep -qw wwan" && ! has j8 'hotelpass1' \
  && ok "join-wifi --repair: keeps the entry the address runs through, its saved password, in the wan zone; the other removed" || { bad "join-wifi repair (exit $(cat "$tmp/j8.rc"))"; cat "$tmp/j8.out"; }
run j8b FAKE_WWAN_ADDR=192.0.2.50 FAKE_WWAN_L3=phy0-sta1 FAKE_STA_SECT=wwan sh /tmp/join-wifi.sh --repair
[[ "$(cat "$tmp/j8b.rc")" -eq 0 ]] && has j8b 'UNCHANGED: one client entry, ONLINE' && ! has j8b 'removed client entry' && ok "join-wifi --repair on a healthy uplink: unchanged, nothing removed or reloaded" || { bad "join-wifi repair healthy"; cat "$tmp/j8b.out"; }
inct 'uci set wireless.wifinet3=wifi-iface; uci set wireless.wifinet3.device=radio1; uci set wireless.wifinet3.mode=sta; uci set wireless.wifinet3.network=wwan2
uci set wireless.wifinet3.ssid="Cafe"; uci set network.wwan2=interface; uci set network.wwan2.proto=dhcp; uci add_list firewall.wan_zone.network=wwan2
uci set wireless.radio0.disabled=1; uci commit wireless; uci commit network; uci commit firewall; printf "hotelpass1" > /tmp/k'
run j9 FAKE_WWAN_ADDR=192.0.2.50 sh /tmp/join-wifi.sh --join --ssid "'Hotel WiFi'" --key-file /tmp/k
[[ "$(cat "$tmp/j9.rc")" -eq 0 ]] && has j9 'JOINED AND ONLINE' && ! inct 'test -e /tmp/k' && [[ "$(nsta)" -eq 1 ]] && ! inct 'uci -q get network.wwan2' >/dev/null \
  && ! inct "uci -q get firewall.wan_zone.network | grep -qw wwan2" && [[ "$(inct 'uci -q get wireless.wwan.key')" == hotelpass1 ]] && ! has j9 'hotelpass1' \
  && ok "join-wifi --join --key-file: key file read and deleted, a web-page entry and its network removed, one entry left" || { bad "join-wifi join key-file (exit $(cat "$tmp/j9.rc"))"; cat "$tmp/j9.out"; }
! inct 'uci -q get wireless.radio0.disabled' >/dev/null && ok "join-wifi --join: the chosen radio switched on (a fresh OpenWrt has it off)" || bad "join-wifi radio left off"
run j11 FAKE_WWAN_ADDR=192.0.2.50 sh /tmp/join-wifi.sh --join --ssid Cafe
[[ "$(cat "$tmp/j11.rc")" -eq 0 ]] && has j11 'JOINED AND ONLINE: "Cafe"' && [[ "$(inct 'uci -q get wireless.wwan.encryption')" == none ]] && ! inct 'uci -q get wireless.wwan.key' >/dev/null \
  && ok "join-wifi --join an open network: no password asked or stored" || { bad "join-wifi open network"; cat "$tmp/j11.out"; }
run j12 FAKE_WWAN_ADDR=192.0.2.50 sh /tmp/join-wifi.sh --join --ssid "'Free OWE'"
run j13 sh /tmp/join-wifi.sh --join --ssid "'Old Net'"
[[ "$(cat "$tmp/j12.rc")" -eq 0 ]] && [[ "$(inct 'uci -q get wireless.wwan.encryption')" == owe ]] && [[ "$(cat "$tmp/j13.rc")" -eq 1 ]] && has j13 'REFUSED: "Old Net" uses WEP' \
  && ok "join-wifi --join: an OWE network joined as owe (no password); WEP refused" || { bad "join-wifi owe/wep"; cat "$tmp/j12.out" "$tmp/j13.out"; }
inct 'uci set wireless.radio1.channel=48'
run j14 sh /tmp/join-wifi.sh --join --ssid Cafe
[[ "$(cat "$tmp/j14.rc")" -eq 1 ]] && has j14 'REFUSED: unapplied changes in wireless' && ok "join-wifi --join: unapplied LuCI changes refused" || { bad "join-wifi unapplied"; cat "$tmp/j14.out"; }
inct 'uci revert wireless'
two_stas
run j10 sh /tmp/join-wifi.sh --forget
[[ "$(cat "$tmp/j10.rc")" -eq 0 ]] && [[ "$(nsta)" -eq 0 ]] && ! inct 'uci -q get network.wwan' >/dev/null \
  && ok "join-wifi --forget: every client entry removed, also ones made in the web page" || { bad "join-wifi forget two (exit $(cat "$tmp/j10.rc"))"; cat "$tmp/j10.out"; }

# perf.sh: processor, memory, the WAN link speed, a radio with its channel load and one device
inct 'cat > /stub/iwinfo <<"EOF"
#!/bin/sh
case "$1 $2" in
  " ") printf "phy1-ap0  ESSID: \"WORK\"\n" ;;
  "phy1-ap0 info") printf "phy1-ap0  ESSID: \"WORK\"\n  Channel: 36 (5.180 GHz)  HT Mode: HE80\n  Tx-Power: 20 dBm  Link Quality: unknown/70\n  Signal: unknown  Noise: -91 dBm\n" ;;
  "phy1-ap0 assoclist") printf "02:00:00:00:12:34  -48 dBm / -91 dBm (SNR 43)  0 ms ago\n\tRX: 960.7 MBit/s, HE-MCS 9, 80MHz, HE-NSS 2  100 Pkts.\n\tTX: 1201.0 MBit/s, HE-MCS 11, 80MHz, HE-NSS 2  80 Pkts.\n" ;;
esac
EOF
cat > /stub/iw <<"EOF"
#!/bin/sh
case "$*" in *survey*) printf "Survey data from phy1-ap0\n\tfrequency:\t\t\t5180 MHz [in use]\n\tnoise:\t\t\t\t-91 dBm\n\tchannel active time:\t\t1000 ms\n\tchannel busy time:\t\t250 ms\n\tchannel receive time:\t\t200 ms\n\tchannel transmit time:\t\t50 ms\n" ;; *) echo "country RU: DFS-ETSI" ;; esac
EOF
printf "#!/bin/sh\necho 12345\n" > /stub/pidof
chmod +x /stub/iwinfo /stub/iw /stub/pidof'
run p1 FAKE_WAN_ADDR=192.0.2.105 sh /tmp/perf.sh --sample 1
[[ "$(cat "$tmp/p1.rc")" -eq 0 ]] && has p1 'processor busy over 1s: [0-9]+ % of all cores' && has p1 'memory: [0-9]+ MB used' && has p1 'phy1-ap0: "WORK", Channel: 36' \
  && has p1 'channel 5180 MHz: busy 25 % \(of it this router sending 5 %\)' && has p1 'device ...12:34: signal -48 dBm, link down 1201.0 / up 960.7 MBit/s' \
  && ok "perf: processor, memory, radio with channel load and a device's signal and rates" || { bad "perf (exit $(cat "$tmp/p1.rc"))"; cat "$tmp/p1.out"; }
run p2 sh /tmp/perf.sh --sample x
[[ "$(cat "$tmp/p2.rc")" -eq 2 ]] && ok "perf: a bad --sample is refused" || bad "perf bad sample"

# podkop-check.sh: an error or usage text instead of a check is a failure; an expected FakeIP failure (with a non-zero
# exit code) is not; kit-install.sh: an .apk not listed in SHA256SUMS is refused before anything is installed
inct 'printf "#!/bin/sh\necho \"Usage: podkop <command>\"; exit 1\n" > /usr/bin/podkop; chmod +x /usr/bin/podkop'
run pc1 sh /tmp/podkop-check.sh
inct 'printf "#!/bin/sh\necho \"✅ sing-box running\"; echo \"✅ DNS works\"; echo \"❌ FakeIP\"; exit 1\n" > /usr/bin/podkop'
run pc2 sh /tmp/podkop-check.sh
[[ "$(cat "$tmp/pc1.rc")" -eq 1 ]] && has pc1 'FAILURES: the check itself did not run through' && [[ "$(cat "$tmp/pc2.rc")" -eq 0 ]] && has pc2 'ALL PASSED: 2 checks' \
  && ok "podkop-check: a usage text is a failure, not ALL PASSED: 0; an expected FakeIP failure still passes" || { bad "podkop-check"; cat "$tmp/pc1.out" "$tmp/pc2.out"; }
inct 'rm -f /usr/bin/podkop; mkdir -p /tmp/k2; echo a > /tmp/k2/a.apk; echo b > /tmp/k2/b.apk; (cd /tmp/k2 && sha256sum a.apk > SHA256SUMS)'
run ki1 sh /tmp/kit-install.sh --kit /tmp/k2
[[ "$(cat "$tmp/ki1.rc")" -eq 1 ]] && has ki1 'FAILED: b.apk is in the kit but not in SHA256SUMS' && ! inct 'test -e /tmp/kit-install.log && grep -q b.apk /tmp/kit-install.log' \
  && ok "kit-install: an .apk not listed in SHA256SUMS refused before installing" || { bad "kit-install stray apk"; cat "$tmp/ki1.out"; }
inct 'rm -rf /tmp/k2'

# snapshot.sh: read-only; sections; leftovers found; a full settings layer (stub df) is an anomaly with exit 1
inct 'echo x > /root/notes.txt; touch /etc/config/network-opkg; mkdir -p /overlay/upper/root; tar -cf /tmp/etc.before /etc 2>/dev/null'
run s1 sh /tmp/snapshot.sh --top 5
[[ "$(cat "$tmp/s1.rc")" -eq 0 ]] && has s1 'flash, settings layer \(/overlay\)' && has s1 'available: [0-9]+ % of total' && has s1 'largest processes' && has s1 'Status: +SNAPSHOT: no anomaly' \
  && has s1 '/root/notes.txt' && has s1 '/etc/config/network-opkg' && ! has s1 'out of range|not found|syntax error' \
  && ok "snapshot: storage, memory, packages, log, leftovers to check by hand; no anomaly, no shell error" || { bad "snapshot (exit $(cat "$tmp/s1.rc"))"; cat "$tmp/s1.out"; }
inct 'tar -cf /tmp/etc.after /etc 2>/dev/null; cmp -s /tmp/etc.before /tmp/etc.after' && ok "snapshot: read-only (/etc unchanged)" || bad "snapshot changed /etc"
inct 'printf "#!/bin/sh\necho \"Filesystem 1K-blocks Used Available Use%% Mounted\"\necho \"ubi 1000 900 100 90%% /overlay\"\n" > /stub/df; chmod +x /stub/df'
run s2 sh /tmp/snapshot.sh
[[ "$(cat "$tmp/s2.rc")" -eq 1 ]] && has s2 '! settings layer /overlay 90 % full \(threshold 80 %\)' && has s2 'SNAPSHOT: [0-9]+ anomaly' \
  && ok "snapshot: a 90 % full settings layer is an anomaly (exit 1)" || { bad "snapshot anomaly (exit $(cat "$tmp/s2.rc"))"; sed -n '/ANOMALIES/,$p' "$tmp/s2.out"; }
inct 'rm -f /stub/df /root/notes.txt /etc/config/network-opkg /tmp/etc.before /tmp/etc.after'
run s3 sh /tmp/snapshot.sh --top x
[[ "$(cat "$tmp/s3.rc")" -eq 2 ]] && ok "snapshot: a bad --top refused" || bad "snapshot bad top"

# cleanup.sh: lists by default, removes with --apply, never touches settings
inct 'mkdir -p /tmp/kit && echo x > /tmp/kit/a.apk; echo h > /root/.ash_history; echo s > /tmp/state.sh; cp /etc/config/network /tmp/network.keep
echo k > /tmp/.wwan-key; echo o > /tmp/forget.out; echo t > /usr/bin/wan-mac; echo b > /etc/wan-mac.backup'
run c1 sh /tmp/cleanup.sh
[[ "$(cat "$tmp/c1.rc")" -eq 0 ]] && has c1 'LISTED: [0-9]+ item' && has c1 '/tmp/kit' && has c1 '/root/.ash_history' && inct 'test -d /tmp/kit && test -f /root/.ash_history' \
  && ok "cleanup: the default lists, removes nothing" || { bad "cleanup dry run"; cat "$tmp/c1.out"; }
run c2 sh /tmp/cleanup.sh --apply
[[ "$(cat "$tmp/c2.rc")" -eq 0 ]] && has c2 'CLEANED' && ! inct 'test -e /tmp/kit || test -e /root/.ash_history || test -e /tmp/state.sh' && inct 'cmp -s /etc/config/network /tmp/network.keep' \
  && ok "cleanup --apply: kit, scripts and history removed, settings untouched" || { bad "cleanup apply"; cat "$tmp/c2.out"; }
! inct 'test -e /tmp/.wwan-key || test -e /tmp/forget.out || test -e /tmp/wan-mac.sh' && inct 'test -e /usr/bin/wan-mac && test -e /etc/wan-mac.backup' \
  && ok "cleanup --apply: the series' leftovers and a cut-off key file removed; the installed wan-mac and its backup kept" || bad "cleanup series leftovers / wan-mac"
# v1.3: the newer script copies; package default configs left beside the real ones (*.apk-new, *-opkg) are listed with
# whether they differ, and removed only with --apply --configs; the real configs untouched
inct 'echo p > /tmp/button-probe.sh; echo q > /tmp/podkop-set.sh; printf "config x\\n\\toption a 1\\n" > /etc/config/zzz; cp /etc/config/zzz /etc/config/zzz.apk-new; cp /etc/config/network /etc/config/network.apk-new; echo "option extra 1" >> /etc/config/network.apk-new; cp /etc/config/network /tmp/network.keep2'
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null   # --apply removes its own copy
run c3 sh /tmp/cleanup.sh
has c3 '/tmp/button-probe.sh' && has c3 '/tmp/podkop-set.sh' && has c3 '/etc/config/zzz.apk-new: the same as /etc/config/zzz' && has c3 '/etc/config/network.apk-new: differs from /etc/config/network' \
  && has c3 '\+option extra 1' && inct 'test -f /etc/config/network.apk-new' && ok "cleanup v1.3: the newer copies listed; package defaults listed with their difference, nothing removed" || { bad "cleanup v1.3 list"; cat "$tmp/c3.out"; }
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null
# v1.4: a package default that differs only in quotes, spacing and comments has the same settings
inct 'printf "# comment\nconfig core main\n\toption lang\tauto\n\n" > /etc/config/fmt.apk-new; printf "config core '"'"'main'"'"'\n\toption lang '"'"'auto'"'"'\n" > /etc/config/fmt'
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null
run c3b sh /tmp/cleanup.sh
has c3b '/etc/config/fmt.apk-new: the same settings as /etc/config/fmt \(only quotes, spacing or comments differ\)' && has c3b '\+option extra 1' && ! has c3b '\+# ' \
  && ok "cleanup v1.4: formatting-only differences called the same settings; a real difference still shown" || { bad "cleanup v1.4 normalise"; cat "$tmp/c3b.out"; }
inct 'rm -f /etc/config/fmt /etc/config/fmt.apk-new'
run c4 sh /tmp/cleanup.sh --apply
! inct 'test -e /tmp/button-probe.sh || test -e /tmp/podkop-set.sh' && inct 'test -f /etc/config/network.apk-new && test -f /etc/config/zzz.apk-new' \
  && ok "cleanup v1.3 --apply: the copies removed; package defaults kept without --configs" || { bad "cleanup v1.3 apply"; cat "$tmp/c4.out"; }
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null
run c5 sh /tmp/cleanup.sh --apply --configs
! inct 'test -e /etc/config/network.apk-new || test -e /etc/config/zzz.apk-new' && inct 'test -f /etc/config/zzz && rm -f /etc/config/zzz' && inct 'cmp -s /etc/config/network /tmp/network.keep2' && has c5 'CLEANED' \
  && ok "cleanup v1.3 --apply --configs: package defaults removed, the real configs untouched" || { bad "cleanup v1.3 configs"; cat "$tmp/c5.out"; }
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null
inct 'rm -f /usr/bin/wan-mac /etc/wan-mac.backup'; docker cp "$root/router/wan-mac.sh" "$cid:/tmp/wan-mac.sh" >/dev/null   # for the wan-mac tests below

# wan-mac.sh v2.0: show (in use, setting, built-in, history), --set in any written form, --factory, --restore and
# --restore N, a history of addresses in use (no duplicates, 10 lines, other formats dropped), refusals, install.
# A fake root (WAN_MAC_ROOT) holds the address in use and the device tree; the test sets the address in use after each
# change, as the network reload does on the router.
inct 'uci set network.wan=interface; uci set network.wan.device=eth0; uci set network.wan.proto=dhcp; uci -q delete network.wan_dev; uci commit network; rm -f /overlay/.fs_state /etc/wan-mac.backup; ln -s 2 /overlay/.fs_state
R=/tmp/fakemac; rm -rf $R; mkdir -p $R/proc/device-tree/ethernet/mac1 $R/sys/class/net/eth0; ln -s $R/proc/device-tree/ethernet/mac1 $R/sys/class/net/eth0/of_node
printf "\002\000\000\000\000\001" > $R/proc/device-tree/ethernet/mac1/mac-address; echo 02:00:00:00:00:01 > $R/sys/class/net/eth0/address'
wm() { local l="$1"; shift; run "$l" "WAN_MAC_ROOT=/tmp/fakemac sh /tmp/wan-mac.sh $*"; }
inuse() { inct "echo $1 > /tmp/fakemac/sys/class/net/eth0/address"; }
hl() { inct 'grep -c . /etc/wan-mac.backup 2>/dev/null || echo 0'; }
wm m1 --show
[[ "$(cat "$tmp/m1.rc")" -eq 0 ]] && has m1 'address in use 02:00:00:00:00:01; no setting' && has m1 'Built-in address \(device tree\): 02:00:00:00:00:01' && has m1 'History /etc/wan-mac.backup: none' \
  && ok "wan-mac --show: in use, no setting, the built-in address, no history" || { bad "wan-mac show"; cat "$tmp/m1.out"; }
wm m2 --set 02-AA-bb-CC-dd-EE
[[ "$(cat "$tmp/m2.rc")" -eq 0 ]] && has m2 'SET: the WAN shows 02:aa:bb:cc:dd:ee' && [[ "$(inct 'uci -q get network.wan_dev.macaddr')" == 02:aa:bb:cc:dd:ee ]] \
  && [[ "$(hl)" -eq 1 ]] && inct 'grep -q "^02:00:00:00:00:01 .* in use before --set$" /etc/wan-mac.backup' \
  && ok "wan-mac --set: mixed case and dashes stored as aa:bb:..; the address in use recorded first" || { bad "wan-mac set"; cat "$tmp/m2.out"; }
inuse 02:aa:bb:cc:dd:ee
wm m2b --set 02aabbccddee
[[ "$(cat "$tmp/m2b.rc")" -eq 0 ]] && has m2b 'UNCHANGED: the WAN already shows 02:aa:bb:cc:dd:ee' && [[ "$(hl)" -eq 1 ]] && ok "wan-mac --set the same address in another form: unchanged, history untouched" || { bad "wan-mac set same"; cat "$tmp/m2b.out"; }
wm m2c --set 0211.2233.4455
inuse 02:11:22:33:44:55
[[ "$(cat "$tmp/m2c.rc")" -eq 0 ]] && [[ "$(inct 'uci -q get network.wan_dev.macaddr')" == 02:11:22:33:44:55 ]] && [[ "$(hl)" -eq 2 ]] \
  && ok "wan-mac --set (dotted form): set, the previous address in use added to the history" || { bad "wan-mac set dotted"; cat "$tmp/m2c.out"; }
wm m3 --restore
inuse 02:aa:bb:cc:dd:ee
[[ "$(cat "$tmp/m3.rc")" -eq 0 ]] && has m3 'RESTORED: the WAN shows 02:aa:bb:cc:dd:ee' && [[ "$(hl)" -eq 3 ]] \
  && ok "wan-mac --restore: the newest history address other than the one in use; the one in use recorded" || { bad "wan-mac restore"; cat "$tmp/m3.out"; }
wm m3s --show
has m3s '  1\. 02:11:22:33:44:55 ' && has m3s '  3\. 02:00:00:00:00:01 ' && ok "wan-mac --show: the history numbered, newest first" || { bad "wan-mac show history"; cat "$tmp/m3s.out"; }
wm m4 --restore 3
inuse 02:00:00:00:00:01
[[ "$(cat "$tmp/m4.rc")" -eq 0 ]] && has m4 'RESTORED: the WAN shows the built-in address \(02:00:00:00:00:01\)' && [[ -z "$(inct 'uci -q get network.wan_dev.macaddr')" ]] && [[ "$(hl)" -eq 3 ]] \
  && ok "wan-mac --restore N: line N; the built-in address means no setting at all; no duplicate in the history" || { bad "wan-mac restore N"; cat "$tmp/m4.out"; }
wm m5 --factory
[[ "$(cat "$tmp/m5.rc")" -eq 0 ]] && has m5 'UNCHANGED: the WAN already shows the built-in address' && ok "wan-mac --factory at the built-in address: unchanged" || { bad "wan-mac factory same"; cat "$tmp/m5.out"; }
wm m5b --set 02:00:00:00:00:99
inuse 02:00:00:00:00:99
wm m5c --factory
[[ "$(cat "$tmp/m5c.rc")" -eq 0 ]] && has m5c 'FACTORY: the WAN shows the built-in address \(02:00:00:00:00:01\)' && [[ -z "$(inct 'uci -q get network.wan_dev.macaddr')" ]] \
  && inct 'grep -q "^02:00:00:00:00:99 " /etc/wan-mac.backup' && ok "wan-mac --factory: the setting removed, the address in use recorded" || { bad "wan-mac factory"; cat "$tmp/m5c.out"; }
inuse 02:00:00:00:00:01
inct 'for i in 1 2 3 4 5 6 7 8 9 a b c; do echo "02:00:00:00:01:0$i 2026-01-01T00:00:00Z old"; done > /etc/wan-mac.backup; echo "previous_macaddr=02:00:00:00:00:07" >> /etc/wan-mac.backup'
wm m6s --show
wm m6 --set aa-bb-cc-dd-ee-f0
[[ "$(cat "$tmp/m6.rc")" -eq 0 ]] && [[ "$(hl)" -eq 10 ]] && ! inct 'grep -q previous_macaddr /etc/wan-mac.backup' && ! inct 'grep -q "^02:00:00:00:01:01 " /etc/wan-mac.backup' \
  && inct 'tail -n 1 /etc/wan-mac.backup | grep -q "^02:00:00:00:00:01 "' && has m6s '1 line\(s\) in another format: ignored' \
  && ok "wan-mac history: at most 10 lines (the oldest dropped), a line in another format shown and then dropped" || { bad "wan-mac history cap"; cat "$tmp/m6.out"; inct 'cat /etc/wan-mac.backup'; }
inuse aa:bb:cc:dd:ee:f0
inct 'rm -f /etc/wan-mac.backup'
wm m7 --restore
[[ "$(cat "$tmp/m7.rc")" -eq 1 ]] && has m7 'REFUSED: the history holds no address other than the one in use; --factory' && ok "wan-mac --restore without a history: refused, --factory named" || { bad "wan-mac restore empty"; cat "$tmp/m7.out"; }
wm m7b --restore 5
[[ "$(cat "$tmp/m7b.rc")" -eq 1 ]] && has m7b 'REFUSED: no line 5 in the history' && ok "wan-mac --restore N beyond the history: refused" || { bad "wan-mac restore N missing"; cat "$tmp/m7b.out"; }
wm m7c --set '0:200%00_00-00.a5'
[[ "$(cat "$tmp/m7c.rc")" -eq 0 ]] && has m7c 'SET: the WAN shows 02:00:00:00:00:a5' && ok "wan-mac --set: any separators (%, _, odd grouping) as long as 12 hex digits remain" || { bad "wan-mac odd separators"; cat "$tmp/m7c.out"; }
inuse 02:00:00:00:00:a5
wm m8a --set nonsense
wm m8b --set 01:00:5e:00:00:01
wm m8c --set 02:00:00:00:00
[[ "$(cat "$tmp/m8a.rc")" -eq 2 ]] && [[ "$(cat "$tmp/m8b.rc")" -eq 2 ]] && has m8b 'multicast' && [[ "$(cat "$tmp/m8c.rc")" -eq 2 ]] \
  && ok "wan-mac: a non-address, a multicast address and a short address refused (exit 2)" || bad "wan-mac bad mac"
inct 'uci set network.lan.ipaddr=192.0.2.9/24'
wm m9 --set 02:aa:bb:cc:dd:ee
[[ "$(cat "$tmp/m9.rc")" -eq 1 ]] && has m9 'REFUSED: unapplied changes in network' && ok "wan-mac --set: unapplied LuCI changes refused" || { bad "wan-mac unapplied"; cat "$tmp/m9.out"; }
inct 'uci revert network; uci -q delete network.wan_dev; uci commit network; rm -f /etc/wan-mac.backup /usr/bin/wan-mac /etc/sysupgrade.conf'
run m10 sh /tmp/wan-mac.sh --install
run m11 sh /usr/bin/wan-mac --install
[[ "$(cat "$tmp/m10.rc")" -eq 0 ]] && has m10 'INSTALLED' && inct 'test -x /usr/bin/wan-mac' && [[ "$(inct 'grep -cx /usr/bin/wan-mac /etc/sysupgrade.conf')" -eq 1 ]] \
  && [[ "$(inct 'grep -cx /etc/wan-mac.backup /etc/sysupgrade.conf')" -eq 1 ]] && has m11 'INSTALLED' \
  && ok "wan-mac --install: /usr/bin/wan-mac, kept in sysupgrade.conf, once, also when run again from there" || { bad "wan-mac install"; cat "$tmp/m10.out" "$tmp/m11.out"; }
# the factory-data path (nvmem) of the built-in address
inct 'R=/tmp/fakemac; P=$R/proc/device-tree; rm -f $P/ethernet/mac1/mac-address; mkdir -p $P/flash/factory/nvmem-layout/macaddr4 $R/sys/bus/nvmem/devices/factory0
ln -s $P/flash/factory $R/sys/bus/nvmem/devices/factory0/of_node; printf "\000\000\000\052\000\000\000\001" > $P/ethernet/mac1/nvmem-cells
printf "\000\000\000\052" > $P/flash/factory/nvmem-layout/macaddr4/phandle; printf "\000\000\000\004\000\000\000\006" > $P/flash/factory/nvmem-layout/macaddr4/reg
printf "\377\377\377\377\002\021\042\063\104\120\377\377" > $R/sys/bus/nvmem/devices/factory0/nvmem'
wm m12 --show
has m12 'Built-in address \(factory data\): 02:11:22:33:44:51 \(factory offset 0x4, \+1\)' && ok "wan-mac --show: the built-in address from the factory data (+ the cell's index)" || { bad "wan-mac built-in nvmem"; cat "$tmp/m12.out"; }
inct 'rm -rf /tmp/fakemac'
run m13 sh /tmp/wan-mac.sh --show
has m13 'Built-in address: not readable here' && ok "wan-mac --show: no device-tree data said plainly" || { bad "wan-mac no dt"; cat "$tmp/m13.out"; }

# mode-switch.sh: learn, then act (pause and resume once each, by the mark), install and remove idempotent, a
# foreign handler refused; Podkop's init script is a stub that records its calls
docker cp "$root/router/mode-switch.sh" "$cid:/tmp/mode-switch.sh" >/dev/null
inct 'mkdir -p /etc/rc.button /etc/init.d; rm -f /etc/rc.button/BTN_0 /etc/mode-switch.conf /etc/mode-switch.paused /tmp/mode-switch.last /tmp/podkop.calls /etc/sysupgrade.conf
cat > /etc/init.d/podkop <<"EOF"
#!/bin/sh
[ "$1" = enabled ] || echo "$1" >> /tmp/podkop.calls
case "$1" in enable) touch /tmp/podkop.enabled ;; disable) rm -f /tmp/podkop.enabled ;; enabled) [ -f /tmp/podkop.enabled ] ;; start) touch /tmp/podkop.running ;; stop) rm -f /tmp/podkop.running ;; esac
EOF
mkdir -p /stub; printf "#!/bin/sh\n[ \"\$1\" = sing-box ] && [ -f /tmp/podkop.running ] && echo 4242\n" > /stub/pidof; chmod +x /stub/pidof
chmod +x /etc/init.d/podkop; touch /tmp/podkop.enabled /tmp/podkop.running'
flip() { docker exec "$cid" sh -c "ACTION=$1 PATH=/stub:\$PATH sh /etc/rc.button/BTN_0"; }
pcalls() { inct 'cat /tmp/podkop.calls 2>/dev/null | tr "\n" " "'; }
run ms1 sh /tmp/mode-switch.sh --install
flip pressed
run ms2 sh /tmp/mode-switch.sh --show
[[ "$(cat "$tmp/ms1.rc")" -eq 0 ]] && has ms1 'INSTALLED \(learning\)' && inct 'test -x /etc/rc.button/BTN_0' && [[ -z "$(pcalls)" ]] && has ms2 'Last position reported: pressed' \
  && [[ "$(inct 'grep -c -e BTN_0 -e mode-switch /etc/sysupgrade.conf')" -eq 3 ]] \
  && ok "mode-switch --install (learning): the handler records the position, Podkop untouched, kept in sysupgrade.conf" || { bad "mode-switch learn"; cat "$tmp/ms1.out" "$tmp/ms2.out"; }
run ms3 sh /tmp/mode-switch.sh --install --vpn-on pressed
run ms3b sh /tmp/mode-switch.sh --install --vpn-on pressed
[[ "$(cat "$tmp/ms3.rc")" -eq 0 ]] && has ms3 'INSTALLED: VPN on at position pressed' && has ms3b 'UNCHANGED' && [[ -z "$(pcalls)" ]] \
  && ok "mode-switch --install --vpn-on: set without moving Podkop; again: unchanged" || { bad "mode-switch install side"; cat "$tmp/ms3.out" "$tmp/ms3b.out"; }
flip released; flip released
[[ "$(pcalls)" == "stop disable " ]] && inct 'test -f /etc/mode-switch.paused' && ok "mode-switch: the other position pauses once (stop, disable, mark); repeated: nothing" || bad "mode-switch pause ($(pcalls))"
run ms4 sh /tmp/mode-switch.sh --show
has ms4 'Paused by the switch: YES' && has ms4 'does not start at boot' && ok "mode-switch --show: paused, Podkop not started at boot" || { bad "mode-switch show paused"; cat "$tmp/ms4.out"; }
inct 'rm -f /tmp/podkop.calls'; flip pressed; flip pressed
[[ "$(pcalls)" == "enable start " ]] && ! inct 'test -f /etc/mode-switch.paused' && ok "mode-switch: back to the VPN side resumes once (enable, start, mark removed); repeated: nothing" || bad "mode-switch resume ($(pcalls))"
# v1.1: a repeated report also corrects Podkop's real state (stopped or started by hand meanwhile)
inct 'rm -f /tmp/podkop.calls /tmp/podkop.running'; flip pressed
[[ "$(pcalls)" == "start " ]] && inct 'test -f /tmp/podkop.running' \
  && ok "mode-switch v1.1: on the VPN side, Podkop stopped by hand is started again by a repeated report" || bad "mode-switch correct on ($(pcalls))"
inct 'rm -f /tmp/podkop.calls /tmp/podkop.enabled'; flip pressed
[[ "$(pcalls)" == "enable " ]] && ok "mode-switch v1.1: on the VPN side, Podkop disabled by hand is enabled again" || bad "mode-switch correct enabled ($(pcalls))"
inct 'rm -f /tmp/podkop.calls'; flip released; inct 'rm -f /tmp/podkop.calls; touch /tmp/podkop.running'; flip released
[[ "$(pcalls)" == "stop " ]] && ! inct 'test -f /tmp/podkop.running' && ok "mode-switch v1.1: paused, Podkop started by hand is stopped again by a repeated report" || bad "mode-switch correct off ($(pcalls))"
inct 'rm -f /tmp/podkop.calls'; flip released; flip released
[[ -z "$(pcalls)" ]] && ok "mode-switch v1.1: paused and stopped: repeated reports change nothing" || bad "mode-switch paused idle ($(pcalls))"
inct 'rm -f /tmp/podkop.calls'
run ms5 sh /tmp/mode-switch.sh --remove
run ms6 sh /tmp/mode-switch.sh --remove
[[ "$(cat "$tmp/ms5.rc")" -eq 0 ]] && has ms5 'REMOVED' && [[ "$(pcalls)" == "enable start " ]] && ! inct 'test -e /etc/rc.button/BTN_0 || test -e /etc/mode-switch.conf || test -e /etc/mode-switch.paused' \
  && [[ "$(inct 'grep -c -e BTN_0 -e mode-switch /etc/sysupgrade.conf' || true)" -eq 0 ]] && has ms6 'UNCHANGED: nothing installed' \
  && ok "mode-switch --remove: a pause undone, handler and settings gone, sysupgrade.conf cleaned; again: unchanged" || { bad "mode-switch remove ($(pcalls))"; cat "$tmp/ms5.out"; }
inct 'echo "#!/bin/sh" > /etc/rc.button/BTN_0'
run ms7 sh /tmp/mode-switch.sh --install --vpn-on pressed
run ms8 sh /tmp/mode-switch.sh --install --vpn-on sideways
[[ "$(cat "$tmp/ms7.rc")" -eq 1 ]] && has ms7 'REFUSED: /etc/rc.button/BTN_0 exists and was not written by this script' && [[ "$(cat "$tmp/ms8.rc")" -eq 2 ]] \
  && ok "mode-switch: a handler not written by it refused; a bad side refused" || { bad "mode-switch refusals"; cat "$tmp/ms7.out" "$tmp/ms8.out"; }
inct 'rm -f /etc/rc.button/BTN_0 /etc/init.d/podkop /tmp/podkop.calls /tmp/podkop.enabled'

# podkop-set.sh: Podkop's shipped defaults (podkop 0.7.24: russia_inside list, UDP DNS, no fully routed IPs); the init
# script and "podkop global_check" are stubs that record calls. The link is built at run time (no link in this file).
docker cp "$root/router/podkop-set.sh" "$cid:/tmp/podkop-set.sh" >/dev/null
docker cp "$root/router/podkop-check.sh" "$cid:/tmp/podkop-check.sh" >/dev/null
inct 'cat > /etc/config/podkop <<"EOF"
config settings "settings"
	option dns_type "udp"
	option dns_server "77.88.8.8"
	option bootstrap_dns_server "77.88.8.8"
	list source_network_interfaces "br-lan"
	option log_level "warn"
config section "main"
	option connection_type "proxy"
	option proxy_config_type "url"
	option proxy_string ""
	list community_lists "russia_inside"
EOF
cat > /etc/init.d/podkop <<"EOF"
#!/bin/sh
[ "$1" = enabled ] || echo "$1" >> /tmp/podkop.calls
case "$1" in enable) touch /tmp/podkop.enabled ;; disable) rm -f /tmp/podkop.enabled ;; enabled) [ -f /tmp/podkop.enabled ] ;; esac
EOF
printf "#!/bin/sh\n[ \"\$1\" = global_check ] || exit 1\necho \"✅ sing-box running\"; echo \"✅ DNS works\"; echo \"❌ FakeIP\"; exit 1\n" > /usr/bin/podkop
chmod +x /etc/init.d/podkop /usr/bin/podkop; rm -f /tmp/podkop.calls /tmp/podkop.enabled /etc/mode-switch.paused
uci set network.lan.ipaddr=10.77.0.1; uci commit network; rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state'
pu="1b2c3d4e-0000-4000-8000-$(printf '%012d' 4242)"   # a client ID shape, built here (the privacy scan blocks full IDs)
plink() { printf 'vl%s://%s@198.51.100.7:%s?type=tcp&security=%s&pbk=PBKtest_-x&sni=www.example.com%s&flow=xtls-rprx-vision#srv C\n' ess "$pu" "${1:-443}" "${2:-reality}" "${3-&fp=chrome}"; }
pset() { local l="$1" rc=0; shift; docker exec -i "$cid" sh -c "PATH=/stub:\$PATH sh /tmp/podkop-set.sh $*" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }
pcfg() { inct "uci -q get podkop.$1" || true; }
pcalls() { inct 'cat /tmp/podkop.calls 2>/dev/null | tr "\n" " "'; }
plink | pset ps1
[[ "$(cat "$tmp/ps1.rc")" -eq 0 ]] && has ps1 'Status: +APPLIED; global check ALL PASSED: 2 checks' && [[ "$(pcfg main.connection_type)" == proxy ]] && [[ "$(pcfg main.proxy_config_type)" == url ]] \
  && [[ "$(pcfg main.fully_routed_ips)" == 10.77.0.0/24 ]] && [[ -z "$(pcfg main.community_lists)" ]] && [[ "$(pcfg settings.source_network_interfaces)" == br-lan ]] \
  && [[ "$(pcfg settings.dns_type)" == dot ]] && [[ "$(pcfg settings.dns_server)" == 1.1.1.1 ]] && [[ "$(pcfg settings.bootstrap_dns_server)" == 77.88.8.8 ]] \
  && [[ "$(pcalls)" == "enable restart " ]] && [[ -z "$(inct 'uci changes podkop')" ]] \
  && ok "podkop-set: proxy, URL, the LAN /24 only, no lists, br-lan, DoT 1.1.1.1 / 77.88.8.8; enabled, restarted, global check passed" || { bad "podkop-set apply (exit $(cat "$tmp/ps1.rc"), calls $(pcalls))"; cat "$tmp/ps1.out"; }
[[ "$(pcfg main.proxy_string)" == "$(plink 443 reality '&fp=firefox')" ]] && has ps1 'Fingerprint chrome changed to fp=firefox' \
  && ok "podkop-set: fp=chrome stored as fp=firefox, said so" || { bad "podkop-set fp"; cat "$tmp/ps1.out"; }
! grep -qE "$pu|PBKtest|vless://" "$tmp/ps1.out" && ok "podkop-set: the link (ID, key) never in the output" || bad "podkop-set showed the link"
inct 'rm -f /tmp/podkop.calls'
plink | pset ps2
[[ "$(cat "$tmp/ps2.rc")" -eq 0 ]] && has ps2 'Status: +ALREADY SET: nothing changed; global check ALL PASSED' && [[ -z "$(pcalls)" ]] \
  && ok "podkop-set again with the same link: ALREADY SET, no restart, check still run" || { bad "podkop-set again (calls $(pcalls))"; cat "$tmp/ps2.out"; }
plink 443 reality '' | pset ps2b
[[ "$(cat "$tmp/ps2b.rc")" -eq 0 ]] && has ps2b 'Fingerprint none changed to fp=firefox' && has ps2b 'Status: +APPLIED' && [[ "$(pcalls)" == "restart " ]] \
  && [[ "$(pcfg main.proxy_string)" == "$(plink 443 reality '' | sed 's/#/\&fp=firefox#/')" ]] \
  && ok "podkop-set: a link without fp gets fp=firefox (before the name), applied" || { bad "podkop-set no fp (calls $(pcalls))"; cat "$tmp/ps2b.out"; }
inct 'rm -f /tmp/podkop.calls'
inct 'cp /etc/config/podkop /tmp/podkop.keep'
printf 'https://example.com/x\n' | pset pb1
plink 8443 | pset pb2
plink 443 tls | pset pb3
plink 443 reality '&fp=chrome' | sed 's/pbk=PBKtest_-x&//' | pset pb4
[[ "$(cat "$tmp/pb1.rc")" -eq 1 ]] && has pb1 'REFUSED: link \(not a vless:// link\)' && [[ "$(cat "$tmp/pb2.rc")" -eq 1 ]] && has pb2 'REFUSED: link \(port 8443, not 443' \
  && [[ "$(cat "$tmp/pb3.rc")" -eq 1 ]] && has pb3 'a TLS link must be type=xhttp or type=ws' && [[ "$(cat "$tmp/pb4.rc")" -eq 1 ]] && has pb4 'no pbk=' \
  && inct 'cmp -s /etc/config/podkop /tmp/podkop.keep' && [[ -z "$(pcalls)" ]] && ! grep -qE "$pu|PBKtest" "$tmp"/pb[1-4].out \
  && ok "podkop-set: not vless, port 8443, TLS without xhttp/ws, no pbk: refused, nothing changed, no restart, link not shown" || { bad "podkop-set refusals"; cat "$tmp"/pb[1-4].out; }
inct 'rm -f /tmp/podkop.calls'
plink | pset ps3 --dns-type udp --dns-server 77.88.8.8
[[ "$(cat "$tmp/ps3.rc")" -eq 0 ]] && has ps3 'Status: +APPLIED' && [[ "$(pcfg settings.dns_type)" == udp ]] && [[ "$(pcfg settings.dns_server)" == 77.88.8.8 ]] && [[ "$(pcalls)" == "restart " ]] \
  && ok "podkop-set --dns-type udp --dns-server 77.88.8.8: the fallback set, restarted once" || { bad "podkop-set udp (calls $(pcalls))"; cat "$tmp/ps3.out"; }
inct 'uci set podkop.main.proxy_string=x'
plink | pset ps4
[[ "$(cat "$tmp/ps4.rc")" -eq 1 ]] && has ps4 'REFUSED: unapplied changes in podkop' && inct 'uci changes podkop | grep -q proxy_string' \
  && ok "podkop-set: unapplied LuCI changes refused, left as they are" || { bad "podkop-set unapplied"; cat "$tmp/ps4.out"; }
inct 'uci revert podkop; rm -f /overlay/.fs_state; ln -s 1 /overlay/.fs_state'
plink | pset ps5
inct 'rm -f /overlay/.fs_state; ln -s 2 /overlay/.fs_state; printf "#!/bin/sh\necho \"❌ sing-box not running\"; echo \"✅ DNS works\"; exit 1\n" > /usr/bin/podkop; rm -f /tmp/podkop.calls'
plink | pset ps6 --lan-range 192.0.2.0/24
[[ "$(cat "$tmp/ps5.rc")" -eq 1 ]] && has ps5 'REFUSED: storage not ready' && [[ "$(cat "$tmp/ps6.rc")" -eq 1 ]] && has ps6 'APPLIED, BUT the global check: FAILURES: 1' \
  && [[ "$(pcfg main.fully_routed_ips)" == 192.0.2.0/24 ]] \
  && ok "podkop-set: refused while the storage is not ready; --lan-range used; a failing check makes it exit 1" || { bad "podkop-set not ready / failing check"; cat "$tmp/ps5.out" "$tmp/ps6.out"; }
inct 'rm -f /tmp/podkop.calls; echo 2026-12-08T10:00 > /etc/mode-switch.paused'
plink | pset ps7
[[ "$(cat "$tmp/ps7.rc")" -eq 0 ]] && has ps7 'APPLIED, Podkop paused by the MODE switch' && [[ -z "$(pcalls)" ]] && [[ "$(pcfg main.fully_routed_ips)" == 10.77.0.0/24 ]] \
  && ok "podkop-set while paused by the MODE switch: saved, Podkop not started" || { bad "podkop-set paused (calls $(pcalls))"; cat "$tmp/ps7.out"; }
inct 'rm -f /etc/mode-switch.paused'
# v1.1: a link behind a web host's HTTPS front (TLS, XHTTP or WebSocket) is accepted with its fingerprint kept; split
# routing set by podkop-lists.sh is kept; --routing everything goes back to everything through the link.
tlink() { printf 'vl%s://%s@acc.example.net:443?encryption=none&security=tls&sni=acc.example.net&fp=chrome&type=%s&host=acc.example.net%s#ALW\n' ess "$pu" "${1:-xhttp}" "${2-&path=%2Fabc&mode=packet-up}"; }
tlink | pset ps8
[[ "$(pcfg main.proxy_string)" == "$(tlink)" ]] && has ps8 'fingerprint \(chrome\) is kept' && ! grep -qE "$pu|vless://" "$tmp/ps8.out" \
  && ok "podkop-set v1.1: a TLS+XHTTP link (web host front) accepted, fingerprint kept, link not shown" || { bad "podkop-set tls link"; cat "$tmp/ps8.out"; }
tlink ws '' | pset ps9
[[ "$(cat "$tmp/ps9.rc")" -eq 1 ]] && has ps9 'no path=' && ok "podkop-set v1.1: a TLS link without path= refused" || { bad "podkop-set tls no path"; cat "$tmp/ps9.out"; }
inct 'uci -q delete podkop.main.fully_routed_ips; uci -q delete podkop.main.community_lists; uci add_list podkop.main.community_lists=youtube; uci -q delete podkop.main.local_domain_lists; uci add_list podkop.main.local_domain_lists=/etc/podkop/vpn-domains.lst; uci commit podkop'
plink | pset ps10
[[ -z "$(pcfg main.fully_routed_ips)" ]] && [[ "$(pcfg main.community_lists)" == youtube ]] && has ps10 'split routing kept' \
  && ok "podkop-set v1.1: split routing (podkop-lists.sh) kept when the link changes" || { bad "podkop-set split kept ($(pcfg main.fully_routed_ips))"; cat "$tmp/ps10.out"; }
plink | pset ps11 --routing everything
[[ "$(pcfg main.fully_routed_ips)" == 10.77.0.0/24 ]] && [[ -z "$(pcfg main.community_lists)" ]] \
  && ok "podkop-set v1.1: --routing everything goes back to everything through the link" || { bad "podkop-set routing everything"; cat "$tmp/ps11.out"; }
inct 'rm -f /etc/init.d/podkop /usr/bin/podkop /tmp/podkop.calls /tmp/podkop.enabled /tmp/podkop.keep'

# run-on-router.sh with a stub ssh: the copy reads stdin into a file, the run executes it locally with sh
mkdir -p "$tmp/bin" "$tmp/remote"
cat > "$tmp/bin/ssh" <<EOF
#!/bin/bash
echo "ssh \$*" >> "$tmp/ssh.calls"
for a in "\$@"; do last="\$a"; done
case "\$*" in *" -O exit "*) exit 0 ;; esac
case "\$*" in *" -tt "*) [ -t 0 ] || { echo "Shared connection to 192.168.1.1 closed." >&2; exit 255; } ;; esac   # as real ssh did (2026-12-11): a forced terminal without one ends the session
case "\${FAKE_COPY_FAIL:-}" in
  hostkey) case "\$last" in cat*) printf '@@@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @@@\nHost key verification failed.\n' >&2; exit 255 ;; esac ;;
  denied) case "\$last" in cat*) echo "root@192.168.1.1: Permission denied (publickey,password)." >&2; exit 255 ;; esac ;;
  refused) case "\$last" in cat*) echo "ssh: connect to host 192.168.1.1 port 22: Connection refused" >&2; exit 255 ;; esac ;;
  ?*) case "\$last" in cat*) exit 255 ;; esac ;;
esac
case "\$last" in
  cat*) f=\$(sed -E 's/^cat > ([^ ]+).*/\\1/' <<< "\$last"); cat > "$tmp/remote/\$(basename "\$f")" ;;
  "sh /tmp/"*) set -- \$last; shift; f="\$1"; shift; sh "$tmp/remote/\$(basename "\$f")" "\$@" ;;
esac
EOF
chmod +x "$tmp/bin/ssh"
printf '#!/bin/sh\necho "router says hello $*"\nexit 3\n' > "$tmp/hello.sh"
mkdir -p "$root/router/.test-$$" && cp "$tmp/hello.sh" "$root/router/.test-$$/hello.sh"
trap 'rm -rf -- "$root/router/.test-$$"; cleanup' EXIT
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --router 192.168.1.1 --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs" -- --opt 1 < /dev/null > "$tmp/r.out" 2>&1 || rc=$?
lg=$(find "$tmp/logs" -name 'EVIDENCE-router-hello-*.txt' | head -n 1)
[[ "$rc" -eq 3 ]] && grep -q 'router says hello --opt 1' "$tmp/r.out" && [[ -n "$lg" ]] && grep -q 'Remote exit code: 3' "$lg" && grep -q 'ControlPath' "$tmp/ssh.calls" \
  && ok "run-on-router: copied, ran with the options, logged, exit code passed, one shared connection" || { bad "run-on-router (exit $rc)"; cat "$tmp/r.out"; }
rc=0; FAKE_COPY_FAIL=1 PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs2" < /dev/null > "$tmp/r2.out" 2>&1 || rc=$?
[[ "$rc" -eq 4 ]] && grep -q 'router-reach.sh --router 192.168.1.1' "$tmp/r2.out" && ok "run-on-router: a failed copy ends with exit 4 and the next check" || { bad "run-on-router copy failure (exit $rc)"; cat "$tmp/r2.out"; }
rc=0; FAKE_COPY_FAIL=hostkey PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs2h" < /dev/null > "$tmp/r2h.out" 2>&1 || rc=$?
[[ "$rc" -eq 5 ]] && grep -q 'Status: FAILED (host key changed)' "$tmp/r2h.out" && grep -q 'Fix:    ssh-keygen -R 192.168.1.1' "$tmp/r2h.out" && grep -q 'Fix:' "$(find "$tmp/logs2h" -name 'EVIDENCE-*' | head -n 1)" \
  && ok "run-on-router: a changed host key is named, with the exact command, exit 5" || { bad "run-on-router host key (exit $rc)"; cat "$tmp/r2h.out"; }
rc=0; FAKE_COPY_FAIL=denied PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs2d" < /dev/null > "$tmp/r2d.out" 2>&1 || rc=$?
[[ "$rc" -eq 4 ]] && grep -q 'Status: FAILED (password refused)' "$tmp/r2d.out" && ok "run-on-router: a refused password is named" || { bad "run-on-router denied (exit $rc)"; cat "$tmp/r2d.out"; }
rc=0; FAKE_COPY_FAIL=refused PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs2r" < /dev/null > "$tmp/r2r.out" 2>&1 || rc=$?
[[ "$rc" -eq 4 ]] && grep -q 'Status: FAILED (SSH not ready)' "$tmp/r2r.out" && ok "run-on-router: SSH not ready yet is named" || { bad "run-on-router refused (exit $rc)"; cat "$tmp/r2r.out"; }
# --secret: asked on the Mac, handed to the script on its input; never left in the log even if the script prints it
printf '#!/bin/sh\nread -r k\necho "router got ${#k} characters"\necho "careless: $k"\n' > "$root/router/.test-$$/takes.sh"
rc=0; printf 'Sup3rSecret!\n' | RUN_ON_ROUTER_NO_TTY=1 PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script "router/.test-$$/takes.sh" --log-dir "$tmp/logs4" --secret "Key" > "$tmp/r4.out" 2>&1 || rc=$?
lg4=$(find "$tmp/logs4" -name 'EVIDENCE-router-takes-*.txt' | head -n 1)
[[ "$rc" -eq 0 ]] && grep -q 'router got 12 characters' "$lg4" && ! grep -q 'Sup3rSecret!' "$lg4" && grep -q 'careless: \*\*\*\*' "$lg4" && grep -q 'masked in this log' "$lg4" \
  && ok "run-on-router --secret: handed over on input, masked in the log even when printed" || { bad "run-on-router --secret (exit $rc)"; cat "$tmp/r4.out"; }
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script server/health-check.sh --log-dir "$tmp/logs3" < /dev/null > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "run-on-router: only router/*.sh scripts" || bad "run-on-router accepted a server script (exit $rc)"

# the shared connection (VPN_SSH_CONTROL_DIR, L77): its path per address, left open for the caller; without it an own
# connection closed at the end (as before); a "# Needs:" helper copied along
mkdir -p "$tmp/ctl"; : > "$tmp/ssh.calls"
printf '#!/bin/sh\n# Needs: router/.test-%s/helper.sh\nsh "$(dirname "$0")/helper.sh"\n' "$$" > "$root/router/.test-$$/main.sh"
printf '#!/bin/sh\necho "helper ran"\n' > "$root/router/.test-$$/helper.sh"
rc=0; VPN_SSH_CONTROL_DIR="$tmp/ctl" PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --router 10.77.0.1 --script "router/.test-$$/main.sh" --log-dir "$tmp/logs5" < /dev/null > "$tmp/r5.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'helper ran' "$tmp/r5.out" && [[ "$(grep -c "ControlPath=$tmp/ctl/%h" "$tmp/ssh.calls")" -eq 3 ]] && ! grep -q -- '-O exit' "$tmp/ssh.calls" \
  && grep -q 'ControlPersist=1h' "$tmp/ssh.calls" && grep -q 'shared connection of the caller' "$(find "$tmp/logs5" -name 'EVIDENCE-*' | head -n 1)" \
  && ok "run-on-router with VPN_SSH_CONTROL_DIR: every call through <dir>/%h, the connection left open; the needed helper copied and run" || { bad "run-on-router shared (exit $rc)"; cat "$tmp/r5.out" "$tmp/ssh.calls"; }
: > "$tmp/ssh.calls"
rc=0; VPN_SSH_SESSION_DIR="$tmp/sess" PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --router 10.77.0.1 --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs6" < /dev/null > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] && [[ "$(grep -c "ControlPath=$tmp/sess/%C" "$tmp/ssh.calls")" -eq 2 ]] && grep -q 'ControlPersist=30m' "$tmp/ssh.calls" && ! grep -q -- '-O exit' "$tmp/ssh.calls" \
  && ok "run-on-router v1.5 without the variable: the session's connection, left open for the next script (one password per session)" || { bad "run-on-router session connection"; cat "$tmp/ssh.calls"; }
rc=0; VPN_SSH_CONTROL_DIR="$tmp/nope" PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --router 10.77.0.1 --script "router/.test-$$/hello.sh" --log-dir "$tmp/logs7" < /dev/null > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "run-on-router: VPN_SSH_CONTROL_DIR naming no folder is refused (exit 2)" || bad "run-on-router bad control dir (exit $rc)"

# router-kit-install.sh: a folder that is not the kit is refused; a failed copy ends with exit 4 and the next check
mkdir -p "$tmp/notkit" "$tmp/kit"; echo "x  a.apk" > "$tmp/kit/SHA256SUMS"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/router-kit-install.sh" --kit "$tmp/notkit" --log-dir "$tmp/klogs" < /dev/null > "$tmp/ki1.out" 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && grep -q 'not the kit folder' "$tmp/ki1.out" && ok "router-kit-install: a folder without SHA256SUMS is refused" || { bad "router-kit-install not kit (exit $rc)"; cat "$tmp/ki1.out"; }
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/scp"; chmod +x "$tmp/bin/scp"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/router-kit-install.sh" --kit "$tmp/kit" --log-dir "$tmp/klogs" < /dev/null > "$tmp/ki2.out" 2>&1 || rc=$?
[[ "$rc" -eq 4 ]] && grep -q 'router-reach.sh --router 10.77.0.1' "$tmp/ki2.out" && ok "router-kit-install: a failed copy ends with exit 4 and the next check" || { bad "router-kit-install copy (exit $rc)"; cat "$tmp/ki2.out"; }
printf '#!/bin/sh\necho "scp $*" >> "%s/ssh.calls"\n' "$tmp" > "$tmp/bin/scp"; : > "$tmp/ssh.calls"
rc=0; VPN_SSH_CONTROL_DIR="$tmp/ctl" PATH="$tmp/bin:$PATH" bash "$root/mac/router-kit-install.sh" --kit "$tmp/kit" --log-dir "$tmp/klogs" < /dev/null > "$tmp/ki3.out" 2>&1 || rc=$?
[[ "$(grep -c "ControlPath=$tmp/ctl/%h" "$tmp/ssh.calls")" -ge 4 ]] && grep -q "^scp -O -r .*ControlPath=$tmp/ctl/%h" "$tmp/ssh.calls" && ! grep -q -- '-O exit' "$tmp/ssh.calls" \
  && ok "router-kit-install with VPN_SSH_CONTROL_DIR: ssh, scp and the install share the caller's connection" || { bad "router-kit-install shared (exit $rc)"; cat "$tmp/ki3.out" "$tmp/ssh.calls"; }
: > "$tmp/ssh.calls"
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/router-kit-install.sh" --kit "$tmp/kit" --log-dir "$tmp/klogs" < /dev/null > "$tmp/ki4.out" 2>&1 || rc=$?
grep -q "^scp -O -r -o ConnectTimeout=8 .*ControlPath=$tmp/sess/%C" "$tmp/ssh.calls" && grep -q "ControlPath=$tmp/sess/%C.*rm -rf /tmp/kit" "$tmp/ssh.calls" \
  && ok "router-kit-install without the variable: ssh and scp through the session's connection (one password)" || { bad "router-kit-install session"; cat "$tmp/ssh.calls"; }

# cleanup.sh does not count its own copy: on a router with nothing left it lists none
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null
inct 'cd /tmp && for f in *.sh *.out .wwan-key; do [ "$f" = cleanup.sh ] || rm -f "$f"; done; rm -rf /tmp/kit /tmp/kit-install.log /var/cache/apk /tmp/apk-cache /root/.ash_history /root/.bash_history'
docker cp "$root/router/cleanup.sh" "$cid:/tmp/cleanup.sh" >/dev/null   # --apply removes its own copy
run c3 sh /tmp/cleanup.sh
has c3 'LISTED: 0 item' && ok "cleanup: a clean router lists nothing (its own copy is not counted)" || { bad "cleanup own copy"; cat "$tmp/c3.out"; }

# button-probe.sh: read-only; the switch's description, the pin and the events in a watch window (a fake device tree under
# BUTTON_PROBE_ROOT; logread is a stub reading /tmp/fake.log; the "flips" are made by a background shell)
docker cp "$root/router/button-probe.sh" "$cid:/tmp/button-probe.sh" >/dev/null
inct 'R=/tmp/fakedt; rm -rf $R /tmp/fake.log /tmp/mode-switch.last; mkdir -p $R/sys/firmware/devicetree/base $R/proc; ln -s ../sys/firmware/devicetree/base $R/proc/device-tree; mkdir -p $R/proc/device-tree/keys/mode $R/proc/device-tree/keys/reset $R/tmp/sysinfo $R/sys/kernel/debug $R/sys/module/gpio_button_hotplug
printf "gpio-keys\000" > $R/proc/device-tree/keys/compatible
printf "mode\000" > $R/proc/device-tree/keys/mode/label; printf "\000\000\001\000" > $R/proc/device-tree/keys/mode/linux,code; printf "\000\000\000\005" > $R/proc/device-tree/keys/mode/linux,input-type
printf "reset\000" > $R/proc/device-tree/keys/reset/label; printf "\000\000\001\230" > $R/proc/device-tree/keys/reset/linux,code
printf "glinet,mt3000-snand\n" > $R/tmp/sysinfo/board_name; printf "GL.iNet GL-MT3000\n" > $R/tmp/sysinfo/model
printf " gpio-517 (                    |mode                ) in  hi IRQ ACTIVE LOW\n gpio-518 (                    |reset               ) in  hi IRQ ACTIVE LOW\n" > $R/sys/kernel/debug/gpio
mkdir -p /stub-bp; printf "#!/bin/sh\ncat /tmp/fake.log 2>/dev/null\n" > /stub-bp/logread; chmod +x /stub-bp/logread; : > /tmp/fake.log'
bp() {   # not run(): its /stub has a no-op sleep, and the watch window must really last
  local rc=0; docker exec "$cid" sh -c "PATH=/stub-bp:\$PATH BUTTON_PROBE_ROOT=/tmp/fakedt sh /tmp/button-probe.sh --watch 4" < /dev/null > "$tmp/$1.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$1.rc"; }
docker exec -d "$cid" sh -c 'sleep 2; sed -i "s/ in  hi/ in  lo/" /tmp/fakedt/sys/kernel/debug/gpio; echo "mode-switch: position released (learning: no action)" >> /tmp/fake.log; echo released > /tmp/mode-switch.last'
bp bp1
[[ "$(cat "$tmp/bp1.rc")" -eq 0 ]] && has bp1 'board: glinet,mt3000-snand' && has bp1 'mode: code 256 \(BTN_0\), type 5 \(switch\)' && has bp1 'Status: +EVENTS ARRIVE' \
  && ok "button-probe: the switch described (through the /proc/device-tree link, as on OpenWrt), the pin changed and the event arrived" || { bad "button-probe events (exit $(cat "$tmp/bp1.rc"))"; cat "$tmp/bp1.out"; }
inct ': > /tmp/fake.log; rm -f /tmp/mode-switch.last; sed -i "s/ in  lo/ in  hi/" /tmp/fakedt/sys/kernel/debug/gpio'
docker exec -d "$cid" sh -c 'sleep 2; sed -i "s/ in  hi/ in  lo/" /tmp/fakedt/sys/kernel/debug/gpio'
bp bp2
has bp2 'Status: +PIN CHANGES, NO EVENT' && ok "button-probe: the pin changed without an event" || { bad "button-probe pin only"; cat "$tmp/bp2.out"; }
bp bp3
[[ "$(cat "$tmp/bp3.rc")" -eq 1 ]] && has bp3 'Status: +NOTHING CHANGED' && ok "button-probe: nothing changed in the window (exit 1)" || { bad "button-probe nothing"; cat "$tmp/bp3.out"; }
inct 'rm -rf /tmp/fakedt/proc/device-tree/keys/mode'
bp bp4
[[ "$(cat "$tmp/bp4.rc")" -eq 1 ]] && has bp4 'Status: +NOT DESCRIBED' && ok "button-probe: no switch in the device tree is named (exit 1)" || { bad "button-probe not described"; cat "$tmp/bp4.out"; }
run bp5 sh /tmp/button-probe.sh --watch x
[[ "$(cat "$tmp/bp5.rc")" -eq 2 ]] && ok "button-probe: a bad --watch refused" || bad "button-probe usage"
inct 'rm -rf /tmp/fakedt /tmp/fake.log /stub-bp'

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
