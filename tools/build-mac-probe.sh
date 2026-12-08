#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# build-mac-probe.sh v1.1 - assemble a macOS probe package zip from macos-probe/<package>/.
#
#   tools/build-mac-probe.sh phase2b2c-c-READY-NOT-RUN --cache /path/to/.private/work/downloads/macos
#     -> dist/probe-phase2b2c-c-mac-ru.zip   (probe-<package>-<os>-<country>.zip, as tools/build-ru-probe.sh)
# v1.1: zips named probe-<package>-mac-ru.zip (were mac-probe-<package>.zip).
#
# The zip holds one folder mac-probe/ with the package's run files (bookkeeping files STATUS.md,
# EXECUTION-RECORD.md and RESULTS/ left out), lib/params.sh and the mac/ scripts the .command files run, and bin/
# with the client release archives for both Mac processors (Apple silicon and Intel), each checked against the
# SHA-256 pinned below (the values the releases publish: Xray's .dgst files, sing-box's release asset digests),
# plus bin/SHA256SUMS, which the scripts check again before they unpack. Binaries are never committed: dist/ is
# git-ignored. Archives missing from --cache are downloaded from the GitHub release (3 tries, 10 s apart), checked,
# and saved into --cache.
# Usage:  tools/build-mac-probe.sh [--package] NAME --cache DIR [--dist-dir DIR]
#         (VPN_CACHE also supplies --cache: source .private/work/paths.env)
# Exit: 0 built, 1 a check failed (checksum, download, missing file), 2 wrong usage.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
p_def pkg   --package  pos1 text   -   "package folder under macos-probe/ (e.g. phase2b2c-c-READY-NOT-RUN)"
p_def cache --cache    req  dir    -   "folder with the client archives (e.g. .private/work/downloads/macos); missing ones are downloaded into it"
p_def dist  --dist-dir opt  logdir "$root/dist" "folder for the zip"
p_parse "$@"
p_complete

XRAY_VERSION=26.11.9; SINGBOX_VERSION=1.14.7
PINS="233f0c66681cd0726f81a6b2b6ed6a5710869e312047b522e46ed53035bebd26  Xray-macos-arm64-v8a.zip
488963e676e06f5e48547f9dd38116aaca8de4234959b4272ae8f284e658dfd0  Xray-macos-64.zip
51856cf9ee9fcf7878bb0aadf6ac8579474a0bbf22621aa6ad5214012ddd436b  sing-box-$SINGBOX_VERSION-darwin-arm64.tar.gz
f43d03b64526300b6fd2137f9981302b82d62cc2b37a60ff242c458249e833d9  sing-box-$SINGBOX_VERSION-darwin-amd64.tar.gz"
SCRIPTS="mac/lib-links.sh mac/smoke-links.sh mac/diagnose-links.sh mac/link-monitor.sh mac/probe-summary.sh lib/params.sh"

src="$root/macos-probe/$pkg"
[[ -d "$src" ]] || { echo "error: no package folder $src" >&2; exit 1; }
name="${pkg%-EXECUTED}"; name="${name%-READY-NOT-RUN}"
out="$dist/probe-$name-mac-ru.zip"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
dest="$work/mac-probe"
mkdir -p "$dest/bin" "$dest/evidence" "$dest/mac" "$dest/lib" "$dist"   # a default --dist-dir is not created by lib/params.sh

# 1. run files only
( cd "$src" && find . -type f ! -name 'STATUS.md' ! -name 'EXECUTION-RECORD.md' ! -name '.DS_Store' ! -path './RESULTS/*' -print0 ) |
  while IFS= read -r -d '' f; do mkdir -p "$dest/$(dirname "$f")"; cp -p -- "$src/$f" "$dest/$f"; done
for s in $SCRIPTS; do cp -p -- "$root/$s" "$dest/$s"; done
chmod 755 "$dest"/*.command
grep -q 'vless://[^[:space:]]*@' "$dest/links.txt" && { echo "error: $src/links.txt holds a link; it must hold comments only" >&2; exit 1; }

# 2. client archives, checked against the pins
release_url() {   # FILE -> its GitHub release URL
  case "$1" in Xray-*) echo "https://github.com/XTLS/Xray-core/releases/download/v$XRAY_VERSION/$1" ;;
    *) echo "https://github.com/SagerNet/sing-box/releases/download/v$SINGBOX_VERSION/$1" ;; esac
}
while read -r sum file; do
  if [[ ! -f "$cache/$file" ]]; then
    for try in 1 2 3; do
      curl -fsSL --max-time 300 -o "$work/$file" "$(release_url "$file")" && break
      rm -f "$work/$file"; [[ "$try" -lt 3 ]] && sleep 10
    done
    [[ -f "$work/$file" ]] || { echo "error: download of $file failed 3 times ($(release_url "$file"))" >&2; exit 1; }
    actual=$(shasum -a 256 "$work/$file" | awk '{print $1}')
    [[ "$actual" == "$sum" ]] || { echo "error: downloaded $file has SHA-256 $actual, pinned $sum" >&2; exit 1; }
    cp -p "$work/$file" "$cache/$file"
  fi
  actual=$(shasum -a 256 "$cache/$file" | awk '{print $1}')
  [[ "$actual" == "$sum" ]] || { echo "error: $cache/$file has SHA-256 $actual, pinned $sum" >&2; exit 1; }
  cp -p "$cache/$file" "$dest/bin/$file"
  echo "verified: $file"
done <<< "$PINS"
echo "$PINS" > "$dest/bin/SHA256SUMS"
unzip -q -o "$dest/bin/Xray-macos-arm64-v8a.zip" LICENSE -d "$work/lx" && cp "$work/lx/LICENSE" "$dest/bin/LICENSE-xray.txt"
tar -xzf "$dest/bin/sing-box-$SINGBOX_VERSION-darwin-arm64.tar.gz" -C "$work" "sing-box-$SINGBOX_VERSION-darwin-arm64/LICENSE" \
  && cp "$work/sing-box-$SINGBOX_VERSION-darwin-arm64/LICENSE" "$dest/bin/LICENSE-sing-box.txt"

# 3. zip
rm -f -- "$out"
( cd "$work" && zip -qr -9 "$out" mac-probe )
echo "Built: $out"
echo "SHA-256: $(shasum -a 256 "$out" | awk '{print $1}')"
echo "Xray v$XRAY_VERSION, sing-box $SINGBOX_VERSION (macOS arm64 and amd64, SHA-256 verified)"
