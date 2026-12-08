#!/bin/bash
# 0-SMOKE-TEST.command - test 0: a quick check, under 2 minutes. Double-click it (or: bash 0-SMOKE-TEST.command).
# no test of its own: a wrapper; mac/smoke-links.sh is tested by tools/test/test-smoke-links.sh, the package by test-mac-probe-package.sh
cd "$(dirname "$0")" || exit 1
xattr -dr com.apple.quarantine . 2>/dev/null   # the downloaded files and programs of this folder only; no admin
mkdir -p evidence
CF='https://speed.cloudflare.com/__down?bytes={bytes}'   # the download source of the Windows kit too
export VPN_PROBE_URL="${VPN_PROBE_URL:-$CF}"            # a test may point it elsewhere
haslinks() { grep -q "^[[:space:]]*vless://" links.txt || { echo; echo " links.txt has no vless:// line yet. Open links.txt, paste the links, save, then double-click again."; echo; read -r -p " Press Enter to close this window. " _; exit 1; }; }

haslinks
echo; echo " TEST 0: quick check of the links, under 2 minutes. Nothing is installed."; echo
/bin/bash mac/smoke-links.sh links.txt --bin-dir ./bin --log-dir ./evidence
echo; echo " Finished. The last line above says what to do next (GO, PARTIAL or STOP)."; echo
open evidence 2>/dev/null
read -r -p " Press Enter to close this window. " _
