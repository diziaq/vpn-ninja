#!/bin/sh
# shellcheck disable=SC2086  # uci section names and radio names are plain identifiers
# join-wifi.sh v1.1 - the router takes its internet from another Wi-Fi (hotel, cafe, a friend's), no cable needed,
# while it keeps serving WORK through the VPN ("repeater" use). POSIX sh, not bash: it runs on the router. From the Mac:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --scan
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh --secret "Password of the network" -- --join --ssid "Hotel WiFi"
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --status
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --forget
#
# --scan:   the networks in range on both bands: name, channel, signal, security.
# --join:   one client connection "wwan" on the band where that network is strongest (or --band 2g|5g), its password
#           asked hidden (never shown or logged; Enter alone for an open network), DHCP, in the firewall's wan zone;
#           an earlier wwan is replaced. Then waits up to 40 seconds for an address and checks the internet.
#           One radio does both jobs: WORK on that band moves to the other network's channel (normal).
# --status: the wwan connection: settings, address, gateway, internet by HTTPS.
# --forget: removes wwan (back to the cable only).
# A login page (hotel): open any http:// address in a browser on a device on WORK with Podkop stopped
# (Services -> Podkop -> Stop), accept, then Start (Router setup step 3, option 2).
# Refuses changes while the settings storage is not marked ready (L61). Exit: 0 done/online, 1 failed, 2 usage.

mode=""; ssid=""; band=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scan|--join|--status|--forget) mode="${1#--}"; shift ;;
    --ssid) ssid="${2:-}"; shift 2 ;;
    --band) band="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --scan, --join --ssid NAME [--band 2g|5g], --status, --forget)"; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "error: one of --scan, --join, --status, --forget is required"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/join-wifi.sh v1.1"
echo "Parameters: --$mode${ssid:+ --ssid=$ssid}${band:+ --band=$band}"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
radios() { uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-device$/\1/p"; }
scan_dev() {   # RADIO -> its running interface (e.g. phy0-ap0), which iwinfo scans with; else the radio name
  ifn=$(ubus call network.wireless status 2>/dev/null | jsonfilter -e "@.$1.interfaces[0].ifname" 2>/dev/null)
  echo "${ifn:-$1}"
}
scan_radio() {   # RADIO -> lines "signal<TAB>channel<TAB>security<TAB>name"
  iwinfo "$(scan_dev "$1")" scan 2>/dev/null | awk '
    /ESSID:/ { if (n != "") print s "\t" c "\t" e "\t" n; n = $0; sub(/.*ESSID: "/, "", n); sub(/"$/, "", n); s = ""; c = ""; e = "" }
    /Channel:/ { c = $0; sub(/.*Channel: /, "", c); sub(/ .*/, "", c) }
    /Signal:/ { s = $0; sub(/.*Signal: /, "", s); sub(/ .*/, "", s) }
    /Encryption:/ { e = $0; sub(/.*Encryption: /, "", e) }
    END { if (n != "") print s "\t" c "\t" e "\t" n }'
}
ready() {
  st=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
  [ "$st" = 2 ] || end "REFUSED: the settings storage is not marked ready (router/state.sh); never unplug the power" 1
}
wan_zone() { uci -q show firewall | sed -n "s/^firewall\.\([^.=]*\)\.name='wan'$/\1/p" | head -n 1; }
online() {   # -> prints address, gateway, internet; returns 0 when HTTPS by address connects
  w=$(ifstatus wwan 2>/dev/null)
  a=$(echo "$w" | sed -n 's/.*"address": "\([0-9.]*\)".*/\1/p' | head -n 1)
  g=$(echo "$w" | sed -n 's/.*"nexthop": "\([0-9.]*\)".*/\1/p' | head -n 1)
  echo "  wwan address ${a:-none}, gateway ${g:-none}"
  [ -n "$a" ] || return 1
  if wget -q -T 6 --no-check-certificate -O /dev/null https://8.8.8.8/ 2>/dev/null || wget -q -T 6 --no-check-certificate -O /dev/null https://1.1.1.1/ 2>/dev/null; then
    echo "  internet: HTTPS by address connects"; return 0
  fi
  echo "  internet: no connection (a login page network? see the header: Podkop Stop, accept the page, Start)"; return 1
}

case "$mode" in
scan)
  echo
  for r in $(radios); do
    echo "---- $(uci -q get wireless.$r.band || echo "$r") ($r) ----"
    scan_radio "$r" | sort -n -r | awk -F'\t' '{ printf "  %-32s channel %-4s signal %-4s dBm  %s\n", $4, $2, $1, $3 }'
  done
  end "SCANNED (signal: -50 strong, -70 usable, -80 weak)" 0 ;;
status)
  echo
  if [ -z "$(uci -q get wireless.wwan)" ]; then end "NO WI-FI UPLINK (the cable only)" 0; fi
  echo "  joined: $(uci -q get wireless.wwan.ssid) on $(uci -q get wireless.wwan.device), security $(uci -q get wireless.wwan.encryption)"
  if online; then end "ONLINE through the Wi-Fi uplink" 0; else end "NOT ONLINE (see the lines above)" 1; fi ;;
forget)
  ready
  uci -q delete wireless.wwan; uci -q delete network.wwan
  z=$(wan_zone); [ -n "$z" ] && uci -q del_list firewall.$z.network='wwan'
  uci commit wireless; uci commit network; uci commit firewall; sync
  wifi reload 2>/dev/null; /etc/init.d/network reload 2>/dev/null
  end "FORGOTTEN: the Wi-Fi uplink is removed (the cable only)" 0 ;;
esac

# --join
[ -n "$ssid" ] || { echo "error: --join needs --ssid NAME (from --scan)"; exit 2; }
ready
found=""; best=-999; sec=""
for r in $(radios); do
  b=$(uci -q get wireless.$r.band)
  [ -n "$band" ] && [ "$b" != "$band" ] && continue
  line=$(scan_radio "$r" | awk -F'\t' -v n="$ssid" '$4 == n' | sort -n -r | head -n 1)
  [ -n "$line" ] || continue
  sig=$(echo "$line" | cut -f1); [ -n "$sig" ] || sig=-99
  if [ "$sig" -gt "$best" ]; then best=$sig; found=$r; sec=$(echo "$line" | cut -f3); fi
done
[ -n "$found" ] || end "NOT FOUND: no network named \"$ssid\" in range${band:+ on $band} (run --scan; names are exact)" 1
case "$sec" in
  *none*|*None*|"") enc=none ;;
  *SAE*) case "$sec" in *PSK*) enc=psk2 ;; *) enc=sae ;; esac ;;
  *WPA2*|*PSK*|*WPA*) enc=psk2 ;;
  *) enc=psk2 ;;
esac
echo "Network \"$ssid\": strongest on $found ($(uci -q get wireless.$found.band)), signal $best dBm, security: ${sec:-?} -> $enc"
key=""
if [ "$enc" != none ]; then
  printf 'Password of "%s" (nothing is shown while typing): ' "$ssid"
  if [ -t 0 ]; then   # typed on a terminal: only when echo can really be switched off (BusyBox may lack stty, L63)
    command -v stty >/dev/null 2>&1 || { echo; echo "This router cannot hide typing. Run it from the Mac: bash mac/run-on-router.sh ... --secret \"<prompt>\" -- ..."; exit 1; }
    stty -echo; read -r key; stty echo; echo
  else read -r key; fi   # without a terminal: from mac/run-on-router.sh --secret
  [ -n "$key" ] || end "REFUSED: no password given for a protected network" 1
fi
uci -q delete wireless.wwan
uci set wireless.wwan=wifi-iface
uci set wireless.wwan.device="$found"; uci set wireless.wwan.mode=sta; uci set wireless.wwan.network=wwan
uci set wireless.wwan.ssid="$ssid"; uci set wireless.wwan.encryption="$enc"
[ "$enc" != none ] && uci set wireless.wwan.key="$key"
key=""
uci set network.wwan=interface; uci set network.wwan.proto=dhcp
z=$(wan_zone)
if [ -n "$z" ]; then uci -q del_list firewall.$z.network='wwan'; uci add_list firewall.$z.network='wwan'; fi
uci commit wireless; uci commit network; uci commit firewall; sync
wifi reload 2>/dev/null; /etc/init.d/network reload 2>/dev/null; /etc/init.d/firewall reload >/dev/null 2>&1
echo "Joining; waiting up to 40 seconds for an address..."
i=0; while [ "$i" -lt 8 ]; do ifstatus wwan 2>/dev/null | grep -q '"address": "[0-9]' && break; sleep 5; i=$((i + 1)); done
if online; then end "JOINED AND ONLINE: \"$ssid\" on $found; WORK keeps serving (on that band it follows this network's channel)" 0; fi
end "JOINED, NOT ONLINE: wrong password, weak signal (move the router closer), or a login page (see the header)" 1
