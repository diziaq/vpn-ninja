#!/bin/bash
# START.command - the probe on macOS: double-click it (or in Terminal: bash START.command).
# A thin wrapper: removes the download mark of this folder (no admin), finds python3, runs probe.py.
# no test of its own: run by tools/test/test-probe-py.sh
cd "$(dirname "$0")" || exit 1
if [ ! -f probe.py ]; then
  echo "Extract the zip first (double-click it), then run START.command from the extracted folder."
  if [ -t 0 ]; then read -r -p "Press Enter to close this window. " _; fi
  exit 1
fi
xattr -dr com.apple.quarantine . 2>/dev/null
py=""
for c in python3 /usr/bin/python3 /usr/local/bin/python3 /opt/homebrew/bin/python3; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then py="$c"; break; fi
done
if [ -z "$py" ]; then
  echo "Python 3.9 or newer was not found on this Mac. Tell the agent."
else
  "$py" probe.py "$@"
fi
if [ -t 0 ]; then echo; read -r -p "Press Enter to close this window. " _; fi
