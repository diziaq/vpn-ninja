#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329,SC2001,SC2016  # parameters from lib/params.sh; steps are called as st_$cur; sed indents help; the ps check runs in its own sh
# router-guide.sh v1.3 - a guided router setup: GL-MT3000 -> OpenWrt -> Podkop -> verified, one step at a time.
#
# Every step shows PREPARE (what must be true first), ACT (what you do, or what the guide runs), CHECK (the committed
# script that measures it), EXPECTED and IF UNEXPECTED (built from every case met while setting up unit 1, 2026-12-05/06:
# the Router setup tab's problems table). The guide runs the checks itself and reads their verdicts; on a failure:
# r = check again, h = what to do, s = skip (noted), q = quit. Progress is kept in <log-dir>/router-guide.state:
# --from STEP resumes. --list prints every step card and runs nothing (a printable checklist).
# Needs no internet (the server's address and the kit come as parameters). Writes its own log plus each check's log.
#
# v1.3: step lan acts on set-lan's result (refused: back to step ready; already set: no wait; the router already at
#       the new address: checked there); typed values are checked before use (a folder, an IPv4 address); the cards say
#       how often and in which order passwords are asked.
# v1.1: the Wi-Fi key is asked on the computer (run-on-router.sh --secret): the router echoed it into the log (L63).
# Usage:  bash mac/router-guide.sh [--list] [--from STEP] [--server-ip IP] [--kit DIR] [--country RU] [--log-dir DIR]
#         (VPN_LOG_DIR, VPN_KIT supply --log-dir and --kit: source .private/work/paths.env)
# Steps:  mac flash ready password lan uplink wifi kit podkop verify resilience tools backup
# Time: about 45 minutes with a fresh unit, most of it waiting for the router.
# Works with the bash macOS ships (3.2).
# Exit: 0 every step passed or was skipped on purpose, 1 quit at a failed step, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
STEPS="mac flash ready password lan uplink wifi kit podkop verify resilience tools backup"
p_def list    --list      bool -  -           "print every step card, run nothing"
p_def from    --from      opt  text -         "start at this step (mac flash ready password lan uplink wifi kit podkop verify resilience tools backup)"
p_def server  --server-ip opt  ip   -         "the server the router uses (asked at the verify step if missing)"
p_def kit     --kit       opt  dir  -         "the offline router kit folder (asked at the kit step if missing)"
p_def country --country   opt  text RU        "Wi-Fi country, two letters (GE Georgia, RU Russia)"
p_def old     --router-old opt ip   192.168.1.1 "the router's address after a fresh flash"
p_def router  --router    opt  ip   10.77.0.1 "the router's own address (step lan)"
p_def out_dir --log-dir   opt  logdir -       "folder for the logs and the progress file"
p_def sroot   --scripts-root opt dir "$root"  "where the repository's scripts are (tests only)"
p_parse "$@"
[ "$list" -eq 1 ] || p_kind --log-dir req
P_SUMMARY_QUIET=1
p_complete
if [ -n "$from" ]; then case " $STEPS " in *" $from "*) ;; *) echo "error: --from '$from' is not one of: $STEPS" >&2; exit 2 ;; esac; fi
S="$sroot"
tty_in() { if [ -t 0 ]; then read -r "$1"; elif [ -r /dev/tty ] && [ -z "${GUIDE_NO_TTY:-}" ]; then read -r "$1" < /dev/tty; else read -r "$1" || eval "$1=q"; fi; }
hr() { printf '\n============================================================================\n'; }
card() {   # STEP TITLE / then lines on stdin: P: A: C: E: U: prefixes
  local id="$1" title="$2" line
  hr; echo "STEP $id: $title"
  while IFS= read -r line; do
    case "$line" in
      P:*) echo "  PREPARE:       ${line#P: }" ;;  A:*) echo "  ACT:           ${line#A: }" ;;
      C:*) echo "  CHECK:         ${line#C: }" ;;  E:*) echo "  EXPECTED:      ${line#E: }" ;;
      U:*) echo "  IF UNEXPECTED: ${line#U: }" ;;  *) echo "                 ${line#"${line%%[! ]*}"}" ;;
    esac
  done
}
pause() { printf '  -> Enter when done (s = skip this step, q = quit): '; local a; tty_in a; case "$a" in q|Q) finish "QUIT at $cur" 1 ;; s|S) return 1 ;; esac; return 0; }
confirm() { printf '  -> %s [y = yes, n = no]: ' "$1"; local a; tty_in a; [ "$a" = y ] || [ "$a" = Y ]; }
countdown() { local n="$1" why="$2"; printf '  waiting %ss (%s)' "$n" "$why"; while [ "$n" -gt 0 ]; do sleep "${GUIDE_TICK:-5}"; n=$((n - 5)); printf '.'; done; echo; }   # tests: GUIDE_TICK=0
passed=""; skipped=""
mark() { echo "$1" >> "$out_dir/router-guide.state"; }
finish() { echo; echo "Passed: ${passed:-none}"; [ -n "$skipped" ] && echo "Skipped: $skipped"; f_end "$1" "$2"; }
valid_value() {   # KIND VALUE: dir (an existing folder) or ip (a dotted IPv4 address)
  case "$1" in
    dir) [ -d "$2" ] ;;
    ip) [[ "$2" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] ;;
    *) return 0 ;;
  esac
}
ask_value() {   # VAR QUESTION [KIND]: asked until given (and valid for KIND); a given but invalid value is asked again
  local var="$1" q="$2" kind="${3:-}" v
  while [ -z "${!var}" ] || ! valid_value "$kind" "${!var}"; do
    [ -n "${!var}" ] && echo "  '${!var}' is not $( [ "$kind" = dir ] && echo 'an existing folder' || echo 'an IPv4 address like 203.0.113.7'); again:"
    printf '  %s: ' "$q"; tty_in v; [ "$v" = q ] && finish "QUIT at $cur" 1; printf -v "$var" '%s' "$v"
  done
}
# run a check; on failure: r retry, h help, s skip, q quit. $1 = help text, rest = command
checked() {
  local help="$1" a rc; shift
  while :; do
    rc=0; "$@" || rc=$?
    [ "$rc" -eq 0 ] && return 0
    printf '\n  CHECK FAILED (exit %s). r = check again, h = what to do, s = skip, q = quit: ' "$rc"; tty_in a
    case "$a" in
      h|H) echo; echo "$help" | sed 's/^/    /'; echo ;;
      s|S) skipped="$skipped $cur"; return 1 ;;
      q|Q) finish "QUIT at $cur (check failed)" 1 ;;
    esac
  done
}
reach() { bash "$S/mac/router-reach.sh" --router "$1" --log-dir "$out_dir"; }
onrouter() { local ip="$1" sc="$2"; shift 2; bash "$S/mac/run-on-router.sh" --router "$ip" --script "$sc" --log-dir "$out_dir" -- "$@"; }
state_has() { local ip="$1" pat="$2"; onrouter "$ip" router/state.sh > "$out_dir/.state.out" 2>&1; cat "$out_dir/.state.out"; grep -qE "$pat" "$out_dir/.state.out"; }

st_mac() { card mac "the computer, before touching the router" <<'EOF'
P: v2rayN QUIT (menu bar icon -> Quit, icon gone), no Terminal sing-box: a VPN tunnel swallows connections to the router.
P: Wi-Fi first in System Settings -> Network -> ... -> Set Service Order (keeps the computer's internet), or Wi-Fi off.
P: network cable: the computer's adapter <-> the router's LAN socket (the one NOT marked WAN). Router powered.
A: nothing.
C: no VPN client process runs on the computer.
E: "no VPN client".
U: quit the client named; a leftover root process: sudo kill <pid> (bash mac/clean-state.sh names it).
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped mac"; return 0; }
  checked "Quit v2rayN (menu bar icon -> Quit) and any Terminal sing-box (Ctrl+C); then r." \
    sh -c 'c=$(ps -axo comm= | grep -iE "(^|/)(xray|sing-box|v2rayn|mihomo)$"); if [ -n "$c" ]; then echo "  VPN client still running: $c"; exit 1; fi; echo "  no VPN client: good"' && passed="$passed mac"; }

st_flash() { card flash "OpenWrt on the router (skip when it already runs OpenWrt 25.12.6)" <<'EOF'
P: the image in the kit's folder: .private/work/downloads/router-kit/openwrt-25.12.6-...-squashfs-sysupgrade.bin, checksum
   c2965b9d49d2ff42bf00c4f04ef73eaae904f553c68af47332fec702b30bf6f4 (shasum -a 256 <file>); never flash another.
A: stock page http://192.168.8.1 -> set the admin password if asked -> SYSTEM -> Upgrade -> Local Upgrade -> the .bin,
   untick "Keep Settings", confirm. NEVER UNPLUG THE ROUTER'S POWER for 5 minutes. Refused or failed: recovery mode
   (Router setup tab, 1b). Then replug the network cable at the computer's adapter.
C: router-reach.sh at 192.168.1.1, then router/state.sh: the system line.
E: REACHABLE; "OpenWrt 25.12.6 ... on GL.iNet GL-MT3000".
U: NO ADDRESS / self-assigned: cable in LAN? set the adapter by hand to 192.168.1.2 (router 192.168.1.1) and check again.
   NOT ANSWERING: wait 1 minute (never the power); nothing at all: recovery mode (1b). VIA A TUNNEL: quit the VPN client.
   ssh "host key changed": ssh-keygen -R 192.168.1.1. "Connection closed": a cable came loose, or a VPN client.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped flash"; return 0; }
  checked "Run the lines the check printed under Verdict. Self-assigned: adapter by hand 192.168.1.2 / 255.255.255.0 / router 192.168.1.1." \
    reach "$old" && checked "Not OpenWrt 25.12.6 on a GL-MT3000: flash again from the kit's image (recovery mode, 1b)." \
    state_has "$old" 'OpenWrt 25\.12\.6.*GL-MT3000' && passed="$passed flash"; }

st_ready() { card ready "the router keeps settings (wait for it after a flash)" <<'EOF'
P: the router reachable at 192.168.1.1 (step flash).
A: nothing; a fresh flash finishes its first start in about 2 minutes. NEVER UNPLUG ITS POWER meanwhile.
C: router/state.sh: the settings storage is marked ready.
E: Status: READY.
U: NOT READY: wait 2 minutes, check again. Settings made before READY are discarded at the next start (unit 1: the
   password, the address and the host key were lost). "ended uncleanly": the power was cut; just wait for READY.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped ready"; return 0; }
  checked "Wait 2 minutes, then r. Never unplug the router's power." state_has "$old" 'Status: +READY' && passed="$passed ready"; }

st_password() { card password "the root password" <<'EOF'
P: a new password in the password manager.
A: in another Terminal window: ssh root@192.168.1.1, then passwd (nothing shows while typing), then exit.
C: router/state.sh: "root password: set".
E: root password: set.
U: "Passwords do not match": run passwd again. The check asks the password: that is right.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped password"; return 0; }
  checked "ssh root@$old, passwd, exit; then r." state_has "$old" 'root password: set' && passed="$passed password"; }

st_lan() { card lan "the router's own address range ($router)" <<'EOF'
P: step ready passed (READY), so the change survives.
A: the guide runs router/set-lan.sh: type the root password, then yes; the router reboots. NEVER TOUCH ITS POWER.
   Then (the guide waits 60 seconds) unplug and plug back the network cable at the computer's adapter.
C: router-reach.sh at the new address, then router/state.sh there.
E: REACHABLE; "root password: set" (the settings survived the reboot; ssh at the new address asks the password).
U: NO ADDRESS: Renew DHCP Lease (System Settings -> Network -> the adapter -> Details); still not: adapter by hand
   10.77.0.2 / 255.255.255.0 / router 10.77.0.1. Back at 192.168.1.1 without a password: the settings were discarded:
   back to step ready. REFUSED: storage not ready: back to step ready.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped lan"; return 0; }
  local lrc=0
  onrouter "$old" router/set-lan.sh --ip "$router" 2>&1 | tee "$out_dir/.set-lan.out"; lrc=${PIPESTATUS[0]}
  case "$lrc" in
    0) if grep -q 'ALREADY SET' "$out_dir/.set-lan.out"; then echo "  Already at $router: no reboot, nothing to wait for."
       else countdown 60 "the router reboots; do not touch its power"
         echo "  Now unplug the network cable at the computer's adapter, wait 5 seconds, plug it back."; pause || true; fi ;;
    4) echo "  The router does not answer at $old: checking whether it is already at $router." ;;
    *) echo "  set-lan did not change the address (exit $lrc; the lines above say why: storage not ready -> --from ready;"
       echo "  not confirmed -> run the step again and type yes)."; skipped="$skipped lan"; return 0 ;;
  esac
  checked "Renew DHCP Lease; or the adapter by hand to ${router%.*}.2 / 255.255.255.0 / router $router; then r. Router back at $old without a password: --from ready." \
    reach "$router" && checked "No password at the new address: the settings were discarded. Run again with --from ready." \
    state_has "$router" 'root password: set' && passed="$passed lan"; }

st_uplink() { card uplink "internet into the router" <<'EOF'
P: a cable from a LAN socket of the home router (the box that already gives internet) into the router's WAN socket.
   NOT the provider's line itself: providers often let through only the registered device (unit 1).
A: plug it; wait 30 seconds.
C: router/uplink.sh.
E: Status: ONLINE (a home-network WAN address, HTTPS by address connects, names resolve).
U: NO WAN ADDRESS: the cable in WAN, lights at both ends. LINE TIED TO ANOTHER DEVICE: the provider's line is in WAN;
   chain behind the home router instead. NO INTERNET: the home network itself (a phone on it). NO NAMES: wait a minute.
   Ping failing alone means nothing (providers ignore it).
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped uplink"; return 0; }
  checked "Follow the verdict above; then r." onrouter "$router" router/uplink.sh && passed="$passed uplink"; }

st_wifi() { card wifi "the router's Wi-Fi WORK" <<EOF
P: a new Wi-Fi key in the password manager (8-63 characters): devices type it once to join WORK.
A: the guide runs router/wifi.sh --apply --country $country: first the root password, then the Wi-Fi key (hidden, on the computer).
C: router/wifi.sh: two access points with power; the region in force (W1); then a phone (W3).
E: APPLIED: 2 access points running; W1 not CN; the phone joins WORK and holds 5 GHz two rooms away.
U: W1 still CN: this CN unit stays SPARE (note the output, ask). Fewer than 2 running: --check again in a minute.
   Old devices cannot join: WPA2-PSK instead (Router setup step 4).
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped wifi"; return 0; }
  checked "Run the step again; see Router setup step 4." bash "$S/mac/run-on-router.sh" --router "$router" --script router/wifi.sh --log-dir "$out_dir" --secret "Wi-Fi key for WORK" -- --apply --country "$country" || return 0
  if confirm "W3: does a phone see WORK, join it, and hold it two rooms away?"; then passed="$passed wifi"; else skipped="$skipped wifi(W3)"; fi; }

st_kit() { card kit "Podkop from the offline kit" <<'EOF'
P: the kit folder (.private/work/downloads/router-kit/apk-25.12.6); no internet needed.
A: the guide runs mac/router-kit-install.sh: the root password up to three times (old copy, copy, install).
C: its result.
E: Status: INSTALLED: sing-box version 1.14.6-pdk-r30, podkop, luci-app-podkop.
U: checksums FAILED: copy again (run the step again). sing-box 1.13: OpenWrt's own got in (L50): run again.
   apk errors: copy the message (never a link) and ask.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped kit"; return 0; }
  ask_value kit "the kit folder (e.g. .private/work/downloads/router-kit/apk-25.12.6)" dir
  checked "Run the step again; a lasting error: copy its message and ask." bash "$S/mac/router-kit-install.sh" --router "$router" --kit "$kit" --log-dir "$out_dir" && passed="$passed kit"; }

st_podkop() { card podkop "Podkop's settings (browser)" <<EOF
P: the server's CURRENT Vision link (port 443) from the password manager, with fp=chrome changed to fp=firefox. Its
   sni= must be the server's current camouflage name (a stale one: "certificate is valid for X, not Y" in logs).
A: http://$router (Cmd+Shift+R) -> Services -> Podkop: Connection Type Proxy; Configuration Type Connection URL; the link;
   Fully Routed IPs ${router%.*}.0/24; Source Network Interface br-lan; DNS DoT / 1.1.1.1 / bootstrap 77.88.8.8;
   no lists. Save & Apply.
C: router/podkop-check.sh (Podkop's global check, summarised).
E: Status: ALL PASSED (a FakeIP failure is expected when everything is routed).
U: Sing-box lines failed: the link (copy the error, never the link) or the engine. DNS lines: UDP 77.88.8.8 if DoT fails.
   No Podkop under Services: reload; still missing: ssh, service rpcd restart.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped podkop"; return 0; }
  checked "Fix the settings named under 'failed', Save & Apply, then r." onrouter "$router" router/podkop-check.sh && passed="$passed podkop"; }

st_verify() { card verify "traffic and DNS through the server (V2, V7, V3)" <<'EOF'
P: this computer on the router (cable or WORK), NO VPN client on it.
A: nothing.
C: mac/router-vpn-check.sh with the server's address; then a phone video (V3).
E: THROUGH THE SERVER; the resolver is not the local provider's; Instagram opens; a 2-3 minute video plays smoothly.
U: NOT THROUGH: Fully Routed IPs must be the router's LAN range. NO INTERNET: Services -> Podkop -> Stop; internet back
   = the link or the server (later, with internet: docs/FIELD-CHECK.md step 3, reality-check.sh); Podkop -> Start.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped verify"; return 0; }
  ask_value server "the server's address (from .private/sealed/servers.md or the link)" ip
  checked "Follow the verdict above; then r." bash "$S/mac/router-vpn-check.sh" --server-ip "$server" --label V2 --log-dir "$out_dir" || return 0
  if confirm "V3: does a 2-3 minute video play smoothly on a phone on WORK (mobile data off)?"; then passed="$passed verify"; else skipped="$skipped verify(V3)"; fi; }

st_resilience() { card resilience "it recovers by itself (V4 reboot, V5 internet cut)" <<'EOF'
P: step verify passed.
A: V4: the guide reboots the router (the command; NEVER the power), waits 2 minutes. V5: you pull the WAN network
   cable (not the power) for 1 minute and plug it back; the guide waits 1 minute more.
C: mac/router-vpn-check.sh after each.
E: THROUGH THE SERVER both times, without touching anything else.
U: Not after V4: Podkop not starting at boot: ask (copy podkop-check.sh's output). Not after V5: wait one more minute,
   check again; then ask.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped resilience"; return 0; }
  ask_value server "the server's address" ip
  echo "  V4: rebooting the router (root password asked)..."; ssh -o ConnectTimeout=8 "root@$router" reboot || true
  countdown 120 "the router restarts; do not touch its power"
  checked "Wait one more minute, then r." bash "$S/mac/router-vpn-check.sh" --server-ip "$server" --label V4 --log-dir "$out_dir" || return 0
  echo "  V5: pull the WAN network cable now (NOT the power)."; countdown 60 "internet cut"
  echo "  Plug the WAN cable back."; pause || true; countdown 60 "the router reconnects"
  checked "Wait one more minute, then r." bash "$S/mac/router-vpn-check.sh" --server-ip "$server" --label V5 --log-dir "$out_dir" && passed="$passed resilience"; }

st_tools() { card tools "the router's own tools (wan-mac), kept through backups and upgrades" <<'EOF'
P: step ready passed (READY).
A: the guide installs router/wan-mac.sh on the router as the command wan-mac (root password once); run again: same.
C: its result, then wan-mac --show.
E: Status: INSTALLED; then SHOWN with "Installed as /usr/bin/wan-mac: yes" and "Backup /etc/wan-mac.backup: none".
U: REFUSED: storage not ready: back to step ready. Use later, on the router: wan-mac --set <MAC address> (asked if left out),
   wan-mac --restore (back to the setting before borrowing, kept in /etc/wan-mac.backup), wan-mac --show.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped tools"; return 0; }
  checked "Run the step again; REFUSED: step ready first." onrouter "$router" router/wan-mac.sh --install || return 0
  checked "Run the step again." onrouter "$router" router/wan-mac.sh --show && passed="$passed tools"; }

st_backup() { card backup "a backup, and the spare unit" <<EOF
P: the password manager open.
A: http://$router -> System -> Backup / Flash Firmware -> Generate archive; store the file in the password manager (it
   holds the link and the Wi-Fi key: never in the project or a chat). Leave the phone on WORK overnight (V6).
C: you confirm.
E: the archive stored; in the morning the phone still works.
U: the spare later: steps flash, ready, password on it, then Restore backup with this archive, then kit and verify.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped backup"; return 0; }
  if confirm "Is the backup archive stored in the password manager?"; then passed="$passed backup"; else skipped="$skipped backup"; fi; }

if [ "$list" -eq 1 ]; then
  echo "Router setup, guided: every step (bash mac/router-guide.sh runs them; --from STEP resumes)."
  for cur in $STEPS; do "st_$cur"; done; hr; exit 0
fi
log="$out_dir/EVIDENCE-router-guide-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin router-guide.sh 1.3 "$log"
echo "Steps: $STEPS. Progress file: $out_dir/router-guide.state (--from STEP resumes)."
started=0; [ -z "$from" ] && started=1
for cur in $STEPS; do
  [ "$cur" = "$from" ] && started=1
  [ "$started" -eq 1 ] || continue
  "st_$cur"; mark "$cur $(date -u +%Y-%m-%dT%H:%M:%SZ)"
done
hr
[ -z "$skipped" ] && finish "ALL STEPS PASSED" 0
finish "DONE WITH SKIPPED STEPS:$skipped" 0
