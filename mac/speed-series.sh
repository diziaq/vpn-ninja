#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329,SC2029,SC2012  # parameters from lib/params.sh; modes called as m_$id; remote commands expand here
# speed-series.sh v1.0 - every speed mode of docs/SPEED.md in one sitting, in the order with the fewest cable changes.
#
# For each mode: PREPARE (exactly what is plugged where, which Wi-Fi, which app), Enter (s = skip, q = quit), then the
# measurement: mac/speed-test.sh with the mode's label; on BERYL modes router/perf.sh runs on the router at the same
# time; the router actions are done here: Podkop stop/start (beryl-nopodkop), the Wi-Fi uplink (repeater, its password
# asked hidden on the Mac), the borrowed WAN MAC and its restore (beryl-provider). The router's root password is asked
# once: one SSH connection is kept for the whole series. At the end: mac/speed-compare.sh's table. Everything goes to
# --log-dir: send that folder (zip) to the agent session.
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
hr() { printf '\n============================================================================\n'; }
card() { local id="$1" t="$2" l; hr; echo "MODE $id: $t"; while IFS= read -r l; do case "$l" in P:*) echo "  PREPARE:  ${l#P: }" ;; X:*) echo "  EXPECTED: ${l#X: }" ;; *) echo "            ${l#"${l%%[! ]*}"}" ;; esac; done; }
done_m=""; skipped=""
finish() { echo; echo "Measured:${done_m:- none}"; [ -n "$skipped" ] && echo "Skipped:$skipped"; f_end "$1" "$2"; }
pause() { printf '  -> Enter when prepared (s = skip this mode, q = quit): '; local a; tty_in a; case "$a" in q|Q) finish "QUIT at $cur" 1 ;; s|S) skipped="$skipped $cur"; return 1 ;; esac; return 0; }
ask() { local v; printf '  %s: ' "$1"; tty_in v; [ "$v" = q ] && finish "QUIT at $cur" 1; printf '%s' "$v"; }

# one SSH connection to BERYL for the whole series (the root password once)
ctl=""; ssh_up=0
router_ssh() {
  if [ "$ssh_up" -eq 0 ]; then
    ctl=$(mktemp -d) || return 1
    echo "  Connecting to BERYL ($router): the root password is asked once for the whole series."
    ssh -o ConnectTimeout=8 -o ControlMaster=yes -o ControlPath="$ctl/c" -o ControlPersist=3600 -fN "root@$router" || { echo "  cannot reach BERYL: bash mac/router-reach.sh"; return 1; }
    ssh_up=1
    for f in perf uplink wan-mac podkop-check join-wifi; do ssh -o ControlPath="$ctl/c" "root@$router" "cat > /tmp/$f.sh" < "$S/router/$f.sh"; done
  fi
  ssh -o ControlPath="$ctl/c" "root@$router" "$@"
}
trap '[ -n "$ctl" ] && ssh -o ControlPath="$ctl/c" -O exit "root@$router" >/dev/null 2>&1; [ -n "$ctl" ] && rm -rf -- "$ctl"' EXIT
speed() {
  local ua=(); while IFS= read -r u; do [ -n "$u" ] && ua+=(--url "$u"); done <<< "$urls"
  bash "$S/mac/speed-test.sh" --label "$1" --runs "$runs" --log-dir "$out_dir" "${ua[@]+"${ua[@]}"}"
}
speed_with_perf() {   # label: the speed test, with router/perf.sh sampling on BERYL meanwhile
  router_ssh "sh /tmp/perf.sh --sample 30" > "$out_dir/EVIDENCE-router-perf-$1-$(date -u +%Y%m%d-%H%M%S).txt" 2>&1 &
  local pp=$!
  speed "$1"; wait "$pp" 2>/dev/null
  echo "  router measured during the test: $(ls -t "$out_dir"/EVIDENCE-router-perf-"$1"-*.txt | head -n 1)"
}

m_tplink_wifi() { card tplink-wifi "the Mac on TPLINK-2195's Wi-Fi, no VPN (the baseline)" <<'EOF'
P: Mac's network adapter UNPLUGGED. Mac's Wi-Fi joined to TPLINK-2195's network (not WORK). v2rayN QUIT.
P: While on this network, note TPLINK-2195's WAN MAC for mode beryl-provider: browser http://192.168.0.1 -> log in
   (its admin password; if it was never changed, the sticker or admin/admin) -> the Status page -> section WAN ->
   MAC Address (the newer TP-Link interface: Advanced -> Status -> Internet). Menu names from memory (UNVERIFIED).
P: BERYL may stay as it is.
X: your own address; 802.11n on a 2.4 GHz channel.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; speed tplink-wifi && done_m="$done_m tplink-wifi"; }
m_v2rayn_tplink() { card v2rayn-tplink "v2rayN on the Mac, on TPLINK-2195's Wi-Fi (the client VPN)" <<'EOF'
P: as tplink-wifi; START v2rayN: server C, port 443, fingerprint firefox, Tun ON; wait 10 seconds.
X: server C's address. QUIT v2rayN afterwards (menu bar icon -> Quit).
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; speed v2rayn-tplink && done_m="$done_m v2rayn-tplink"
  echo "  Now QUIT v2rayN (menu bar icon -> Quit)."; }
m_tplink_lan() { card tplink-lan "the Mac on TPLINK-2195 by cable, no VPN" <<'EOF'
P: v2rayN quit. Cable: Mac's adapter -> a TPLINK-2195 LAN socket (yellow, numbered; NOT the blue WAN socket,
   which stays on the provider's line). Mac's Wi-Fi OFF.
X: "not on Wi-Fi"; your own address; at most about 94 Mbit/s if the sockets are 100 Mbit/s.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; speed tplink-lan && done_m="$done_m tplink-lan"; }
m_beryl_lan() { card beryl-lan "the Mac on BERYL by cable, BERYL behind TPLINK-2195 (VPN)" <<'EOF'
P: Cables: Mac's adapter -> BERYL's LAN socket; BERYL's WAN socket -> a TPLINK-2195 LAN socket. Mac's Wi-Fi OFF.
P: Nothing else to do: the series itself disconnects BERYL from TPLINK-2195's Wi-Fi if it is still joined from an
   earlier repeater test (so only the cable is used); mode repeater joins it again. Podkop stays on, as normal.
X: server C's address; the router log shows the WAN link (100 = TPLINK's sockets) and the engine's processor share.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; router_ssh true || { skipped="$skipped beryl-lan"; return 0; }
  if router_ssh "uci -q get wireless.wwan >/dev/null"; then echo "  removing the Wi-Fi uplink, so the cable is the only way out..."; router_ssh "sh /tmp/join-wifi.sh --forget" >/dev/null 2>&1; sleep 10; fi
  speed_with_perf beryl-lan && done_m="$done_m beryl-lan"; }
m_beryl_nopodkop() { card beryl-nopodkop "as beryl-lan with Podkop stopped (the router's own cost, no VPN)" <<'EOF'
P: cables as beryl-lan. The series stops Podkop, measures, and starts it again.
X: your own address; close to tplink-lan: the difference to beryl-lan is the VPN's cost.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0
  router_ssh "/etc/init.d/podkop stop" || { skipped="$skipped beryl-nopodkop"; return 0; }; sleep 5
  speed_with_perf beryl-nopodkop && done_m="$done_m beryl-nopodkop"
  router_ssh "/etc/init.d/podkop start"; sleep 10
  echo "  Podkop started again: $(router_ssh "sh /tmp/podkop-check.sh" 2>/dev/null | sed -n 's/^Status: *//p')"; }
m_beryl_work() { card beryl-work "the Mac on WORK by Wi-Fi (VPN)" <<'EOF'
P: Mac's adapter UNPLUGGED; Mac's Wi-Fi ON, joined to WORK. BERYL's WAN cable stays in TPLINK-2195's LAN socket.
X: server C; the Mac's Wi-Fi line shows channel 36 (5 GHz) if it chose 5 GHz; the router log shows the Mac's link rate.
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; router_ssh true || { skipped="$skipped beryl-work"; return 0; }
  speed_with_perf beryl-work && done_m="$done_m beryl-work"; }
m_repeater() { card repeater "BERYL on TPLINK-2195's Wi-Fi, no cables (VPN)" <<'EOF'
P: PULL BERYL's WAN network cable (never its power). Mac stays on WORK by Wi-Fi.
P: The series checks BERYL's Wi-Fi uplink; if none, it joins TPLINK-2195's network (name and password asked here,
   the password hidden).
X: server C; slower than beryl-lan / beryl-work (the 2.4 GHz radio receives and serves WORK at once).
EOF
  [ "$list" -eq 1 ] && return 0; pause || return 0; router_ssh true || { skipped="$skipped repeater"; return 0; }
  if ! router_ssh "ifstatus wwan 2>/dev/null | grep -q '\"address\": \"[0-9]'"; then
    local net; net=$(ask "TPLINK-2195's Wi-Fi name, exactly")
    bash "$S/mac/run-on-router.sh" --router "$router" --script router/join-wifi.sh --log-dir "$out_dir" --secret "Password of $net" -- --join --ssid "$net" || true
  fi
  router_ssh "sh /tmp/uplink.sh" > "$out_dir/EVIDENCE-router-uplink-repeater-$(date -u +%Y%m%d-%H%M%S).txt" 2>&1 || true
  speed_with_perf repeater && done_m="$done_m repeater"; }
m_beryl_provider() { card beryl-provider "BERYL on the provider's line itself, without TPLINK-2195 (VPN)" <<'EOF'
P: TPLINK-2195's WAN MAC, noted in mode tplink-wifi (http://192.168.0.1, login, Status page, WAN section, MAC Address); asked here.
P: Then: the PROVIDER'S cable out of TPLINK-2195's blue WAN socket into BERYL's WAN socket (TPLINK-2195 is then
   offline). Mac on WORK by Wi-Fi (or on BERYL's LAN by cable).
X: BERYL with TPLINK's MAC is ONLINE (the line is tied to that MAC, L62); then server C and the speed without
   TPLINK's 100 Mbit/s sockets. Afterwards the series restores BERYL's own MAC: put the provider's cable back.
EOF
  [ "$list" -eq 1 ] && return 0
  local mac; mac=$(ask "TPLINK-2195's WAN MAC (like AA:BB:CC:DD:EE:FF; empty = try BERYL's own first)")
  pause || return 0; router_ssh true || { skipped="$skipped beryl-provider"; return 0; }
  local f; f="$out_dir/EVIDENCE-router-provider-$(date -u +%Y%m%d-%H%M%S).txt"
  { echo "== own MAC first"; router_ssh "sh /tmp/wan-mac.sh --show"; sleep 30; router_ssh "sh /tmp/uplink.sh"; } > "$f" 2>&1 || true
  if ! grep -q 'Status: *ONLINE' "$f" && [ -n "$mac" ]; then
    { echo; echo "== borrowed MAC"; router_ssh "sh /tmp/wan-mac.sh --clone $mac"; sleep 30; router_ssh "sh /tmp/uplink.sh"; } >> "$f" 2>&1 || true
  fi
  echo "  provider line: $(grep 'Status:' "$f" | tr -s ' ' | tr '\n' ';')  (log: $f)"
  if grep -q 'Status: *ONLINE' "$f"; then speed_with_perf beryl-provider && done_m="$done_m beryl-provider"
  else echo "  not online on the provider's line: the log above says why; no speed test"; skipped="$skipped beryl-provider(offline)"; fi
  router_ssh "sh /tmp/wan-mac.sh --restore" >> "$f" 2>&1 || true
  echo "  BERYL's own MAC restored. Now put the provider's cable back into TPLINK-2195's blue WAN socket,"
  echo "  and BERYL's WAN cable into a TPLINK-2195 LAN socket."; }

if [ "$list" -eq 1 ]; then
  echo "Speed series (bash mac/speed-series.sh runs these in this order; --only / --from pick some):"
  for cur in $MODES; do "m_${cur//-/_}"; done; hr; exit 0
fi
log="$out_dir/EVIDENCE-speed-series-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin speed-series.sh 1.0 "$log"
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
