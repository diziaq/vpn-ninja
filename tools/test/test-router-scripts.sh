#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stub bodies expand where they run
# Test for router/state.sh and router/set-lan.sh (POSIX sh) in an OpenWrt 25.12.6 container, and for
# mac/run-on-router.sh with a stub ssh. Router-only commands (mount, logread, reboot) are stubs that record calls.
# The ready mark is a symbolic link to its number, as fstools writes it (a plain file in v1.0 hid a bug).
# uplink.sh: ONLINE, NO WAN ADDRESS, NO INTERNET, a WAN/LAN range clash (ifstatus, ping, nslookup stubbed).
# Cases: state READY / NOT READY with an unclean last start, root password not set; set-lan refuses while the storage
# is not ready, changes and "reboots" when ready (mask kept), says ALREADY SET, does nothing unconfirmed; run-on-router
# copies, runs, logs and passes the exit code, and fails with exit 4 when the copy fails. Needs Docker.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
img=openwrt/rootfs:aarch64_generic-25.12.6
tmp=$(mktemp -d) || exit 2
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

# run-on-router.sh with a stub ssh: the copy reads stdin into a file, the run executes it locally with sh
mkdir -p "$tmp/bin" "$tmp/remote"
cat > "$tmp/bin/ssh" <<EOF
#!/bin/bash
echo "ssh \$*" >> "$tmp/ssh.calls"
for a in "\$@"; do last="\$a"; done
case "\$*" in *" -O exit "*) exit 0 ;; esac
[ -n "\${FAKE_COPY_FAIL:-}" ] && case "\$last" in cat*) exit 255 ;; esac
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
rc=0; PATH="$tmp/bin:$PATH" bash "$root/mac/run-on-router.sh" --script server/health-check.sh --log-dir "$tmp/logs3" < /dev/null > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "run-on-router: only router/*.sh scripts" || bad "run-on-router accepted a server script (exit $rc)"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
