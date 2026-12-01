#!/usr/bin/env bash
# lib-ssh.sh v1.0 - shared SSH settings for the Mac scripts (sourced, not run).
# One place for the key path, the known-hosts file and the connection options, so every script
# reaches servers the same way. Keys stay in the repository's git-ignored .private/secrets/;
# nothing is copied or linked into HOME. Override the key with SSH_KEY=<path>.
# shellcheck disable=SC2034  # variables are used by the scripts that source this file
# no test of its own: covered by tools/test/test-check-server.sh and test-run-on-server.sh.

VPN_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
VPN_KEY="${SSH_KEY:-$VPN_ROOT/.private/secrets/vpn_servers}"
VPN_KNOWN_HOSTS="$VPN_ROOT/.private/known_hosts"
VPN_LOG_DIR="${CHECK_LOG_DIR:-$VPN_ROOT/.private/evidence-raw}"   # override only for tests
# accept-new: trust a server's key on first contact only; a changed key still fails.
VPN_SSH_OPTS=(-i "$VPN_KEY" -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new
              -o UserKnownHostsFile="$VPN_KNOWN_HOSTS" -o ServerAliveInterval=15)

vpn_check_ip() {   # $1 = address; exits 2 when it is not an IPv4 address
  if [[ ! "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "error: '$1' is not an IPv4 address" >&2; exit 2
  fi
}

vpn_check_name() {   # $1 = short server name used in log file names
  if [[ ! "$1" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then
    echo "error: name '$1' must be 1-32 letters, digits, '-' or '_'" >&2; exit 2
  fi
}
