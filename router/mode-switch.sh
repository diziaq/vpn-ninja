#!/bin/sh
# mode-switch.sh v1.1 - the MODE switch on the side of a GL-MT3000 as a VPN pause: one position Podkop runs (everything
# through the server), the other Podkop is stopped and does not start at boot (traffic goes direct: a hotel login page,
# telling a VPN problem from a line problem). POSIX sh, runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/mode-switch.sh -- --install                 (learn)
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/mode-switch.sh -- --show
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/mode-switch.sh -- --install --vpn-on pressed
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/mode-switch.sh -- --remove
# How the switch reaches a script (OpenWrt 25.12 source): the device tree names it "mode", type switch, code BTN_0;
# gpio-button-hotplug reports every change as ACTION=pressed or ACTION=released, also the position at start-up;
# procd then runs /etc/rc.button/BTN_0. Which physical side reports "pressed" is not in the source, hence two stages:
# --install (no --vpn-on): the handler only records each position (logread -e mode-switch, and --show). Flip the switch
#             to the side you want for "VPN on", run --show: it prints that side's name (pressed or released).
# --install --vpn-on pressed|released: the handler acts. Away from that position: Podkop stop + disable, the mark
#             /etc/mode-switch.paused written (on flash: the pause holds across a reboot, and checks can report it).
#             Back to it: Podkop enable + start, the mark removed. Each position acts once: the same position again
#             changes nothing, except that it corrects Podkop when its real state drifted (v1.1: started or stopped
#             by hand since: on the VPN side Podkop is enabled and its engine running, paused it is stopped and disabled).
#             Installing or changing the side does not move Podkop: the next flip does.
#             The handler, its settings and the mark are listed in /etc/sysupgrade.conf (kept by backups and upgrades).
# --show:     handler installed or not, the side for "VPN on", the last position reported, paused or not, Podkop's state.
# --remove:   removes the handler and its settings; a pause made by the switch is undone first (Podkop enable + start).
# Run again: the same result (UNCHANGED). Not covered: the switch moved while the router was off is seen at the next
# flip if the start-up report arrives before the handler can run (OpenWrt's early boot): flip it once to be sure.
# Refuses changes while the settings storage is not ready (L61). Exit: 0 done, 1 refused or failed, 2 wrong usage.

H=/etc/rc.button/BTN_0
CONF=/etc/mode-switch.conf
MARK=/etc/mode-switch.paused
LAST=/tmp/mode-switch.last
SUPG=/etc/sysupgrade.conf
PODKOP=/etc/init.d/podkop
mode=""; side=""
while [ $# -gt 0 ]; do
  case "$1" in
    --install|--show|--remove) mode="${1#--}"; shift ;;
    --vpn-on) side="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    -h|--help) sed -n '2,27p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --install [--vpn-on pressed|released], --show, --remove)"; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "error: --install, --show or --remove is required"; exit 2; }
case "$side" in ""|pressed|released) ;; *) echo "error: --vpn-on takes pressed or released (from --show after a flip)"; exit 2 ;; esac
[ -z "$side" ] || [ "$mode" = install ] || { echo "error: --vpn-on goes with --install"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/mode-switch.sh v1.1"
echo "Parameters: --$mode${side:+ --vpn-on $side}"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
conf_side() {   # -> the configured side; empty when learning or not installed; fails on a damaged file
  [ -f "$CONF" ] || return 0
  [ "$(grep -c '^vpn_on=' "$CONF")" = 1 ] || return 1
  sed -n 's/^vpn_on=//p' "$CONF"
}
podkop_state() {
  [ -x "$PODKOP" ] || { echo "not installed"; return 0; }
  if "$PODKOP" enabled 2>/dev/null; then e="starts at boot"; else e="does not start at boot"; fi
  if pidof sing-box >/dev/null 2>&1; then r="running"; else r="not running"; fi
  echo "$r, $e"
}
cur=$(conf_side) || end "REFUSED: $CONF is damaged (vpn_on= missing or twice); --remove, then --install again" 1
echo "Handler $H: $( [ -f "$H" ] && { grep -q 'mode-switch' "$H" && echo installed || echo 'present, NOT ours'; } || echo none)"
echo "VPN on at position: ${cur:-$( [ -f "$H" ] && echo '(learning: the handler only records positions)' || echo '-')}"
echo "Last position reported: $( [ -f "$LAST" ] && cat "$LAST" || echo 'none since start-up (flip the switch once)')"
echo "Paused by the switch: $( [ -f "$MARK" ] && echo "YES (since $(cat "$MARK" 2>/dev/null))" || echo no)"
echo "Podkop: $(podkop_state)"
[ "$mode" = show ] && end "SHOWN" 0

st=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
[ "$st" = 2 ] || end "REFUSED: the settings storage is not marked ready (router/state.sh)" 1
if [ -f "$H" ] && ! grep -q 'mode-switch' "$H"; then end "REFUSED: $H exists and was not written by this script; look at it first" 1; fi

if [ "$mode" = remove ]; then
  [ -f "$H" ] || [ -f "$CONF" ] || [ -f "$MARK" ] || end "UNCHANGED: nothing installed" 0
  if [ -f "$MARK" ] && [ -x "$PODKOP" ]; then "$PODKOP" enable; "$PODKOP" start; echo "Pause undone: Podkop enabled and started"; fi
  rm -f "$H" "$CONF" "$MARK" "$LAST"
  if [ -f "$SUPG" ]; then grep -vx -e "$H" -e "$CONF" -e "$MARK" "$SUPG" > "$SUPG.new"; mv "$SUPG.new" "$SUPG"; fi
  sync
  end "REMOVED: the switch does nothing again" 0
fi

# install: the handler (the same text every time; the side lives in $CONF)
cat > "$H.new" <<'EOF'
#!/bin/sh
# MODE switch handler, written by router/mode-switch.sh (vpn-ninja); procd runs it with ACTION=pressed|released.
case "$ACTION" in pressed|released) ;; *) exit 0 ;; esac
echo "$ACTION" > /tmp/mode-switch.last
on=$(sed -n 's/^vpn_on=//p' /etc/mode-switch.conf 2>/dev/null | head -n 1)
if [ -z "$on" ]; then logger -t mode-switch "position $ACTION (learning: no action)"; exit 0; fi
[ -x /etc/init.d/podkop ] || { logger -t mode-switch "position $ACTION: Podkop not installed, no action"; exit 0; }
running() { [ -n "$(pidof sing-box 2>/dev/null)" ]; }   # Podkop's engine runs
if [ "$ACTION" = "$on" ]; then
  if [ ! -f /etc/mode-switch.paused ]; then   # already on by the mark: correct Podkop's real state if it drifted
    fix=""
    /etc/init.d/podkop enabled 2>/dev/null || { /etc/init.d/podkop enable; fix="enabled"; }
    running || { /etc/init.d/podkop start; fix="${fix:+$fix, }started"; }
    if [ -n "$fix" ]; then logger -t mode-switch "position $ACTION: VPN on, Podkop corrected ($fix)"; else logger -t mode-switch "position $ACTION: VPN on (already)"; fi
    exit 0
  fi
  rm -f /etc/mode-switch.paused; sync
  /etc/init.d/podkop enable; /etc/init.d/podkop start
  logger -t mode-switch "position $ACTION: VPN resumed (Podkop enabled and started)"
else
  if [ -f /etc/mode-switch.paused ]; then   # already paused by the mark: correct Podkop's real state if it drifted
    fix=""
    running && { /etc/init.d/podkop stop; fix="stopped"; }
    /etc/init.d/podkop enabled 2>/dev/null && { /etc/init.d/podkop disable; fix="${fix:+$fix, }disabled"; }
    if [ -n "$fix" ]; then logger -t mode-switch "position $ACTION: VPN paused, Podkop corrected ($fix)"; else logger -t mode-switch "position $ACTION: VPN paused (already)"; fi
    exit 0
  fi
  date -u +%Y-%m-%dT%H:%M:%SZ > /etc/mode-switch.paused; sync
  /etc/init.d/podkop stop; /etc/init.d/podkop disable
  logger -t mode-switch "position $ACTION: VPN paused (Podkop stopped, not started at boot)"
fi
exit 0
EOF
chmod 755 "$H.new"
changed=0
if cmp -s "$H.new" "$H"; then rm -f "$H.new"; else mv "$H.new" "$H"; changed=1; fi
if [ "$side" != "$cur" ]; then
  if [ -n "$side" ]; then printf 'vpn_on=%s\n' "$side" > "$CONF.new" && mv "$CONF.new" "$CONF"; else rm -f "$CONF"; fi
  changed=1
fi
touch "$SUPG"
for f in "$H" "$CONF" "$MARK"; do grep -qx "$f" "$SUPG" || { echo "$f" >> "$SUPG"; changed=1; }; done
sync
[ "$changed" -eq 1 ] || end "UNCHANGED: installed, VPN on at position ${side:-(learning)}" 0
[ -z "$side" ] && end "INSTALLED (learning): flip the switch to the side for 'VPN on', then --show; nothing else happens" 0
end "INSTALLED: VPN on at position $side, paused at the other; takes effect at the next flip" 0
