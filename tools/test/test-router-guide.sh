#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # "check && ok || bad": ok never fails; stand-in bodies expand when they run
# Test for mac/router-guide.sh with stand-in check scripts (a fake scripts root; no router, no network): --list prints
# all 16 step cards with their five parts; a step whose check passes is counted as passed; a failing check offers
# help (h) and quits (q) with the step named; --from resumes at a step; an unknown step is refused. Answers come on
# standard input (GUIDE_NO_TTY=1). Runs with the bash macOS ships.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
export VPN_SSH_SESSION_DIR="$tmp/sess"   # the session connection folder (lib-ssh-session.sh), not the real /tmp
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
fake="$tmp/repo"; mkdir -p "$fake/mac" "$fake/router"
for s in router-reach run-on-router router-vpn-check router-kit-install; do
  printf '#!/bin/bash\necho "stand-in %s $*"\n[ -n "${FAKE_OUT:-}" ] && printf "%%s\\n" "$FAKE_OUT"\nexit "${FAKE_RC:-0}"\n' "$s" > "$fake/mac/$s.sh"
done
run() { local l="$1" rc=0; shift; GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" "$@" > "$tmp/$l.out" 2>&1 || rc=$?; echo "$rc" > "$tmp/$l.rc"; }
has() { grep -qE -- "$2" "$tmp/$1.out"; }

run list --list < /dev/null
[[ "$(cat "$tmp/list.rc")" -eq 0 ]] && [[ "$(grep -c '^STEP ' "$tmp/list.out")" -eq 16 ]] && for k in PREPARE ACT 'CHECK (the guide runs it after Enter)' EXPECTED 'IF UNEXPECTED'; do [[ "$(grep -c "^  $k:" "$tmp/list.out")" -ge 16 ]] || exit 9; done \
  && ok "--list: 16 step cards, each with prepare, act, check, expected, if unexpected" || { bad "--list"; head -20 "$tmp/list.out"; }
has list 'NEVER UNPLUG' && has list 'LINE TIED TO ANOTHER DEVICE' && has list 'router/podkop-set.sh' && has list 'changed to firefox' && has list 'Settings made before READY are discarded' \
  && ok "--list: the cases met on unit 1 are in the cards" || bad "--list cases"
has list 'CHECK \(the guide runs it after Enter\):' && ok "--list: the cards say the guide runs the checks" || bad "--list check wording"
has list 'ssh-keygen -R 192.168.1.1' && has list 'Configure IPv4: Manually' && ok "--list: flash card names the host key and the manual address" || bad "--list flash cases"
fk="$tmp/repo2"; mkdir -p "$fk/mac" "$fk/router"; cp "$fake"/mac/*.sh "$fk/mac/"
printf '#!/bin/bash\nd=""; while [ $# -gt 0 ]; do [ "$1" = --log-dir ] && d="$2"; shift; done\nprintf "Status: FAILED (host key changed)\\nFix:    ssh-keygen -R 10.77.0.1\\n" > "$d/EVIDENCE-router-x-$$-$RANDOM.txt"\necho "Status:     STANDIN-OUTPUT"\necho "Copy to the router failed."\nexit 5\n' > "$fk/mac/run-on-router.sh"
printf '\nq\n' | { GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from uplink --log-dir "$tmp/l9" --scripts-root "$fk" > "$tmp/r9.out" 2>&1 || true; }
printf '\nr\nq\n' | { GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from uplink --log-dir "$tmp/l10" --scripts-root "$fk" > "$tmp/r10.out" 2>&1 || true; }
[ "$(grep -c 'WHAT THE CHECK FOUND' "$tmp/r10.out")" -eq 2 ] && [ "$(grep -c '^    Status: FAILED (host key changed)' "$tmp/r10.out")" -eq 2 ] && [ "$(grep -c '^    Status:     STANDIN-OUTPUT' "$tmp/r10.out")" -eq 0 ] \
  && ok "a retried check shows only its own attempt's logs, not those of earlier attempts" || { bad "guide log in findings"; sed -n '/WHAT THE CHECK FOUND/,/CHECK FAILED/p' "$tmp/r10.out"; }
grep -q 'WHAT THE CHECK FOUND' "$tmp/r9.out" && grep -q 'Fix:    ssh-keygen -R 10.77.0.1' "$tmp/r9.out" && ok "a failed check shows the cause and fix from its log, without h" || { bad "failed check hint"; tail -n 12 "$tmp/r9.out"; }
printf '\n' | { GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from uplink --log-dir "$tmp/l1" --scripts-root "$fake" > "$tmp/r1.out" 2>&1 || true; }
grep -q 'stand-in run-on-router --router 10.77.0.1 --script router/uplink.sh' "$tmp/r1.out" && grep -qE 'Passed: +uplink' "$tmp/r1.out" \
  && ok "--from uplink: the uplink check ran and the step passed" || { bad "from uplink"; tail -n 15 "$tmp/r1.out"; }
printf '\nh\nq\n' | { FAKE_RC=1 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from uplink --log-dir "$tmp/l2" --scripts-root "$fake" > "$tmp/r2.out" 2>&1 || echo "rc=$?" >> "$tmp/r2.out"; }
grep -q 'CHECK FAILED' "$tmp/r2.out" && grep -q 'Follow the verdict above' "$tmp/r2.out" && grep -q 'QUIT at uplink' "$tmp/r2.out" && grep -q 'rc=1' "$tmp/r2.out" \
  && ok "a failing check: help shown, quit names the step, exit 1" || { bad "failing check"; tail -n 15 "$tmp/r2.out"; }
grep -q '^uplink ' "$tmp/l1/router-guide.state" && ok "progress file records the step" || bad "progress file"
printf '\n' | { GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from tools --log-dir "$tmp/l4" --scripts-root "$fake" > "$tmp/r4.out" 2>&1 || true; }
grep -q 'stand-in run-on-router --router 10.77.0.1 --script router/wan-mac.sh --log-dir .* -- --install' "$tmp/r4.out" && grep -q 'script router/wan-mac.sh --log-dir .* -- --show' "$tmp/r4.out" \
  && grep -qE 'Passed: +tools' "$tmp/r4.out" && ok "--from tools: wan-mac installed, then shown; the step passed" || { bad "tools step"; tail -n 12 "$tmp/r4.out"; }
printf '\n' | { FAKE_RC=1 GUIDE_TICK=0 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from lan --log-dir "$tmp/l5" --scripts-root "$fake" > "$tmp/r5.out" 2>&1 || true; }
grep -q 'set-lan did not change the address (exit 1' "$tmp/r5.out" && ! grep -q 'waiting 60s' "$tmp/r5.out" && grep -qE 'Skipped: +lan' "$tmp/r5.out" \
  && ok "lan step: set-lan refused -> said so, no 60-second wait, step skipped" || { bad "lan refused"; tail -n 15 "$tmp/r5.out"; }
printf '\n' | { FAKE_OUT="Status:     ALREADY SET: the LAN address is 10.77.0.1
  root password: set" GUIDE_TICK=0 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from lan --log-dir "$tmp/l6" --scripts-root "$fake" > "$tmp/r6.out" 2>&1 || true; }
grep -q 'Already at 10.77.0.1: no reboot' "$tmp/r6.out" && ! grep -q 'waiting 60s' "$tmp/r6.out" && grep -qE 'Passed: +lan' "$tmp/r6.out" \
  && ok "lan step: already set -> no reboot wait; checked at the new address and passed" || { bad "lan already set"; tail -n 15 "$tmp/r6.out"; }
printf '\nnot-an-ip\n203.0.113.7\n' | { GUIDE_TICK=0 GUIDE_NO_TTY=1 /bin/bash "$root/mac/router-guide.sh" --from verify --log-dir "$tmp/l8" --scripts-root "$fake" > "$tmp/r8.out" 2>&1 || true; }
grep -q "'not-an-ip' is not an IPv4 address" "$tmp/r8.out" && grep -q 'router-vpn-check --server-ip 203.0.113.7' "$tmp/r8.out" \
  && ok "a typed server address is checked: a wrong one asked again, the right one used" || { bad "ask_value ip"; tail -n 12 "$tmp/r8.out"; }
# the shared SSH connection (L77), podkop-set, the refused password, steps mode and final: a scripted stand-in
# run-on-router (answers by script and options, marks the connection it would open), a stand-in ssh that records
fs="$tmp/repo3"; mkdir -p "$fs/mac" "$fs/router" "$tmp/bin"; cp "$fake"/mac/*.sh "$fs/mac/"
cat > "$tmp/bin/ssh" <<EOF
#!/bin/bash
echo "ssh \$*" >> "$tmp/ssh.calls"
EOF
cat > "$fs/mac/run-on-router.sh" <<'EOF'
#!/bin/bash
echo "stand-in run-on-router $* control=${VPN_SSH_CONTROL_DIR:-none}"
all="$*"; r=""; sc=""; d=""
while [ $# -gt 0 ]; do case "$1" in --router) r="$2" ;; --script) sc="$2" ;; --log-dir) d="$2" ;; esac; shift; done
[ -n "${VPN_SSH_CONTROL_DIR:-}" ] && [ -n "$r" ] && : > "$VPN_SSH_CONTROL_DIR/$r"
st="$FAKE_STATE"; mkdir -p "$st"
if [ -n "${FAKE_REFUSE_ONCE:-}" ] && [ ! -f "$st/refused" ]; then
  touch "$st/refused"; printf 'Status: FAILED (password refused)\n' > "$d/EVIDENCE-router-x-$RANDOM.txt"; echo "Copy to the router failed."; exit 4
fi
case "$sc $all" in
  *mode-switch.sh*--vpn-on*) echo "${all##*--vpn-on }" > "$st/vpnon"; echo "Status: INSTALLED: VPN on at position ${all##*--vpn-on }" ;;
  *mode-switch.sh*--install*) touch "$st/learning"; echo "Status: INSTALLED (learning)" ;;
  *mode-switch.sh*--show*) if [ -f "$st/vpnon" ]; then printf 'VPN on at position: %s\r\n' "$(cat "$st/vpnon")"
    else echo "VPN on at position: -"; [ -f "$st/learning" ] && printf 'Last position reported: released\r\n'; fi ;;
  *podkop-check.sh*) echo "  NOTE: the VPN is paused by the MODE switch since 2026-12-08T10:00" ;;
  *state.sh*) echo "  root password: set" ;;
esac
exit 0
EOF
cat > "$fs/mac/router-vpn-check.sh" <<'EOF'
#!/bin/bash
echo "stand-in router-vpn-check $*"
case "$*" in *--repeat*) printf '%s\n' "${FAKE_ROUNDS:-NOT THROUGH,THROUGH THE SERVER}" | tr ',' '\n' | awk '{print "ROUND " NR ": " $0}'; exit 0 ;; esac
n=$(( $(cat "$FAKE_STATE/vc" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FAKE_STATE/vc"
if [ "$n" -eq 1 ] && [ -n "${FAKE_VC_FIRST_NOT:-}" ]; then echo "  NOT THROUGH: websites see 192.0.2.50"; exit 1; fi
echo "  THROUGH THE SERVER"; exit 0
EOF
for s in speed-test speed-compare; do printf '#!/bin/bash\necho "stand-in %s $*"\n' "$s" > "$fs/mac/$s.sh"; done
chmod +x "$tmp/bin/ssh"
g3() { local l="$1"; shift; : > "$tmp/ssh.calls"; GUIDE_TICK=0 GUIDE_NO_TTY=1 FAKE_STATE="$tmp/st-$l" PATH="$tmp/bin:$PATH" /bin/bash "$root/mac/router-guide.sh" --log-dir "$tmp/l-$l" --scripts-root "$fs" --server-ip 203.0.113.7 "$@" > "$tmp/$l.out" 2>&1 || true; cp "$tmp/ssh.calls" "$tmp/$l.ssh"; }
printf '\n' | g3 g1 --from tools
ctl=$(sed -n 's/.*control=\(\/tmp\/rg-ssh\.[A-Za-z0-9]*\).*/\1/p' "$tmp/g1.out" | head -n 1)
[[ -n "$ctl" ]] && [[ "$(grep -c "control=$ctl" "$tmp/g1.out")" -eq 2 ]] && grep -q "ControlPath=$ctl/10.77.0.1 -O exit root@10.77.0.1" "$tmp/g1.ssh" && [[ ! -e "$ctl" ]] \
  && ok "shared connection: every tool gets the guide's control folder; the guide closes the connection (ssh -O exit) and removes the folder at the end" || { bad "shared connection"; cat "$tmp/g1.ssh"; tail -n 12 "$tmp/g1.out"; }
printf '\n' | g3 g2 --from podkop
grep -q 'stand-in run-on-router --router 10.77.0.1 --script router/podkop-set.sh --log-dir .* --secret Vision link (port 443) control=/tmp/rg-ssh' "$tmp/g2.out" && grep -qE 'Passed: +podkop' "$tmp/g2.out" \
  && ok "podkop step: router/podkop-set.sh with the link asked hidden (--secret), through the shared connection" || { bad "podkop step"; tail -n 12 "$tmp/g2.out"; }
printf '\n' | FAKE_REFUSE_ONCE=1 g3 g3 --from uplink
grep -q 'The root password was refused: type the current one' "$tmp/g3.out" && [[ "$(grep -c 'script router/uplink.sh' "$tmp/g3.out")" -eq 2 ]] && grep -qE 'Passed: +uplink' "$tmp/g3.out" && ! grep -q 'CHECK FAILED' "$tmp/g3.out" \
  && ok "a refused root password: said plainly, the check retried at once (no r needed), then passed" || { bad "refused password"; tail -n 15 "$tmp/g3.out"; }
printf 'y\ndot side\nn\nn\n\ns\n' | g3 g4 --from mode
grep -q 'script router/mode-switch.sh .*-- --install control' "$tmp/g4.out" && grep -q 'VPN on = dot side, reported as released' "$tmp/g4.out" \
  && grep -q 'mode-switch.sh .*-- --install --vpn-on released' "$tmp/g4.out" && grep -q 'router-vpn-check --server-ip 203.0.113.7 --label MODE --repeat --bytes 0' "$tmp/g4.out" \
  && grep -qE 'Passed: +mode' "$tmp/g4.out" && grep -qE 'Skipped: +final wifi160 backup' "$tmp/g4.out" \
  && grep -q 'VPN on = dot side, reported as released' "$(find "$tmp/l-g4" -name 'EVIDENCE-router-guide-*' | head -n 1)" \
  && ok "mode step taken: learnt, the reported word read by the guide and set, proven in timed rounds (NOT THROUGH, then THROUGH); the sides in the log" || { bad "mode taken"; tail -n 30 "$tmp/g4.out"; }
mkdir -p "$tmp/st-g5"; echo pressed > "$tmp/st-g5/vpnon"
printf 'y\nn\nn\n\ns\n' | g3 g5 --from mode
grep -q 'Already set up: VPN on at position pressed. Nothing changed' "$tmp/g5.out" && ! grep -q -- '--vpn-on' "$tmp/g5.out" && grep -qE 'Passed: +mode' "$tmp/g5.out" \
  && ok "mode step again: already set up, nothing installed" || { bad "mode again"; tail -n 15 "$tmp/g5.out"; }
printf 'n\nn\nn\n\ns\n' | g3 g6 --from mode
grep -qE 'Skipped: +mode final wifi160 backup' "$tmp/g6.out" && ! grep -q 'stand-in run-on-router.*mode-switch' "$tmp/g6.out" && ok "mode, final and wifi160 skipped (n, Enter): nothing run" || { bad "mode/final skipped"; tail -n 12 "$tmp/g6.out"; }
printf 'y\ny\nTravel Net\n\ns\n' | g3 g7 --from final
grep -q "\-tt .*ControlPath=/tmp/rg-ssh.*root@10.77.0.1 passwd" "$tmp/g7.ssh" && grep -q 'ControlPath=/tmp/rg-ssh[^ ]*/10.77.0.1 -O exit' "$tmp/g7.ssh" \
  && grep -q 'script router/state.sh' "$tmp/g7.out" && grep -q 'script router/wifi.sh .*--secret New Wi-Fi key for Travel Net -- --apply --country RU --ssid Travel Net' "$tmp/g7.out" \
  && grep -qE 'Passed: +final' "$tmp/g7.out" && grep -q 'join "Travel Net" with the new key' "$tmp/g7.out" \
  && ok "final step: passwd over the shared connection, a fresh connection checks the new one; Wi-Fi name and key through wifi.sh --ssid" || { bad "final taken"; cat "$tmp/g7.ssh"; tail -n 20 "$tmp/g7.out"; }
printf 'y\ndot side\nq\n' | FAKE_ROUNDS="THROUGH THE SERVER,THROUGH THE SERVER" g3 g4b --from mode
grep -q 'No round was NOT THROUGH' "$tmp/g4b.out" && grep -q 'QUIT at mode' "$tmp/g4b.out" && ok "mode step: rounds without a pause are not a proof (check failed)" || { bad "mode no pause"; tail -n 10 "$tmp/g4b.out"; }
printf 'y\n\n\n\n\ny\ns\n' | g3 g9 --from wifi160
grep -q 'stand-in speed-test --label work-wifi-80' "$tmp/g9.out" && grep -q 'script router/wifi.sh --log-dir .* -- --set-width 160' "$tmp/g9.out" && ! grep -q -- '--secret' "$tmp/g9.out" \
  && grep -q 'stand-in speed-test --label work-wifi-160' "$tmp/g9.out" && grep -q 'stand-in speed-compare --from .*wifi-width' "$tmp/g9.out" && ! grep -q 'stand-in run-on-router.*--set-width 80' "$tmp/g9.out" \
  && grep -qE 'Passed: +wifi160\(160\)' "$tmp/g9.out" && ok "wifi160 taken and kept: measured at 80, set to 160, measured again, compared, kept" || { bad "wifi160 kept"; tail -n 25 "$tmp/g9.out"; }
printf 'y\nHome5\n\n\n\nn\n\ns\n' | g3 g10 --from wifi160
grep -q -- '-- --set-width 160' "$tmp/g10.out" && grep -q -- '-- --set-width 80' "$tmp/g10.out" && grep -qE 'Passed: +wifi160\(80\)' "$tmp/g10.out" \
  && ok "wifi160 taken and reverted: back to 80 MHz with --set-width (no key asked)" || { bad "wifi160 reverted"; tail -n 15 "$tmp/g10.out"; }
printf '\ns\n' | g3 g11 --from wifi160
grep -qE 'Skipped: +wifi160 backup' "$tmp/g11.out" && ! grep -q 'stand-in speed-test' "$tmp/g11.out" && ok "wifi160: Enter skips it, nothing measured or changed" || { bad "wifi160 skipped"; tail -n 10 "$tmp/g11.out"; }
# Ctrl+C while a step waits: the connection is closed and the folder removed too (job control on, so the guide gets
# SIGINT as from a terminal)
mkfifo "$tmp/in8"; : > "$tmp/ssh.calls"
set -m
GUIDE_TICK=0 GUIDE_NO_TTY=1 FAKE_STATE="$tmp/st-g8" PATH="$tmp/bin:$PATH" /bin/bash "$root/mac/router-guide.sh" --log-dir "$tmp/l-g8" --scripts-root "$fs" --from uplink < "$tmp/in8" > "$tmp/g8.out" 2>&1 &
gp=$!
set +m
exec 7> "$tmp/in8"; echo >&7
for _ in $(seq 1 50); do [[ "$(grep -c 'Enter when done' "$tmp/g8.out")" -ge 2 ]] && break; sleep 0.2; done
kill -INT "$gp" 2>/dev/null || true; wait "$gp" 2>/dev/null || true; exec 7>&-
ctl8=$(sed -n 's/.*control=\(\/tmp\/rg-ssh\.[A-Za-z0-9]*\).*/\1/p' "$tmp/g8.out" | head -n 1)
[[ -n "$ctl8" ]] && grep -q "ControlPath=$ctl8/10.77.0.1 -O exit" "$tmp/ssh.calls" && [[ ! -e "$ctl8" ]] && grep -q 'INCOMPLETE (interrupted)' "$tmp/g8.out" \
  && ok "Ctrl+C at a step: the connection closed (ssh -O exit), the folder removed, the log ends INCOMPLETE" || { bad "Ctrl+C"; cat "$tmp/ssh.calls"; tail -n 8 "$tmp/g8.out"; }
run badfrom --from nonsense --log-dir "$tmp/l3" < /dev/null
[[ "$(cat "$tmp/badfrom.rc")" -eq 2 ]] && ok "--from with an unknown step: exit 2" || bad "bad --from"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
