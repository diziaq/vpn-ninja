#!/usr/bin/env bash
# health-check.sh v1.4 - read-only health, usage and security report of a VPN server.
# Changes nothing. Prints the report and saves it as /root/EVIDENCE-health-<time>.txt.
# The report contains login source addresses: keep it in .private/, redact before committing.
#
# Sections: summary of warnings; uptime, boots, pending reboot; memory and the biggest processes;
# Xray (state, memory against uptime, restarts, errors, version against the latest release);
# storage (disk, inodes, logs, caches, journald cap); traffic (since boot and per day with vnstat);
# logins (who, when, from where; failed attempts per day); security (effective SSH settings, keys,
# firewall, open ports against the expected list, fail2ban, automatic updates and reboots, pending
# security updates, time sync, baseline version from harden-server.sh).
# Compare two runs some days apart to see a slow leak (Xray memory, journal and log sizes).
#
# Usage (as root):  bash health-check.sh [--expect-ports "22 443 8443"] [--no-network]
#   --expect-ports LIST   TCP ports that may listen publicly (default "22 443 8443")
#   --no-network          skip the Xray latest-release lookup (GitHub)
# From the Mac:     bash mac/check-server.sh <name> <ip>
# v1.1: logins, traffic, security checks and a warning summary; options; replaces usage-report.sh.
# v1.2: automatic updates show the last install run and the next one, not the last log line (which is
#       often a download-only run).
# v1.3: age of the package lists (stale lists on a fresh image reported "0 pending" on server C); pending
#       counted with a full upgrade, so new kernels are included.
# v1.4: exits 0 when there are no warnings (v1.3 exited 1 on a clean server C); the package-list date is
#       labelled as the repository's index date (apt keeps the repository's time, not the refresh time).
set -uo pipefail
# Not -e: every probe may fail on a given system, and a failed probe must not stop the report.

SCRIPT_VERSION="1.4"
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-health-$STAMP.txt"
EXPECT_PORTS="22 443 8443"; NETWORK=1
STATUS="INCOMPLETE (interrupted)"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --expect-ports) EXPECT_PORTS="${2:?--expect-ports needs a list like \"22 443 8443\"}"; shift ;;
    --no-network) NETWORK=0 ;;
    *) echo "error: unknown option '$1' (accepted: --expect-ports --no-network)" >&2; exit 2 ;;
  esac
  shift
done
OUT=$(mktemp) || { echo "error: mktemp failed" >&2; exit 2; }
WARN=$(mktemp) || { echo "error: mktemp failed" >&2; exit 2; }

finish() {
  {
    echo "==== EVIDENCE ===="
    echo "Script:     health-check.sh v$SCRIPT_VERSION"
    echo "Run ID:     $STAMP"
    echo "Machine:    $(sha256sum /etc/machine-id 2>/dev/null | cut -c1-12)"
    # shellcheck disable=SC1091  # os-release exists only on the server
    echo "Host:       $(hostname -s 2>/dev/null)  ($(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}"))"
    echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC (server zone: $(date +%Z))"
    echo "Status:     $STATUS"
    echo "Parameters: expect-ports=\"$EXPECT_PORTS\" network=$NETWORK"
    echo
    echo "---- Summary ----"
    if [[ -s "$WARN" ]]; then sed 's/^/WARNING: /' "$WARN"; else echo "No warnings."; fi
    cat "$OUT"
    echo "==== END ===="
  } > "$EVIDENCE.tmp" 2>/dev/null && mv "$EVIDENCE.tmp" "$EVIDENCE"
  cat "$EVIDENCE" 2>/dev/null || cat "$OUT"
  echo
  echo "EVIDENCE FILE: $EVIDENCE"
  rm -f -- "$OUT" "$WARN"
}
trap finish EXIT
trap 'exit 130' INT TERM

sec()  { printf '\n---- %s ----\n' "$1" >> "$OUT"; }
line() { echo "$*" >> "$OUT"; }
run()  { "$@" >> "$OUT" 2>&1 || line "(command failed: $*)"; }
warn() { echo "$*" >> "$WARN"; line "WARNING: $*"; }
have() { command -v "$1" >/dev/null 2>&1; }
mb()   { awk -v b="$1" 'BEGIN {printf "%.1f MB", b / 1048576}'; }

if [[ "$(id -u)" -ne 0 ]]; then STATUS="FAILED: run as root"; exit 1; fi

check_system() {
  sec "Uptime and boots"
  run uptime
  have journalctl && run bash -c 'journalctl --list-boots --no-pager 2>/dev/null | tail -n 5'
  run uname -r
  if [[ -f /var/run/reboot-required ]]; then
    warn "reboot required by: $(sort -u /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ')"
  else
    line "Reboot required: no"
  fi
  if [[ -f /etc/vpn-ninja/baseline ]]; then line "Baseline: $(tr '\n' ';' < /etc/vpn-ninja/baseline)"
  else warn "baseline not applied (server/harden-server.sh has not run)"; fi
}

check_memory() {
  sec "Memory (MB)"
  run free -m
  run grep -E '^(MemTotal|MemAvailable|Cached|Shmem|Slab|SReclaimable|SUnreclaim|SwapTotal|SwapFree):' /proc/meminfo
  local total avail
  total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo); avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
  if [[ -n "$total" && -n "$avail" && $((avail * 100 / total)) -lt 15 ]]; then warn "available memory below 15 %"; fi
  sec "Top processes by memory (RSS in KB, elapsed seconds)"
  run bash -c 'ps -eo pid,etimes,rss,comm --sort=-rss | head -n 11'
  if have journalctl; then
    line "Kernel out-of-memory lines, current boot: $(journalctl -k --no-pager 2>/dev/null | grep -ciE 'out of memory|oom-kill|killed process')"
  fi
}

check_xray() {
  sec "Xray"
  if ! have systemctl || ! systemctl cat xray >/dev/null 2>&1; then line "Xray service: not installed"; return 0; fi
  local state pid installed latest
  state=$(systemctl is-active xray 2>/dev/null)
  line "Service: $state, enabled at boot: $(systemctl is-enabled xray 2>/dev/null)"
  [[ "$state" == active ]] || warn "Xray service is $state"
  run systemctl show xray -p MainPID -p NRestarts -p ActiveEnterTimestamp
  pid=$(systemctl show xray -p MainPID --value 2>/dev/null)
  if [[ -n "$pid" && "$pid" != 0 && -d "/proc/$pid" ]]; then
    run grep -E '^(VmRSS|VmHWM|Threads):' "/proc/$pid/status"
    line "Open files: $(find "/proc/$pid/fd" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)"
    line "Running for: $(ps -o etime= -p "$pid" 2>/dev/null | tr -d ' ')"
  fi
  line "Error-like log lines, last 7 days: $(journalctl -u xray --since '-7 days' --no-pager 2>/dev/null | grep -ciE 'error|fail|panic')"
  installed=$(/usr/local/bin/xray version 2>/dev/null | awk 'NR==1 {print $2}')
  line "Installed version: ${installed:-unknown}"
  if [[ "$NETWORK" -eq 1 ]] && have curl; then
    latest=$(curl -fsS --max-time 8 https://api.github.com/repos/XTLS/Xray-core/releases/latest 2>/dev/null \
      | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]+"' | head -n 1 | sed -E 's/.*"v?([^"]+)"$/\1/')
    line "Latest release: ${latest:-unknown (lookup failed)}"
    if [[ -n "$latest" && -n "$installed" && "$latest" != "$installed" ]]; then warn "Xray $installed installed, $latest released"; fi
  fi
  if have ss; then
    line "Established connections now: 443=$(ss -Htn state established '( sport = :443 )' 2>/dev/null | wc -l), 8443=$(ss -Htn state established '( sport = :8443 )' 2>/dev/null | wc -l)"
  fi
}

check_storage() {
  sec "Storage"
  run df -h /
  run df -i /
  local use
  use=$(df --output=pcent / 2>/dev/null | tail -n 1 | tr -dc '0-9')
  [[ -n "$use" && "$use" -ge 80 ]] && warn "root file system ${use} % full"
  run bash -c 'du -sh /var/log /var/log/journal /var/cache/apt /var/lib/apt /var/crash /tmp /root 2>/dev/null; true'  # missing folders are normal
  have journalctl && run journalctl --disk-usage
  if grep -qhE '^[[:space:]]*SystemMaxUse=' /etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf 2>/dev/null; then
    line "journald limits: $(grep -hE '^[[:space:]]*(SystemMaxUse|SystemMaxFileSize|MaxRetentionSec)=' /etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf 2>/dev/null | tr '\n' ' ')"
  else
    warn "journald has no size cap (SystemMaxUse)"
  fi
  line "Largest files in /var/log:"
  run bash -c 'find /var/log -type f -printf "%s\t%p\n" 2>/dev/null | sort -rn | head -n 5 | awk -F"\t" "{printf \"%8.1f MB  %s\n\", \$1/1048576, \$2}"'
}

check_traffic() {
  sec "Traffic since boot (interface counters; a reboot resets them)"
  # /proc/net/dev: "name: rx_bytes ... (8 rx fields) tx_bytes ..."; interfaces without traffic are skipped.
  run awk 'NR > 2 {
    split($0, a, ":"); name = a[1]; gsub(/ /, "", name); n = split(a[2], f, " ")
    if (name != "lo" && n >= 9 && (f[1] + f[9]) > 0)
      printf "%-10s received %10.1f MB   sent %10.1f MB\n", name, f[1] / 1048576, f[9] / 1048576
  }' /proc/net/dev
  sec "Traffic per day and month (vnstat)"
  if have vnstat; then run vnstat -d 14; run vnstat -m 6
  else line "vnstat not installed: no per-day history (server/harden-server.sh installs it)"; fi
}

check_logins() {
  sec "Logins"
  if have last; then
    line "Interactive sessions (wtmp, newest first, max 30):"
    run bash -c 'last -F -w -i 2>/dev/null | head -n 30'
  fi
  if have journalctl; then
    line "Accepted SSH logins per day:"
    run bash -c 'journalctl -u ssh -u sshd --no-pager -o short-iso 2>/dev/null | grep "Accepted " | awk "{print substr(\$1,1,10)}" | sort | uniq -c'
    line "Accepted SSH logins (time, method, user, source; last 20):"
    run bash -c 'journalctl -u ssh -u sshd --no-pager -o short-iso 2>/dev/null | grep "Accepted " | awk "{for(i=1;i<=NF;i++) if(\$i==\"Accepted\") print substr(\$1,1,16), \$(i+1), \$(i+3), \$(i+5)}" | tail -n 20'
    line "Failed or invalid SSH attempts per day:"
    run bash -c 'journalctl -u ssh -u sshd --no-pager -o short-iso 2>/dev/null | grep -E "Failed |Invalid user|authentication failure" | awk "{print substr(\$1,1,10)}" | sort | uniq -c'
    line "Log history starts: $(journalctl --no-pager -o short-iso 2>/dev/null | head -n 1 | cut -c1-25)"
  fi
}

check_ssh_and_firewall() {
  sec "Security: SSH"
  local eff keys
  # sshd -T needs this runtime folder; with socket activation it exists only while sshd runs (harmless to create).
  [[ -d /run/sshd ]] || mkdir -p /run/sshd
  eff=$(sshd -T 2>/dev/null | grep -E '^(port|passwordauthentication|kbdinteractiveauthentication|permitrootlogin|maxauthtries|x11forwarding) ' | sort | tr '\n' ' ')
  line "Effective: $eff"
  echo "$eff" | grep -q 'passwordauthentication no' || warn "SSH password login is not off"
  echo "$eff" | grep -q 'kbdinteractiveauthentication no' || warn "SSH keyboard-interactive login is not off"
  echo "$eff" | grep -qE 'permitrootlogin (without-password|prohibit-password|no)' || warn "SSH root password login allowed"
  keys=$(grep -cE '^(ssh-|ecdsa-|sk-)' /root/.ssh/authorized_keys 2>/dev/null)
  line "Root authorized keys: ${keys:-0} ($(awk '/^(ssh-|ecdsa-|sk-)/ {print $1 ":" $3}' /root/.ssh/authorized_keys 2>/dev/null | tr '\n' ' '))"
  line "Accounts with UID 0: $(awk -F: '$3 == 0 {print $1}' /etc/passwd | tr '\n' ' ')"
  [[ "$(awk -F: '$3 == 0' /etc/passwd | wc -l)" -gt 1 ]] && warn "more than one account with UID 0"
  sec "Security: firewall and open ports"
  if have ufw; then
    run ufw status
    ufw status 2>/dev/null | grep -q '^Status: active' || warn "firewall (ufw) is not active"
  else
    warn "ufw not installed"
  fi
  local p extra=""
  have ss && run bash -c 'ss -ltnup 2>/dev/null'
  for p in $(ss -Hltn 2>/dev/null | awk '{print $4}' | grep -vE '^(127\.|\[::1\]|\[::ffff:127\.)' | sed -E 's/.*:([0-9]+)$/\1/' | sort -un); do
    [[ " $EXPECT_PORTS " == *" $p "* ]] || extra+="$p "
  done
  if [[ -n "$extra" ]]; then warn "unexpected public TCP listeners: $extra(expected: $EXPECT_PORTS)"; fi
}

check_updates() {
  sec "Security: fail2ban"
  if have fail2ban-client; then run fail2ban-client status sshd
  else warn "fail2ban not installed"; fi
  sec "Security: automatic updates"
  local cfg sec_pending uu_log last_install next_install lists_ts lists_days plan
  cfg=$(apt-config dump 2>/dev/null | grep -E 'APT::Periodic::Unattended-Upgrade |Unattended-Upgrade::Automatic-Reboot(-Time)? ' | tr '\n' ' ')
  line "Config: ${cfg:-none}"
  echo "$cfg" | grep -q 'APT::Periodic::Unattended-Upgrade "1"' || warn "unattended upgrades are off"
  line "apt timers: daily=$(systemctl is-active apt-daily.timer 2>/dev/null) upgrade=$(systemctl is-active apt-daily-upgrade.timer 2>/dev/null)"
  # The log also holds the download-only runs (they end at "Initial whitelist"): show the last line that
  # reports an install run's result instead of the last line.
  uu_log=/var/log/unattended-upgrades/unattended-upgrades.log
  last_install=$(grep -hE 'All upgrades installed|No packages found|Packages that will be upgraded|ERROR' "$uu_log" 2>/dev/null \
    | tail -n 1 | sed -E 's/^([0-9-]+ [0-9:]+),[0-9]+ [A-Z]+ /\1 /')
  line "Last install run: ${last_install:-none in the current log}"
  [[ "$last_install" == *ERROR* ]] && warn "automatic updates: the last install run reported an error"
  next_install=$(systemctl list-timers apt-daily-upgrade.timer --no-legend --no-pager 2>/dev/null | awk 'NR==1 {print $1, $2, $3, $4}')
  line "Next install run: ${next_install:-unknown}"
  if have apt-get; then
    # Pending counts come from the local package lists: stale lists (a fresh image) report too little.
    lists_ts=$(find /var/lib/apt/lists -maxdepth 1 -name '*Release' -printf '%T@\n' 2>/dev/null | sort -rn | head -n 1)
    if [[ -z "$lists_ts" ]]; then
      warn "no package lists: pending updates unknown (apt-get update has not run)"
    else
      lists_days=$(( ($(date +%s) - ${lists_ts%.*}) / 86400 ))
      # apt stamps each list with the repository's publish time, not with the local refresh time. The updates
      # index is published several times a day, so a newest index older than 2 days means stale local lists.
      line "Package lists: newest repository index from $(date -d "@${lists_ts%.*}" '+%Y-%m-%d %H:%M') ($lists_days days old)"
      [[ "$lists_days" -ge 2 ]] && warn "package lists are $lists_days days old: the pending count below may be far too low"
    fi
    # full upgrade (dist-upgrade): plain 'upgrade' leaves out upgrades that need new packages, such as kernels.
    plan=$(apt-get -s dist-upgrade 2>/dev/null)
    sec_pending=$(grep -c '^Inst .*-security' <<< "$plan")
    line "Pending (full upgrade): $(grep -c '^Inst ' <<< "$plan") packages, ${sec_pending} from security"
    [[ "$sec_pending" -gt 0 ]] && warn "$sec_pending security updates pending"
  fi
  sec "Time"
  if have timedatectl; then
    line "NTP: $(timedatectl show -p NTP --value 2>/dev/null), synchronised: $(timedatectl show -p NTPSynchronized --value 2>/dev/null)"
    [[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" == yes ]] || warn "clock not synchronised"
  fi
  sec "Failed services"
  have systemctl && run systemctl --failed --no-legend --plain
}

check_system; check_memory; check_xray; check_storage; check_traffic; check_logins; check_ssh_and_firewall; check_updates
# grep -c exits 1 when it counts zero lines: without '|| true' a report with no warnings exited 1.
STATUS="OK (read-only report; $(grep -c . "$WARN" || true) warning(s))"
exit 0
