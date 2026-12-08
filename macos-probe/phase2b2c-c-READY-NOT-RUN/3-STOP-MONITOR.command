#!/bin/bash
# 3-STOP-MONITOR.command - stops the monitor, completes its evidence and writes evidence/SUMMARY-<time>.txt.
# no test of its own: a wrapper; tested through tools/test/test-mac-probe-package.sh
cd "$(dirname "$0")" || exit 1
xattr -dr com.apple.quarantine . 2>/dev/null   # the downloaded files and programs of this folder only; no admin
mkdir -p evidence
CF='https://speed.cloudflare.com/__down?bytes={bytes}'   # the download source of the Windows kit too
export VPN_PROBE_URL="${VPN_PROBE_URL:-$CF}"            # a test may point it elsewhere
haslinks() { grep -q "^[[:space:]]*vless://" links.txt || { echo; echo " links.txt has no vless:// line yet. Open links.txt, paste the links, save, then double-click again."; echo; read -r -p " Press Enter to close this window. " _; exit 1; }; }

/bin/bash mac/link-monitor.sh --stop --log-dir ./evidence
echo
/bin/bash mac/probe-summary.sh --log-dir ./evidence
echo; echo " Send back the whole folder 'evidence' (it holds no keys)."; echo
open evidence 2>/dev/null
read -r -p " Press Enter to close this window. " _
