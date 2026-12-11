#!/usr/bin/env bash
# Test for server/front/index.html (plan F1b: the front page runs entirely in the browser). 1. Source check: no
# network call or outside reference of any kind (fetch, XMLHttpRequest, WebSocket, EventSource, sendBeacon, import,
# a src/href/url() to anything, a link element). 2. Headless Chrome opens it as a local file with every name lookup
# refused (--host-resolver-rules) and runs its built-in self-test (?selftest): the page title must say SELFTEST PASS.
# Needs Google Chrome (macOS path or $CHROME). No network; writes only under a temporary folder.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
page="$root/server/front/index.html"
chrome="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }

hits=$(grep -n -i -E 'fetch\(|XMLHttpRequest|WebSocket|EventSource|sendBeacon|import[ (]|<link|src=|href=|url\(|https?:|//[a-z0-9]' "$page" || true)
[ -z "$hits" ] && ok "source: no network call or outside reference" || bad "source: $hits"
grep -q 'localStorage.setItem("snake.best"' "$page" && ok "source: best score kept in the browser only" || bad "source: localStorage"
[ "$(wc -c < "$page")" -lt 20000 ] && ok "size: under 20 KB ($(wc -c < "$page" | tr -d ' ') bytes)" || bad "size"

if [ -x "$chrome" ]; then
  "$chrome" --headless=new --disable-gpu --no-first-run --user-data-dir="$tmp/profile" \
    --host-resolver-rules="MAP * ~NOTFOUND" --virtual-time-budget=3000 --dump-dom "file://$page?selftest" > "$tmp/dom.html" 2> "$tmp/chrome.err" || true
  grep -q '<title>SELFTEST PASS</title>' "$tmp/dom.html" && ok "offline in Chrome: self-test passes ($(grep -o 'SELFTEST PASS:[^<]*' "$tmp/dom.html" | head -n 1))" \
    || bad "Chrome: $(grep -o 'SELFTEST [A-Z]*:[^<]*' "$tmp/dom.html" | head -n 1) $(tail -n 2 "$tmp/chrome.err")"
else
  bad "Chrome not found at $chrome (set CHROME)"
fi
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
