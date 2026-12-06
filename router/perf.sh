#!/bin/sh
# shellcheck disable=SC2086,SC2046  # radio and interface names are plain identifiers; the two cpu numbers split on purpose
# perf.sh v1.0 - read-only: what limits the router's speed right now? POSIX sh, runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/perf.sh [-- --sample 5]
# Run it once idle and once while a speed test runs (docs/SPEED.md): a busy processor (sing-box near 100 % of one
# core), a busy channel, a weak device signal or a slow WAN link each show here.
# Shows: load and processor use over --sample seconds (total and sing-box), memory, temperature; the uplink (WAN cable
# link speed, or the Wi-Fi uplink's signal and rates); per radio its channel, width, noise and how busy the channel
# is (time the radio heard other traffic); each connected device with its signal and link rates.
# Exit: 0; 2 wrong usage or not OpenWrt.

sample=3
while [ $# -gt 0 ]; do
  case "$1" in
    --sample) sample="${2:-}"; shift 2 ;;
    *) echo "error: unknown option $1 (accepted: --sample SECONDS)"; exit 2 ;;
  esac
done
echo "$sample" | grep -Eq '^[0-9]+$' || { echo "error: --sample needs whole seconds"; exit 2; }
[ -f /etc/openwrt_release ] || { echo "error: not an OpenWrt system"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/perf.sh v1.0"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"

echo
echo "---- Processor, memory, temperature ----"
echo "  load: $(cut -d' ' -f1-3 /proc/loadavg); cores: $(grep -c ^processor /proc/cpuinfo)"
cpu() { awk '/^cpu / {print $2+$3+$4+$5+$6+$7+$8, $5+$6}' /proc/stat; }
sb=$(pidof sing-box | awk '{print $1}')
sbt() { [ -n "$sb" ] && awk '{print $14+$15}' "/proc/$sb/stat" 2>/dev/null || echo 0; }
set -- $(cpu); t1=$1; i1=$2; s1=$(sbt)
sleep "$sample"
set -- $(cpu); t2=$1; i2=$2; s2=$(sbt)
dt=$((t2 - t1)); [ "$dt" -gt 0 ] || dt=1
echo "  processor busy over ${sample}s: $(( 100 * (dt - (i2 - i1)) / dt )) % of all cores"
ncores=$(grep -c ^processor /proc/cpuinfo)
[ -n "$sb" ] && echo "  sing-box (pid $sb): $(( 100 * ncores * (s2 - s1) / dt )) % of one core, memory $(awk '/VmRSS/ {print $2 " KB"}' /proc/$sb/status)"
echo "  memory: $(free | awk '/Mem:/ {printf "%d MB used of %d MB, %d MB available", $3/1024, $2/1024, $7/1024}')"
for z in /sys/class/thermal/thermal_zone*/temp; do [ -f "$z" ] && echo "  temperature $(basename "$(dirname "$z")"): $(( $(cat "$z") / 1000 )) C"; done

echo
echo "---- Uplink ----"
wd=$(ifstatus wan 2>/dev/null | sed -n 's/.*"l3_device": "\([^"]*\)".*/\1/p' | head -n 1)
if [ -n "$wd" ] && ifstatus wan 2>/dev/null | grep -q '"address": "[0-9]'; then
  echo "  WAN cable ($wd): link $(cat /sys/class/net/$wd/speed 2>/dev/null || echo '?') Mbit/s, duplex $(cat /sys/class/net/$wd/duplex 2>/dev/null || echo '?')"
fi
if ifstatus wwan 2>/dev/null | grep -q '"address": "[0-9]'; then
  wi=$(ubus call network.wireless status 2>/dev/null | jsonfilter -e '@.*.interfaces[@.section="wwan"].ifname' 2>/dev/null | head -n 1)
  echo "  Wi-Fi uplink ($wi): $(iwinfo "$wi" info 2>/dev/null | awk '/Signal:|Bit Rate:|Channel:/' | tr -s ' ' | tr '\n' ';')"
fi

echo
echo "---- Radios ----"
for ifn in $(iwinfo 2>/dev/null | awk '/ESSID:/ {print $1}'); do
  inf=$(iwinfo "$ifn" info 2>/dev/null)
  echo "  $ifn: $(echo "$inf" | sed -n 's/.*ESSID: \(.*\)/\1/p' | head -n 1), $(echo "$inf" | sed -n 's/.*\(Channel: [0-9]* ([0-9.]* GHz)\).*/\1/p'), $(echo "$inf" | sed -n 's/.*\(HT Mode: [A-Z0-9]*\).*/\1/p'), $(echo "$inf" | sed -n 's/.*\(Noise: [-0-9]* dBm\).*/\1/p')"
  iw dev "$ifn" survey dump 2>/dev/null | awk -v i="$ifn" '
    /frequency:/ {f = $2; u = ($0 ~ /in use/)} /channel active time:/ {a = $4} /channel busy time:/ {b = $4}
    /channel transmit time:/ { if (u && a > 0) printf "    channel %s MHz: busy %d %% (of it this router sending %d %%)\n", f, 100 * b / a, 100 * $4 / a }'
  iwinfo "$ifn" assoclist 2>/dev/null | awk '
    /dBm/ {m = $1; s = $2} /RX:/ {rx = $2} /TX:/ {tx = $2; printf "    device ...%s: signal %s dBm, link down %s / up %s MBit/s\n", substr(m, 13), s, tx, rx}'
done
echo
echo "Status:     MEASURED"
echo "==== END ===="
