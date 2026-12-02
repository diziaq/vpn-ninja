#!/usr/bin/env bash
# harden-server.sh v1.2 - OS baseline for a VPN server (Ubuntu 24.04 / Debian 12): latest updates and
# the standard measures that let it run for months without hands-on care. Idempotent: every step
# compares the current state with the wanted one and changes only what differs; re-running is safe.
#
#  1. Updates: apt full-upgrade (asks first), base packages (ufw, fail2ban, unattended-upgrades,
#     vnstat, needrestart).
#  2. SSH: key-only login, verified with `sshd -T` (asks first; refuses without a key in
#     /root/.ssh/authorized_keys). Port stays 22.
#  3. Firewall: deny incoming except SSH; existing allow rules (e.g. 443/8443) are kept (asks before
#     the first enable). Logging of dropped packets off (scanner noise in the journal).
#  4. fail2ban for SSH with growing ban times.
#  5. Unattended security updates; automatic reboot at a fixed time when an update needs it;
#     old kernels and unused packages removed; apt cache cleaned weekly; services restarted after
#     library updates (needrestart).
#  6. Logs: journald capped (size and age), logrotate timer active, apt caches cleaned.
#  7. Time sync on; kernel network settings (BBR, SYN cookies, no ICMP redirects / source routing).
#  8. Swap file when the machine has little memory and none (avoids out-of-memory kills).
#  9. Unneeded services on a virtual server switched off (firmware updater, modem manager), and
#     the "new Ubuntu release" check at login disabled (asks first).
# 10. vnstat: traffic per day and month, kept across reboots.
# 11. Reboot if an update needs it (asks first; scheduled 1 minute after the evidence is written).
#
# Usage (as root):  bash harden-server.sh [options]
#   --yes                 answer yes to every question (unattended runs)
#   --reboot-time HH:MM   time for automatic reboots after updates, server time (default 04:00)
#   --no-auto-reboot      never reboot automatically (kernel fixes then wait for a manual reboot)
#   --journal-max SIZE    journald size cap (default 200M)
#   --journal-days N      journald maximum age in days (default 90)
#   --swap-mb N           swap file size when RAM < 4 GB and no swap exists (default 1024; 0 = none)
#   --skip-upgrade        do not run the full upgrade (packages and settings only)
# From the Mac:  bash mac/run-on-server.sh <name> <ip> server/harden-server.sh [options]
# Evidence (no secrets): /root/EVIDENCE-baseline-<time>.txt. Marker: /etc/vpn-ninja/baseline.
# Package manager output: /root/vpn-ninja/apt-<time>.log (its last lines are shown when a step fails).
# v1.1: a question is asked again until the answer is y/yes/n/no (a typo like "yy" was read as no);
#       package output goes to a log file instead of the screen; package lists without duplicates.
# v1.2: firewall drop logging off (on server A it was 61 % of the journal).
set -uo pipefail
# Not -e: each step reports its own failure through fail() or warn(), and a probe that fails on a
# given system (no swap support in a container, no NTP) must not stop the run.

SCRIPT_VERSION="1.2"
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-baseline-$STAMP.txt"
APTLOG="/root/vpn-ninja/apt-$STAMP.log"
MARKER="/etc/vpn-ninja/baseline"
ASSUME_YES=0; REBOOT_TIME="04:00"; AUTO_REBOOT=1; JOURNAL_MAX="200M"; JOURNAL_DAYS=90; SWAP_MB=1024; UPGRADE=1
EV=(); WARNINGS=0; STATUS="INCOMPLETE (interrupted)"

usage() { sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) ASSUME_YES=1 ;;
    --reboot-time) REBOOT_TIME="${2:?--reboot-time needs HH:MM}"; shift ;;
    --no-auto-reboot) AUTO_REBOOT=0 ;;
    --journal-max) JOURNAL_MAX="${2:?--journal-max needs a size like 200M}"; shift ;;
    --journal-days) JOURNAL_DAYS="${2:?--journal-days needs a number}"; shift ;;
    --swap-mb) SWAP_MB="${2:?--swap-mb needs a number}"; shift ;;
    --skip-upgrade) UPGRADE=0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown option '$1' (accepted: --yes --reboot-time --no-auto-reboot --journal-max --journal-days --swap-mb --skip-upgrade)" >&2; exit 2 ;;
  esac
  shift
done
[[ "$REBOOT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { echo "error: --reboot-time '$REBOOT_TIME' is not HH:MM" >&2; exit 2; }
[[ "$JOURNAL_MAX" =~ ^[0-9]+[KMG]$ ]] || { echo "error: --journal-max '$JOURNAL_MAX' is not like 200M" >&2; exit 2; }
[[ "$JOURNAL_DAYS" =~ ^[0-9]+$ ]] || { echo "error: --journal-days '$JOURNAL_DAYS' is not a number" >&2; exit 2; }
[[ "$SWAP_MB" =~ ^[0-9]+$ ]] || { echo "error: --swap-mb '$SWAP_MB' is not a number" >&2; exit 2; }

say()  { printf '\n=== %s ===\n' "$*"; }
ev()   { EV+=("$*"); echo "  $*"; }
warn() { EV+=("WARNING: $*"); WARNINGS=$((WARNINGS + 1)); echo "  WARNING: $*"; }
fail() { STATUS="FAILED: $*"; echo "ERROR: $*" >&2; exit 1; }

finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     harden-server.sh v$SCRIPT_VERSION"
    echo "Run ID:     $STAMP"
    echo "Machine:    $(sha256sum /etc/machine-id 2>/dev/null | cut -c1-12)"
    # shellcheck disable=SC1091  # os-release exists only on the server
    echo "Host:       $(hostname -s 2>/dev/null)  ($(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}"))"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
    echo "Status:     $STATUS"
    echo "Warnings:   $WARNINGS"
    echo "Parameters: yes=$ASSUME_YES reboot-time=$REBOOT_TIME auto-reboot=$AUTO_REBOOT journal-max=$JOURNAL_MAX journal-days=$JOURNAL_DAYS swap-mb=$SWAP_MB upgrade=$UPGRADE"
    echo
    echo "---- Steps ----"
    for l in "${EV[@]}"; do echo "$l"; done
    echo "==== END ===="
  } > "$EVIDENCE"
  echo
  echo "Status: $STATUS (warnings: $WARNINGS)"
  echo "EVIDENCE FILE: $EVIDENCE"
}
trap finish EXIT
trap 'exit 130' INT TERM

# Questions are read from the terminal, not from standard input (the script itself may arrive there).
confirm() {
  local answer=""
  [[ "$ASSUME_YES" -eq 1 ]] && return 0
  if ! { : < /dev/tty; } 2>/dev/null; then
    echo "  '$1' needs a yes, but there is no terminal: rerun with --yes or from an interactive session."
    return 1
  fi
  while true; do
    read -r -p "  $1 [y/N] " answer < /dev/tty || return 1
    case "$answer" in
      [Yy]|[Yy][Ee][Ss]) return 0 ;;
      ""|[Nn]|[Nn][Oo]) return 1 ;;
      *) echo "  Please answer y (yes) or n (no)." ;;
    esac
  done
}

# Run a package command with its output in $APTLOG; show the log's end only when it fails.
apt_run() {
  mkdir -p /root/vpn-ninja
  # < /dev/null: package tools must not read the terminal, where the answers to our questions are typed.
  if NEEDRESTART_MODE=a "$@" < /dev/null >> "$APTLOG" 2>&1; then return 0; fi
  echo "  --- last lines of $APTLOG ---"; tail -n 15 "$APTLOG" | sed 's/^/  /'
  return 1
}

# Write a file only when its content differs; prints "changed" or "unchanged".
put_file() {   # $1 = path, $2 = mode, content on stdin
  local path="$1" mode="$2" tmp
  tmp=$(mktemp) || fail "mktemp"
  cat > "$tmp"
  if [[ -f "$path" ]] && cmp -s "$tmp" "$path"; then rm -f -- "$tmp"; echo "unchanged"; return 0; fi
  mkdir -p -- "$(dirname -- "$path")" || fail "mkdir for $path"
  install -m "$mode" -o root -g root "$tmp" "$path" || fail "write $path"
  rm -f -- "$tmp"; echo "changed"
}

[[ "$(id -u)" -eq 0 ]] || fail "run as root"
# shellcheck disable=SC1091  # os-release exists only on the server
. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) fail "Ubuntu or Debian only (found ${ID:-unknown})" ;; esac
export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

say "1. Updates and base packages"
apt_run apt-get update -q || fail "apt-get update"
if [[ "$UPGRADE" -eq 1 ]]; then
  pending=$(apt-get -s full-upgrade 2>/dev/null | grep -c '^Inst ')
  if [[ "$pending" -eq 0 ]]; then
    ev "Upgrade: nothing to upgrade"
  elif confirm "Install $pending package updates now (services may restart briefly)?"; then
    apt_run apt-get full-upgrade "${APT_OPTS[@]}" || fail "apt-get full-upgrade"
    ev "Upgrade: $pending packages upgraded"
  else
    warn "Upgrade: $pending updates skipped (not confirmed)"
  fi
else
  ev "Upgrade: skipped (--skip-upgrade)"
fi
PKGS=(ufw fail2ban unattended-upgrades vnstat needrestart curl ca-certificates openssl)
missing=()
for p in "${PKGS[@]}"; do dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' || missing+=("$p"); done
if [[ "${#missing[@]}" -gt 0 ]]; then
  apt_run apt-get install "${APT_OPTS[@]}" "${missing[@]}" || fail "apt-get install ${missing[*]}"
  ev "Packages installed: ${missing[*]}"
else
  ev "Packages: all present (${PKGS[*]})"
fi

say "2. SSH: key-only login"
# sshd -t/-T need the privilege separation folder; with socket activation it exists only while sshd runs.
[[ -d /run/sshd ]] || mkdir -p /run/sshd
grep -qE '^(ssh-|ecdsa-|sk-)' /root/.ssh/authorized_keys 2>/dev/null \
  || fail "no SSH key in /root/.ssh/authorized_keys: add one first (ssh-copy-id), or password login would lock you out"
eff=$(sshd -T 2>/dev/null | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|maxauthtries|x11forwarding) ' | sort | tr '\n' ' ')
want_ok() { echo "$1" | grep -q 'passwordauthentication no' && echo "$1" | grep -q 'kbdinteractiveauthentication no' \
  && echo "$1" | grep -qE 'permitrootlogin (without-password|prohibit-password)' && echo "$1" | grep -q 'maxauthtries 3' \
  && echo "$1" | grep -q 'x11forwarding no'; }
if want_ok "$eff"; then
  ev "SSH: already key-only, verified: $eff"
elif confirm "Switch SSH to key-only login (password login off)? Your key is in authorized_keys."; then
  cp -p /etc/ssh/sshd_config "/etc/ssh/sshd_config.bak-$STAMP"
  # sshd uses the FIRST value it reads: make sure the drop-in folder is read first and neutralise
  # conflicting lines elsewhere (LESSONS L1; same logic as setup-server.sh v1.3).
  grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config \
    || sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
  for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
    [[ -f "$f" && "$f" != /etc/ssh/sshd_config.d/00-hardening.conf ]] || continue
    sed -i -E 's/^[[:space:]]*(PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|ChallengeResponseAuthentication|MaxAuthTries|X11Forwarding)[[:space:]]/# hardening-disabled: &/I' "$f"
  done
  put_file /etc/ssh/sshd_config.d/00-hardening.conf 644 >/dev/null <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
MaxAuthTries 3
X11Forwarding no
EOF
  if ! sshd -t; then cp -p "/etc/ssh/sshd_config.bak-$STAMP" /etc/ssh/sshd_config; rm -f /etc/ssh/sshd_config.d/00-hardening.conf; fail "sshd configuration test failed (original restored)"; fi
  systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
  eff=$(sshd -T 2>/dev/null | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|maxauthtries|x11forwarding) ' | sort | tr '\n' ' ')
  want_ok "$eff" || fail "SSH hardening not effective: $eff"
  ev "SSH: changed to key-only, verified: $eff"
else
  warn "SSH: left as is (not confirmed): $eff"
fi

say "3. Firewall"
ufw default deny incoming >/dev/null || fail "ufw default deny incoming"
ufw default allow outgoing >/dev/null || fail "ufw default allow outgoing"
ufw allow 22/tcp >/dev/null || fail "ufw allow 22/tcp"
if ufw status | grep -q '^Status: active'; then
  ev "Firewall: active (rules kept): $(ufw status | awk '/ALLOW/ {print $1}' | sort -u | tr '\n' ' ')"
elif confirm "Enable the firewall (incoming: SSH plus already allowed ports only)?"; then
  ufw --force enable >/dev/null || fail "ufw enable"
  ev "Firewall: enabled: $(ufw status | awk '/ALLOW/ {print $1}' | sort -u | tr '\n' ' ')"
else
  warn "Firewall: inactive (not confirmed)"
fi
# Logging every dropped packet from internet scanners filled 61 % of server A's journal; nothing reads it
# (fail2ban reads SSH's own log). Allowed traffic is not logged by ufw at any level.
if ufw status verbose 2>/dev/null | grep -q '^Logging: off'; then
  ev "Firewall drop logging: off (unchanged)"
else
  ufw logging off >/dev/null || fail "ufw logging off"
  ev "Firewall drop logging: switched off"
fi

say "4. fail2ban"
r=$(put_file /etc/fail2ban/jail.d/vpn-ninja-sshd.local 644 <<'EOF'
[sshd]
enabled = true
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
bantime.increment = true
bantime.maxtime = 1w
EOF
)
systemctl enable fail2ban >/dev/null 2>&1
if [[ "$r" == changed ]]; then systemctl restart fail2ban >/dev/null 2>&1; else systemctl start fail2ban >/dev/null 2>&1; fi
sleep 2
if fail2ban-client status sshd >/dev/null 2>&1; then ev "fail2ban: sshd jail active (config $r)"; else warn "fail2ban: sshd jail not running"; fi

say "5. Automatic updates and reboots"
r1=$(put_file /etc/apt/apt.conf.d/20auto-upgrades 644 <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
)
reboot_flag=$([[ "$AUTO_REBOOT" -eq 1 ]] && echo true || echo false)
r2=$(put_file /etc/apt/apt.conf.d/52vpn-ninja-unattended 644 <<EOF
Unattended-Upgrade::Automatic-Reboot "$reboot_flag";
Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
Unattended-Upgrade::Automatic-Reboot-Time "$REBOOT_TIME";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Remove-New-Unused-Dependencies "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF
)
r3=$(put_file /etc/needrestart/conf.d/50-vpn-ninja.conf 644 <<'EOF'
# Restart services after library updates without asking (unattended server).
$nrconf{restart} = 'a';
EOF
)
systemctl enable --now apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1
got=$(apt-config dump 2>/dev/null | grep -E 'Unattended-Upgrade::Automatic-Reboot(-Time)? |APT::Periodic::Unattended-Upgrade ' | tr '\n' ' ')
echo "$got" | grep -q "Automatic-Reboot \"$reboot_flag\"" || fail "unattended reboot setting not effective: $got"
ev "Unattended upgrades: on; automatic reboot: $reboot_flag at $REBOOT_TIME (files: $r1/$r2; needrestart auto: $r3)"
ev "apt timers: $(systemctl is-active apt-daily.timer 2>/dev/null)/$(systemctl is-active apt-daily-upgrade.timer 2>/dev/null)"

say "6. Logs"
r=$(put_file /etc/systemd/journald.conf.d/50-vpn-ninja.conf 644 <<EOF
[Journal]
SystemMaxUse=$JOURNAL_MAX
SystemMaxFileSize=50M
MaxRetentionSec=${JOURNAL_DAYS}day
EOF
)
if [[ "$r" == changed ]]; then systemctl restart systemd-journald 2>/dev/null || warn "journald restart failed"; fi
journalctl --vacuum-size="$JOURNAL_MAX" --vacuum-time="${JOURNAL_DAYS}d" >/dev/null 2>&1 || true   # nothing to vacuum is fine
ev "journald: cap $JOURNAL_MAX, $JOURNAL_DAYS days (config $r); now: $(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMG]' | head -n 1)"
systemctl enable --now logrotate.timer >/dev/null 2>&1 || true   # older systems run logrotate from cron
if systemctl is-active logrotate.timer >/dev/null 2>&1; then ev "logrotate: timer active"
elif [[ -x /etc/cron.daily/logrotate ]]; then ev "logrotate: daily cron job"
else warn "logrotate: neither timer nor cron job found"; fi
apt_run apt-get autoremove --purge "${APT_OPTS[@]}" || warn "apt-get autoremove failed"
apt-get clean >/dev/null 2>&1 || true   # an empty cache is fine
ev "apt: unused packages removed, cache cleaned"

say "7. Time and kernel network settings"
timedatectl set-ntp true >/dev/null 2>&1 || true   # not possible in some containers; checked below
if [[ "$(timedatectl show -p NTP --value 2>/dev/null)" == yes ]]; then
  ev "Time sync: on (synchronised: $(timedatectl show -p NTPSynchronized --value 2>/dev/null))"
else
  warn "Time sync: could not be switched on"
fi
r=$(put_file /etc/sysctl.d/90-vpn-ninja.conf 644 <<'EOF'
# Throughput for the VPN (also set by setup-server.sh v1.3 as 99-bbr.conf; same values).
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
# Standard network hardening.
net.ipv4.tcp_syncookies=1
net.ipv4.conf.all.accept_redirects=0
net.ipv4.conf.default.accept_redirects=0
net.ipv6.conf.all.accept_redirects=0
net.ipv6.conf.default.accept_redirects=0
net.ipv4.conf.all.send_redirects=0
net.ipv4.conf.default.send_redirects=0
net.ipv4.conf.all.accept_source_route=0
net.ipv6.conf.all.accept_source_route=0
EOF
)
sysctl --system >/dev/null 2>&1 || true   # read-only keys in containers are reported by the check below
cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
if [[ "$cc" == bbr ]]; then ev "Kernel network settings: applied (config $r); congestion control: bbr"
else warn "Kernel network settings: congestion control is '$cc', not bbr"; fi

say "8. Swap"
mem_mb=$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo)
swap_mb=$(awk '/^SwapTotal:/ {print int($2/1024)}' /proc/meminfo)
if [[ "$swap_mb" -gt 0 ]]; then
  ev "Swap: present (${swap_mb} MB)"
elif [[ "$SWAP_MB" -eq 0 || "$mem_mb" -ge 4096 ]]; then
  ev "Swap: none, not needed (RAM ${mem_mb} MB, --swap-mb $SWAP_MB)"
else
  if [[ ! -f /swapfile ]]; then
    if { fallocate -l "${SWAP_MB}M" /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count="$SWAP_MB" status=none; } \
       && chmod 600 /swapfile && mkswap /swapfile >/dev/null; then :; else
      rm -f /swapfile; warn "Swap: could not create /swapfile"
    fi
  fi
  if [[ -f /swapfile ]] && swapon /swapfile 2>/dev/null; then
    grep -qE '^/swapfile[[:space:]]' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    ev "Swap: ${SWAP_MB} MB swap file active (RAM ${mem_mb} MB)"
  elif [[ -f /swapfile ]]; then
    warn "Swap: /swapfile exists but cannot be activated (container or file system)"
  fi
fi
r=$(put_file /etc/sysctl.d/91-vpn-ninja-swap.conf 644 <<'EOF'
vm.swappiness=10
EOF
)
sysctl -q -p /etc/sysctl.d/91-vpn-ninja-swap.conf >/dev/null 2>&1 || true   # read-only in containers

say "9. Unneeded services"
units=()
for u in fwupd.service fwupd-refresh.timer ModemManager.service; do
  state=$(systemctl is-enabled "$u" 2>/dev/null) || true   # 'not-found' and 'masked' are fine
  [[ "$state" == enabled || "$state" == static || "$state" == enabled-runtime ]] && units+=("$u")
done
relcheck=0
if [[ -f /etc/update-manager/release-upgrades ]] && ! grep -q '^Prompt=never' /etc/update-manager/release-upgrades; then relcheck=1; fi
items=("${units[@]}")
[[ "$relcheck" -eq 1 ]] && items+=("release check at login")
if [[ "${#items[@]}" -eq 0 ]]; then
  ev "Unneeded services: already off"
elif confirm "Switch off (not needed on a virtual server): ${items[*]}?"; then
  for u in "${units[@]}"; do systemctl disable --now "$u" >/dev/null 2>&1; systemctl mask "$u" >/dev/null 2>&1; done
  [[ "$relcheck" -eq 1 ]] && sed -i 's/^Prompt=.*/Prompt=never/' /etc/update-manager/release-upgrades
  systemctl reset-failed >/dev/null 2>&1 || true
  ev "Unneeded services: switched off: ${items[*]}"
else
  warn "Unneeded services: left on (not confirmed)"
fi

say "10. Traffic statistics"
systemctl enable --now vnstat >/dev/null 2>&1 || warn "vnstat could not be started"
if systemctl is-active vnstat >/dev/null 2>&1; then ev "vnstat: active (per-day traffic: vnstat -d)"; fi

put_file "$MARKER" 644 >/dev/null <<EOF
harden-server.sh v$SCRIPT_VERSION
last run: $STAMP UTC
EOF
STATUS="COMPLETED"
[[ "$WARNINGS" -gt 0 ]] && STATUS="COMPLETED WITH $WARNINGS WARNING(S)"

say "11. Reboot"
if [[ -f /var/run/reboot-required ]]; then
  pk=$(sort -u /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ')
  if confirm "An update needs a reboot (${pk:-packages}). Reboot 1 minute after this run (SSH drops, back in ~2 min)?"; then
    shutdown -r +1 "harden-server.sh: reboot after updates" >/dev/null 2>&1 || warn "could not schedule the reboot"
    ev "Reboot: scheduled in 1 minute (needed by: ${pk:-unknown})"
  else
    ev "Reboot: needed but not now; automatic reboot at $REBOOT_TIME will do it (if enabled)"
  fi
else
  ev "Reboot: not needed"
fi
