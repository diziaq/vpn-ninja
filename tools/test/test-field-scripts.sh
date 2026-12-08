#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stub bodies expand when the stub runs
# Test for mac/field-baseline.sh and mac/field-client-check.sh (with mac/lib-field.sh), run by the bash macOS ships.
# Every network and system tool they call (curl, dig, networksetup, scutil, ps, netstat, route, lsof, ifconfig) is a
# stub first on PATH, driven by FAKE_* variables, so each verdict is reached on purpose: baseline written, baseline
# refused while a VPN runs, VPN OK, NOT VPN (Tun off; leftover core), NO INTERNET, DNS LEAK, UNSURE, full mode, and a
# missing parameter without a terminal. No network, no Docker; writes only under a temporary folder.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap '[ -n "${KEEPTMP:-}" ] || rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p "$tmp/bin"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
stub curl 'a="$*"
case "$a" in
  *api.ipify.org*|*checkip.amazonaws.com*) case "$a" in *api.ipify.org*) [ "${FAKE_CF:-ok}" = ok ] || exit 28 ;; esac
                   case "$a" in *socks5h*) v="${FAKE_VIA:-none}" ;; *--interface*) v="${FAKE_OWN_BOUND:-none}" ;; *) v="${FAKE_EXIT:-none}"; [ -n "${FAKE_EXIT_FILE:-}" ] && [ -s "$FAKE_EXIT_FILE" ] && v=$(cat "$FAKE_EXIT_FILE") ;; esac
                   [ "$v" = none ] && exit 28; printf %s "$v"; case "$a" in *time_total*) printf " 0.3" ;; esac ;;
  *--interface*https://8.8.8.8/*) [ "${FAKE_DIRECT:-ok}" = ok ] || exit 28; case "$a" in *http_code*) printf "302 0.2" ;; *) printf 0.2 ;; esac ;;
  *--interface*https://1.1.1.1/*) [ "${FAKE_DIRECT:-ok}" = ok ] && [ "${FAKE_CF:-ok}" = ok ] || exit 28; case "$a" in *http_code*) printf "301 0.2" ;; *) printf 0.2 ;; esac ;;
  *--interface*) case "${FAKE_RELAY:-ok}" in ok) printf "0.07 0.15" ;; tcponly) printf "0.07 0.000000"; exit 28 ;; *) printf "0.000000 0.000000"; exit 28 ;; esac ;;
  *dns-query*) printf "{\"Answer\":[{\"data\":\"198.51.100.80\"}]}" ;;
  *-r\ 0-1023*) case "$a" in *"${FAKE_SILENT:-no-such-host}"*) exit 28 ;; *"${FAKE_CERT:-no-such-host}"*) exit 60 ;; esac; printf 206 ;;
  *-r\ 0-*) echo "$a" >> "$(dirname "$0")/curl.dl"
            case "$a" in *"${FAKE_CAPPED:-no-such-host}"*) printf "206 3000000 300000"; exit 28 ;; *"${FAKE_STALL:-no-such-host}"*) printf "206 100000 10000"; exit 28 ;; *"${FAKE_REFUSED:-no-such-host}"*) printf "403 548 0.1"; exit 0 ;; esac
            printf "206 10000000 2.0" ;;
  *http_code*) printf "200 0.05 0.20 0.30" ;;
esac'
stub dig 'a="$*"
case "$a" in
  *o-o.myaddr*@8.8.8.8*) echo "\"${FAKE_RES8:-$FAKE_RES}\"" ;;
  *o-o.myaddr*|*whoami.akamai*) echo "\"${FAKE_RES}\"" | tr -d "\"" | sed "s/.*/\"&\"/" | { [ "${a#*akamai}" != "$a" ] && tr -d "\"" || cat; } ;;
  *) [ -n "${FAKE_DIGFAIL:-}" ] && exit 9; echo 198.51.100.80 ;;
esac'
stub networksetup 'case "$1" in
  -listallnetworkservices) printf "An asterisk (*) denotes that a network service is disabled.\nWi-Fi\n" ;;
  -getdnsservers) [ -n "${FAKE_DNS:-}" ] && echo "$FAKE_DNS" || echo "There aren'"'"'t any DNS Servers set on Wi-Fi." ;;
  *) printf "Enabled: No\nServer: \nPort: 0\n" ;;
esac'
stub scutil 'case "$1" in --proxy) echo "  HTTPSEnable : ${FAKE_SYSPROXY:-0}" ;; --dns) echo "  nameserver[0] : 192.168.1.1" ;; esac'
stub ps 'a="$*"
case "$a" in
  *"pid=,comm="*) printf "%s" "${FAKE_CORES:-}" | awk "NF {p = \$1; \$1 = \$2 = \$3 = \"\"; sub(/^ +/, \"\"); print p, \$0}" ;;
  *"pid=,ppid=,etime=,comm="*) printf "%s" "${FAKE_CORES:-}" ;;
  *"pid=,ppid=,user=,comm="*) printf "%s" "${FAKE_CORES:-}" | awk "NF {p = \$1; q = \$2; \$1 = \$2 = \$3 = \"\"; sub(/^ +/, \"\"); print p, q, \"root\", \$0}" ;;
  *"-o comm= -p"*) echo "/Applications/v2rayN.app/Contents/MacOS/v2rayN" ;;
  *) echo "  PID  PPID ELAPSED USER COMM"; printf "%s" "${FAKE_CORES:-}" | awk "NF {print \$1, \$2, \$3, \"user\", \$4}" ;;
esac'
stub netstat 'echo "Routing tables"; echo "Destination Gateway Flags Netif"; echo "default 192.168.1.1 UGScg en0"
[ -n "${FAKE_TUN:-}" ] && { echo "0/1 192.0.2.1 UGSc $FAKE_TUN"; echo "128.0/1 192.0.2.1 UGSc $FAKE_TUN"; }; true'
stub route 'case "$*" in *10.77.0.1*) printf "  interface: %s\n" "${FAKE_ROUTER_IF:-en0}" ;; *192.168.1.1*) printf "  interface: %s\n" "${FAKE_RES_IF:-en0}" ;; *) printf "   gateway: 192.168.1.1\n  interface: en0\n" ;; esac'
stub lsof 'exit 1'
stub ifconfig 'echo "en0: flags=8863"; [ -n "${FAKE_ADAPTER:-}" ] && printf "%s: flags=8863\n\tinet %s netmask 0xffffff00\n" ${FAKE_ADAPTER}; [ -n "${FAKE_TUN:-}" ] && printf "%s: flags=8051\n\tinet 192.0.2.1 --> 192.0.2.1 netmask 0xffffff00\n" "$FAKE_TUN"; true'
stub arp '[ -n "${FAKE_ARP:-}" ] && echo "? (10.77.0.1) at $FAKE_ARP on en7 ifscope [ethernet]"; true'
stub ping 'case "$*" in *10.77.0.1*) [ "${FAKE_ROUTER_PING:-ok}" = ok ] || { echo "2 packets transmitted, 0 packets received, 100.0% packet loss"; exit 2; } ;; *1.1.1.1*) [ "${FAKE_PING:-ok}" = ok ] || { echo "3 packets transmitted, 0 packets received, 100.0% packet loss"; exit 2; } ;; esac
echo "3 packets transmitted, 3 packets received, 0.0% packet loss"'
stub nc '[ -n "${FAKE_SSH_GREET:-}" ] && echo "$FAKE_SSH_GREET"; [ "${FAKE_TCP:-ok}" = ok ]'
export PATH="$tmp/bin:$PATH"

own=198.51.100.7; srv=203.0.113.10; locres=203.0.113.53; tunres=192.0.2.53
core1="4001 4000 05:00 /Users/u/Library/Application Support/v2rayN/bin/xray/xray
4002 4003 05:00 /Users/u/Library/Application Support/v2rayN/bin/sing_box/sing-box
"
B=/bin/bash
run() { local out="$1"; shift; local rc=0; "$B" "$@" < /dev/null > "$out" 2>&1 || rc=$?; echo "$rc"; }

# 1. baseline, no VPN
L="$tmp/logs"
rc=$(FAKE_EXIT=$own FAKE_RES=$locres FAKE_CORES="" FAKE_TUN="" run "$tmp/b1" "$root/mac/field-baseline.sh" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q "^BASE_OWN=$own$" "$L/baseline.env" && grep -q "^BASE_RESOLVER=$locres$" "$L/baseline.env" \
  && ok "baseline: own address and resolver saved" || { bad "baseline (exit $rc)"; tail -n 8 "$tmp/b1"; }
grep -q 'Expected time: about 1 minute' "$tmp/b1" && grep -q 'www.instagram.com *ok' "$tmp/b1" && ! grep -q 'www.youtube.com' "$tmp/b1" && grep -q 'resolvers macOS uses now, and where lookups to each go: 192.168.1.1 via en0' "$tmp/b1" && grep -q '10.0 MB in 2.0 s, 40.0 Mbit/s' "$tmp/b1" \
  && ok "baseline: expected time, sites and speed lines" || bad "baseline lines"
ls "$L"/EVIDENCE-field-1-baseline-*.txt >/dev/null 2>&1 && ok "baseline: evidence file written" || bad "baseline evidence"

# 1b. the network does not answer: no baseline saved
rc=$(FAKE_EXIT=none FAKE_RES=$locres FAKE_CORES="" FAKE_TUN="" run "$tmp/b0" "$root/mac/field-baseline.sh" --log-dir "$tmp/nonet")
[[ "$rc" == 1 ]] && grep -q 'did not answer' "$tmp/b0" && [[ ! -f "$tmp/nonet/baseline.env" ]] && ok "baseline: network silent, nothing saved" || { bad "baseline without network (exit $rc)"; tail -n 4 "$tmp/b0"; }

# 2. baseline refused while a VPN runs; baseline.env untouched
cp "$L/baseline.env" "$tmp/env.before"
rc=$(FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="$core1" FAKE_TUN=utun4 run "$tmp/b2" "$root/mac/field-baseline.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'NOT A BASELINE' "$tmp/b2" && cmp -s "$L/baseline.env" "$tmp/env.before" \
  && ok "baseline refused while a VPN runs, saved baseline kept" || { bad "baseline with VPN (exit $rc)"; tail -n 5 "$tmp/b2"; }

# 3. VPN OK
rc=$(FAKE_RES_IF=utun4 FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="$core1" FAKE_TUN=utun4 FAKE_DNS=1.1.1.1 run "$tmp/c1" "$root/mac/field-client-check.sh" --log-dir "$L" --label v2rayN-C-443 --quick)
[[ "$rc" == 0 ]] && grep -q "VPN OK: websites see $srv" "$tmp/c1" && grep -q 'Result: VPN OK (v2rayN-C-443)' "$tmp/c1" \
  && ok "client check: VPN OK" || { bad "VPN OK (exit $rc)"; tail -n 8 "$tmp/c1"; }
ls "$L"/EVIDENCE-field-check-v2rayN-C-443-*.txt >/dev/null 2>&1 && ok "client check: evidence file named after the label" || bad "client evidence name"

# 4. NOT VPN: core running, Tun off, no system proxy
rc=$(FAKE_EXIT=$own FAKE_RES=$locres FAKE_CORES="$core1" FAKE_TUN="" run "$tmp/c2" "$root/mac/field-client-check.sh" --log-dir "$L" --label t --quick)
[[ "$rc" == 1 ]] && grep -q 'NOT VPN: websites see your own address' "$tmp/c2" && grep -q 'Tun is off and no system proxy' "$tmp/c2" \
  && ok "client check: NOT VPN, cause Tun off" || { bad "NOT VPN Tun off (exit $rc)"; tail -n 8 "$tmp/c2"; }

# 5. NOT VPN: a leftover core without its app
orphan="4005 1 50:00 /Users/u/Library/Application Support/v2rayN/bin/xray/xray
"
rc=$(FAKE_EXIT=$own FAKE_RES=$locres FAKE_CORES="$orphan" FAKE_TUN=utun4 run "$tmp/c3" "$root/mac/field-client-check.sh" --log-dir "$L" --label t --quick)
[[ "$rc" == 1 ]] && grep -q 'left over from an earlier start (pid 4005' "$tmp/c3" && grep -q 'sudo kill 4005' "$tmp/c3" \
  && ok "client check: NOT VPN, leftover core named with its pid" || { bad "leftover core (exit $rc)"; tail -n 8 "$tmp/c3"; }

# 6. NO INTERNET
rc=$(FAKE_EXIT=none FAKE_RES=none FAKE_CORES="$core1" FAKE_TUN=utun4 run "$tmp/c4" "$root/mac/field-client-check.sh" --log-dir "$L" --label t --quick)
[[ "$rc" == 1 ]] && grep -q 'NO INTERNET' "$tmp/c4" && grep -q 'Result: NO INTERNET' "$tmp/c4" \
  && ok "client check: NO INTERNET" || { bad "NO INTERNET (exit $rc)"; tail -n 8 "$tmp/c4"; }

# 7. DNS LEAK: tunnelled traffic, resolver from the local network (same /16 as the baseline's)
rc=$(FAKE_RES_IF=utun4 FAKE_EXIT=$srv FAKE_RES=203.0.113.54 FAKE_RES8=$tunres FAKE_CORES="$core1" FAKE_TUN=utun4 run "$tmp/c5" "$root/mac/field-client-check.sh" --log-dir "$L" --label t --quick)
[[ "$rc" == 1 ]] && grep -q 'DNS LEAK: traffic is tunnelled.*same resolver network' "$tmp/c5" \
  && ok "client check: DNS LEAK with the fix" || { bad "DNS LEAK (exit $rc)"; tail -n 8 "$tmp/c5"; }

# 7b. DNS LEAK measured without step 1: a tunnel is up, but the route to the resolver in use is Wi-Fi
rc=$(FAKE_RES_IF=en0 FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="$core1" FAKE_TUN=utun4 run "$tmp/c5b" "$root/mac/field-client-check.sh" --log-dir "$tmp/empty2" --label t --quick)
[[ "$rc" == 1 ]] && grep -q 'DNS LEAK (measured).*lookups go to 192.168.1.1 via en0' "$tmp/c5b" \
  && ok "client check: DNS LEAK measured from the resolver route, without step 1" || { bad "measured DNS LEAK (exit $rc)"; tail -n 8 "$tmp/c5b"; }

# 8. full mode: sites, DNS answers, speed, proxy-state snapshot
rc=$(FAKE_RES_IF=utun4 FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="$core1" FAKE_TUN=utun4 run "$tmp/c6" "$root/mac/field-client-check.sh" --log-dir "$L" --label full)
[[ "$rc" == 0 ]] && grep -q 'Sites, through the VPN' "$tmp/c6" && grep -q 'DoH 1.1.1.1: 198.51.100.80' "$tmp/c6" \
  && grep -q 'Download speed through the VPN' "$tmp/c6" && grep -q 'UDP to 1.1.1.1: 198.51.100.80' "$tmp/c6" && grep -q 'HTTPS (DoH) to 1.1.1.1: 198.51.100.80' "$tmp/c6" && grep -q -- '---- Reading ----' "$tmp/c6" && ls "$L"/EVIDENCE-proxy-state-*.txt >/dev/null 2>&1 \
  && ok "client check full mode: sites, DNS answers, speed, snapshot log" || { bad "full mode (exit $rc)"; tail -n 12 "$tmp/c6"; }

# 9. no baseline in the folder: UNSURE, not a false OK
rc=$(FAKE_RES_IF=utun4 FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="$core1" FAKE_TUN=utun4 run "$tmp/c7" "$root/mac/field-client-check.sh" --log-dir "$tmp/empty" --label t --quick)
[[ "$rc" == 1 ]] && grep -q 'UNSURE' "$tmp/c7" && ok "client check without a baseline: UNSURE" || { bad "UNSURE (exit $rc)"; tail -n 5 "$tmp/c7"; }

# 10. a missing required parameter without a terminal: exit 2, named
rc=$(run "$tmp/c8" "$root/mac/field-client-check.sh" --log-dir "$L")
[[ "$rc" == 2 ]] && grep -q -- '--label' "$tmp/c8" && ok "missing --label without a terminal: exit 2, named" || { bad "missing label (exit $rc)"; cat "$tmp/c8"; }

# 11. watch-vpn.sh: samples with exit, SOCKS, relay and cores; a failing relay is counted
rc=$(FAKE_EXIT=$srv FAKE_VIA=$srv FAKE_CORES="$core1" FAKE_RELAY=ok run "$tmp/w1" "$root/mac/watch-vpn.sh" --log-dir "$L" --label w --interval 5 --duration 8s --relay C=203.0.113.10:443:site.example)
[[ "$rc" == 0 ]] && grep -qE "route $srv \([0-9.]+s ipify\) \| socks $srv \([0-9.]+s ipify\) \| direct Cloudflare ok [0-9.]+s, Google ok [0-9.]+s \| C ok 0.15s;  \| xray:4001 sing-box:4002" "$tmp/w1" && grep -qE 'Status: +FINISHED: 2 samples, 0 with a failure' "$tmp/w1" \
  && ok "watch: sample line with exit, SOCKS, relay and cores" || { bad "watch (exit $rc)"; tail -n 5 "$tmp/w1"; }
rc=$(FAKE_EXIT=none FAKE_VIA=none FAKE_CORES="$core1" FAKE_RELAY=fail run "$tmp/w2" "$root/mac/watch-vpn.sh" --log-dir "$L" --label w --interval 5 --duration 8s --relay C=203.0.113.10:443:site.example)
grep -qE 'route FAIL \(timeout\) \| socks FAIL \(timeout\) \| direct Cloudflare ok [0-9.]+s, Google ok [0-9.]+s \| C FAIL no TCP \(timeout\)' "$tmp/w2" && grep -q '2 with a failure' "$tmp/w2" \
  && ok "watch: failures shown and counted" || { bad "watch failures"; tail -n 5 "$tmp/w2"; }
rc=$(run "$tmp/w3" "$root/mac/watch-vpn.sh" --log-dir "$L" --label w --relay 'C=bad')
[[ "$rc" == 2 ]] && grep -q "is not like" "$tmp/w3" && ok "watch: a malformed --relay is refused" || bad "watch bad relay (exit $rc)"

# 12. every field script writes the same evidence header and a Status line
hf=0
for f in "$tmp/b1" "$tmp/c1" "$tmp/w1"; do
  grep -q '^==== EVIDENCE ====' "$f" && grep -q '^Script:     mac/' "$f" && grep -qE '^Machine:    [0-9a-f]{12}' "$f" && grep -q '^Status:     ' "$f" && grep -q '^==== END ====' "$f" \
    || { hf=1; bad "evidence header/footer missing in $(basename "$f")"; head -n 6 "$f"; }
done
[[ "$hf" -eq 0 ]] && ok "evidence header and Status line in baseline, client check and watch logs"

# 13b. (below) new connections refused while ping answers, and the line down
# 13. clean-state.sh: clean, leftovers (a root core, a tunnel, its routes), no direct internet
rc=$(FAKE_CORES="" FAKE_TUN="" run "$tmp/s1" "$root/mac/clean-state.sh" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q 'CLEAN: no VPN process' "$tmp/s1" && grep -q 'Status:     CLEAN' "$tmp/s1" && ok "clean-state: CLEAN" || { bad "clean-state clean (exit $rc)"; tail -n 8 "$tmp/s1"; }
leftover="4010 1 05:00 /Users/u/Library/Application Support/v2rayN/bin/sing_box/sing-box
"
rc=$(FAKE_CORES="$leftover" FAKE_TUN=utun4 run "$tmp/s2" "$root/mac/clean-state.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'process 4010 (sing-box) still runs as root: sudo kill 4010' "$tmp/s2" && grep -q 'tunnel interface left: utun4' "$tmp/s2" \
  && grep -q 'routes still send traffic into a tunnel: 0/1 128.0/1' "$tmp/s2" && grep -q 'Status:     LEFTOVERS' "$tmp/s2" \
  && ok "clean-state: LEFTOVERS name the process (with its stop command), tunnel and routes" || { bad "clean-state leftovers (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/s2"; }
rc=$(FAKE_CORES="" FAKE_TUN="" FAKE_DIRECT=fail run "$tmp/s3" "$root/mac/clean-state.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'Status:     NO DIRECT INTERNET' "$tmp/s3" && grep -q 'new TCP connections to 1.1.1.1:443: 3/3' "$tmp/s3" && ok "clean-state: NO DIRECT INTERNET, layers listed" || { bad "clean-state no direct (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/s3"; }

rc=$(FAKE_CORES="" FAKE_TUN="" FAKE_DIRECT=fail FAKE_TCP=fail run "$tmp/s4" "$root/mac/clean-state.sh" --log-dir "$L")
grep -q 'new TCP connections are refused or dropped' "$tmp/s4" && ok "clean-state: ping answers, new TCP refused: named" || { bad "clean-state TCP refused"; sed -n '/Verdict/,$p' "$tmp/s4"; }
rc=$(FAKE_CORES="" FAKE_TUN="" FAKE_DIRECT=fail FAKE_TCP=fail FAKE_PING=fail FAKE_DIGFAIL=1 run "$tmp/s5" "$root/mac/clean-state.sh" --log-dir "$L")
grep -q 'Beyond the router nothing answers' "$tmp/s5" && ok "clean-state: line down beyond the router: named" || { bad "clean-state line down"; sed -n '/direct path/,$p' "$tmp/s5"; }
# 13c. Cloudflare blocked, the rest works: CLEAN with a note; the exit address comes from the second service
rc=$(FAKE_CORES="" FAKE_TUN="" FAKE_CF=fail FAKE_OWN_BOUND=$own run "$tmp/s6" "$root/mac/clean-state.sh" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q 'Cloudflare (1.1.1.1) answered 0/3 while Google answered' "$tmp/s6" && grep -q "the address websites see: $own ([0-9.]*s amazonaws)" "$tmp/s6" \
  && ok "clean-state: Cloudflare blocked is named, not taken for no internet; address from Amazon" || { bad "clean-state Cloudflare (exit $rc)"; sed -n '/direct path/,$p' "$tmp/s6"; }
rc=$(FAKE_EXIT=$srv FAKE_VIA=$srv FAKE_CORES="$core1" FAKE_CF=fail run "$tmp/w5" "$root/mac/watch-vpn.sh" --log-dir "$L" --label w --interval 5 --duration 4s)
grep -qE "route $srv \([0-9.]+s amazonaws\)" "$tmp/w5" && grep -q 'direct Cloudflare FAIL, Google ok' "$tmp/w5" \
  && ok "watch: Cloudflare blocked: exit from Amazon, direct column per network" || { bad "watch Cloudflare"; grep -m1 route "$tmp/w5"; }
rc=$(FAKE_EXIT=none FAKE_VIA=none FAKE_CORES="$core1" FAKE_RELAY=tcponly run "$tmp/w6" "$root/mac/watch-vpn.sh" --log-dir "$L" --label w --interval 5 --duration 4s --relay C=203.0.113.10:443:site.example)
grep -q 'C FAIL tcp ok 0.07s, no TLS answer' "$tmp/w6" && ok "watch: relay TCP ok but no TLS answer is told apart (server side)" || { bad "watch tcp-only relay"; grep -m1 route "$tmp/w6"; }
# 14. watch-vpn.sh shows the system proxy as apps see it
rc=$(FAKE_EXIT=$srv FAKE_VIA=$srv FAKE_CORES="$core1" FAKE_SYSPROXY=1 run "$tmp/w4" "$root/mac/watch-vpn.sh" --log-dir "$L" --label w --interval 5 --duration 4s)
grep -q '| proxy HTTPS ' "$tmp/w4" && ok "watch: system proxy column (set)" || { bad "watch proxy column"; grep -m1 'route' "$tmp/w4"; }
grep -q '| proxy off' "$tmp/w1" && ok "watch: system proxy column (off)" || bad "watch proxy off"

# 15. router-reach.sh: reachable, through a tunnel, no address in range, not answering
rc=$(FAKE_ADAPTER="en7 10.77.0.2" FAKE_ROUTER_IF=en7 FAKE_SSH_GREET="SSH-2.0-dropbear" FAKE_CORES="" run "$tmp/r1" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q 'REACHABLE: en7 (10.77.0.2) is in 10.77.0.x, the route uses en7' "$tmp/r1" && grep -q 'Status:     REACHABLE' "$tmp/r1" && ok "router-reach: REACHABLE" || { bad "router-reach reachable (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/r1"; }
rc=$(FAKE_ADAPTER="" FAKE_ROUTER_IF=utun4 FAKE_SSH_GREET="" FAKE_CORES="$core1" run "$tmp/r2" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'VIA A TUNNEL: traffic to 10.77.0.1 goes into utun4' "$tmp/r2" && grep -q 'Also no interface is in 10.77.0.x yet' "$tmp/r2" && ok "router-reach: VIA A TUNNEL, with the missing address named" || { bad "router-reach tunnel (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/r2"; }
rc=$(FAKE_ADAPTER="" FAKE_ROUTER_IF=en0 FAKE_CORES="" run "$tmp/r3" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'NO ADDRESS: no interface has an address in 10.77.0.x' "$tmp/r3" && grep -q 'Renew DHCP Lease' "$tmp/r3" && ok "router-reach: NO ADDRESS" || { bad "router-reach no address (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/r3"; }
rc=$(FAKE_ADAPTER="en7 198.51.100.156" FAKE_ROUTER_IF=en7 FAKE_CORES="" run "$tmp/r4b" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'en7 has 198.51.100.156, an address from another network' "$tmp/r4b" && grep -q 'Renew DHCP Lease' "$tmp/r4b" && grep -q 'IP address 10.77.0.2, subnet mask 255.255.255.0, router 10.77.0.1' "$tmp/r4b" \
  && ok "router-reach: an old address on the cable: renew, then the manual address" || { bad "router-reach old address"; sed -n '/Verdict/,$p' "$tmp/r4b"; }
rc=$(FAKE_ADAPTER="en7 169.254.75.8" FAKE_ROUTER_IF=en0 FAKE_CORES="" run "$tmp/r5" "$root/mac/router-reach.sh" --log-dir "$L")
grep -q 'en7 has a self-assigned address' "$tmp/r5" && grep -q "LAN socket (the one NOT marked WAN)" "$tmp/r5" && grep -q 'IP address 10.77.0.2, subnet mask 255.255.255.0' "$tmp/r5" \
  && ok "router-reach: self-assigned address: WAN socket and manual address named" || { bad "router-reach self-assigned"; sed -n '/Verdict/,$p' "$tmp/r5"; }
rc=$(FAKE_ADAPTER="en7 10.77.0.2" FAKE_ROUTER_IF=en0 FAKE_SSH_GREET="SSH-2.0-dropbear" FAKE_CORES="" run "$tmp/r6" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'WRONG WAY: en7 is in 10.77.0.x (the cable), but traffic to 10.77.0.1 goes through en0' "$tmp/r6" && ! grep -q 'REACHABLE' "$tmp/r6" \
  && ok "router-reach: the route through another interface (same range on Wi-Fi) is WRONG WAY, not REACHABLE" || { bad "router-reach wrong way (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/r6"; }
rc=$(FAKE_ADAPTER="en7 10.77.0.2" FAKE_ROUTER_IF=en7 FAKE_SSH_GREET="" FAKE_CORES="" run "$tmp/r4" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'NOT ANSWERING' "$tmp/r4" && grep -q 'A device answers at 10.77.0.1 but SSH does not greet' "$tmp/r4" && ok "router-reach: NOT ANSWERING, a device there" || { bad "router-reach not answering (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/r4"; }
rc=$(FAKE_ADAPTER="en7 10.77.0.2" FAKE_ROUTER_IF=en7 FAKE_SSH_GREET="" FAKE_CORES="" FAKE_ROUTER_PING=fail FAKE_ARP="" run "$tmp/r6" "$root/mac/router-reach.sh" --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'Nothing at all answers at 10.77.0.1' "$tmp/r6" && grep -q 'router-reach.sh --router 192.168.1.1' "$tmp/r6" && grep -q 'recovery mode' "$tmp/r6" \
  && ok "router-reach: nothing at the address: the other address, then recovery mode" || { bad "router-reach nothing"; sed -n '/The router/,$p' "$tmp/r6"; }

# 16. router-vpn-check.sh: through the server, not through, no internet, a VPN client on the Mac
rc=$(FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="" run "$tmp/v1" "$root/mac/router-vpn-check.sh" --server-ip $srv --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q "THROUGH THE SERVER: websites see $srv" "$tmp/v1" && grep -q 'Status:     THROUGH THE SERVER' "$tmp/v1" && ok "router-vpn-check: THROUGH THE SERVER" || { bad "router-vpn-check through (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/v1"; }
rc=$(FAKE_EXIT=$own FAKE_RES=$locres FAKE_CORES="" run "$tmp/v2" "$root/mac/router-vpn-check.sh" --server-ip $srv --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q "NOT THROUGH: websites see $own" "$tmp/v2" && ok "router-vpn-check: NOT THROUGH names the address seen" || { bad "router-vpn-check not through (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/v2"; }
rc=$(FAKE_EXIT=none FAKE_RES=none FAKE_CORES="" run "$tmp/v3" "$root/mac/router-vpn-check.sh" --server-ip $srv --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'NO INTERNET' "$tmp/v3" && ok "router-vpn-check: NO INTERNET with the Podkop stop test" || { bad "router-vpn-check no internet (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/v3"; }
echo "$own" > "$tmp/exitfile"
rc=0; { sleep 1; echo; sleep 2; echo "$srv" > "$tmp/exitfile"; sleep 4; echo; sleep 3; echo q; } | FAKE_EXIT_FILE="$tmp/exitfile" FAKE_RES=$tunres FAKE_CORES="" "$B" "$root/mac/router-vpn-check.sh" --server-ip $srv --label MODE --repeat --bytes 0 --switch-wait 8 --log-dir "$L" > "$tmp/v5" 2>&1 || rc=$?
lg=$(find "$L" -name 'EVIDENCE-router-vpn-MODE-*' | head -n 1)
[[ "$rc" == 0 ]] && grep -q 'Then press Enter to check (q = stop)' "$tmp/v5" && grep -qE 'switch: changed after [0-9]+ s \(' "$tmp/v5" && grep -q 'ROUND 1: THROUGH THE SERVER' "$tmp/v5" && grep -q 'switch: no change within 8 s' "$tmp/v5" && grep -q 'ROUND 2: THROUGH THE SERVER' "$tmp/v5" \
  && grep -q 'Status:     ROUNDS 2: THROUGH THE SERVER 2' "$tmp/v5" && [ "$(find "$L" -name 'EVIDENCE-router-vpn-MODE-*' | wc -l | tr -d ' ')" = 1 ] && grep -q 'ROUND 2' "$lg" \
  && ok "router-vpn-check --repeat: waits before each round, times the switch, checks until q, one log with every round" || { bad "router-vpn-check repeat (exit $rc)"; grep -E "switch:|ROUND|Now websites" "$tmp/v5"; }
rc=$(FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="" run "$tmp/v6" "$root/mac/router-vpn-check.sh" --server-ip $srv --bytes 0 --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q 'download: skipped (--bytes 0)' "$tmp/v6" && grep -q 'up to 1.5 minutes' "$tmp/v6" && ok "router-vpn-check: --bytes 0 skips the download; the time estimate covers slow lines" || { bad "router-vpn-check bytes 0"; tail -n 8 "$tmp/v6"; }
rc=$(FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="" run "$tmp/v7" "$root/mac/router-vpn-check.sh" --bytes 0 --log-dir "$L")
[[ "$rc" == 3 ]] && grep -q "ADDRESS SEEN: websites see $srv" "$tmp/v7" && grep -q 'NOT PROVED: that this is the intended server (no --server-ip or VPN_SERVER_IP given)' "$tmp/v7" \
  && grep -q 'Status:     SERVER NOT COMPARED' "$tmp/v7" && ok "router-vpn-check without --server-ip: checks what it can, names what it did not prove, exit 3" || { bad "router-vpn-check no server (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/v7"; }
rc=$(FAKE_EXIT=$srv FAKE_RES=$tunres FAKE_CORES="$core1" run "$tmp/v4" "$root/mac/router-vpn-check.sh" --server-ip $srv --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'NOT A ROUTER TEST' "$tmp/v4" && ok "router-vpn-check: a VPN client on the Mac is refused as a router test" || { bad "router-vpn-check client (exit $rc)"; sed -n '/Verdict/,$p' "$tmp/v4"; }

# 17. speed-test.sh: rounds, medians, a CSV with every value, the address websites see
rc=$(FAKE_EXIT=$srv FAKE_CORES="" run "$tmp/sp1" "$root/mac/speed-test.sh" --label beryl-lan --runs 2 --bytes 10M --upload 1M --log-dir "$L")
spcsv=$(find "$L" -name 'EVIDENCE-speed-beryl-lan-*.csv' | head -n 1)
[[ "$rc" == 0 ]] && grep -q "websites see: $srv" "$tmp/sp1" && grep -q 'Round 2 of 2' "$tmp/sp1" && grep -qE 'down_mbit_dl.google.com: [0-9.]+ +\(min' "$tmp/sp1" && grep -q 'sources reachable (rounds): ' "$tmp/sp1" \
  && [[ -n "$spcsv" ]] && [[ "$(grep -c '^beryl-lan,' "$spcsv")" -ge 8 ]] && grep -q 'Status:     MEASURED: beryl-lan' "$tmp/sp1" \
  && ok "speed-test: 2 rounds, medians, CSV with every value, exit address shown" || { bad "speed-test (exit $rc)"; tail -n 25 "$tmp/sp1"; }
rc=$(FAKE_EXIT=$srv FAKE_CORES="" FAKE_SILENT=selectel run "$tmp/sp3" "$root/mac/speed-test.sh" --label quick --runs 1 --bytes 10M --upload 0 --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q 'source speedtest.selectel.ru: unreachable (no answer in 3 s), skipped' "$tmp/sp3" && grep -q 'speedtest.selectel.ru 0/1' "$tmp/sp3" && grep -q 'dl.google.com 1/1' "$tmp/sp3" \
  && ok "speed-test: a silent source is probed (3 s), skipped and recorded; the rest measured" || { bad "speed-test silent source (exit $rc)"; tail -n 15 "$tmp/sp3"; }
rc=$(FAKE_EXIT=$srv FAKE_CORES="" FAKE_SILENT=http run "$tmp/sp4" "$root/mac/speed-test.sh" --label none --runs 1 --bytes 10M --upload 0 --log-dir "$L")
[[ "$rc" == 1 ]] && grep -q 'NO SOURCE REACHABLE' "$tmp/sp4" && ok "speed-test: no source reachable: exit 1, said so" || { bad "speed-test none reachable (exit $rc)"; tail -n 6 "$tmp/sp4"; }
rm -f "$tmp/bin/curl.dl"
rc=$(FAKE_EXIT=$srv FAKE_CORES="" FAKE_CAPPED=selectel FAKE_STALL=ovh run "$tmp/sp5" "$root/mac/speed-test.sh" --label slow --runs 1 --bytes 10M --upload 0 --seconds 7 --log-dir "$L")
slcsv=$(find "$L" -name 'EVIDENCE-speed-slow-*.csv' | head -n 1)
[[ "$rc" == 0 ]] && grep -q 'download from speedtest.selectel.ru: 2.4 Mbit/s (time cap 7 s: 3.0 MB of 10M arrived)' "$tmp/sp5" && grep -q 'download from proof.ovh.net: FAIL (only 100 KB in 7 s' "$tmp/sp5" \
  && grep -q 'slow,1,down_mbit_speedtest.selectel.ru,2.4' "$slcsv" && grep -q 'slow,1,capped_speedtest.selectel.ru,1' "$slcsv" && grep -q 'time cap 7 s reached' "$tmp/sp5" \
  && ! grep -q 'capped_speedtest.selectel.ru: ' "$tmp/sp5" && [[ "$(grep -c -- '--max-time 7' "$tmp/bin/curl.dl")" -eq "$(grep -c . "$tmp/bin/curl.dl")" ]] \
  && ok "speed-test --seconds: every download capped; a slow source measured on what arrived, too little is FAIL" || { bad "speed-test time cap (exit $rc)"; sed -n '/Round 1/,$p' "$tmp/sp5"; }
rc=$(run "$tmp/sp2" "$root/mac/speed-test.sh" --label x --bytes 5Q --log-dir "$L")
[[ "$rc" == 2 ]] && ok "speed-test: a bad size is refused" || bad "speed-test bad size (exit $rc)"

# 18. speed-compare.sh: one table from two modes' CSVs, columns in the order measured (z-mode first: earlier time)
mkdir -p "$tmp/sc"; printf 'label,round,metric,value\nz-mode,1,down_mbit_a,10\nz-mode,2,down_mbit_a,30\nz-mode,3,down_mbit_a,20\n' > "$tmp/sc/EVIDENCE-speed-z-mode-20261206-100000.csv"
printf 'label,round,metric,value\nm2,1,down_mbit_a,50\nm2,1,gateway_ms,4\n' > "$tmp/sc/EVIDENCE-speed-m2-20261206-110000.csv"
rc=$(run "$tmp/scmp" "$root/mac/speed-compare.sh" --from "$tmp/sc" --log-dir "$tmp/sc")
[[ "$rc" == 0 ]] && grep -qE '^down_mbit_a +20 +50$' "$tmp/scmp" && grep -qE '^gateway_ms +- +4$' "$tmp/scmp" \
  && ok "speed-compare: medians per mode side by side in the order measured, missing values as -" || { bad "speed-compare (exit $rc)"; cat "$tmp/scmp"; }
sumf=$(find "$tmp/sc" -name "EVIDENCE-speed-summary-*.csv" | head -n 1)
[[ -n "$sumf" ]] && [[ "$(head -n 1 "$sumf")" == mode,order,metric,median,min,max,count ]] && grep -qx 'z-mode,1,down_mbit_a,20,10,30,3' "$sumf" && grep -qx 'm2,2,gateway_ms,4,4,4,1' "$sumf" \
  && ok "speed-compare: summary CSV for charts (median, min, max, count per mode and measurement)" || { bad "speed-compare summary"; cat "$sumf" 2>/dev/null; }
printf 'label,round,metric,value\nz-mode,1,down_mbit_a,90\n' > "$tmp/sc/EVIDENCE-speed-z-mode-20261206-120000.csv"
rc=$(run "$tmp/scmp2" "$root/mac/speed-compare.sh" --from "$tmp/sc" --log-dir "$tmp/sc")
rc3=$(run "$tmp/scmp3" "$root/mac/speed-compare.sh" --from "$tmp/sc" --all --log-dir "$tmp/sc")
[[ "$rc" == 0 ]] && grep -qE '^down_mbit_a +50 +90$' "$tmp/scmp2" && grep -q 'Earlier runs left out (--all merges them): EVIDENCE-speed-z-mode-20261206-100000.csv' "$tmp/scmp2" \
  && [[ "$rc3" == 0 ]] && grep -qE '^down_mbit_a +20 +50$' "$tmp/scmp3" \
  && ok "speed-compare: a rerun replaces the earlier run of that mode (named); --all merges them" || { bad "speed-compare latest"; cat "$tmp/scmp2" "$tmp/scmp3"; }

# sites-check.sh: a list checked in parallel (one silent host), speed probes on group S, the --url line for speed-test.sh
printf '# test list\nX https://www.google.com/\nA https://silent.example/\nS https://dl.example/big.bin\nS https://silent.example/big.bin\n' > "$tmp/sites.txt"
rc=$(FAKE_SILENT=silent.example run "$tmp/sc1" "$root/mac/sites-check.sh" --list "$tmp/sites.txt" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -qE '^  X +https://www.google.com/ +ok' "$tmp/sc1" && grep -qE '^  A +https://silent.example/ +FAIL timeout' "$tmp/sc1" \
  && grep -qE '^  S +https://dl.example/big.bin +ok .*Mbit/s' "$tmp/sc1" && grep -q 'reachable: 2 of 4' "$tmp/sc1" \
  && grep -q -- '--url https://dl.example/big.bin' "$tmp/sc1" && ! grep -q -- '--url https://silent.example/big.bin' "$tmp/sc1" \
  && grep -q 'Status:     CHECKED: 2 of 4 reachable' "$tmp/sc1" \
  && ok "sites-check: the list in parallel, a silent host FAIL, the speed probe on S, the --url line for speed-test.sh" || { bad "sites-check (exit $rc)"; cat "$tmp/sc1"; }
printf 'B https://bank.example/\nS https://refused.example/big.bin\nS https://dl.example/big.bin\n' > "$tmp/sites2.txt"
rc=$(FAKE_CERT=bank.example FAKE_REFUSED=refused.example run "$tmp/sc3" "$root/mac/sites-check.sh" --list "$tmp/sites2.txt" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -qE '^  S +https://refused.example/big.bin +ok .*download refused: not usable for a speed test' "$tmp/sc3" && ! grep -q -- '--url https://refused.example' "$tmp/sc3" \
  && grep -q -- '--url https://dl.example/big.bin' "$tmp/sc3" && grep -qE '^  B +https://bank.example/ +FAIL certificate from an authority macOS does not trust' "$tmp/sc3" && ! grep -q 'substituted' "$tmp/sc3" \
  && ok "sites-check v1.1: a refused download (HTTP 403) is not offered for speed-test.sh; an untrusted certificate is named without guessing" || { bad "sites-check refused/cert (exit $rc)"; cat "$tmp/sc3"; }
rc=$(run "$tmp/sc2" "$root/mac/sites-check.sh" --log-dir "$L")
[[ "$rc" == 0 ]] && grep -q 'list: .*mac/sites-default.txt' "$tmp/sc2" && grep -qE '^  S ' "$tmp/sc2" && ok "sites-check: the default list" || { bad "sites-check default (exit $rc)"; tail -5 "$tmp/sc2"; }

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
