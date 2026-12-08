#!/bin/sh
# shellcheck disable=SC2086,SC2018,SC2019  # uci section names are plain identifiers; country codes are ASCII letters
# wifi.sh v1.4 - the router's own Wi-Fi (Router setup step 4): check it, or set it up the guide's way.
# POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wifi.sh -- --check
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/wifi.sh --secret "Wi-Fi key for WORK" -- --apply --country GE
#
# --check (read-only): per radio its band, country, channel, width and on/off; per network name its radio, security
#   and on/off; the regulatory country actually in force (W1: must not be CN on a CN unit) and the running access
#   points with their transmit power (W2).
# --apply: on every radio the country (--country, two letters: GE Georgia, RU Russia), 5 GHz channel 36 at 80 MHz
#   (--width 160: HE160, the 160 MHz value OpenWrt 25.12's LuCI offers for 802.11ax; it spans the radar channels 52-64,
#   so the radio first listens about a minute; a trial only, router-guide.sh step wifi160, NEXT-STEPS 6a),
#   2.4 GHz channel 1 at 20 MHz, radio on; on every access point of the LAN the name (--ssid, default WORK) and
#   WPA2/WPA3 mixed security with a key asked hidden (never shown, never logged; 8-63 characters, from the password
#   manager; spaces in it are kept); unapplied LuCI changes are refused, not committed; then reloads Wi-Fi (only if a value changed: run again, nothing drops) and runs the check. Refuses while the settings storage is not marked ready (L61).
# --set-width 80|160: only the 5 GHz radio's width (HE80/HE160); name, key, security, channels and country stay; no
#   key is asked; reloads Wi-Fi only when it changed (the 160 MHz trial: router-guide.sh step wifi160). Run it over the
#   cable: the Wi-Fi restarts, and a session over that Wi-Fi drops.
# v1.4: --set-width (BERYL-7C95, 2026-12-08: the trial used --apply, which also set the key: a mistyped key locked out
#       every device until the key was set again, L78).
# v1.3: --width 80|160 (default 80); after a change to 160 it waits 75 s instead of 15 (the radar listening time).
# Usage: sh wifi.sh --check | --apply --country CC [--ssid NAME] [--width 80|160] | --set-width 80|160
# Exit: 0 check done / applied and both radios run, 1 refused or a radio does not run, 2 wrong usage.

mode=""; country=""; ssid="WORK"; width=80
while [ $# -gt 0 ]; do
  case "$1" in
    --check) mode=check; shift ;;
    --apply) mode=apply; shift ;;
    --country) country=$(echo "${2:-}" | tr 'a-z' 'A-Z'); shift 2 ;;
    --ssid) ssid="${2:-}"; shift 2 ;;
    --width) width="${2:-}"; shift 2 ;;
    --set-width) mode=setwidth; width="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --check, --apply, --country CC, --ssid NAME, --width 80|160, --set-width 80|160)"; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "error: --check, --apply or --set-width is required"; exit 2; }
case "$width" in 80|160) ;; *) echo "error: --width and --set-width take 80 or 160"; exit 2 ;; esac
echo "==== EVIDENCE ===="
echo "Script:     router/wifi.sh v1.4"
echo "Parameters: --$mode${country:+ --country=$country} --ssid=$ssid --width=$width"

check() {
  echo
  echo "---- Radios (settings) ----"
  for r in $(uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-device$/\1/p"); do
    echo "  $r: band $(uci -q get wireless.$r.band || echo '?'), country $(uci -q get wireless.$r.country || echo 'not set'), channel $(uci -q get wireless.$r.channel || echo '?'), width $(uci -q get wireless.$r.htmode || echo '?'), $( [ "$(uci -q get wireless.$r.disabled)" = 1 ] && echo OFF || echo on)"
  done
  echo "---- Networks (settings) ----"
  for i in $(uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-iface$/\1/p"); do
    echo "  $i: name $(uci -q get wireless.$i.ssid || echo '?') on $(uci -q get wireless.$i.device || echo '?'), mode $(uci -q get wireless.$i.mode || echo '?'), network $(uci -q get wireless.$i.network || echo '?'), security $(uci -q get wireless.$i.encryption || echo none), $( [ "$(uci -q get wireless.$i.disabled)" = 1 ] && echo OFF || echo on)"
  done
  echo "---- In force ----"
  reg=$(iw reg get 2>/dev/null | sed -n 's/^country \([A-Z0-9]*\).*/\1/p' | head -n 1)
  echo "  W1 regulatory country: ${reg:-?}$( [ "$reg" = CN ] && echo '  <- still CN: on a CN unit keep it as SPARE, note this, ask')"
  aps=$(iwinfo 2>/dev/null | awk '/ESSID:/ {e = $0; sub(/.*ESSID: /, "", e)} /Mode: Master/ {m = 1} /Channel:/ {c = $0; sub(/.*Channel: /, "", c); sub(/ .*/, "", c)} /Tx-Power:/ {t = $0; sub(/.*Tx-Power: /, "", t); sub(/ .*/, "", t); if (m) print "  " e " channel " c " power " t " dBm"; m = 0}')
  if [ -n "$aps" ]; then echo "  W2 running access points:"; echo "$aps"; else echo "  W2 running access points: none"; fi
  running=$(echo "$aps" | grep -c 'power [1-9]' || true)
}

if [ "$mode" = check ]; then
  check
  echo; echo "Status:     CHECKED: ${running:-0} access point(s) running with power"; echo "==== END ===="; exit 0
fi

if [ "$mode" = setwidth ]; then
  state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
  [ "$state" = 2 ] || { echo "The settings storage is not marked ready (.fs_state $state): run router/state.sh first."; echo; echo "Status:     REFUSED: storage not ready"; echo "==== END ===="; exit 1; }
  [ -z "$(uci changes wireless 2>/dev/null)" ] || { echo; echo "Status:     REFUSED: unapplied changes in wireless (apply or revert them in LuCI first)"; echo "==== END ===="; exit 1; }
  n=0
  for r in $(uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-device$/\1/p"); do
    [ "$(uci -q get wireless.$r.band)" = 5g ] || continue
    uci set wireless.$r.htmode="HE$width"; n=$((n + 1))
  done
  [ "$n" -gt 0 ] || { echo; echo "Status:     REFUSED: no 5 GHz radio"; echo "==== END ===="; exit 1; }
  if [ -z "$(uci changes wireless)" ]; then
    echo "5 GHz is already $width MHz: nothing written, Wi-Fi not reloaded."
  else
    uci commit wireless && sync
    wifi reload 2>/dev/null || wifi 2>/dev/null
    wait_s=15; [ "$width" = 160 ] && wait_s=75   # 160 MHz spans radar channels: the radio listens about a minute first
    echo "Only the 5 GHz width changed (name, key, security, channels kept). Wi-Fi reloading; waiting $wait_s seconds..."
    sleep "$wait_s"
  fi
  check
  echo; echo "Status:     WIDTH SET: 5 GHz at $width MHz; ${running:-0} access point(s) running with power"; echo "==== END ===="
  [ "${running:-0}" -ge 2 ] && exit 0 || exit 1
fi

echo "$country" | grep -Eq '^[A-Z]{2}$' || { echo "error: --apply needs --country, two letters (GE, RU, ...)"; exit 2; }
[ -n "$ssid" ] || { echo "error: --ssid must not be empty"; exit 2; }
state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
if [ "$state" != 2 ]; then
  echo "The settings storage is not marked ready (.fs_state $state): changes now could be discarded. Run router/state.sh;"
  echo "wait until it says READY. Never unplug the power meanwhile."
  echo; echo "Status:     REFUSED: storage not ready"; echo "==== END ===="; exit 1
fi
if [ -n "$(uci changes wireless 2>/dev/null)" ]; then
  echo; echo "Status:     REFUSED: unapplied changes in wireless (a LuCI page saved without Save & Apply): apply or revert them there first"; echo "==== END ===="; exit 1
fi
# the key: asked hidden, never echoed, never written to the log (only to the router's settings)
printf 'Wi-Fi key for %s (from the password manager, 8-63 characters; nothing is shown while typing): ' "$ssid"
if [ -t 0 ]; then   # typed on a terminal: only when echo can really be switched off (BusyBox may lack stty, L63)
    command -v stty >/dev/null 2>&1 || { echo; echo "This router cannot hide typing. Run it from the computer: bash mac/run-on-router.sh ... --secret \"<prompt>\" -- ..."; exit 1; }
    stty -echo; IFS= read -r key; stty echo; echo
  else IFS= read -r key; fi   # without a terminal: from mac/run-on-router.sh --secret
len=$(printf '%s' "$key" | wc -c | tr -d ' ')
if [ "$len" -lt 8 ] || [ "$len" -gt 63 ]; then echo "The key has $len characters; 8 to 63 are needed."; echo; echo "Status:     REFUSED: key length"; echo "==== END ===="; exit 1; fi
for r in $(uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-device$/\1/p"); do
  uci set wireless.$r.country="$country"
  uci -q delete wireless.$r.disabled
  case "$(uci -q get wireless.$r.band)" in
    5g) uci set wireless.$r.channel=36; uci set wireless.$r.htmode="HE$width" ;;
    2g) uci set wireless.$r.channel=1; uci set wireless.$r.htmode=HE20 ;;
  esac
done
n=0
for i in $(uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-iface$/\1/p"); do
  [ "$(uci -q get wireless.$i.mode)" = ap ] && [ "$(uci -q get wireless.$i.network)" = lan ] || continue
  uci set wireless.$i.ssid="$ssid"; uci set wireless.$i.encryption=sae-mixed; uci set wireless.$i.key="$key"
  uci -q delete wireless.$i.disabled; n=$((n + 1))
done
key=""
echo "Set: country $country, 5 GHz channel 36 / $width MHz, 2.4 GHz channel 1 / 20 MHz, $n access point(s) named $ssid, WPA2/WPA3 mixed."
if [ -z "$(uci changes wireless)" ]; then   # run again with the same values: no reload, no Wi-Fi drop
  echo "Every value was already in place: nothing written, Wi-Fi not reloaded."
else
  uci commit wireless && sync
  wifi reload 2>/dev/null || wifi 2>/dev/null
  wait_s=15; [ "$width" = 160 ] && wait_s=75   # 160 MHz spans radar channels: the radio listens about a minute first
  echo "Wi-Fi reloading; waiting $wait_s seconds..."
  sleep "$wait_s"
fi
check
echo
if [ "${running:-0}" -ge 2 ]; then
  echo "Status:     APPLIED: $running access points running; now W3: a phone and the laptop see $ssid and connect"; echo "==== END ===="; exit 0
fi
echo "Status:     APPLIED, BUT only ${running:-0} access point(s) running: run --check again in a minute; see Router setup step 4"
echo "==== END ===="; exit 1
