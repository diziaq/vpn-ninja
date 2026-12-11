#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2034  # parameters from lib/params.sh; P_SUMMARY_QUIET is read by lib/params.sh
# alw-switch.sh v1.2 - the alwaysdata fallback's switch, like the router's MODE switch: on, off, or status (plan F2).
#
# The site's command is ~/xray/run.sh (server/user-xray.sh v1.2): with the flag file ~/xray/OFF it answers 404 to
# everything and nothing proxies; without it, it runs Xray. One SSH session (the alwaysdata password once):
#   on      remove the flag and stop a running 404 responder: the next request starts Xray;
#   off     set the flag and stop a running Xray: the next request starts the responder;
#   status  change nothing.
# Each ends with the switch position, what runs now (xray, responder or nothing: the host starts it on the next
# request) and what the front page answers (the game: 200). Remember: a proxy breaks alwaysdata's rules
# (docs/EMERGENCY-ALWAYSDATA.md); "on" only while every other entry is down.
# Writes <log-dir>/EVIDENCE-alw-switch-<time>.txt.
#
# Usage:  bash mac/alw-switch.sh [--do] on|off|status --account NAME --known-hosts FILE --log-dir DIR [--ssh-host HOST]
# Time: a few seconds.
# Works with the bash macOS ships (3.2).
# v1.2: the session's SSH connection (mac/lib-ssh-session.sh): no password when one is open (user, 2026-12-11).
# v1.1: the result is proven, not taken from the flag (2026-12-11 review): after off a running Xray, after on a running
#       responder, means this session could not stop it: FAILED; the processes this session can see are counted.
# Exit: 0 done (the position as asked), 1 failed or not set up, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
# shellcheck source=mac/lib-ssh-session.sh
. "$root/mac/lib-ssh-session.sh"
p_def act     --do          pos1 'enum:on|off|status' - "on, off or status"
p_def acct    --account     req  name    -  "the alwaysdata account name"
p_def shost   --ssh-host    opt  text    -  "the SSH host from the panel (default ssh-ACCOUNT.alwaysdata.net)"
p_def known   --known-hosts req  newfile -  "known_hosts file for SSH (.private/work/known_hosts)"
p_def out_dir --log-dir     req  logdir  -  "folder for the log"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
[ -n "$shost" ] || shost="ssh-$acct.alwaysdata.net"
pub="$acct.alwaysdata.net"
log="$out_dir/EVIDENCE-alw-switch-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin alw-switch.sh 1.2 "$log" "$act"

# The remote part: POSIX sh on the account; prints SWITCH and RUNNING lines.
remote='d="$HOME/xray"
[ -x "$d/run.sh" ] || { echo "STATE not set up (no ~/xray/run.sh: server/user-xray.sh v1.2 first)"; exit 3; }
me=$(id -u)
case "$1" in
  on)  rm -f "$d/OFF"; pkill -u "$me" -f "http.server" > /dev/null 2>&1 ;;
  off) : > "$d/OFF"; pkill -u "$me" -x xray > /dev/null 2>&1 ;;
esac
[ "$1" = status ] || sleep 1
if [ -f "$d/OFF" ]; then echo "SWITCH off"; else echo "SWITCH on"; fi
pgrep -u "$me" -x xray > /dev/null 2>&1 && echo "RUNNING xray"
pgrep -u "$me" -f "http.server" > /dev/null 2>&1 && echo "RUNNING responder"
echo "VISIBLE $(ps -u "$me" -o pid= 2>/dev/null | wc -l | tr -d " ")"
true'

echo; echo "---- On the account ($act) ----"
ssh_session_prepare || exit 2
sopts=(-o "UserKnownHostsFile=$known" "${SSH_SESSION_OPTS[@]}")
ssh_session_open "${sopts[@]}" "$acct@$shost" || f_end "FAILED (no SSH connection to $shost)" 1
out=$(printf '%s\n' "$remote" | ssh "${sopts[@]}" "$acct@$shost" sh -s -- "$act" 2>&1); rc=$?
printf '%s\n' "$out" | grep -v -i 'password' | sed 's/^/  /'
case "$out" in *"STATE not set up"*) f_end "NOT SET UP" 1 ;; esac
[ "$rc" -eq 0 ] || f_end "FAILED (ssh exit $rc)" 1
pos=$(printf '%s\n' "$out" | sed -n 's/^SWITCH //p' | tail -n 1)
running=$(printf '%s\n' "$out" | sed -n 's/^RUNNING //p' | tr '\n' ' ')
echo "  now running: ${running:-nothing (the host starts run.sh on the next request)}"

echo; echo "---- The front page ----"
code=$(curl -s -o /dev/null --max-time 15 -w '%{http_code}' "https://$pub/" 2>/dev/null || true)
echo "  https://$pub/ answered HTTP ${code:-000} (the game: 200)"

echo "  processes of this account this session can see: $(printf '%s\n' "$out" | sed -n 's/^VISIBLE //p')"
case "$act/$running" in
  off/*xray*) f_end "FAILED (off, but Xray still runs: this session could not stop it; switch the site to PHP in the panel)" 1 ;;
  on/*responder*) f_end "FAILED (on, but the 404 responder still runs: this session could not stop it)" 1 ;;
esac
case "$act/$pos" in
  on/on|off/off) f_end "$(echo "$pos" | tr a-z A-Z)" 0 ;;
  status/on|status/off) f_end "$(echo "$pos" | tr a-z A-Z)" 0 ;;
  *) f_end "FAILED (asked $act, the switch says ${pos:-nothing})" 1 ;;
esac
