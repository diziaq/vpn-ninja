#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329,SC2029,SC2012,SC2016  # askpass body expands when it runs; parameters from lib/params.sh; modes called as m_$id; remote commands expand here
# speed-series.sh v1.3 - every speed mode of docs/SPEED.md in one sitting, in the order with the fewest cable changes.
#
# For each mode: PREPARE (exactly what is plugged where, which Wi-Fi, which app), Enter (s = skip, q = quit), then the
# measurement: mac/speed-test.sh with the mode's label; on BERYL modes router/perf.sh runs on the router at the same
# time; the router actions are done here: Podkop stop/start (beryl-nopodkop), the Wi-Fi uplink (repeater, its password
# asked hidden on the computer), the borrowed WAN MAC address and its restore (beryl-provider). BERYL's root password is asked
# once and kept in memory only (handed to ssh through a helper, never written to disk or a log): one shared SSH
# connection, re-opened by itself when a network reload on BERYL cuts it. Router actions that reload BERYL's network
# run detached there and are collected afterwards. At the end: mac/speed-compare.sh's table and its summary CSV
# (for charts). Everything goes to --log-dir: send that folder (zip) to the agent session.
# Through the VPN about 135 MB per mode with the defaults, in few connections (D-24).
#
# Usage:  bash mac/speed-series.sh [--list] [--only "m1 m2"] [--from MODE] [--router 10.77.0.1] [--runs 3] [--log-dir DIR]
# Modes:  tplink-wifi v2rayn-tplink tplink-lan beryl-lan beryl-nopodkop beryl-work repeater beryl-provider
# Time: about 30-45 minutes for all, mostly your cable changes.
# Works with the bash macOS ships (3.2).
# Exit: 0 the series ran (skips are listed), 1 quit, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
MODES="tplink-wifi v2rayn-tplink tplink-lan beryl-lan beryl-nopodkop beryl-work repeater beryl-provider"
p_def list    --list    bool -  -         "print every mode card, measure nothing"
p_def only    --only    opt  text -       "only these modes (space-separated)"
p_def from    --from    opt  text -       "start at this mode"
p_def router  --router  opt  ip   10.77.0.1 "BERYL's address"
p_def runs    --runs    opt  int:1-10 3   "rounds per mode (speed-test.sh)"
p_def urls    --url     list url  -       "download sources for every mode (default: speed-test.sh's)"
p_def out_dir --log-dir opt  logdir -     "folder for every log of the series"
p_def sroot   --scripts-root opt dir "$root" "where the repository's scripts are (tests only)"
p_parse "$@"
[ "$list" -eq 1 ] || p_kind --log-dir req
P_SUMMARY_QUIET=1
p_complete
for m in $only $from; do case " $MODES " in *" $m "*) ;; *) echo "error: '$m' is not a mode: $MODES" >&2; exit 2 ;; esac; done
S="$sroot"
tty_in() { if [ -z "${GUIDE_NO_TTY:-}" ] && [ -r /dev/tty ]; then read -r "$1" < /dev/tty; else read -r "$1" || eval "$1=q"; fi; }
tty_secret() {   # VAR: read hidden from the terminal (standard input in tests); never echoed
  if [ -z "${GUIDE_NO_TTY:-}" ] && [ -r /dev/tty ]; then IFS= read -rs "$1" < /dev/tty; echo >&2; else IFS= read -r "$1" || eval "$1="; fi
}
nap() { sleep "${SPEED_SERIES_NAP:-$1}"; }   # tests set SPEED_SERIES_NAP=0
hr() { printf '\n============================================================================\n'; }
card() { local id="$1" t="$2" l; hr; echo "MODE $id: $t"; while IFS= read -r l; do case "$l" in P:*) echo "  PREPARE:  ${l#P: }" ;; X:*) echo "  EXPECTED: ${l#X: }" ;; *) echo "            ${l#"${l%%[! ]*}"}" ;; esac; done; }
done_m=""; skipped=""
finish() { echo; echo "Measured:${done_m:- none}"; [ -n "$skipped" ] && echo "Skipped:$skipped"; f_end "$1" "$2"; }
pause() { printf '  -> Enter when prepared (s = skip this mode, q = quit): '; local a; tty_in a; case "$a" in q|Q) finish "QUIT at $cur" 1 ;; s|S) skipped="$skipped $cur"; return 1 ;; esac; return 0; }
ask() { local v; printf '  %s: ' "$1" >&2; tty_in v; [ "$v" = q ] && return 3; printf '%s' "$v"; }   # prompt on the screen, answer captured; q: status 3
squote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# One shared SSH connection to BERYL. The root password is asked once and kept in this process only; ssh gets it
# from a helper (SSH_ASKPASS, forced) that prints an environment variable set for that one ssh call.
ctl=""; rpw=""; rpw_set=0
ssh_mux() { ssh -o ControlPath="$ctl/c" -o ControlMaster=no -o BatchMode=yes "root@$router" "$@"; }   # never prompts
master_up() { [ -n "$ctl" ] && ssh -o ControlPath="$ctl/c" -O check "root@$router" >/dev/null 2>&1; }
connect() {   # (re)open the shared connection: 3 tries; a refused password is asked again
  local i req err
  if [ -z "$ctl" ]; then
    ctl=$(mktemp -d) || return 1; chmod 700 "$ctl"
    printf '#!/bin/sh\nprintf "%%s\\n" "$SPEED_SERIES_RPW"\n' > "$ctl/askpass"; chmod 700 "$ctl/askpass"
  fi
  for i in 1 2 3; do
    if [ "$rpw_set" -eq 0 ]; then
      printf "  BERYL's root password (asked once for the whole series, kept in memory only; nothing is shown;\n  Enter alone if key login works): " >&2
      tty_secret rpw; rpw_set=1
    fi
    req=never; [ -n "$rpw" ] && req=force
    rm -f -- "$ctl/c"
    # errors to a file, not $(...): the master stays in the background holding its stderr, and $(...) would wait for it
    if SPEED_SERIES_RPW="$rpw" SSH_ASKPASS="$ctl/askpass" SSH_ASKPASS_REQUIRE="$req" ssh -o ConnectTimeout=8 -o ServerAliveInterval=5 \
      -o ServerAliveCountMax=3 -o NumberOfPasswordPrompts=1 -o ControlMaster=yes -o ControlPath="$ctl/c" -o ControlPersist=3600 \
      -fN "root@$router" 2> "$ctl/err" < /dev/null; then copy_scripts; return 0; fi
    err=$(tr '\n' ' ' < "$ctl/err")
    case "$err" in
      *"Permission denied"*) echo "  BERYL refused the password (try $i of 3)." >&2; rpw=""; rpw_set=0 ;;
      *) echo "  BERYL does not answer yet (try $i of 3): ${err:-no reason given}" >&2; [ "$i" -lt 3 ] && nap 10 ;;
    esac
  done
  echo "  cannot reach BERYL at $router: bash mac/router-reach.sh" >&2; return 1
}
copy_scripts() { local f; for f in perf uplink wan-mac podkop-check join-wifi; do ssh_mux "cat > /tmp/$f.sh" < "$S/router/$f.sh"; done; }
router_ssh() { master_up || connect || return 1; ssh_mux "$@" < /dev/null; }   # COMMAND on BERYL (re-connects)
router_put() { master_up || connect || return 1; ssh_mux "$@"; }               # COMMAND with this standard input
router_detached() {   # NAME COMMAND: runs on BERYL on its own (a network reload there may cut the connection); its
  local n="$1" i=0     # log is collected when it has its END line (up to 2 minutes)
  router_ssh "rm -f /tmp/$n.out; ( trap '' HUP; $2 ) > /tmp/$n.out 2>&1 < /dev/null &" || return 1
  while [ "$i" -lt 24 ]; do
    nap 5; i=$((i + 1))
    router_ssh "grep -q '^==== END ====' /tmp/$n.out" 2>/dev/null && { router_ssh "cat /tmp/$n.out"; return 0; }
  done
  echo "  no end line from BERYL's $n after 2 minutes; what it wrote so far:"; router_ssh "cat /tmp/$n.out" || true; return 1
}
last_online() { local l; l=$(grep 'Status:' "$1" | tail -n 1); case "$l" in *"NOT ONLINE"*|*"NO INTERNET"*) return 1 ;; *ONLINE*) return 0 ;; esac; return 1; }
borrowed=0
restore_mac() {   # on quit or Ctrl+C while BERYL wears TPLINK-2195's MAC address: start the restore there, do not wait
  [ "$borrowed" -eq 1 ] && [ -n "$ctl" ] || return 0
  ssh_mux "( trap '' HUP; sh /tmp/wan-mac.sh --restore ) > /tmp/wanmac.out 2>&1 < /dev/null &" < /dev/null >/dev/null 2>&1 \
    && msg="  BERYL's own MAC address is being restored. Put the provider's cable back into TPLINK-2195's blue WAN socket." \
    || msg="  BERYL still wears TPLINK-2195's MAC address: bash mac/run-on-router.sh --router $router --script router/wan-mac.sh -- --restore"
  { [ -z "${GUIDE_NO_TTY:-}" ] && [ -w /dev/tty ] && echo "$msg" > /dev/tty; } || echo "$msg" >&2
}
trap 'restore_mac; rpw=""; [ -n "$ctl" ] && ssh -o ControlPath="$ctl/c" -O exit "root@$router" >/dev/null 2>&1; [ -n "$ctl" ] && rm -rf -- "$ctl"' EXIT
speed() {
  local ua=(); while IFS= read -r u; do [ -n "$u" ] && ua+=(--url "$u"); done <<< "$urls"
  bash "$S/mac/speed-test.sh" --label "$1" --runs "$runs" --log-dir "$out_dir" "${ua[@]+"${ua[@]}"}"
}
speed_with_perf() {   # label: the speed test, with router/perf.sh sampling on BERYL meanwhile (never prompts)
  router_ssh true || return 1
  ssh_mux "sh /tmp/perf.sh --sample 30" < /dev/null > "$out_dir/EVIDENCE-router-perf-$1-$(date -u +%Y%m%d-%H%M%S).txt" 2>&1 &
  local pp=$! rc=0
  speed "$1" || rc=$?; wait "$pp" 2>/dev/null
  echo "  router measured during the test: $(ls -t "$out_dir"/EVIDENCE-router-perf-"$1"-*.txt | head -n 1)"
  return "$rc"
}

m_tplink_wifi() { card tplink-wifi "the computer on TPLINK-2195's Wi-Fi, no VPN (the baseline)" <<'EOF'
P: the computer's network adapter UNPLUGGED. The computer's Wi-Fi joined to TPLINK-2195's network (not WORK). v2rayN QUIT.
P: While on this network, note TPLINK-2195's WAN MAC address for mode beryl-provider: browser http://192.168.0.1 -> log in
   (its admin password; if it was never changed, the sticker or admin/admin) -> the Status page -> section WAN ->
   MAC Address (the newer TP-Link interface: Advanced -> Status -> Internet). Menu names from memory (UNVERIFIED).
P: BERYL may stay as it is.
X: your own address; 802.11n on a 2.4 GHz channel.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; speed tplink-wifi && done_m="$done_m tplink-wifi"; }
m_v2rayn_tplink() { card v2rayn-tplink "v2rayN on the computer, on TPLINK-2195's Wi-Fi (the client VPN)" <<'EOF'
P: as tplink-wifi; START v2rayN: server C, port 443, fingerprint firefox, Tun ON; wait 10 seconds.
X: server C's address. QUIT v2rayN afterwards (menu bar icon -> Quit).
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; speed v2rayn-tplink && done_m="$done_m v2rayn-tplink"
  echo "  Now QUIT v2rayN (menu bar icon -> Quit)."; }
m_tplink_lan() { card tplink-lan "the computer on TPLINK-2195 by cable, no VPN" <<'EOF'
P: v2rayN quit. Cable: the computer's adapter -> a TPLINK-2195 LAN socket (yellow, numbered; NOT the blue WAN socket,
   which stays on the provider's line). The computer's Wi-Fi OFF.
X: "not on Wi-Fi"; your own address; at most about 94 Mbit/s if the sockets are 100 Mbit/s.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; speed tplink-lan && done_m="$done_m tplink-lan"; }
m_beryl_lan() { card beryl-lan "the computer on BERYL by cable, BERYL behind TPLINK-2195 (VPN)" <<'EOF'
P: Cables: the computer's adapter -> BERYL's LAN socket; BERYL's WAN socket -> a TPLINK-2195 LAN socket. The computer's Wi-Fi OFF.
P: Nothing else to do: the series itself disconnects BERYL from TPLINK-2195's Wi-Fi if it is still joined from an
   earlier repeater test (so only the cable is used); mode repeater joins it again. Podkop stays on, as normal.
X: server C's address; the router log shows the WAN link (100 = TPLINK's sockets) and the engine's processor share.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; router_ssh true || { skipped="$skipped beryl-lan"; return 0; }
  if router_ssh "uci -q show wireless | grep -q mode=.sta." ; then
    echo "  removing BERYL's Wi-Fi uplink, so the cable is the only way out..."
    router_detached forget "sh /tmp/join-wifi.sh --forget" > "$out_dir/EVIDENCE-router-join-wifi-forget-$(date -u +%Y%m%d-%H%M%S).txt" 2>&1 || true; nap 10
  fi
  speed_with_perf beryl-lan && done_m="$done_m beryl-lan"; }
m_beryl_nopodkop() { card beryl-nopodkop "as beryl-lan with Podkop stopped (the router's own cost, no VPN)" <<'EOF'
P: cables as beryl-lan. The series stops Podkop, measures, and starts it again.
X: your own address; close to tplink-lan: the difference to beryl-lan is the VPN's cost.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0
  router_ssh "/etc/init.d/podkop stop" || { skipped="$skipped beryl-nopodkop"; return 0; }; nap 5
  speed_with_perf beryl-nopodkop && done_m="$done_m beryl-nopodkop"
  router_ssh "/etc/init.d/podkop start"; nap 10
  echo "  Podkop started again: $(router_ssh "sh /tmp/podkop-check.sh" 2>/dev/null | sed -n 's/^Status: *//p')"; }
m_beryl_work() { card beryl-work "the computer on WORK by Wi-Fi (VPN)" <<'EOF'
P: the computer's adapter UNPLUGGED; the computer's Wi-Fi ON, joined to WORK. BERYL's WAN cable stays in TPLINK-2195's LAN socket.
X: server C; the computer's Wi-Fi line shows channel 36 (5 GHz) if it chose 5 GHz; the router log shows the computer's link rate.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; router_ssh true || { skipped="$skipped beryl-work"; return 0; }
  speed_with_perf beryl-work && done_m="$done_m beryl-work"; }
m_repeater() { card repeater "BERYL on TPLINK-2195's Wi-Fi, no cables (VPN)" <<'EOF'
P: PULL BERYL's WAN network cable (never its power). The computer stays on WORK by Wi-Fi. BERYL 1-2 m away from TPLINK-2195
   (closer than that the signal is too strong and the link rate drops). If that needs another power socket: move it
   NOW, before Enter (no script is changing anything on BERYL now), and wait 2 minutes after plugging it in.
P: The series checks BERYL's Wi-Fi uplink, repairs it if there is more than one client entry (L64), and otherwise
   joins TPLINK-2195's network: it lists the networks in range, then asks the name and the password (hidden) here.
X: server C; slower than beryl-lan / beryl-work (the 2.4 GHz radio receives and serves WORK at once).
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; router_ssh true || { skipped="$skipped repeater"; return 0; }
  local f; f="$out_dir/EVIDENCE-router-join-wifi-repeater-$(date -u +%Y%m%d-%H%M%S).txt"
  router_ssh "sh /tmp/join-wifi.sh --status" 2>&1 | tee "$f"
  if grep -q -- '--repair keeps one' "$f" || { ! last_online "$f" && grep -q 'client entry' "$f"; }; then   # online with 2 entries is still broken (L64)
    echo "  repairing BERYL's Wi-Fi uplink (one client entry, saved password kept)..."
    router_detached repair "sh /tmp/join-wifi.sh --repair" 2>&1 | tee -a "$f"
  fi
  if ! last_online "$f"; then
    router_ssh "sh /tmp/join-wifi.sh --scan" 2>&1 | tee -a "$f"
    local net wpw; net=$(ask "TPLINK-2195's Wi-Fi name, exactly as listed above (q = quit)") || finish "QUIT at $cur" 1
    printf '  Password of "%s" (nothing is shown; Enter alone for an open network): ' "$net" >&2; tty_secret wpw
    printf '%s' "$wpw" | router_put "umask 077; cat > /tmp/.wwan-key"; wpw=""
    router_detached join "sh /tmp/join-wifi.sh --join --ssid $(squote "$net") --key-file /tmp/.wwan-key" 2>&1 | tee -a "$f"
    router_ssh "rm -f /tmp/.wwan-key" || true
  fi
  router_ssh "sh /tmp/uplink.sh" > "$out_dir/EVIDENCE-router-uplink-repeater-$(date -u +%Y%m%d-%H%M%S).txt" 2>&1 || true
  if ! last_online "$f"; then echo "  BERYL's Wi-Fi uplink is not online (log: $f): no speed test"; skipped="$skipped repeater(offline)"; return 0; fi
  speed_with_perf repeater && done_m="$done_m repeater"; }
m_beryl_provider() { card beryl-provider "BERYL on the provider's line itself, without TPLINK-2195 (VPN)" <<'EOF'
P: TPLINK-2195's WAN MAC address, noted in mode tplink-wifi (http://192.168.0.1, login, Status page, WAN section, MAC Address);
   asked here, again until it has the right format.
P: the computer on BERYL's LAN socket by cable, the computer's Wi-Fi OFF (on WORK the computer may switch to another Wi-Fi while BERYL has
   no internet, and lose BERYL). Then: the PROVIDER'S cable out of TPLINK-2195's blue WAN socket into BERYL's WAN
   socket (TPLINK-2195 is then offline).
P: The series then shows each step: removes BERYL's Wi-Fi uplink (the cable is the only way out), borrows the MAC address,
   checks the line, measures, and gives BERYL its own MAC address back (also if you quit or press Ctrl+C). About 3-5 minutes.
X: BERYL with TPLINK's MAC address is ONLINE (the line is tied to that MAC address, L62); then server C and the speed without
   TPLINK's 100 Mbit/s sockets. Afterwards: put the provider's cable back into TPLINK-2195's blue WAN socket.
EOF
  [ "$list" -eq 1 ] && return 0
  local mac=""
  while :; do   # asked until it is a MAC address: an Enter pressed too early must not start the mode with none
    mac=$(ask "TPLINK-2195's WAN MAC address (like AA:BB:CC:DD:EE:FF or AA-BB-CC-DD-EE-FF; q = quit)") || finish "QUIT at $cur" 1
    mac=$(printf '%s' "$mac" | tr -d ' ' | tr 'A-F-' 'a-f:')
    printf '%s' "$mac" | grep -Eq '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' && break
    echo "  not a MAC address (six pairs of 0-9 / A-F, separated by : or -); again:" >&2
  done
  pause || return 0; router_ssh true || { skipped="$skipped beryl-provider"; return 0; }
  local f; f="$out_dir/EVIDENCE-router-provider-$(date -u +%Y%m%d-%H%M%S).txt"
  step() { echo "  [$(date +%H:%M:%S)] $*"; echo "== $*" >> "$f"; }   # every step on the screen, the details in $f
  if router_ssh "uci -q show wireless | grep -q mode=.sta."; then
    step "removing BERYL's Wi-Fi uplink, so the cable is the only way out (up to 2 minutes)..."
    router_detached forget "sh /tmp/join-wifi.sh --forget" >> "$f" 2>&1 || true
  fi
  step "borrowing TPLINK-2195's MAC address on BERYL's WAN; BERYL's network reloads (up to 2 minutes)..."
  borrowed=1
  router_detached wanmac "sh /tmp/wan-mac.sh --set $mac" >> "$f" 2>&1 || true
  echo "    $(grep 'Status:' "$f" | tail -n 1 | tr -s ' ')"
  step "waiting 30 seconds for the provider's line to give BERYL an address..."; nap 30
  step "checking BERYL's line on the cable (up to a minute)..."
  router_ssh "sh /tmp/uplink.sh --iface wan" >> "$f" 2>&1 || true
  echo "    $(grep 'Status:' "$f" | tail -n 1 | tr -s ' ')"
  if last_online "$f"; then speed_with_perf beryl-provider && done_m="$done_m beryl-provider"
  else echo "  not online on the provider's line (details: $f); no speed test"; skipped="$skipped beryl-provider(offline)"; fi
  step "giving BERYL its own MAC address back (up to 2 minutes)..."
  router_detached wanmac "sh /tmp/wan-mac.sh --restore" >> "$f" 2>&1 && borrowed=0
  echo "    $(grep 'Status:' "$f" | tail -n 1 | tr -s ' ')  (log: $f)"
  echo "  Now put the provider's cable back into TPLINK-2195's blue WAN socket, and BERYL's WAN cable into a"
  echo "  TPLINK-2195 LAN socket."; }

if [ "$list" -eq 1 ]; then
  echo "Speed series (bash mac/speed-series.sh runs these in this order; --only / --from pick some):"
  for cur in $MODES; do "m_${cur//-/_}"; done; hr; exit 0
fi
log="$out_dir/EVIDENCE-speed-series-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin speed-series.sh 1.3 "$log"
echo "Modes in order: $MODES. All logs: $out_dir"
started=0; [ -z "$from" ] && started=1
for cur in $MODES; do
  [ "$cur" = "$from" ] && started=1
  [ "$started" -eq 1 ] || continue
  if [ -n "$only" ]; then case " $only " in *" $cur "*) ;; *) continue ;; esac; fi
  "m_${cur//-/_}"
done
hr
bash "$S/mac/speed-compare.sh" --from "$out_dir" --log-dir "$out_dir" || true
echo
echo "Send this folder: cd \"$out_dir/..\" && zip -r ~/Desktop/speed-series.zip \"$(basename "$out_dir")\""
finish "SERIES DONE" 0
