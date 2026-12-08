#!/usr/bin/env bash
# fetch-router-kit.sh v1.2 - build the offline package kit for the GL-MT3000 router and prove it installs offline.
#
# The router runs official OpenWrt (aarch64_cortex-a53, target mediatek/filogic). Podkop and the web interface need
# packages that are not in the stock image; on a router without (working) internet they cannot be downloaded.
# This script, run on the Mac with Docker while internet works:
#   1. builds the router's stock package set (OpenWrt's image profile for glinet_gl-mt3000) in a container root;
#   2. asks apk what Podkop, its web page and LuCI (the web interface) add on top of it, and downloads exactly those;
#   3. installs stock + kit in a second container with networking OFF and no package sources (as on the router);
#   4. writes the kit to .private/work/downloads/router-kit/apk-<release>/ with SHA256SUMS and PACKAGES.txt.
# v1.2: the kit lives in .private/work/downloads/router-kit (the private folder's sealed/work layout).
# v1.1: podkop-engine (from .private/work/downloads/router-kit/podkop-engine/, checksum-verified) replaces OpenWrt's
#       sing-box, which cannot pass Reality on Xray 26.9.8+ (LESSONS L50); the offline test requires sing-box >= 1.14.
# Needs: Docker, the two Podkop files already in .private/work/downloads/router-kit/ (podkop-*.apk, luci-app-podkop-*.apk).
#
# Usage (from the repository root):  bash tools/fetch-router-kit.sh [--release 25.12.6]
# Containers carry the label vpn-ninja-test=1 and are removed at the end, also after a failure.
set -euo pipefail

SCRIPT_VERSION="1.1"
RELEASE="25.12.6"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --release) RELEASE="${2:?--release needs a version like 25.12.6}"; shift ;;
    *) echo "error: unknown option '$1' (accepted: --release)" >&2; exit 2 ;;
  esac
  shift
done
[[ "$RELEASE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: --release '$RELEASE' is not like 25.12.6" >&2; exit 2; }

root=$(cd "$(dirname "$0")/.." && pwd)
kitdir="$root/.private/work/downloads/router-kit"
out="$kitdir/apk-$RELEASE"
image="openwrt/rootfs:aarch64_generic-$RELEASE"   # same CPU architecture; the router's own packages are installed into it
base="https://downloads.openwrt.org/releases/$RELEASE"
podkop=$(find "$kitdir" -maxdepth 1 -name 'podkop-*.apk' | sort | tail -n 1)
luciapp=$(find "$kitdir" -maxdepth 1 -name 'luci-app-podkop-*.apk' | sort | tail -n 1)
[[ -n "$podkop" && -n "$luciapp" ]] || { echo "error: podkop-*.apk and luci-app-podkop-*.apk must be in $kitdir" >&2; exit 2; }
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || { echo "error: Docker is not running (open -a Docker)" >&2; exit 3; }

work=$(mktemp -d) || exit 2
c1=""; c2=""
cleanup() { [[ -n "$c1" ]] && docker rm -f "$c1" >/dev/null 2>&1; [[ -n "$c2" ]] && docker rm -f "$c2" >/dev/null 2>&1; rm -rf -- "$work"; true; }
trap cleanup EXIT

echo "1. Router package sources and the stock image list ($RELEASE)"
kmods=$(curl -fsS "$base/targets/mediatek/filogic/kmods/" | grep -oE 'href="[0-9][^"/]*/"' | head -n 1 | sed -E 's/href="([^"]+)\/"/\1/')
[[ -n "$kmods" ]] || { echo "error: no kernel-module folder found under $base/targets/mediatek/filogic/kmods/" >&2; exit 4; }
curl -fsS "$base/targets/mediatek/filogic/profiles.json" -o "$work/profiles.json"
python3 - "$work/profiles.json" > "$work/stock.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
dev = d["profiles"]["glinet_gl-mt3000"].get("device_packages", [])
drop = {x[1:] for x in dev if x.startswith("-")}
print("\n".join(sorted((set(d.get("default_packages", [])) | {x for x in dev if not x.startswith("-")}) - drop)))
PY
cat > "$work/feeds.list" <<EOF
$base/targets/mediatek/filogic/packages/packages.adb
$base/packages/aarch64_cortex-a53/base/packages.adb
$base/targets/mediatek/filogic/kmods/$kmods/packages.adb
$base/packages/aarch64_cortex-a53/luci/packages.adb
$base/packages/aarch64_cortex-a53/packages/packages.adb
$base/packages/aarch64_cortex-a53/routing/packages.adb
EOF
echo "   $(wc -l < "$work/stock.txt" | tr -d ' ') stock packages; kernel modules: $kmods"

echo "2. Resolve what Podkop, its web page and LuCI add to the stock image"
docker pull -q "$image" >/dev/null
c1=$(docker run -d --label vpn-ninja-test=1 "$image" sleep 1800 2>/dev/null)
docker cp "$work/stock.txt" "$c1:/tmp/stock.txt"; docker cp "$work/feeds.list" "$c1:/tmp/feeds.list"
docker cp "$podkop" "$c1:/tmp/podkop.apk"; docker cp "$luciapp" "$c1:/tmp/luci-app-podkop.apk"
# shellcheck disable=SC2016  # expanded inside the container
docker exec "$c1" sh -c '
A="--root /stock --arch aarch64_cortex-a53 --keys-dir /etc/apk/keys --repositories-file /tmp/feeds.list --no-scripts"
mkdir -p /stock /kit
apk $A --initdb add $(cat /tmp/stock.txt) > /tmp/stock.log 2>&1 || true   # base-files cannot replace /var in a container; harmless here
apk $A add --simulate --allow-untrusted /tmp/podkop.apk /tmp/luci-app-podkop.apk luci > /tmp/sim.log 2>&1 || true
sed -nE "s/^\( *[0-9]+\/[0-9]+\) Installing ([^ ]+) \(([^)]+)\)$/\1=\2/p" /tmp/sim.log | grep -v "^podkop=\|^luci-app-podkop=" > /tmp/need.txt
test -s /tmp/need.txt || { echo "no package list (see /tmp/sim.log)"; tail -20 /tmp/sim.log; exit 1; }
# fetch with dependencies (selecting kernel modules needs their kernel package), then keep exactly the needed files
# in an empty root, so the packages installed in this container play no part
mkdir -p /all /fetchroot && apk --root /fetchroot --initdb --arch aarch64_cortex-a53 --keys-dir /etc/apk/keys --repositories-file /tmp/feeds.list add > /dev/null 2>&1
cd /all && apk --root /fetchroot --arch aarch64_cortex-a53 --keys-dir /etc/apk/keys --repositories-file /tmp/feeds.list fetch --recursive --output /all $(sed "s/=.*//" /tmp/need.txt) > /tmp/fetch.log 2>&1 || { tail -5 /tmp/fetch.log; exit 1; }
while IFS="=" read -r n v; do cp "/all/$n-$v.apk" /kit/ 2>/dev/null || { echo "missing $n-$v.apk (found: $(ls /all | grep "^$n-" | tr "\n" " "))"; tail -3 /tmp/fetch.log; exit 1; }; done < /tmp/need.txt
tar -C / -cf /tmp/stock.tar stock'
docker exec "$c1" sh -c 'cat /tmp/need.txt' > "$work/need.txt"
rm -rf -- "$work/kit"; docker cp "$c1:/kit" "$work/kit"; docker cp "$c1:/tmp/stock.tar" "$work/stock.tar"
cp "$podkop" "$luciapp" "$work/kit/"
# podkop-engine (Podkop's recommended sing-box build) replaces OpenWrt's sing-box: OpenWrt 25.12's sing-box 1.13
# cannot pass Reality on Xray 26.9.8+ servers (LESSONS L50). The engine package provides "sing-box".
engine=$(find "$kitdir/podkop-engine" -maxdepth 1 -name 'podkop-engine_*_aarch64_cortex-a53.apk' 2>/dev/null | sort | tail -n 1)
if [[ -n "$engine" ]]; then
  (cd "$kitdir/podkop-engine" && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "error: $engine does not match its SHA256SUMS" >&2; exit 4; }
  rm -f -- "$work"/kit/sing-box-*.apk
  cp "$engine" "$work/kit/"
  echo "   sing-box: replaced by $(basename "$engine")"
fi
echo "   $(wc -l < "$work/need.txt" | tr -d ' ') packages + Podkop's 2 files, $(du -sh "$work/kit" | cut -f1)"

echo "3. Offline install test: networking off, no package sources"
c2=$(docker run -d --network none --label vpn-ninja-test=1 "$image" sleep 600 2>/dev/null)
docker cp "$work/stock.tar" "$c2:/tmp/stock.tar"; docker cp "$work/kit" "$c2:/tmp/kit"
# shellcheck disable=SC2016  # expanded inside the container
docker exec "$c2" sh -c '
tar -C / -xf /tmp/stock.tar
apk --root /stock --arch aarch64_cortex-a53 --keys-dir /etc/apk/keys --repositories-file /dev/null --no-scripts \
  add --allow-untrusted /tmp/kit/*.apk > /tmp/offline.log 2>&1
grep -c Installing /tmp/offline.log | sed "s/^/   installed: /"
grep -iE "^ERROR|unable|missing" /tmp/offline.log | grep -v "base-files" && exit 1
chroot /stock /usr/bin/sing-box version | head -n 1 | sed "s/^/   /"
chroot /stock /usr/bin/sing-box version | grep -q "pdk\|1\.1[4-9]\." || { echo "   sing-box older than 1.14: cannot pass Reality on Xray 26.9.8+ (L50)"; exit 1; }
test -x /stock/usr/bin/podkop && echo "   podkop: installed" || exit 1
test -f /stock/www/luci-static/resources/view/podkop/podkop.js -o -d /stock/www/luci-static/resources/view/podkop && echo "   Podkop web page: installed" || true' \
  || { echo "error: the offline install failed" >&2; exit 5; }

echo "4. Kit -> $out"
# Build the new kit beside the old one, then swap: the previous kit is kept (read-only, like all of .private/)
new_out=$(mktemp -d "$kitdir/.apk-new.XXXXXX")
cp "$work"/kit/*.apk "$new_out/"
( cd "$new_out" && shasum -a 256 -- *.apk > SHA256SUMS )
{ echo "# Router offline kit, OpenWrt $RELEASE, aarch64_cortex-a53 + mediatek/filogic kmods $kmods"
  echo "# Built by tools/fetch-router-kit.sh v$SCRIPT_VERSION on $(date -u +%Y-%m-%d); install: docs/src/pages/router-setup.html#podkop"
  sort "$work/need.txt"; echo "podkop (local file)"; echo "luci-app-podkop (local file)"
  [[ -n "${engine:-}" ]] && echo "$(basename "$engine") (replaces sing-box)"; } > "$new_out/PACKAGES.txt"
if [[ -d "$out" ]]; then mv -- "$out" "$out.prev-$(date -u +%Y%m%d-%H%M%S)"; fi
mv -- "$new_out" "$out"
chmod a-w "$out"/*
echo "OK: $(find "$out" -name '*.apk' | wc -l | tr -d ' ') files, $(du -sh "$out" | cut -f1); checksums in SHA256SUMS"
