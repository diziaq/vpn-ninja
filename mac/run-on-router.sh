#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2029  # parameters are set by p_def/p_complete (lib/params.sh); the remote command expands here on purpose
# run-on-router.sh v1.0 - run one of the repository's router scripts (router/*.sh) on an OpenWrt router over the
# cable, with the whole session saved to one log on the Mac. Like run-on-server.sh, for the router.
#
# Copies the script to /tmp on the router (memory: gone at reboot) and runs it in an interactive session, so its
# questions reach you. The SSH connection is shared between the copy and the run, so a root password (when set) is
# asked once. The router's host key is checked against your normal known_hosts (ssh asks on first contact; after a
# fresh flash remove the old one: ssh-keygen -R <address>).
# Log: <log-dir>/EVIDENCE-router-<script>-<time>.txt
#
# Usage:  bash mac/run-on-router.sh [--router 192.168.1.1] --script router/state.sh [--log-dir DIR] [-- options for it]
#         (VPN_LOG_DIR supplies --log-dir)
# Time: a few seconds plus the router script's own time.
# Exit: the router script's exit code; 4 the copy failed (router unreachable: bash mac/router-reach.sh), 2 wrong usage.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
p_def router  --router  opt ip     192.168.1.1 "the router's address"
p_def script  --script  req text   -           "router script of this repository, e.g. router/state.sh"
p_def out_dir --log-dir req logdir -           "folder for the log"
p_rest
P_USAGE_EXTRA="Arguments after -- go to the router script."
p_parse "$@"
p_complete
set -- "${P_REST[@]+"${P_REST[@]}"}"
case "$script" in router/*.sh) ;; *) echo "error: '$script' is not a router/*.sh script of this repository" >&2; exit 2 ;; esac
[ -f "$root/$script" ] || { echo "error: $root/$script not found" >&2; exit 2; }
base=$(basename "$script" .sh)
log="$out_dir/EVIDENCE-router-$base-$(date -u +%Y%m%d-%H%M%S).txt"
ctl=$(mktemp -d) || exit 2
trap 'ssh -o ControlPath="$ctl/c" -O exit "root@$router" >/dev/null 2>&1; rm -rf -- "$ctl"' EXIT
opts=(-o ConnectTimeout=8 -o ControlMaster=auto -o ControlPath="$ctl/c" -o ControlPersist=120)
args=""; for a in "$@"; do args+=" $(printf '%q' "$a")"; done
{ echo "==== EVIDENCE ===="
  echo "Script:     mac/run-on-router.sh v1.0 -> $script"
  echo "Machine:    $(hostname -s | shasum -a 256 | cut -c1-12)"
  echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
  echo "$P_SUMMARY"; echo; } > "$log"
# 1) copy (a password, if any, is asked here once; the connection is then shared)
if ! ssh "${opts[@]}" "root@$router" "cat > /tmp/$base.sh && chmod 700 /tmp/$base.sh" < "$root/$script" 2>>"$log"; then
  echo "Copy to the router failed. Status: FAILED (copy)" | tee -a "$log"
  echo "Is the router reachable? bash mac/router-reach.sh --router $router" | tee -a "$log"
  echo "LOG: $log"; exit 4
fi
# 2) run with a terminal, so the script can ask; tee shows and records the session
ssh "${opts[@]}" -tt "root@$router" "sh /tmp/$base.sh$args" 2>&1 | tee -a "$log"
rc=${PIPESTATUS[0]}
tmp=$(mktemp) && tr -d '\r' < "$log" > "$tmp" && mv -f "$tmp" "$log"
{ echo; echo "Remote exit code: $rc"; echo "==== END ===="; } >> "$log"
echo
echo "Remote exit code: $rc"
echo "LOG: $log"
exit "$rc"
