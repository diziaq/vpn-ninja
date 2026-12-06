#!/bin/sh
# kit-install.sh v1.1 - install Podkop, podkop-engine and the web interface from the offline kit (Router setup step 5).
# POSIX sh, not bash: it runs on the router. Started from the computer by mac/router-kit-install.sh (which copies the kit
# to /tmp/kit first); needs no internet.
#
# Steps: every kit file against the kit's SHA256SUMS (any mismatch stops here), free space, then
# "apk add --allow-untrusted" of all kit packages (Podkop's own two are not signed by OpenWrt), then proof:
# sing-box is podkop-engine 1.14.6-pdk (OpenWrt's own sing-box 1.13 cannot reach our servers, L50), podkop and
# luci-app-podkop are installed, the web interface is restarted so Services -> Podkop appears.
# Usage: sh kit-install.sh [--kit /tmp/kit]
# Exit: 0 installed and proven, 1 a check failed (reason printed), 2 wrong usage.

kit=/tmp/kit
while [ $# -gt 0 ]; do
  case "$1" in
    --kit) kit="${2:-}"; shift 2 ;;
    *) echo "error: unknown option $1 (accepted: --kit DIR)"; exit 2 ;;
  esac
done
echo "==== EVIDENCE ===="
echo "Script:     router/kit-install.sh v1.1"
echo "Parameters: --kit=$kit"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
[ -f "$kit/SHA256SUMS" ] || end "FAILED: no $kit/SHA256SUMS (was the kit copied? mac/router-kit-install.sh)" 1

echo
echo "---- 1. Checksums ----"
n=$(grep -c . "$kit/SHA256SUMS")
bad=$(cd "$kit" && sha256sum -c SHA256SUMS 2>&1 | grep -v ': OK$')
[ -z "$bad" ] || { echo "$bad" | sed 's/^/  /'; end "FAILED: kit files do not match their checksums (copy the kit again)" 1; }
echo "  all $n files match"

echo
echo "---- 2. Space ----"
free=$(df -k /overlay 2>/dev/null | awk 'NR == 2 {print $4}')
need=$(du -sk "$kit" | awk '{print $1 * 3}')
echo "  free on /overlay: ${free:-?} KB, kit x3: $need KB"
[ -n "$free" ] && [ "$free" -lt "$need" ] && end "FAILED: not enough space on /overlay" 1

echo
echo "---- 3. Install (no download) ----"
listed=$(awk '{f = $2; sub(/^\*/, "", f); if (f ~ /\.apk$/) print f}' "$kit/SHA256SUMS")
for f in "$kit"/*.apk; do   # only checked files go in: a stray .apk (e.g. OpenWrt's own sing-box) is refused
  [ -e "$f" ] || continue
  echo "$listed" | grep -qxF "$(basename "$f")" || end "FAILED: $(basename "$f") is in the kit but not in SHA256SUMS (remove it, or copy the kit again)" 1
done
had_page=$(apk info -e luci-app-podkop 2>/dev/null)
# shellcheck disable=SC2086  # the listed file names split on purpose (kit names have no spaces)
if ! (cd "$kit" && apk add --allow-untrusted $listed) > /tmp/kit-install.log 2>&1; then
  tail -n 15 /tmp/kit-install.log | sed 's/^/  /'
  end "FAILED: apk add (the lines above; copy them into the chat, never links)" 1
fi
tail -n 3 /tmp/kit-install.log | sed 's/^/  /'

echo
echo "---- 4. Proof ----"
sbv=$(sing-box version 2>/dev/null | head -n 1)
echo "  sing-box: ${sbv:-not found}"
pk=$(apk info -e podkop 2>/dev/null); lpk=$(apk info -e luci-app-podkop 2>/dev/null)
echo "  podkop: ${pk:-missing}; luci-app-podkop: ${lpk:-missing}"
# the web interface picks up a newly installed Podkop page; not on a second run (it would log the browser out)
[ -z "$had_page" ] && { /etc/init.d/rpcd restart >/dev/null 2>&1 || true; }
case "$sbv" in *1.14.6-pdk*) ;; *) end "FAILED: sing-box is not podkop-engine 1.14.6-pdk (OpenWrt's own 1.13 cannot reach our servers, L50)" 1 ;; esac
[ -n "$pk" ] && [ -n "$lpk" ] || end "FAILED: podkop or luci-app-podkop not installed" 1
echo
echo "Next: in the browser http://10.77.0.1 (reload: Cmd+Shift+R) -> Services -> Podkop; settings in Router setup step 5."
end "INSTALLED: $sbv, podkop, luci-app-podkop" 0
