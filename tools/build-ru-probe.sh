#!/usr/bin/env bash
set -euo pipefail
# build-ru-probe.sh v1.3 - assemble a Russian-PC package zip from windows/<package>/.
#
#   tools/build-ru-probe.sh phase2b2c-EXECUTED          -> dist/probe-phase2b2c-win-ru.zip
#   tools/build-ru-probe.sh phase2b2c-c-READY-NOT-RUN   -> dist/probe-phase2b2c-c-win-ru.zip (with sing-box)
#
# Zip names: probe-<package>-<os>-<country>.zip: what it is, which tests (the folder name without its status;
# a trailing -c names the server), which machine (win, mac), where the probe machine is (ru).
# v1.3: the cache moved to <private>/work/downloads (the private folder's sealed/work layout).
# v1.2: zips named probe-<package>-win-ru.zip (were ru-probe-<package>.zip), the same scheme as the macOS builder.
#
# The zip contains a ru-probe/ folder with the package's run files plus bin/xray.exe from the
# official Xray release XRAY_VERSION, verified against the pinned SHA-256 below (the same check
# as the release's .dgst file). Binaries are never committed: dist/ is git-ignored.
# Bookkeeping files (STATUS.md, EXECUTION-RECORD.md, RESULTS/) are left out of the zip.
#
# Where the Xray zip comes from, first match wins (the checksum is verified in every case):
#   1. XRAY_ZIP=/path/to/Xray-windows-64.zip
#   2. the local cache .private/work/downloads/xray-v<version>/Xray-windows-64.zip (not in git)
#   3. a download from GitHub, which is then saved into that cache. GitHub often fails while the
#      corporate VPN is connected (LESSONS L16); the cache makes later builds independent of it.
#
# A package folder that holds a file named needs-sing-box also gets bin/sing-box.exe (+ libcronet.dll and the
# licence) from the official sing-box release SINGBOX_VERSION, verified against the pinned SHA-256 (the release
# publishes no checksum file; the pin is the GitHub release asset digest). Same first-match order:
#   1. SINGBOX_ZIP=/path/to/sing-box-<v>-windows-amd64.zip
#   2. the cache .private/work/downloads/sing-box-<version>/sing-box-<version>-windows-amd64.zip
#   3. a download from GitHub, saved into that cache.
# The marker file itself is left out of the zip. Packages without it build exactly as before.
# PRIVATE_DIR (default <repo>/.private) points at the cache folder, e.g. from a git worktree.
# v1.1: optional sing-box; PRIVATE_DIR.

XRAY_VERSION="${XRAY_VERSION:-26.10.31}"
XRAY_SHA256="${XRAY_SHA256:-2e04a9995a6f2ad1b28c0bb25c708ecb2695e43a1c9c7889c4b6ac2b48cf7a6a}"
SINGBOX_VERSION="${SINGBOX_VERSION:-1.14.7}"
SINGBOX_SHA256="${SINGBOX_SHA256:-61b1041bf371c8c275fca15987419110a1a4f4fae3221d89b40c6b4b84cb9924}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PRIVATE_DIR="${PRIVATE_DIR:-$ROOT/.private}"
PKG="${1:?usage: tools/build-ru-probe.sh <package folder under windows/>}"
SRC="$ROOT/windows/$PKG"
[[ -d "$SRC" ]] || { echo "error: no package folder $SRC" >&2; exit 1; }
NAME="${PKG%-EXECUTED}"; NAME="${NAME%-READY-NOT-RUN}"
DIST="$ROOT/dist"
OUT="$DIST/probe-$NAME-win-ru.zip"

WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT
mkdir -p "$WORK/ru-probe/bin" "$DIST"

# 1. run files only
( cd "$SRC" && find . -type f \
    ! -name 'STATUS.md' ! -name 'EXECUTION-RECORD.md' ! -name '.DS_Store' ! -name 'needs-sing-box' \
    ! -path './RESULTS/*' ! -path './bin/*' -print0 ) |
  while IFS= read -r -d '' f; do
    mkdir -p "$WORK/ru-probe/$(dirname "$f")"
    cp -p -- "$SRC/$f" "$WORK/ru-probe/$f"
  done

# 2. Xray, verified
CACHE="$PRIVATE_DIR/work/downloads/xray-v$XRAY_VERSION/Xray-windows-64.zip"
ZIP="${XRAY_ZIP:-}"
if [[ -z "$ZIP" && -f "$CACHE" ]]; then
  ZIP="$CACHE"
elif [[ -z "$ZIP" ]]; then
  ZIP="$WORK/Xray-windows-64.zip"
  curl -fsSL --max-time 300 -o "$ZIP" \
    "https://github.com/XTLS/Xray-core/releases/download/v$XRAY_VERSION/Xray-windows-64.zip" ||
    { echo "error: download failed (GitHub blocked or proxy? see the header)" >&2; exit 1; }
fi
actual="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
[[ "$actual" == "$XRAY_SHA256" ]] ||
  { echo "error: Xray zip SHA-256 $actual does not match pinned $XRAY_SHA256 (version $XRAY_VERSION)" >&2; exit 1; }
if [[ "$ZIP" == "$WORK/"* ]]; then   # fresh, verified download: keep it for next time
  mkdir -p "$(dirname "$CACHE")" && cp -p "$ZIP" "$CACHE"
fi
echo "Xray zip: ${ZIP#"$ROOT/"}"
unzip -q -o "$ZIP" xray.exe LICENSE -d "$WORK/x"
cp "$WORK/x/xray.exe" "$WORK/ru-probe/bin/xray.exe"
cp "$WORK/x/LICENSE" "$WORK/ru-probe/bin/LICENSE-xray.txt"

# 3. sing-box, verified (only when the package asks for it)
if [[ -f "$SRC/needs-sing-box" ]]; then
  SB_NAME="sing-box-$SINGBOX_VERSION-windows-amd64"
  SB_CACHE="$PRIVATE_DIR/work/downloads/sing-box-$SINGBOX_VERSION/$SB_NAME.zip"
  SBZIP="${SINGBOX_ZIP:-}"
  if [[ -z "$SBZIP" && -f "$SB_CACHE" ]]; then
    SBZIP="$SB_CACHE"
  elif [[ -z "$SBZIP" ]]; then
    SBZIP="$WORK/$SB_NAME.zip"
    curl -fsSL --max-time 300 -o "$SBZIP" \
      "https://github.com/SagerNet/sing-box/releases/download/v$SINGBOX_VERSION/$SB_NAME.zip" ||
      { echo "error: sing-box download failed (GitHub blocked or proxy? see the header)" >&2; exit 1; }
  fi
  actual="$(shasum -a 256 "$SBZIP" | awk '{print $1}')"
  [[ "$actual" == "$SINGBOX_SHA256" ]] ||
    { echo "error: sing-box zip SHA-256 $actual does not match pinned $SINGBOX_SHA256 (version $SINGBOX_VERSION)" >&2; exit 1; }
  if [[ "$SBZIP" == "$WORK/"* ]]; then
    mkdir -p "$(dirname "$SB_CACHE")" && cp -p "$SBZIP" "$SB_CACHE"
  fi
  echo "sing-box zip: ${SBZIP#"$ROOT/"}"
  unzip -q -o "$SBZIP" "$SB_NAME/sing-box.exe" "$SB_NAME/libcronet.dll" "$SB_NAME/LICENSE" -d "$WORK/s"
  cp "$WORK/s/$SB_NAME/sing-box.exe" "$WORK/ru-probe/bin/sing-box.exe"
  cp "$WORK/s/$SB_NAME/libcronet.dll" "$WORK/ru-probe/bin/libcronet.dll"
  cp "$WORK/s/$SB_NAME/LICENSE" "$WORK/ru-probe/bin/LICENSE-sing-box.txt"
fi

# 4. zip
rm -f -- "$OUT"
( cd "$WORK" && zip -qr -9 "$OUT" ru-probe )
echo "Built: $OUT"
echo "SHA-256: $(shasum -a 256 "$OUT" | awk '{print $1}')"
echo "Xray: v$XRAY_VERSION (zip sha256 verified)"
[[ -f "$SRC/needs-sing-box" ]] && echo "sing-box: $SINGBOX_VERSION (zip sha256 verified)"
exit 0
