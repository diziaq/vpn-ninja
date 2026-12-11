#!/usr/bin/env bash
# shellcheck disable=SC2034  # ROUTER_SSH_SHARED is used by the sourcing scripts
# lib-router-ssh.sh v1.1 - the router's shared SSH connection (sourced, not run; L77).
# router-guide.sh sets VPN_SSH_CONTROL_DIR to a private folder for its whole run; every tool it calls
# (run-on-router.sh, router-kit-install.sh, the guide's own ssh) then reuses one connection per router address
# (<dir>/<address>): the root password is asked once, and again only after the connection ended (a reboot, a new
# address, a refused password). No password is stored anywhere: the open connection is the cache.
# no test of its own: covered by tools/test/test-router-scripts.sh and tools/test/test-router-guide.sh.

# v1.1: without VPN_SSH_CONTROL_DIR the terminal session's connection (mac/lib-ssh-session.sh): the root password is
#       asked once and reused by the next router scripts for 30 minutes (user, 2026-12-11); before, each call asked.
# ROUTER_SSH_SHARED: the ssh/scp options for the shared connection.
# Exit 2 (from the sourcing script) when the variable names no folder.
ROUTER_SSH_SHARED=()
if [ -n "${VPN_SSH_CONTROL_DIR:-}" ]; then
  [ -d "$VPN_SSH_CONTROL_DIR" ] || { echo "error: VPN_SSH_CONTROL_DIR=$VPN_SSH_CONTROL_DIR is not a folder" >&2; exit 2; }
  # ControlPersist: idle time after the last use; the guide closes the connections itself at its end.
  # ServerAlive: a connection to a router that rebooted ends within 30 seconds instead of hanging.
  ROUTER_SSH_SHARED=(-o ControlMaster=auto -o ControlPath="$VPN_SSH_CONTROL_DIR/%h" -o ControlPersist=1h
                     -o ServerAliveInterval=10 -o ServerAliveCountMax=3)
else
  # shellcheck source=mac/lib-ssh-session.sh
  . "$(dirname "${BASH_SOURCE[0]}")/lib-ssh-session.sh"
  ssh_session_prepare || exit 2
  ROUTER_SSH_SHARED=("${SSH_SESSION_OPTS[@]}")
fi
