#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2029  # parameters are set by p_def/p_complete (lib/params.sh); the remote command expands here on purpose
# run-on-router.sh v1.5 - run one of the repository's router scripts (router/*.sh) on an OpenWrt router over the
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
# v1.5: without VPN_SSH_CONTROL_DIR the terminal session's connection (lib-router-ssh.sh v1.1): the root password once
#       per session, not once per call; the connection stays open after the script (30 minutes idle).
# v1.4: a forced terminal (ssh -tt) only when this side has one: a caller feeding no terminal (mac/routes.sh, input
#       from /dev/null) made ssh end the session at once ("Shared connection ... closed", exit 255, 2026-12-11).
# v1.3: VPN_SSH_CONTROL_DIR (set by router-guide.sh): the SSH connection is shared through <dir>/<address> and left open
#       for the caller, so the root password is asked once per guide run, not once per script (L77); without it, as
#       before (an own connection, closed at the end). A "# Needs: router/x.sh" line in a router script copies x.sh
#       along (podkop-set.sh runs podkop-check.sh).
# v1.2: a failed copy names its cause and the exact fix (host key changed after a flash, password refused, SSH not
#       ready yet), in the output and the log; v1.1 only said "copy failed" (BERYL-150F, 2026-12-08).
# v1.1: --secret (v1.0 let the router script ask, and the router echoed the typing into the session and the log, L63).
#         (VPN_LOG_DIR supplies --log-dir)
# Time: a few seconds plus the router script's own time.
# Exit: the router script's exit code; 4 the copy failed, 5 the host key changed (ssh-keygen -R), 2 wrong usage.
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
needs=$(sed -n 's/^# Needs: *//p' "$root/$script" | head -n 1)
for n in $needs; do   # helper scripts copied along; plain router/*.sh names, no spaces
  case "$n" in router/*.sh) [ -f "$root/$n" ] || { echo "error: $script needs $n, not found" >&2; exit 2; } ;;
    *) echo "error: $script needs '$n', not a router/*.sh script" >&2; exit 2 ;; esac
done
log="$out_dir/EVIDENCE-router-$base-$(date -u +%Y%m%d-%H%M%S).txt"
# shellcheck source=mac/lib-router-ssh.sh
. "$root/mac/lib-router-ssh.sh"
if [ "${#ROUTER_SSH_SHARED[@]}" -gt 0 ]; then   # the caller's shared connection: reused, opened if gone, left open
  opts=(-o ConnectTimeout=8 "${ROUTER_SSH_SHARED[@]}")
else
  ctl=$(mktemp -d) || exit 2
  trap 'ssh -o ControlPath="$ctl/c" -O exit "root@$router" >/dev/null 2>&1; rm -rf -- "$ctl"' EXIT
  opts=(-o ConnectTimeout=8 -o ControlMaster=auto -o ControlPath="$ctl/c" -o ControlPersist=120)
fi
args=""; for a in "$@"; do args+=" $(printf '%q' "$a")"; done
{ echo "==== EVIDENCE ===="
  echo "Script:     mac/run-on-router.sh v1.5 -> $script${needs:+ (with $needs)}"
  echo "SSH:        $( [ -n "${VPN_SSH_CONTROL_DIR:-}" ] && echo "shared connection of the caller" || echo "the session's connection (lib-ssh-session.sh)")"
  echo "Machine:    $(hostname -s | shasum -a 256 | cut -c1-12)"
  echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
  echo "$P_SUMMARY"; echo; } > "$log"
# 1) copy (a password, if any, is asked here once; the connection is then shared)
copied=1
for f in "$script" $needs; do
  b=$(basename "$f")
  ssh "${opts[@]}" "root@$router" "cat > /tmp/$b && chmod 700 /tmp/$b" < "$root/$f" 2>>"$log" || { copied=0; break; }
done
if [ "$copied" -eq 0 ]; then
  rc=4
  if grep -q 'REMOTE HOST IDENTIFICATION HAS CHANGED' "$log"; then
    st="host key changed"; rc=5
    cause="this computer remembers another key for $router: an earlier router at this address, or this router before a flash"
    fix="ssh-keygen -R $router   then check again and answer yes to the new key"
  elif grep -q 'Permission denied' "$log"; then
    st="password refused"; cause="the router refused the root password"
    fix="the root password from the password manager (right after a flash there is none yet: just Enter)"
  elif grep -q 'Connection refused' "$log"; then
    st="SSH not ready"; cause="the router answers but its SSH is not running yet (still starting)"
    fix="wait 1 minute (never its power), then check again"
  else
    st="copy"; cause="no SSH connection"
    fix="bash mac/router-reach.sh --router $router   (says why the router cannot be reached)"
  fi
  { echo "Copy to the router failed."; echo "Status: FAILED ($st)"; echo "Cause:  $cause"; echo "Fix:    $fix"; } | tee -a "$log"
  echo "LOG: $log"; exit "$rc"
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
  tt=-T; [ -t 0 ] && tt=-tt   # a terminal for the script's questions only when there is one to give
  ssh "${opts[@]}" "$tt" "root@$router" "sh /tmp/$base.sh$args" 2>&1 | tee -a "$log"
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
