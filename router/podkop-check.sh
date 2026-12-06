#!/bin/sh
# podkop-check.sh v1.0 - read-only: Podkop's own global check, summarised (Router setup step 5/6, V1).
# POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-check.sh
# Runs "podkop global_check" (Podkop masks the link itself), counts its passed and failed lines, and says what a failed
# line usually means. A failed FakeIP line is expected when everything is routed (Fully Routed IPs).
# Exit: 0 no failed line (FakeIP aside), 1 failures, 2 Podkop not installed.

[ -x /usr/bin/podkop ] || { echo "error: Podkop is not installed (Router setup step 5: mac/router-kit-install.sh)"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/podkop-check.sh v1.0"
out=$(/usr/bin/podkop global_check 2>&1)
echo "$out" | grep -v -i -E 'proxy_string|vless://'
okn=$(echo "$out" | grep -c '✅' || true)
badl=$(echo "$out" | grep '❌' | grep -v -i fakeip)
badn=$(printf '%s' "$badl" | grep -c . || true)
echo
echo "---- Summary ----"
echo "  passed: $okn, failed: $badn (FakeIP lines not counted: expected to fail when everything is routed)"
if [ "$badn" -gt 0 ]; then
  echo "$badl" | sed 's/^/  failed: /'
  echo "  Sing-box lines: the link or the engine (Router setup step 5, 'If it goes wrong'); DNS lines: DNS settings in"
  echo "  Podkop (UDP 77.88.8.8 if DoT is unstable); NFT lines: Save & Apply in Podkop again, then reboot (the command)."
  echo; echo "Status:     FAILURES: $badn"; echo "==== END ===="; exit 1
fi
echo; echo "Status:     ALL PASSED: $okn checks"; echo "==== END ===="; exit 0
