#!/bin/sh
# start.sh - the probe on Linux: sh start.sh (a thin wrapper: finds python3, runs probe.py).
# no test of its own: run by tools/test/test-probe-py.sh
cd "$(dirname "$0")" || exit 1
[ -f probe.py ] || { echo "Extract the zip first, then run start.sh from the extracted folder."; exit 1; }
for c in python3 /usr/bin/python3 /usr/local/bin/python3; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
    exec "$c" probe.py "$@"
  fi
done
echo "Python 3.9 or newer was not found on this computer. Install python3, then start again."
exit 1
