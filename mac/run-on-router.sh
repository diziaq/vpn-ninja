#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2029  # parameters are set by p_def/p_complete (lib/params.sh); the remote command expands here on purpose
# run-on-router.sh v1.1 - run one of the repository's router scripts (router/*.sh) on an OpenWrt router over the
# cable, with the whole session saved to one log on the computer. Like run-on-server.sh, for the router.
#
# Copies the script to /tmp on the router (memory: gone at reboot) and runs it in an interactive session, so its
# questions reach you. The SSH connection is shared between the copy and the run, so a root password (when set) is
# asked once. The router's host key is checked against your normal known_hosts (ssh asks on first contact; after a
# fresh flash remove the old one: ssh-keygen -R <address>).
# Log: <log-dir>/EVIDENCE-router-<script>-<time>.txt
#
# Usage:  bash mac/run-on-router.sh [--router 192.168.1.1] --script router/state.sh [--log-dir DIR] [--secret PROMPT] [-- options]
#   --secret PROMPT  for scripts that need a password or key (router/wifi.sh --apply, router/join-wifi.sh --join): asked
#                    hidden here, given to the script on its input, masked in the log if it ever appears there.
# v1.1: --secret (v1.0 let the router script ask, and the router echoed the typing into the session and the log, L63).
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
p_def secret_q --secret opt text  -           "ask this secret here on the computer (hidden) and hand it to the router script on its input"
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
  echo "Script:     mac/run-on-router.sh v1.1 -> $script"
  echo "Machine:    $(hostname -s | shasum -a 256 | cut -c1-12)"
  echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
  echo "$P_SUMMARY"; echo; } > "$log"
# 1) copy (a password, if any, is asked here once; the connection is then shared)
if ! ssh "${opts[@]}" "root@$router" "cat > /tmp/$base.sh && chmod 700 /tmp/$base.sh" < "$root/$script" 2>>"$log"; then
  echo "Copy to the router failed. Status: FAILED (copy)" | tee -a "$log"
  echo "Is the router reachable? bash mac/router-reach.sh --router $router" | tee -a "$log"
  echo "LOG: $log"; exit 4
fi
# 2) run. With --secret: the secret is asked here (hidden: the computer's terminal can do that reliably, the router's
#    BusyBox could not, L63) and fed to the script's input without a terminal on the router, so nothing echoes it.
#    Otherwise with a terminal, so the script can ask its own questions; tee shows and records the session.
sec=""
if [ -n "$secret_q" ]; then
  if [ -z "${RUN_ON_ROUTER_NO_TTY:-}" ] && [ -r /dev/tty ]; then
    printf '%s (nothing is shown while typing): ' "$secret_q" > /dev/tty
    IFS= read -rs sec < /dev/tty; echo > /dev/tty
  else IFS= read -r sec; fi   # tests: from standard input
  [ -n "$sec" ] || { echo "No secret given. Status: FAILED (no secret)" | tee -a "$log"; echo "LOG: $log"; exit 2; }
  printf '%s\n' "$sec" | ssh "${opts[@]}" "root@$router" "sh /tmp/$base.sh$args" 2>&1 | tee -a "$log"
  rc=${PIPESTATUS[1]}
else
  ssh "${opts[@]}" -tt "root@$router" "sh /tmp/$base.sh$args" 2>&1 | tee -a "$log"
  rc=${PIPESTATUS[0]}
fi
tmp=$(mktemp) && tr -d '\r' < "$log" > "$tmp" && mv -f "$tmp" "$log"
if [ -n "$sec" ] && grep -qF -- "$sec" "$log"; then   # a safety net: the secret must never stay in a log
  tmp=$(mktemp) && SEC="$sec" awk '{ while ((i = index($0, ENVIRON["SEC"])) > 0) $0 = substr($0, 1, i - 1) "****" substr($0, i + length(ENVIRON["SEC"])); print }' "$log" > "$tmp" && mv -f "$tmp" "$log"
  echo "WARNING: the secret appeared in the session and was masked in this log; the screen above, and the log of a script that called this one (router-guide.sh), may still show it." | tee -a "$log"
fi
sec=""
{ echo; echo "Remote exit code: $rc"; echo "==== END ===="; } >> "$log"
echo
echo "Remote exit code: $rc"
echo "LOG: $log"
exit "$rc"
