#!/bin/sh
# podkop-check.sh v1.1 - read-only: Podkop's own global check, summarised (Router setup step 5/6, V1).
# POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-check.sh
# Runs "podkop global_check" (Podkop masks the link itself), counts its passed and failed lines, and says what a failed
# line usually means. A failed FakeIP line is expected when everything is routed (Fully Routed IPs).
# v1.1: fails when "podkop global_check" prints no passed line (an error or usage text; v1.0 said ALL PASSED: 0); says
#       when the VPN is paused by the MODE switch (router/mode-switch.sh).
# Exit: 0 no failed line (FakeIP aside), 1 failures, 2 Podkop not installed.

[ -x /usr/bin/podkop ] || { echo "error: Podkop is not installed (Router setup step 5: mac/router-kit-install.sh)"; exit 2; }
echo "==== EVIDENCE ===="
echo "Script:     router/podkop-check.sh v1.1"
out=$(/usr/bin/podkop global_check 2>&1); prc=$?
echo "$out" | grep -v -i -E 'proxy_string|vless://'
okn=$(echo "$out" | grep -c '✅' || true)
badl=$(echo "$out" | grep '❌' | grep -v -i fakeip)
badn=$(printf '%s' "$badl" | grep -c . || true)
echo
echo "---- Summary ----"
echo "  passed: $okn, failed: $badn (FakeIP lines not counted: expected to fail when everything is routed)"
[ -f /etc/mode-switch.paused ] && echo "  NOTE: the VPN is paused by the MODE switch since $(cat /etc/mode-switch.paused): flip it back (router/mode-switch.sh --show)"
# no passed line = an error or usage text, not a check. Its exit code alone decides nothing: whether an expected FakeIP
# failure makes it non-zero is not known, so it is only shown.
if [ "$okn" -eq 0 ]; then
  echo "  podkop global_check printed no passed line (exit code $prc): its output above is not a result"
  echo; echo "Status:     FAILURES: the check itself did not run through (exit $prc, $okn passed)"; echo "==== END ===="; exit 1
fi
if [ "$badn" -gt 0 ]; then
  echo "$badl" | sed 's/^/  failed: /'
  echo "  Sing-box lines: the link or the engine (Router setup step 5, 'If it goes wrong'); DNS lines: DNS settings in"
  echo "  Podkop (UDP 77.88.8.8 if DoT is unstable); NFT lines: Save & Apply in Podkop again, then reboot (the command)."
  echo; echo "Status:     FAILURES: $badn"; echo "==== END ===="; exit 1
fi
echo; echo "Status:     ALL PASSED: $okn checks"; echo "==== END ===="; exit 0
