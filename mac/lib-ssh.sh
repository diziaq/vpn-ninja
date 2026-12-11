#!/usr/bin/env bash
# lib-ssh.sh v2.1 - shared SSH parameters and settings for scripts on the computer (sourced, not run).
# Declares the parameters every SSH-using script needs (with lib/params.sh): --name, --ip (also as the first two
# plain arguments), --key, --known-hosts, --log-dir. Nothing has a default: values come from the command line,
# from VPN_<FLAG> environment variables (e.g. after "source .private/work/paths.env"), or from pre-flight questions.
# After p_complete, vpn_ssh_setup builds VPN_SSH_OPTS and VPN_LOG_DIR from them.
# shellcheck disable=SC2034,SC2154  # variables are used by the sourcing scripts; parameters are set by lib/params.sh
# no test of its own: covered by tools/test/test-check-server.sh, test-run-on-server.sh, test-login-test.sh.
# v2.1: VPN_SSH_OPTS use the terminal session's connection (mac/lib-ssh-session.sh): the key's passphrase once per
#       session; a login test sets VPN_SSH_NO_REUSE=1 before vpn_ssh_setup, since a reused connection hides a login.
# v2.0: no defaults into .private/ (the key, known_hosts and log folder are required parameters).

VPN_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/params.sh
. "$VPN_ROOT/lib/params.sh"

vpn_ssh_params() {   # declare the shared parameters (call before the script's own p_def lines)
  p_def name        --name        pos1 name    - "short server name used in log names (A, B, C)"
  p_def ip          --ip          pos2 ip      - "server IPv4 address"
  p_def key         --key         req  file    - "SSH private key for the servers"
  p_def known_hosts --known-hosts req  newfile - "known-hosts file (server fingerprints; created on first contact)"
  p_def log_dir     --log-dir     req  logdir  - "folder for this run's log"
}

vpn_ssh_setup() {   # after p_complete: SSH options and the log folder from the parameters
  VPN_LOG_DIR="$log_dir"
  # accept-new: trust a server's key on first contact only; a changed key still fails.
  VPN_SSH_OPTS=(-i "$key" -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new
                -o UserKnownHostsFile="$known_hosts" -o ServerAliveInterval=15)
  if [ "${VPN_SSH_NO_REUSE:-0}" != 1 ]; then
    # shellcheck source=mac/lib-ssh-session.sh
    . "$VPN_ROOT/mac/lib-ssh-session.sh"
    ssh_session_prepare || exit 2
    VPN_SSH_OPTS+=("${SSH_SESSION_OPTS[@]}")
  fi
}

vpn_check_ip() {   # $1 = address; exits 2 when it is not an IPv4 address (for addresses that are not parameters)
  if [[ ! "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "error: '$1' is not an IPv4 address" >&2; exit 2
  fi
}
