#!/usr/bin/env bash
# lib-ssh-session.sh v1.0 - one SSH connection per host for a whole terminal session (sourced, not run).
# The user's request (2026-12-11): a password or key passphrase is asked once and reused, within a script and across
# scripts. The first ssh to a host opens a master connection; every later ssh and scp to it goes through that
# connection without asking, until it has been idle for 30 minutes (ControlPersist). No password is stored anywhere:
# the open connection is the cache. Its socket lives in a private folder (mode 700, checked to be ours) with a short
# path, because ssh refuses control paths of 104 characters or more (macOS temporary folders plus %C reach that).
# Not for login tests (mac/login-test.sh): a reused connection would hide a broken login.
# Use:   . mac/lib-ssh-session.sh; ssh_session_prepare || exit 2
#        opts=(... "${SSH_SESSION_OPTS[@]}"); ssh_session_open "${opts[@]}" user@host   # the only prompt
#        ssh "${opts[@]}" user@host cmd; scp "${opts[@]}" file user@host:   # no prompt
# VPN_SSH_SESSION_DIR overrides the folder (tests).
# no test of its own: covered by test-alw-guide.sh, test-alw-switch.sh, test-router-scripts.sh, test-run-on-server.sh.
# shellcheck disable=SC2034  # SSH_SESSION_OPTS is used by the sourcing scripts

SSH_SESSION_DIR="${VPN_SSH_SESSION_DIR:-/tmp/vpnn-ssh-$(id -u)}"
SSH_SESSION_OPTS=(-o ControlMaster=auto -o "ControlPath=$SSH_SESSION_DIR/%C" -o ControlPersist=30m
                  -o ServerAliveInterval=10 -o ServerAliveCountMax=3)

ssh_session_prepare() {   # the private socket folder: created mode 700, refused unless it is ours and private
  # no "--" after chmod's mode: macOS chmod takes it for a file name
  mkdir -p -- "$SSH_SESSION_DIR" 2>/dev/null && chmod 700 "$SSH_SESSION_DIR" 2>/dev/null || {
    echo "error: cannot use $SSH_SESSION_DIR for SSH sessions" >&2; return 1; }
  [ -O "$SSH_SESSION_DIR" ] || { echo "error: $SSH_SESSION_DIR belongs to another user" >&2; return 1; }
}

ssh_session_open() {   # OPTIONS... TARGET -> a live master connection to TARGET (asks the password only if none is open)
  local target="${!#}" opts=("${@:1:$#-1}")
  ssh "${opts[@]}" -O check "$target" > /dev/null 2>&1 && return 0
  ssh "${opts[@]}" -o ControlMaster=yes -fN "$target"
}

ssh_session_close() {   # OPTIONS... TARGET -> the master connection ended (the next ssh asks again)
  local target="${!#}" opts=("${@:1:$#-1}")
  ssh "${opts[@]}" -O exit "$target" > /dev/null 2>&1 || true
}
