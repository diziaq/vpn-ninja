#!/bin/sh
# shellcheck disable=SC2086  # uci section names and radio names are plain identifiers
# join-wifi.sh v1.3 - the router takes its internet from another Wi-Fi (hotel, cafe, a friend's), no cable needed,
# while it keeps serving WORK through the VPN ("repeater" use). POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --scan
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh --secret "Password of the network" -- --join --ssid "Hotel WiFi"
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --status
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --repair
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --forget
#
# --scan:   the networks in range on both bands: name, channel, signal, security.
# --join:   one client connection "wwan" on the band where that network is strongest (or --band 2g|5g), its password
#           asked hidden (never shown or logged; or --key-file F, read and deleted at once; an open network needs none:
#           from the computer leave out --secret), DHCP, in the firewall's wan zone, its radio switched on. Every earlier client entry is removed first, also ones made in the
#           web page (LuCI's "Join network" makes its own): one radio can follow only one network's channel, so two
#           client entries break both (L64). Then waits up to 40 seconds for an address and checks the internet.
#           One radio does both jobs: WORK on that band moves to the other network's channel (normal).
# --status: every client entry (network, radio, security, router network, live channel, signal and link rate), the
#           wan zone's networks, the address and gateway, the internet by HTTPS.
# v1.3: the radio is switched on; a second --forget or --repair on a healthy uplink changes nothing (UNCHANGED);
#       "online" means the internet goes out through the Wi-Fi uplink (not the WAN cable); unapplied LuCI changes are
#       refused, not committed; OWE networks joined as such, WEP and enterprise (802.1X) refused; keys keep their spaces.
# --repair: keeps one client entry (the one named by --ssid, else the one the address runs through, else wwan, else
#           the first) with its saved password, removes the others, puts it back as "wwan" in the wan zone. No password asked.
# --forget: removes every client entry and wwan (back to the cable only).
# A login page (hotel): open any http:// address in a browser on a device on WORK with Podkop stopped
# (Services -> Podkop -> Stop), accept, then Start (Router setup step 3, option 2).
# Refuses changes while the settings storage is not marked ready (L61). Exit: 0 done/online, 1 failed, 2 usage.

mode=""; ssid=""; band=""; keyfile=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scan|--join|--status|--repair|--forget) mode="${1#--}"; shift ;;
    --ssid) ssid="${2:-}"; shift 2 ;;
    --band) band="${2:-}"; shift 2 ;;
    --key-file) keyfile="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --scan, --join --ssid NAME [--band 2g|5g] [--key-file F], --status, --repair [--ssid NAME], --forget)"; exit 2 ;;
  esac
done
key=""; have_key=0
if [ -n "$keyfile" ]; then   # read and delete at once, whatever happens next (it lives in RAM, /tmp)
  [ -f "$keyfile" ] || { echo "error: --key-file $keyfile does not exist"; exit 2; }
  key=$(cat "$keyfile"); rm -f "$keyfile"; have_key=1
fi
[ -n "$mode" ] || { echo "error: one of --scan, --join, --status, --repair, --forget is required"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/join-wifi.sh v1.3"
echo "Parameters: --$mode${ssid:+ --ssid=$ssid}${band:+ --band=$band}${keyfile:+ --key-file=(given)}"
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
stas() { uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)\.mode='sta'$/\1/p"; }   # every client entry
clean_uci() {   # CONFIG...: refuse to commit changes someone else staged (a LuCI page saved without Apply)
  for c in "$@"; do [ -z "$(uci changes "$c" 2>/dev/null)" ] || end "REFUSED: unapplied changes in $c (a LuCI page saved without Save & Apply): apply or revert them there first" 1; done
}
sta_ifname() { ubus call network.wireless status 2>/dev/null | jsonfilter -e "@.*.interfaces[@.section='$1'].ifname" 2>/dev/null | head -n 1; }
wan_zone() { uci -q show firewall | sed -n "s/^firewall\.\([^.=]*\)\.name='wan'$/\1/p" | head -n 1; }
online() {   # -> prints address, gateway, internet; returns 0 when HTTPS by address connects
  w=$(ifstatus wwan 2>/dev/null)
  a=$(echo "$w" | sed -n 's/.*"address": "\([0-9.]*\)".*/\1/p' | head -n 1)
  g=$(echo "$w" | sed -n 's/.*"nexthop": "\([0-9.]*\)".*/\1/p' | head -n 1)
  echo "  wwan address ${a:-none}, gateway ${g:-none}"
  [ -n "$a" ] || return 1
  l3=$(echo "$w" | sed -n 's/.*"l3_device": "\([^"]*\)".*/\1/p' | head -n 1)
  dv=$(ip route get 8.8.8.8 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)
  if [ -n "$l3" ] && [ -n "$dv" ] && [ "$dv" != "$l3" ]; then
    echo "  internet: goes out through $dv (the WAN cable), not the Wi-Fi uplink ($l3): unplug the WAN cable to test the Wi-Fi alone"; return 1
  fi
  if wget -q -T 6 --no-check-certificate -O /dev/null https://8.8.8.8/ 2>/dev/null || wget -q -T 6 --no-check-certificate -O /dev/null https://1.1.1.1/ 2>/dev/null; then
    echo "  internet: HTTPS by address connects"; return 0
  fi
  echo "  internet: no connection (a login page network? see the header: Podkop Stop, accept the page, Start)"; return 1
}

show_stas() {   # every client entry with its live link, the wan zone, wwan
  for s in $(stas); do
    d=""; [ "$(uci -q get wireless.$s.disabled)" = 1 ] && d=", DISABLED"
    echo "  client entry $s: network \"$(uci -q get wireless.$s.ssid)\" on $(uci -q get wireless.$s.device), security $(uci -q get wireless.$s.encryption || echo none), router network $(uci -q get wireless.$s.network || echo none)$d"
    i=$(sta_ifname "$s")
    if [ -n "$i" ]; then
      echo "    running as $i:"
      iwinfo "$i" info 2>/dev/null | awk '/Channel:|Signal:|Bit Rate:/ { sub(/^ +/, ""); print "      " $0 }'
    else echo "    not running"; fi
  done
  z=$(wan_zone)
  echo "  firewall wan zone networks: $( [ -n "$z" ] && uci -q get firewall.$z.network || echo '(no wan zone)')"
  echo "  router network wwan: $(uci -q get network.wwan.proto || echo 'missing')"
}
drop_stas() {   # removes every client entry, the networks only they used, and wwan (no reload)
  z=$(wan_zone)
  for s in $(stas); do
    n=$(uci -q get wireless.$s.network)
    uci -q delete wireless.$s; echo "  removed client entry $s"
    case "$n" in ""|lan|wan|wan6|wwan) ;; *) uci -q delete network.$n; [ -n "$z" ] && uci -q del_list firewall.$z.network="$n" ;; esac
  done
  uci -q delete network.wwan; [ -n "$z" ] && uci -q del_list firewall.$z.network='wwan'
}
write_wwan() {   # RADIO SSID ENCRYPTION (the key from $key): the one client entry, in the wan zone
  uci -q delete wireless.$1.disabled   # a fresh OpenWrt has its radios off
  uci set wireless.wwan=wifi-iface
  uci set wireless.wwan.device="$1"; uci set wireless.wwan.mode=sta; uci set wireless.wwan.network=wwan
  uci set wireless.wwan.ssid="$2"; uci set wireless.wwan.encryption="$3"
  case "$3" in none|owe) ;; *) uci set wireless.wwan.key="$key" ;; esac
  key=""
  uci set network.wwan=interface; uci set network.wwan.proto=dhcp
  z=$(wan_zone)
  if [ -n "$z" ]; then uci -q del_list firewall.$z.network='wwan'; uci add_list firewall.$z.network='wwan'; fi
}
apply() {   # commit, reload, wait up to 40 seconds for an address
  uci commit wireless; uci commit network; uci commit firewall; sync
  wifi reload 2>/dev/null; /etc/init.d/network reload 2>/dev/null; /etc/init.d/firewall reload >/dev/null 2>&1
  [ "$1" = wait ] || return 0
  echo "Joining; waiting up to 40 seconds for an address..."
  i=0; while [ "$i" -lt 8 ]; do ifstatus wwan 2>/dev/null | grep -q '"address": "[0-9]' && break; sleep 5; i=$((i + 1)); done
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
  n=$(stas | grep -c .)
  [ "$n" -gt 0 ] || end "NO WI-FI UPLINK (the cable only)" 0
  show_stas
  z=$(wan_zone); inzone=1
  [ -n "$z" ] && ! uci -q get firewall.$z.network | grep -qw wwan && inzone=0
  if online; then
    [ "$n" -gt 1 ] && end "ONLINE through the Wi-Fi uplink, but $n client entries: --repair keeps one (L64)" 0
    end "ONLINE through the Wi-Fi uplink" 0
  fi
  [ "$n" -gt 1 ] && end "NOT ONLINE: $n client entries on the radios; one radio follows one channel: --repair keeps one (L64)" 1
  [ "$inzone" -eq 0 ] && end "NOT ONLINE: wwan is not in the firewall's wan zone: --repair" 1
  end "NOT ONLINE (see the lines above)" 1 ;;
forget)
  ready
  [ -n "$(stas)" ] || uci -q get network.wwan >/dev/null || end "UNCHANGED: no Wi-Fi uplink (the cable only)" 0
  clean_uci wireless network firewall
  drop_stas
  apply
  end "FORGOTTEN: the Wi-Fi uplink is removed (the cable only)" 0 ;;
repair)
  ready
  keep=""
  if [ -n "$ssid" ]; then for s in $(stas); do [ "$(uci -q get wireless.$s.ssid)" = "$ssid" ] && { keep=$s; break; }; done
    [ -n "$keep" ] || end "NOTHING TO KEEP: no client entry for \"$ssid\" (--status lists them; --join makes one)" 1
  else
    l3=$(ifstatus wwan 2>/dev/null | sed -n 's/.*"l3_device": "\([^"]*\)".*/\1/p' | head -n 1)
    for s in $(stas); do [ -n "$l3" ] && [ "$(sta_ifname "$s")" = "$l3" ] && { keep=$s; break; }; done
    [ -z "$keep" ] && uci -q get wireless.wwan >/dev/null && [ "$(uci -q get wireless.wwan.mode)" = sta ] && keep=wwan
    [ -z "$keep" ] && keep=$(stas | head -n 1)
  fi
  [ -n "$keep" ] || end "NOTHING TO REPAIR: no client entry (--join makes one)" 1
  z=$(wan_zone)
  if [ "$keep" = wwan ] && [ "$(stas | grep -c .)" = 1 ] && [ "$(uci -q get wireless.wwan.network)" = wwan ] \
     && [ "$(uci -q get network.wwan.proto)" = dhcp ] && { [ -z "$z" ] || uci -q get firewall.$z.network | grep -qw wwan; }; then
    echo "One client entry \"$(uci -q get wireless.wwan.ssid)\" (wwan), in the wan zone: nothing to repair."
    if online; then end "UNCHANGED: one client entry, ONLINE" 0; fi
    end "UNCHANGED: one client entry, NOT ONLINE (signal, password or a login page; --join again if the password changed)" 1
  fi
  clean_uci wireless network firewall
  r=$(uci -q get wireless.$keep.device); ss=$(uci -q get wireless.$keep.ssid); enc=$(uci -q get wireless.$keep.encryption)
  [ -n "$enc" ] || enc=none
  key=$(uci -q get wireless.$keep.key)
  echo "Keeping \"$ss\" on $r (entry $keep, security $enc); every other client entry goes:"
  drop_stas
  write_wwan "$r" "$ss" "$enc"
  apply wait
  if online; then end "REPAIRED AND ONLINE: one client entry, \"$ss\" on $r" 0; fi
  end "REPAIRED, NOT ONLINE: weak or too strong signal (routers 1-2 m apart), wrong saved password, or a login page" 1 ;;
esac

# --join
[ -n "$ssid" ] || { echo "error: --join needs --ssid NAME (from --scan)"; exit 2; }
ready
found=""; best=-999; sec=""
for r in $(radios); do
  b=$(uci -q get wireless.$r.band)
  [ -n "$band" ] && [ "$b" != "$band" ] && continue
  line=$(scan_radio "$r" | SSID="$ssid" awk -F'\t' '$4 == ENVIRON["SSID"]' | sort -n -r | head -n 1)
  [ -n "$line" ] || continue
  sig=$(echo "$line" | cut -f1); [ -n "$sig" ] || sig=-99
  if [ "$sig" -gt "$best" ]; then best=$sig; found=$r; sec=$(echo "$line" | cut -f3); fi
done
[ -n "$found" ] || end "NOT FOUND: no network named \"$ssid\" in range${band:+ on $band} (run --scan; names are exact)" 1
case "$sec" in
  *none*|*None*|"") enc=none ;;
  *OWE*) enc=owe ;;
  *WEP*) end "REFUSED: \"$ssid\" uses WEP (insecure, not supported here); use another network" 1 ;;
  *802.1X*|*EAP*) end "REFUSED: \"$ssid\" is an enterprise network (802.1X login), not supported here" 1 ;;
  *SAE*) case "$sec" in *PSK*) enc=psk2 ;; *) enc=sae ;; esac ;;
  *) enc=psk2 ;;
esac
echo "Network \"$ssid\": strongest on $found ($(uci -q get wireless.$found.band)), signal $best dBm, security: ${sec:-?} -> $enc"
if [ "$enc" != none ] && [ "$enc" != owe ] && [ "$have_key" -eq 0 ]; then
  printf 'Password of "%s" (nothing is shown while typing): ' "$ssid"
  if [ -t 0 ]; then   # typed on a terminal: only when echo can really be switched off (BusyBox may lack stty, L63)
    command -v stty >/dev/null 2>&1 || { echo; echo "This router cannot hide typing. Run it from the computer: bash mac/run-on-router.sh ... --secret \"<prompt>\" -- ..."; exit 1; }
    stty -echo; IFS= read -r key; stty echo; echo
  else IFS= read -r key; fi   # without a terminal: from mac/run-on-router.sh --secret
fi
[ "$enc" = none ] || [ "$enc" = owe ] || [ -n "$key" ] || end "REFUSED: no password given for a protected network" 1
clean_uci wireless network firewall
echo "Every earlier client entry goes (one radio follows one network's channel, L64):"
drop_stas
write_wwan "$found" "$ssid" "$enc"
apply wait
if online; then end "JOINED AND ONLINE: \"$ssid\" on $found; WORK keeps serving (on that band it follows this network's channel)" 0; fi
end "JOINED, NOT ONLINE: wrong password, weak or too strong signal (routers 1-2 m apart), or a login page (see the header)" 1
