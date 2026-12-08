#!/bin/bash
# 2-START-MONITOR.command - test 3: checks every link every 2.5 minutes until 3-STOP-MONITOR.command stops it.
# no test of its own: a wrapper; mac/link-monitor.sh is tested by tools/test/test-link-monitor.sh, the package by test-mac-probe-package.sh
cd "$(dirname "$0")" || exit 1
xattr -dr com.apple.quarantine . 2>/dev/null   # the downloaded files and programs of this folder only; no admin
mkdir -p evidence
CF='https://speed.cloudflare.com/__down?bytes={bytes}'   # the download source of the Windows kit too
export VPN_PROBE_URL="${VPN_PROBE_URL:-$CF}"            # a test may point it elsewhere
haslinks() { grep -q "^[[:space:]]*vless://" links.txt || { echo; echo " links.txt has no vless:// line yet. Open links.txt, paste the links, save, then double-click again."; echo; read -r -p " Press Enter to close this window. " _; exit 1; }; }

haslinks
printf '\033]0;LINK MONITOR - do not close\007'
echo; echo " TEST 3: the monitor. Leave this window open for at least 3 hours, including 19:00-23:00."
echo " Leave Remote Desktop by closing its window; do NOT log out of the Mac."; echo
/bin/bash mac/link-monitor.sh links.txt --bin-dir ./bin --log-dir ./evidence --services services.txt --name phase2c-monitor
echo
read -r -p " Press Enter to close this window. " _
