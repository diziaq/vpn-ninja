#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329,SC2001,SC2016  # parameters from lib/params.sh; steps are called as st_$cur; sed indents help; the ps check runs in its own sh
# router-guide.sh v1.7 - a guided router setup: GL-MT3000 -> OpenWrt -> Podkop -> verified, one step at a time.
#
# Every step shows PREPARE (what must be true first), ACT (what you do, or what the guide runs), CHECK (the committed
# script that measures it), EXPECTED and IF UNEXPECTED (built from every case met while setting up unit 1, 2026-12-05/06:
# the Router setup tab's problems table). The guide runs the checks itself and reads their verdicts; on a failure:
# r = check again, h = what to do, s = skip (noted), q = quit. Progress is kept in <log-dir>/router-guide.state:
# --from STEP resumes. --list prints every step card and runs nothing (a printable checklist).
# Needs no internet (the server's address and the kit come as parameters). Writes its own log plus each check's log.
#
# v1.7: step wifi160 changes only the width (wifi.sh --set-width, over the cable, no key asked); v1.6 used --apply,
#       which also set the key: a mistyped key locked every device out of BERYL-7C95's Wi-Fi (L78).
# v1.6: a failed check's findings never include the guide's own log (it repeated every earlier check's Status line,
#       BERYL-7C95, 2026-12-08).
# v1.5: one SSH connection per router address for the whole run (VPN_SSH_CONTROL_DIR, mac/lib-router-ssh.sh): the root
#       password is asked once and again only after a reboot, a new address or a refused password ("the root password
#       was refused: type the current one", the check retried); the connections are closed at the end and on Ctrl+C.
#       Step podkop runs router/podkop-set.sh (the link pasted hidden) instead of the browser form (L77). New optional
#       steps mode (the MODE switch as a VPN pause, learnt and proven in timed rounds by router-vpn-check.sh v1.2),
#       final (everyday root password and Wi-Fi) and wifi160 (a measured 160 MHz trial, skipped by default; last of the
#       Wi-Fi changes, so no later wifi.sh call resets the width), all before backup so the backup holds them.
# v1.4: a failed check shows what its log found (Status, Cause, Fix; router-reach's verdict) right away, before r/h;
#       cards say the guide runs the checks; step mac removes an earlier router's host keys; step flash names the old
#       address on the cable and the manual address (BERYL-150F, 2026-12-08: a host key from BERYL-7C95 stopped the
#       copy and h said "flash again").
# v1.3: step lan acts on set-lan's result (refused: back to step ready; already set: no wait; the router already at
#       the new address: checked there); typed values are checked before use (a folder, an IPv4 address); the cards say
#       how often and in which order passwords are asked.
# v1.1: the Wi-Fi key is asked on the computer (run-on-router.sh --secret): the router echoed it into the log (L63).
# Usage:  bash mac/router-guide.sh [--list] [--from STEP] [--server-ip IP] [--kit DIR] [--country RU] [--log-dir DIR]
#         (VPN_LOG_DIR, VPN_KIT supply --log-dir and --kit: source .private/work/paths.env)
# Steps:  mac flash ready password lan uplink wifi kit podkop verify resilience tools mode final wifi160 backup
# Time: about 45 minutes with a fresh unit, most of it waiting for the router.
# Works with the bash macOS ships (3.2).
# Exit: 0 every step passed or was skipped on purpose, 1 quit at a failed step, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
STEPS="mac flash ready password lan uplink wifi kit podkop verify resilience tools mode final wifi160 backup"
p_def list    --list      bool -  -           "print every step card, run nothing"
p_def from    --from      opt  text -         "start at this step ($STEPS)"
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
      C:*) echo "  CHECK (the guide runs it after Enter): ${line#C: }" ;;  E:*) echo "  EXPECTED:      ${line#E: }" ;;
      U:*) echo "  IF UNEXPECTED: ${line#U: }" ;;  *) echo "                 ${line#"${line%%[! ]*}"}" ;;
    esac
  done
}
pause() { printf '  -> Enter when done (s = skip this step, q = quit): '; local a; tty_in a; case "$a" in q|Q) finish "QUIT at $cur" 1 ;; s|S) return 1 ;; esac; return 0; }
confirm() { printf '  -> %s [y = yes, n = no]: ' "$1"; local a; tty_in a; [ "$a" = y ] || [ "$a" = Y ]; }
countdown() { local n="$1" why="$2"; printf '  waiting %ss (%s)' "$n" "$why"; while [ "$n" -gt 0 ]; do sleep "${GUIDE_TICK:-5}"; n=$((n - 5)); printf '.'; done; echo; }   # tests: GUIDE_TICK=0
passed=""; skipped=""
mark() { echo "$1" >> "$out_dir/router-guide.state"; }
finish() { ssh_close_all; echo; echo "Passed: ${passed:-none}"; [ -n "$skipped" ] && echo "Skipped: $skipped"; f_end "$1" "$2"; }
# the shared SSH connections (one per router address, L77): opened by the first call that needs one, closed here
ssh_ctl=""
ssh_forget() {   # ADDRESS: end its connection (after a reboot or an address change: the next call logs in again)
  [ -n "$ssh_ctl" ] || return 0
  [ -e "$ssh_ctl/$1" ] && ssh -o ControlPath="$ssh_ctl/$1" -O exit "root@$1" >/dev/null 2>&1
  rm -f -- "$ssh_ctl/$1"; return 0
}
ssh_close_all() {
  [ -n "$ssh_ctl" ] && [ -d "$ssh_ctl" ] || return 0
  local f; for f in "$ssh_ctl"/*; do [ -e "$f" ] && ssh_forget "$(basename "$f")"; done
  rm -rf -- "$ssh_ctl"; ssh_ctl=""
}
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
found() {   # after a failed check: what the logs written by it say (router-reach's verdict; Status, Cause, Fix lines)
  local f any=0
  for f in $(find "$out_dir" -maxdepth 1 -name 'EVIDENCE-*' ! -name 'EVIDENCE-router-guide-*' -newer "$out_dir/.check.mark" 2>/dev/null | sort); do   # never the guide's own log
    [ "$any" -eq 0 ] && { echo; echo "  WHAT THE CHECK FOUND:"; any=1; }
    if grep -q -- '---- Verdict ----' "$f"; then sed -n '/---- Verdict ----/,/^Status:/p' "$f" | grep -v -- '---- Verdict' | sed 's/^/  /'
    else grep -E '^(Status|Cause|Fix):' "$f" | sed 's/^/    /'; fi
  done
}
refused() { find "$out_dir" -maxdepth 1 -name 'EVIDENCE-*' ! -name 'EVIDENCE-router-guide-*' -newer "$out_dir/.check.mark" -exec grep -l 'FAILED (password refused)' {} + 2>/dev/null | grep -q .; }
checked() {
  local help="$1" a rc tries=0; shift
  while :; do
    touch "$out_dir/.check.mark"; sleep 1   # logs written after this mark belong to this attempt
    rc=0; "$@" || rc=$?
    [ "$rc" -eq 0 ] && return 0
    if refused && [ "$tries" -lt 2 ]; then   # a changed or mistyped password: asked again at once, then reused
      tries=$((tries + 1)); echo; echo "  The root password was refused: type the current one (from the password manager)."; continue
    fi
    found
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
P: a second router on this computer: forget the first one's keys, in another Terminal window (each removes one line,
   a backup stays in ~/.ssh/known_hosts.old): ssh-keygen -R 192.168.1.1 and ssh-keygen -R 10.77.0.1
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
   (Router setup tab, 1b). When the light is steady: unplug the network cable at the computer's adapter, wait 5 seconds,
   plug it back (the computer must get a new address, 192.168.1.x; the old firmware gave 192.168.8.x).
C: router-reach.sh at 192.168.1.1, then router/state.sh: the system line.
E: REACHABLE; "OpenWrt 25.12.6 ... on GL.iNet GL-MT3000".
U: NO ADDRESS (still 192.168.8.x, or 169.254.x): cable in LAN? Renew DHCP Lease (System Settings -> Network -> the
   adapter -> Details -> TCP/IP); still not: Configure IPv4: Manually, 192.168.1.2 / 255.255.255.0 / router 192.168.1.1,
   then r (back to Using DHCP after step lan). NOT ANSWERING: wait 1 minute (never the power); nothing at all after
   5 minutes: recovery mode (1b). VIA A TUNNEL: quit the VPN client.
   FAILED (host key changed): ssh-keygen -R 192.168.1.1 in another Terminal window, then r and answer yes.
   The web page works but the check does not: the check's own lines say why (Fix:); do not flash again for that.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped flash"; return 0; }
  checked "Do what WHAT THE CHECK FOUND says, then r. Old address after renewing: adapter by hand 192.168.1.2 / 255.255.255.0 / router 192.168.1.1." \
    reach "$old" && checked "FAILED (host key changed): ssh-keygen -R 192.168.1.1, then r. Other FAILED lines: their Fix. Only when the system line shows another system than OpenWrt 25.12.6: flash again (recovery mode, 1b)." \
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
A: the guide runs router/set-lan.sh: the root password (when not asked yet in this run), then yes; the router reboots. NEVER TOUCH ITS POWER.
   Then (the guide waits 60 seconds) unplug and plug back the network cable at the computer's adapter.
C: router-reach.sh at the new address, then router/state.sh there.
E: REACHABLE; "root password: set" (the settings survived the reboot; ssh at the new address asks the password).
U: NO ADDRESS: Renew DHCP Lease (System Settings -> Network -> the adapter -> Details); still not: adapter by hand
   10.77.0.2 / 255.255.255.0 / router 10.77.0.1. FAILED (host key changed): ssh-keygen -R 10.77.0.1, then r.
   Back at 192.168.1.1 without a password: the settings were discarded:
   back to step ready. REFUSED: storage not ready: back to step ready.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped lan"; return 0; }
  local lrc=0
  onrouter "$old" router/set-lan.sh --ip "$router" 2>&1 | tee "$out_dir/.set-lan.out"; lrc=${PIPESTATUS[0]}
  case "$lrc" in
    0) if grep -q 'ALREADY SET' "$out_dir/.set-lan.out"; then echo "  Already at $router: no reboot, nothing to wait for."
       else ssh_forget "$old"; countdown 60 "the router reboots; do not touch its power"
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
A: the guide runs router/wifi.sh --apply --country $country: the Wi-Fi key (hidden, on the computer); the root password only once at the new address.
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
A: the guide runs mac/router-kit-install.sh (the connection is shared: no new password).
C: its result.
E: Status: INSTALLED: sing-box version 1.14.6-pdk-r30, podkop, luci-app-podkop.
U: checksums FAILED: copy again (run the step again). sing-box 1.13: OpenWrt's own got in (L50): run again.
   apk errors: copy the message (never a link) and ask.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped kit"; return 0; }
  ask_value kit "the kit folder (e.g. .private/work/downloads/router-kit/apk-25.12.6)" dir
  checked "Run the step again; a lasting error: copy its message and ask." bash "$S/mac/router-kit-install.sh" --router "$router" --kit "$kit" --log-dir "$out_dir" && passed="$passed kit"; }

st_podkop() { card podkop "Podkop's settings (podkop-set.sh)" <<EOF
P: the server's CURRENT Vision link (port 443) in the password manager. Its sni= must be the server's current
   camouflage name (a stale one: "certificate is valid for X, not Y" in logs). fp=chrome is changed to firefox by the script.
A: the guide runs router/podkop-set.sh: paste the link when asked (hidden, on the computer; never shown or logged).
   It sets Proxy, Connection URL, the link, Fully Routed IPs ${router%.*}.0/24 only, Source br-lan, DNS DoT 1.1.1.1 /
   bootstrap 77.88.8.8, no lists; restarts Podkop; runs Podkop's global check. Run again: ALREADY SET, no restart.
   By hand instead (fallback): the browser form, Router setup step 5.
C: its result, including Podkop's global check (router/podkop-check.sh).
E: Status: APPLIED (or ALREADY SET); global check ALL PASSED (a FakeIP failure is expected when everything is routed).
U: REFUSED: link: the reason is named (not vless, not port 443, no reality, no pbk/sni): take the Vision link.
   REFUSED: unapplied changes in podkop: Save & Apply or Revert in the browser first. Sing-box lines failed: the link
   (copy the error, never the link) or the engine. DNS lines: run it with --dns-type udp --dns-server 77.88.8.8.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped podkop"; return 0; }
  checked "Read the Status line above: a refused link names why; failed check lines: Router setup step 5, 'If it goes wrong'. Then r (the link is asked again)." \
    bash "$S/mac/run-on-router.sh" --router "$router" --script router/podkop-set.sh --log-dir "$out_dir" --secret "Vision link (port 443)" && passed="$passed podkop"; }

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
  echo "  V4: rebooting the router..."; ssh -o ConnectTimeout=8 ${ROUTER_SSH_SHARED[@]+"${ROUTER_SSH_SHARED[@]}"} "root@$router" reboot || true
  ssh_forget "$router"
  countdown 120 "the router restarts; do not touch its power"
  checked "Wait one more minute, then r." bash "$S/mac/router-vpn-check.sh" --server-ip "$server" --label V4 --log-dir "$out_dir" || return 0
  echo "  V5: pull the WAN network cable now (NOT the power)."; countdown 60 "internet cut"
  echo "  Plug the WAN cable back."; pause || true; countdown 60 "the router reconnects"
  checked "Wait one more minute, then r." bash "$S/mac/router-vpn-check.sh" --server-ip "$server" --label V5 --log-dir "$out_dir" && passed="$passed resilience"; }

st_tools() { card tools "the router's own tools (wan-mac), kept through backups and upgrades" <<'EOF'
P: step ready passed (READY).
A: the guide installs router/wan-mac.sh on the router as the command wan-mac; run again: same.
C: its result, then wan-mac --show.
E: Status: INSTALLED; then SHOWN with "Installed as /usr/bin/wan-mac: yes" and "Backup /etc/wan-mac.backup: none".
U: REFUSED: storage not ready: back to step ready. Use later, on the router: wan-mac --set <MAC address> (asked if left out),
   wan-mac --factory (the built-in address), wan-mac --restore [N] (an earlier address, history /etc/wan-mac.backup), wan-mac --show.
EOF
  [ "$list" -eq 1 ] && return 0; pause || { skipped="$skipped tools"; return 0; }
  checked "Run the step again; REFUSED: step ready first." onrouter "$router" router/wan-mac.sh --install || return 0
  checked "Run the step again." onrouter "$router" router/wan-mac.sh --show && passed="$passed tools"; }

st_mode() { card mode "optional: the MODE switch as a VPN pause (Router setup, the MODE switch)" <<'EOF'
P: step verify passed; the computer on the router's cable, no VPN client. Decide which side of the switch means
   "VPN on": the other side then pauses the VPN (sites go direct: a hotel login page). Measured on BERYL-150F
   (2026-12-08, router-vpn-check.sh --repeat): dot side = paused (NOT THROUGH), dot-less side = THROUGH THE SERVER;
   pause and resume each took 4-7 s.
A: y to set it up, n to leave the switch unused. The guide installs router/mode-switch.sh (learning), you move the
   switch to your "VPN on" side and name it; the guide reads the reported word (pressed or released) itself and sets
   it. Then the proof in rounds (router-vpn-check.sh --repeat --bytes 0): flip the switch and press Enter at the same
   moment; it times the change and gives a verdict; flip to the other side, then back; q ends the rounds.
C: mode-switch.sh --show; router-vpn-check.sh --repeat: the rounds' verdicts (podkop-check.sh notes a pause).
E: INSTALLED: VPN on at position <word>; a round NOT THROUGH (paused), the last round THROUGH THE SERVER.
   Run again: "already set up", nothing changed.
U: "none since start-up": flip the switch away and back once, then r. Paused but THROUGH: the switch side was not
   learnt: --from mode, or remove it: run-on-router.sh --script router/mode-switch.sh -- --remove.
EOF
  [ "$list" -eq 1 ] && return 0
  confirm "Set up the MODE switch as a VPN pause now?" || { skipped="$skipped mode"; return 0; }
  ask_value server "the server's address" ip
  onrouter "$router" router/mode-switch.sh --show > "$out_dir/.mode.out" 2>&1; cat "$out_dir/.mode.out"
  local word name
  word=$(tr -d '\r' < "$out_dir/.mode.out" | sed -n -E 's/^VPN on at position: (pressed|released)$/\1/p' | tail -n 1)
  if [ -n "$word" ]; then
    echo "  Already set up: VPN on at position $word. Nothing changed (to learn it again: --remove first, then --from mode)."
    passed="$passed mode"; return 0
  fi
  checked "Run the step again; REFUSED: step ready first." onrouter "$router" router/mode-switch.sh --install || return 0
  echo "  Move the switch to the side you want for \"VPN on\" and leave it there."
  printf '  -> Name that side in your own words (e.g. dot side), then Enter: '; tty_in name; [ "$name" = q ] && finish "QUIT at $cur" 1
  checked "Flip the switch away and back to your \"VPN on\" side, then r." mode_word || return 0
  word=$(cat "$out_dir/.mode.word")
  echo "  VPN on = ${name:-the chosen side}, reported as $word"
  checked "Run the step again." onrouter "$router" router/mode-switch.sh --install --vpn-on "$word" || return 0
  echo "  Proof in rounds: flip the switch to the OTHER side and press Enter at the same moment (expected NOT THROUGH);"
  echo "  then back to \"${name:-VPN on}\" with Enter (expected THROUGH THE SERVER); then q."
  checked "Run the rounds again: at least one round on the other side (NOT THROUGH), the last one back on \"${name:-VPN on}\" (THROUGH THE SERVER)." \
    mode_proof || return 0
  echo "  MODE switch: VPN on = ${name:-the chosen side} (reported as $word); the other side pauses the VPN."
  passed="$passed mode"; }
mode_word() {   # the position the switch reports now (after it was moved), into .mode.word
  onrouter "$router" router/mode-switch.sh --show > "$out_dir/.mode.out" 2>&1; cat "$out_dir/.mode.out"
  tr -d '\r' < "$out_dir/.mode.out" | sed -n -E 's/^Last position reported: (pressed|released)$/\1/p' | tail -n 1 > "$out_dir/.mode.word"
  [ -s "$out_dir/.mode.word" ] || { echo "  No position reported yet."; return 1; }
}
mode_proof() {   # rounds with the switch timed (router-vpn-check.sh v1.2); a paused round, and the last one through
  local v
  bash "$S/mac/router-vpn-check.sh" --server-ip "$server" --label MODE --repeat --bytes 0 --log-dir "$out_dir" 2>&1 | tee "$out_dir/.mode.out"
  v=$(tr -d '\r' < "$out_dir/.mode.out" | sed -n -E 's/^ROUND [0-9]+: (.*)$/\1/p')
  echo "$v" | grep -qx 'NOT THROUGH' || { echo "  No round was NOT THROUGH: the pause did not show."; return 1; }
  [ "$(echo "$v" | tail -n 1)" = "THROUGH THE SERVER" ] || { echo "  The last round was not THROUGH THE SERVER: is the switch back on the VPN side?"; return 1; }
}

st_final() { card final "optional: everyday values (root password, Wi-Fi name and key)" <<EOF
P: the setup used simple values. Create the new ones in the password manager FIRST: a new root password, and a new
   Wi-Fi name and key (8-63 characters) if WORK should change.
A: each asked y/n. Root password: the guide runs passwd on the router (type the new one twice, nothing shows), then
   opens a fresh connection: type the NEW password once, it is reused after that. Wi-Fi: type the new name, then the
   new key (hidden); router/wifi.sh --apply --country $country sets them.
C: router/state.sh over the fresh connection ("root password: set"); wifi.sh's result.
E: the new password accepted; APPLIED: 2 access points running with the new name.
U: "password refused": the new one did not take: type the current one when asked. Every device must join the Wi-Fi
   again with the new name and key. The backup comes next and holds these values; a backup made before: make a new one.
EOF
  [ "$list" -eq 1 ] && return 0
  local any=0 ssid
  if confirm "Change the root password now?"; then
    echo "  passwd on the router: type the NEW password twice (nothing shows while typing)."
    if ssh -tt -o ConnectTimeout=8 ${ROUTER_SSH_SHARED[@]+"${ROUTER_SSH_SHARED[@]}"} "root@$router" passwd; then
      ssh_forget "$router"   # the next call opens a fresh connection: it must accept the new password
      echo "  Now a fresh connection: type the NEW root password once."
      checked "Type the new root password; refused again: the old one may still be in force." \
        state_has "$router" 'root password: set' && any=1
    else echo "  passwd did not finish: the password is unchanged."; skipped="$skipped final(password)"; fi
  fi
  if confirm "Change the Wi-Fi name and key of WORK now?"; then
    ssid=""; while [ -z "$ssid" ]; do printf '  -> The new Wi-Fi name: '; tty_in ssid; [ "$ssid" = q ] && finish "QUIT at $cur" 1; done
    checked "Run the step again; see Router setup step 4." bash "$S/mac/run-on-router.sh" --router "$router" --script router/wifi.sh \
      --log-dir "$out_dir" --secret "New Wi-Fi key for $ssid" -- --apply --country "$country" --ssid "$ssid" \
      && { any=1; wifi_name="$ssid"; echo "  Every device: join \"$ssid\" with the new key."; }
  fi
  if [ "$any" -eq 1 ]; then passed="$passed final"; else skipped="$skipped final"; fi; }

wifi_name=""   # the Wi-Fi name set in this run (step final), offered by step wifi160
st_wifi160() { card wifi160 "optional trial: 5 GHz Wi-Fi at 160 MHz, measured (skipped by default)" <<EOF
P: it rarely helps: through the VPN the server's link (about 40-50 Mbit/s) and without it the home router's sockets
   (about 94 Mbit/s) set the speed, not an 80 MHz Wi-Fi (NEXT-STEPS 6a). Worth it only on a line above ~300 Mbit/s.
   The computer near the router, with its network cable at hand: it measures on Wi-Fi, but the width is changed over
   the cable (the Wi-Fi restarts, a session over it drops).
A: y to try, Enter or n to skip. The guide measures the Wi-Fi (speed-test.sh, label work-wifi-80); you plug the cable;
   it sets 160 MHz with router/wifi.sh --set-width 160 (only the width: name, key and security stay, no key asked;
   HE160 on channel 36 spans radar channels 52-64, the radio listens about a minute first); you unplug the cable and
   rejoin the Wi-Fi, it measures again (work-wifi-160), shows both side by side (speed-compare.sh) and asks: keep 160,
   or back to 80 (wifi.sh --set-width 80, over the cable again).
C: speed-test.sh twice; wifi.sh WIDTH SET; speed-compare.sh's table.
E: two rows, work-wifi-80 and work-wifi-160; keep 160 only if it is clearly faster.
U: wifi.sh "only 1 access point running": the radio still listens for radar: --check in a minute. Kept 160: watch for
   drops over a day (a radar hit moves the radio and drops every device); then wifi.sh --set-width 80 if any.
EOF
  [ "$list" -eq 1 ] && return 0
  confirm "Try 160 MHz now (rarely helps; Enter = skip)?" || { skipped="$skipped wifi160"; return 0; }
  local name dir="$out_dir/wifi-width"; mkdir -p "$dir"
  printf '  -> The Wi-Fi name in force (Enter = %s): ' "${wifi_name:-WORK}"; tty_in name; [ "$name" = q ] && finish "QUIT at $cur" 1
  name="${name:-${wifi_name:-WORK}}"
  echo "  Join the computer to \"$name\" (Wi-Fi), unplug its network cable."; pause || { skipped="$skipped wifi160"; return 0; }
  checked "Is the computer on \"$name\"? Then r." bash "$S/mac/speed-test.sh" --label work-wifi-80 --log-dir "$dir" || return 0
  echo "  Plug the network cable into the computer now (the Wi-Fi restarts during the change)."; pause || true
  checked "Is the cable plugged? Then r." bash "$S/mac/run-on-router.sh" --router "$router" --script router/wifi.sh \
    --log-dir "$out_dir" -- --set-width 160 || return 0
  echo "  5 GHz is at 160 MHz: unplug the cable and join the computer to \"$name\" again."; pause || true
  checked "Is the computer on \"$name\" again? Then r." bash "$S/mac/speed-test.sh" --label work-wifi-160 --log-dir "$dir" || return 0
  bash "$S/mac/speed-compare.sh" --from "$dir" --log-dir "$dir" || true
  if confirm "Keep 160 MHz (only if clearly faster above)?"; then
    echo "  Kept: 160 MHz. Watch for drops over a day; back with: wifi.sh --set-width 80 (over the cable)."; passed="$passed wifi160(160)"
  else
    echo "  Plug the network cable into the computer (the Wi-Fi restarts again)."; pause || true
    checked "Is the cable plugged? Then r." bash "$S/mac/run-on-router.sh" --router "$router" --script router/wifi.sh \
      --log-dir "$out_dir" -- --set-width 80 || return 0
    echo "  Back at 80 MHz: join the computer to \"$name\" again."; passed="$passed wifi160(80)"
  fi; }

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
f_begin router-guide.sh 1.7 "$log"
# one SSH connection per router address for this run (L77): a short private folder (socket paths have a length limit)
ssh_ctl=$(mktemp -d /tmp/rg-ssh.XXXXXX) || finish "FAILED: no temporary folder" 1
export VPN_SSH_CONTROL_DIR="$ssh_ctl"
# shellcheck source=mac/lib-router-ssh.sh
. "$root/mac/lib-router-ssh.sh"
trap 'ssh_close_all' EXIT
trap 'ssh_close_all; f_end "INCOMPLETE (interrupted)" interrupt' INT
echo "Steps: $STEPS. Progress file: $out_dir/router-guide.state (--from STEP resumes)."
echo "The root password is asked once per router address and kept in one open connection (nothing is stored);"
echo "after a reboot or a new address it is asked once more."
started=0; [ -z "$from" ] && started=1
for cur in $STEPS; do
  [ "$cur" = "$from" ] && started=1
  [ "$started" -eq 1 ] || continue
  "st_$cur"; mark "$cur $(date -u +%Y-%m-%dT%H:%M:%SZ)"
done
hr
[ -z "$skipped" ] && finish "ALL STEPS PASSED" 0
finish "DONE WITH SKIPPED STEPS:$skipped" 0
