#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stand-in bodies expand when they run
# Test for mac/speed-series.sh with stand-in scripts and a stub ssh (no router, no network): --list prints all 8 mode
# cards with PREPARE and EXPECTED; one mode runs the speed test with its label; beryl-nopodkop stops and starts Podkop
# over the one shared connection; the root password is asked once, handed to ssh only through the askpass helper,
# never shown or logged, and the connection is re-opened by itself when a network reload on BERYL cuts it; a refused
# password is asked again; repeater: status, repair, then a join with the name asked on the screen and the Wi-Fi
# password piped to BERYL (never shown); an offline uplink skips the speed test; an unknown mode is refused.
# Answers on standard input.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
export VPN_SSH_SESSION_DIR="$tmp/sess"   # the session connection folder (lib-ssh-session.sh), not the real /tmp
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
fake="$tmp/repo"; mkdir -p "$fake/mac" "$fake/router" "$tmp/bin"
for s in speed-test speed-compare run-on-router; do printf '#!/bin/bash\necho "stand-in %s $*"\n' "$s" > "$fake/mac/$s.sh"; done
echo '[ -n "${FAKE_INTERRUPT:-}" ] && { kill -INT $PPID; sleep 1; }; exit 0' >> "$fake/mac/speed-test.sh"
for s in perf uplink wan-mac podkop-check join-wifi; do echo "# $s" > "$fake/router/$s.sh"; done
cat > "$tmp/bin/ssh" <<'STUB'
#!/bin/bash
T="$STUB_T"; a="$*"
echo "ssh $a" >> "$T/ssh.calls"
case "$a" in
  *"-O check"*) [ -e "$T/master" ]; exit ;;
  *"-O exit"*) rm -f "$T/master"; exit 0 ;;
  *ControlMaster=yes*)
    if [ "${SSH_ASKPASS_REQUIRE:-}" = force ]; then got=$("$SSH_ASKPASS"); echo "$got" >> "$T/askpass.got"
      [ "$got" = "${FAKE_RPW:-rootpw}" ] || { echo "root@10.77.0.1: Permission denied (password)." >&2; exit 255; }; fi
    echo master >> "$T/masters"; touch "$T/master"; exit 0 ;;
esac
[ -e "$T/master" ] || { echo "Control socket connect: No such file" >&2; exit 255; }
case "$a" in
  *"cat > /tmp/.wwan-key"*) cat > "$T/key.got" ;;
  *"cat > /tmp/"*) cat > /dev/null ;;
  *"trap '' HUP"*) case "$a" in *--forget*) rm -f "$T/master" ;; esac ;;   # the network reload cuts the connection
  *"grep -q '^==== END ===='"*) : ;;
  *"cat /tmp/forget.out"*) echo "Status:     FORGOTTEN" ;;
  *"cat /tmp/repair.out"*) echo "Status:     REPAIRED, NOT ONLINE" ;;
  *"cat /tmp/join.out"*) if [ "${FAKE_JOIN:-}" = fail ]; then echo "Status:     JOINED, NOT ONLINE"; else echo "Status:     JOINED AND ONLINE"; fi ;;
  *"join-wifi.sh --status"*) echo "  client entry wifinet2: network \"Other\""
    if [ "${FAKE_STATUS:-}" = online2 ]; then echo "Status:     ONLINE through the Wi-Fi uplink, but 2 client entries: --repair keeps one (L64)"; exit 0; fi
    echo "Status:     NOT ONLINE: 2 client entries"; exit 1 ;;
  *"cat /tmp/wanmac.out"*) echo "Status:     SET" ;;
  *"wan-mac.sh --show"*) echo "Status:     SHOWN" ;;
  *"join-wifi.sh --scan"*) echo "  My Net   channel 6   signal -40 dBm"; echo "Status:     SCANNED" ;;
  *uplink.sh*) if [ -e "$T/offline-once" ]; then rm -f "$T/offline-once"; echo "Status:     NO INTERNET"; else echo "Status:     ONLINE"; fi ;;
  *podkop-check*) echo "Status:     ALL PASSED" ;;
  *perf.sh*) echo "perf ran" ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/ssh"
run() { local l="$1" rc=0; shift; rm -f "$tmp/master" "$tmp/masters" "$tmp/askpass.got" "$tmp/ssh.calls" "$tmp/key.got"
  STUB_T="$tmp" SPEED_SERIES_NAP=0 GUIDE_NO_TTY=1 PATH="$tmp/bin:$PATH" /bin/bash "$root/mac/speed-series.sh" "$@" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }
nmasters() { grep -c . "$tmp/masters" 2>/dev/null || echo 0; }
leaks() { grep -rqE -- "$1" "$tmp/$2.out" "$3" 2>/dev/null; }   # PATTERN LABEL LOGDIR: a secret in the output or a log

run list --list < /dev/null
[[ "$(cat "$tmp/list.rc")" -eq 0 ]] && [[ "$(grep -c '^MODE ' "$tmp/list.out")" -eq 8 ]] && [[ "$(grep -c 'EXPECTED:' "$tmp/list.out")" -eq 8 ]] && grep -q "blue WAN socket" "$tmp/list.out" \
  && ok "--list: 8 mode cards with prepare and expected, cables named" || { bad "--list"; head -20 "$tmp/list.out"; }
printf '\n' | run one --only tplink-wifi --log-dir "$tmp/l1" --scripts-root "$fake"
grep -q 'stand-in speed-test --label tplink-wifi --runs 3' "$tmp/one.out" && grep -q 'Measured: tplink-wifi' "$tmp/one.out" && grep -q 'stand-in speed-compare' "$tmp/one.out" \
  && ok "--only tplink-wifi: measured with its label, then the comparison" || { bad "only tplink-wifi"; tail -n 12 "$tmp/one.out"; }
printf '\nrootpw\n' | run np --only beryl-nopodkop --log-dir "$tmp/l2" --scripts-root "$fake"
grep -q 'ControlMaster=yes' "$tmp/ssh.calls" && grep -q 'podkop stop' "$tmp/ssh.calls" && grep -q 'podkop start' "$tmp/ssh.calls" && grep -q 'perf.sh --sample 30' "$tmp/ssh.calls" \
  && grep -q 'stand-in speed-test --label beryl-nopodkop' "$tmp/np.out" && ok "beryl-nopodkop: one shared connection, Podkop stopped and started, router measured" || { bad "beryl-nopodkop"; cat "$tmp/ssh.calls"; tail -n 12 "$tmp/np.out"; }
printf '\nrootpw\n' | run lan --only beryl-lan --log-dir "$tmp/l4" --scripts-root "$fake"
[[ "$(nmasters)" -eq 2 ]] && [[ "$(grep -c "root password" "$tmp/lan.out")" -eq 1 ]] && [[ "$(sort -u "$tmp/askpass.got")" == rootpw ]] \
  && grep -q 'stand-in speed-test --label beryl-lan' "$tmp/lan.out" && grep -q 'Measured: beryl-lan' "$tmp/lan.out" \
  && ok "beryl-lan: the uplink removed detached; the cut connection re-opened with the password from memory (asked once)" || { bad "beryl-lan reconnect"; cat "$tmp/masters" 2>/dev/null; tail -n 20 "$tmp/lan.out"; }
! leaks rootpw lan "$tmp/l4" && ok "the root password appears in no output or log" || bad "root password leaked"
printf '\nwrong\ngood\n' | FAKE_RPW=good run rp --only beryl-work --log-dir "$tmp/l5" --scripts-root "$fake"
grep -q 'refused the password (try 1 of 3)' "$tmp/rp.out" && [[ "$(nmasters)" -eq 1 ]] && grep -q 'Measured: beryl-work' "$tmp/rp.out" \
  && ok "a refused root password is asked again, then the series goes on" || { bad "refused password"; tail -n 15 "$tmp/rp.out"; }
printf '\nrootpw\nMy Net\nwifipw9\n' | run rep --only repeater --log-dir "$tmp/l6" --scripts-root "$fake"
grep -q 'join-wifi.sh --repair' "$tmp/ssh.calls" && grep -q "join-wifi.sh --join --ssid 'My Net' --key-file /tmp/.wwan-key" "$tmp/ssh.calls" \
  && [[ "$(cat "$tmp/key.got" 2>/dev/null)" == wifipw9 ]] && grep -q "Wi-Fi name, exactly as listed above" "$tmp/rep.out" && grep -q 'stand-in speed-test --label repeater' "$tmp/rep.out" \
  && ok "repeater: status, repair, then the join: name asked on the screen, Wi-Fi password piped to BERYL" || { bad "repeater"; cat "$tmp/ssh.calls"; tail -n 20 "$tmp/rep.out"; }
! leaks 'wifipw9|rootpw' rep "$tmp/l6" && ok "repeater: neither password appears in any output or log" || bad "repeater password leaked"
printf '\nrootpw\nMy Net\nwifipw9\n' | FAKE_JOIN=fail run rep2 --only repeater --log-dir "$tmp/l7" --scripts-root "$fake"
grep -q 'not online' "$tmp/rep2.out" && ! grep -q 'stand-in speed-test' "$tmp/rep2.out" && grep -q 'repeater(offline)' "$tmp/rep2.out" \
  && ok "repeater: an uplink still offline skips the speed test and says so" || { bad "repeater offline"; tail -n 12 "$tmp/rep2.out"; }
printf '\nrootpw\n' | FAKE_STATUS=online2 run rep3 --only repeater --log-dir "$tmp/l8" --scripts-root "$fake"
grep -q 'join-wifi.sh --repair' "$tmp/ssh.calls" \
  && ok "repeater: online but with two client entries is repaired too (L64)" || { bad "repeater online2 not repaired"; cat "$tmp/ssh.calls"; tail -n 12 "$tmp/rep3.out"; }
printf '\nzz:11\n94-83-C4-AA-BB-CC\n\nrootpw\n' | run prov --only beryl-provider --log-dir "$tmp/l9" --scripts-root "$fake"
calls() { grep -v 'cat /tmp' "$tmp/ssh.calls" | awk '/join-wifi.sh --forget/ {print "forget"} /wan-mac.sh --set/ {print "clone"} /uplink.sh --iface wan/ {print "uplink"} /wan-mac.sh --restore/ {print "restore"}' | uniq | tr '\n' ' '; }
[[ "$(grep -c 'not a MAC address' "$tmp/prov.out")" -eq 2 ]] && grep -q 'wan-mac.sh --set 94:83:c4:aa:bb:cc' "$tmp/ssh.calls" \
  && ok "beryl-provider: an empty or malformed MAC is asked again; dashes and capitals accepted" || { bad "provider MAC"; grep wan-mac "$tmp/ssh.calls"; tail -n 15 "$tmp/prov.out"; }
[[ "$(calls)" == "forget clone uplink restore " ]] && grep -q 'stand-in speed-test --label beryl-provider' "$tmp/prov.out" \
  && grep -qE '^  \[[0-9:]{8}\] borrowing' "$tmp/prov.out" && grep -qE '^  \[[0-9:]{8}\] checking' "$tmp/prov.out" && grep -qE '^  \[[0-9:]{8}\] giving BERYL its own MAC address back' "$tmp/prov.out" \
  && ok "beryl-provider: each step on the screen; Wi-Fi uplink removed, MAC borrowed, the cable checked, measured, MAC restored" || { bad "provider steps ($(calls))"; tail -n 20 "$tmp/prov.out"; }
touch "$tmp/offline-once"   # the line check fails once: no speed test, the MAC still restored
printf '\n94:83:c4:aa:bb:cc\n\nrootpw\n' | run prov2 --only beryl-provider --log-dir "$tmp/l10" --scripts-root "$fake"
grep -q 'not online on the provider' "$tmp/prov2.out" && ! grep -q 'stand-in speed-test' "$tmp/prov2.out" && [[ "$(calls)" == "forget clone uplink restore " ]] \
  && ok "beryl-provider: offline on the line: no speed test, own MAC restored" || { bad "provider offline ($(calls))"; tail -n 12 "$tmp/prov2.out"; }
printf '\n94:83:c4:aa:bb:cc\n\nrootpw\n' | FAKE_INTERRUPT=1 run prov3 --only beryl-provider --log-dir "$tmp/l11" --scripts-root "$fake"
grep -q 'wan-mac.sh --restore ) > /tmp/wanmac.out' "$tmp/ssh.calls" && grep -q "own MAC address is being restored" "$tmp/prov3.out" && grep -q 'INCOMPLETE (interrupted)' "$tmp/prov3.out" \
  && ok "beryl-provider: Ctrl+C while the MAC is borrowed starts the restore and says so" || { bad "provider interrupt"; tail -n 12 "$tmp/prov3.out"; tail -n 5 "$tmp/ssh.calls"; }
run bad --only nonsense --log-dir "$tmp/l3" < /dev/null
[[ "$(cat "$tmp/bad.rc")" -eq 2 ]] && ok "an unknown mode is refused" || bad "bad mode"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
