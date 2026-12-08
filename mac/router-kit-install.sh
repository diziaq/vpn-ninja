#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# router-kit-install.sh v1.0 - copy the offline router kit to the router and install it there (Router setup step 5).
# Copies the kit folder to /tmp/kit on the router (memory: gone at reboot, the installed packages stay), then runs
# router/kit-install.sh through mac/run-on-router.sh: checksums, space, install without internet, proof of the
# podkop-engine version. Needs no internet on the computer or the router.
# Log: the copy goes to <log-dir>/EVIDENCE-router-kit-copy-<time>.txt, the install to run-on-router.sh's log.
#
# Usage:  bash mac/router-kit-install.sh [--router 10.77.0.1] --kit DIR [--log-dir DIR]
#         (VPN_KIT and VPN_LOG_DIR supply them: source .private/work/paths.env; the kit is
#          .private/work/downloads/router-kit/apk-25.12.6)
# Time: about 1 minute (copy about 20 seconds, install about 30). The root password is asked up to three times (old copy, copy, install).
# Exit: the install's exit code; 4 the copy failed, 2 wrong usage.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
p_def router  --router  opt ip     10.77.0.1 "the router's address"
p_def kit     --kit     req dir    -         "the offline kit folder with SHA256SUMS and the .apk files"
p_def out_dir --log-dir req logdir -         "folder for the logs"
p_parse "$@"
p_complete
[ -f "$kit/SHA256SUMS" ] || { echo "error: $kit has no SHA256SUMS: not the kit folder (.private/work/downloads/router-kit/apk-25.12.6)" >&2; exit 2; }
log="$out_dir/EVIDENCE-router-kit-copy-$(date -u +%Y%m%d-%H%M%S).txt"
{ echo "==== EVIDENCE ===="; echo "Script:     mac/router-kit-install.sh v1.0"; echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
  echo "$P_SUMMARY"; echo "Kit files: $(find "$kit" -name '*.apk' | wc -l | tr -d ' ') packages"; echo; } > "$log"
echo "Copying the kit to the router (root password asked)..."
if ! ssh -o ConnectTimeout=8 "root@$router" "rm -rf /tmp/kit" 2>>"$log" || ! scp -O -r -o ConnectTimeout=8 "$kit" "root@$router:/tmp/kit" >>"$log" 2>&1; then
  echo "Status: FAILED (copy). Is the router reachable? bash mac/router-reach.sh --router $router" | tee -a "$log"
  echo "LOG: $log"; exit 4
fi
echo "Status: COPIED to /tmp/kit" | tee -a "$log"
echo "LOG: $log"
exec bash "$root/mac/run-on-router.sh" --router "$router" --script router/kit-install.sh --log-dir "$out_dir" -- --kit /tmp/kit
