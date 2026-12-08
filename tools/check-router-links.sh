#!/bin/sh
# check-router-links.sh v1.2 - can this network reach every web address the router setup uses?
# POSIX sh, not bash: it also runs on the router itself (OpenWrt has no bash; it has uclient-fetch as wget).
# Run it from the network where the router will work (on a laptop there, or on the router after step 3 of the
# router setup). For each address it prints OK or FAIL and, on FAIL, the emergency copy in the offline kit.
#
# Usage:  sh tools/check-router-links.sh [--release 25.12.6]
#         on the router:  sh /tmp/check-router-links.sh
# v1.2: the kit folder is .private/work/downloads/router-kit (sealed/work layout).
# v1.1: the kernel-modules feed (its folder name holds the kernel version, read from the listing).
# Exit: 0 all reachable, 1 at least one unreachable (use the kit copies), 2 wrong usage.

RELEASE=25.12.6
if [ "${1:-}" = "--release" ] && [ -n "${2:-}" ]; then RELEASE=$2; elif [ $# -gt 0 ]; then
  echo "usage: sh check-router-links.sh [--release 25.12.6]" >&2; exit 2
fi
B="https://downloads.openwrt.org/releases/$RELEASE"
KIT=".private/work/downloads/router-kit"

if command -v curl >/dev/null 2>&1; then
  probe() { curl -fsS -o /dev/null -r 0-1023 --max-time 15 "$1" 2>/dev/null; }
elif command -v wget >/dev/null 2>&1; then
  probe() { wget -q -O /dev/null -T 15 "$1" 2>/dev/null; }   # OpenWrt's wget (uclient-fetch); downloads small files fully
else
  echo "error: neither curl nor wget found" >&2; exit 2
fi

fails=0
check() {   # $1 = what, $2 = address, $3 = emergency copy in the kit
  if probe "$2"; then
    printf 'OK    %s\n' "$1"
  else
    printf 'FAIL  %s\n      %s\n      use instead: %s\n' "$1" "$2" "$3"
    fails=$((fails + 1))
  fi
}

echo "Router setup addresses (OpenWrt $RELEASE), checked from this network:"
check "OpenWrt checksums" "$B/targets/mediatek/filogic/sha256sums" "$KIT/openwrt-$RELEASE-filogic-sha256sums"
check "OpenWrt image for GL-MT3000" "$B/targets/mediatek/filogic/openwrt-$RELEASE-mediatek-filogic-glinet_gl-mt3000-squashfs-sysupgrade.bin" "$KIT/openwrt-$RELEASE-mediatek-filogic-glinet_gl-mt3000-squashfs-sysupgrade.bin"
check "package feed: target" "$B/targets/mediatek/filogic/packages/packages.adb" "$KIT/apk-$RELEASE/ (all packages Podkop and LuCI need)"
KMODS=$(probe_list() { if command -v curl >/dev/null 2>&1; then curl -fsS --max-time 15 "$1"; else wget -q -O - -T 15 "$1"; fi; }; probe_list "$B/targets/mediatek/filogic/kmods/" 2>/dev/null | grep -oE 'href="[0-9][^"/]*/"' | head -n 1 | sed -E 's/href="([^"]+)\/"/\1/')
check "package feed: kernel modules" "$B/targets/mediatek/filogic/kmods/${KMODS:-unknown}/packages.adb" "$KIT/apk-$RELEASE/"
check "package feed: base" "$B/packages/aarch64_cortex-a53/base/packages.adb" "$KIT/apk-$RELEASE/"
check "package feed: luci" "$B/packages/aarch64_cortex-a53/luci/packages.adb" "$KIT/apk-$RELEASE/"
check "package feed: packages (sing-box)" "$B/packages/aarch64_cortex-a53/packages/packages.adb" "$KIT/apk-$RELEASE/"
check "Podkop install script (GitHub)" "https://raw.githubusercontent.com/itdoginfo/podkop/refs/heads/main/install.sh" "$KIT/podkop-*.apk, luci-app-podkop-*.apk"
check "Podkop releases (GitHub)" "https://github.com/itdoginfo/podkop/releases" "$KIT/podkop-*.apk"
check "GL.iNet stock firmware (way back)" "https://dl.gl-inet.com/router/mt3000/" "$KIT/glinet-stock/ (if fetched)"
check "OpenWrt documentation" "https://openwrt.org/toh/gl.inet/gl-mt3000" "docs/index.html, Router setup tab (offline)"
check "GL.iNet documentation" "https://docs.gl-inet.com/router/en/4/faq/debrick/" "docs/index.html, Router setup tab, step 1b"
check "Podkop documentation" "https://podkop.net/" "docs/index.html, Router setup tab, step 5"
echo
if [ "$fails" -eq 0 ]; then
  echo "All reachable: the router setup can download from the internet; the kit stays the emergency copy."
else
  echo "$fails unreachable: use the kit copies listed above (router setup, step 5, offline install)."
  exit 1
fi
