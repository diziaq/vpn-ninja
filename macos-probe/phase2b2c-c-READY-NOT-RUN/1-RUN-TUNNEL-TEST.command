#!/bin/bash
# 1-RUN-TUNNEL-TEST.command - tests 1 and 2: every link through Xray and the Vision link through sing-box, with
# fingerprints chrome, firefox, safari, the instagram series, the service list and a 20 MB download. Takes 15-20 minutes.
# no test of its own: a wrapper; mac/diagnose-links.sh is tested by tools/test/test-diagnose-links.sh, the package by test-mac-probe-package.sh
cd "$(dirname "$0")" || exit 1
xattr -dr com.apple.quarantine . 2>/dev/null   # the downloaded files and programs of this folder only; no admin
mkdir -p evidence
CF='https://speed.cloudflare.com/__down?bytes={bytes}'   # the download source of the Windows kit too
export VPN_PROBE_URL="${VPN_PROBE_URL:-$CF}"            # a test may point it elsewhere
haslinks() { grep -q "^[[:space:]]*vless://" links.txt || { echo; echo " links.txt has no vless:// line yet. Open links.txt, paste the links, save, then double-click again."; echo; read -r -p " Press Enter to close this window. " _; exit 1; }; }

haslinks
echo; echo " TESTS 1 and 2: VPN tunnel test (Xray and sing-box). Takes 15-20 minutes. Do not close this window."; echo
/bin/bash mac/diagnose-links.sh links.txt --bin-dir ./bin --log-dir ./evidence --services services.txt --name phase2b-tunnel --bytes 20M
echo; echo " Finished. Next: 2-START-MONITOR.command"; echo
open evidence 2>/dev/null
read -r -p " Press Enter to close this window. " _
