#!/usr/bin/env bash
# End-to-end test of the server scripts in a systemd Ubuntu 24.04 container (Docker Desktop).
# Each script is sent the way mac/run-on-server.sh and mac/check-server.sh send it.
# Cases:
#   harden-server.sh  without a terminal and without --yes: risky steps are not done, warnings say so
#                     with --yes: SSH key-only, firewall on, journald cap, unattended config, marker
#                     third run without --yes: nothing left to confirm, files unchanged (idempotent)
#   setup-server.sh   refuses while another program holds 443 (LESSONS L27)
#                     full run with --camouflage (no scan): Xray itself on 443/8443, no link printed
#   rotate-keys.sh    runs, prints no link
#   health-check.sh   report complete, status OK
# Needs: Docker running, internet (apt, Xray release, the camouflage site). Everything it starts
# carries the label vpn-ninja-test and is removed at the end, also after a failure.
# Usage: bash tools/test/test-server-scripts.sh [--keep] [--quick]
#   --keep   leave the container for inspection;  --quick   skip the full apt upgrade (saves minutes)
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
image="vpn-ninja-test/ubuntu-systemd:24.04"
camo="${TEST_CAMOUFLAGE:-www.microsoft.com}"   # any public TLS 1.3 + h2 site; only for this test
keep=0; quick=()
for a in "$@"; do
  case "$a" in --keep) keep=1 ;; --quick) quick=(--skip-upgrade) ;; *) echo "error: unknown option $a" >&2; exit 2 ;; esac
done
cid=""
fails=0
tmp=$(mktemp -d) || { echo "error: mktemp failed" >&2; exit 2; }
cleanup() {
  if [[ -n "$cid" && "$keep" -eq 0 ]]; then docker rm -f "$cid" >/dev/null 2>&1 || true; fi   # already gone is fine
  rm -rf -- "$tmp"
}
trap cleanup EXIT

docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }

ok()   { echo "ok   $1"; }
bad()  { echo "FAIL $1"; fails=$((fails + 1)); }
# Run a repository script in the container like the Mac scripts do; output to $tmp/<label>.out.
send() {   # $1 = label, $2 = script, rest = options
  local label="$1" script="$2" rc=0 args=""
  shift 2
  for a in "$@"; do args+=" $(printf '%q' "$a")"; done
  # shellcheck disable=SC2016  # expanded inside the container
  docker exec -i "$cid" bash -c 'f=$(mktemp) && cat > "$f" && bash "$f"'"$args"' < /dev/null; rc=$?; rm -f -- "$f"; exit $rc' \
    < "$root/$script" > "$tmp/$label.out" 2>&1 || rc=$?
  echo "$rc" > "$tmp/$label.rc"
}
has()  { grep -qE -- "$2" "$tmp/$1.out"; }
inct() { docker exec "$cid" bash -c "$1" 2>/dev/null; }

echo "Building test image (cached after the first run)..."
docker build -q -t "$image" -f "$root/tools/test/docker/ubuntu-systemd.Dockerfile" "$root/tools/test/docker" >/dev/null
cid=$(docker run -d --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
  --tmpfs /run --tmpfs /run/lock --label vpn-ninja-test=1 "$image")
for _ in $(seq 1 30); do
  state=$(inct 'systemctl is-system-running' || true)   # "starting" and "degraded" are normal here
  [[ "$state" == running || "$state" == degraded ]] && break
  sleep 1
done
inct 'echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEtest test@vpn-ninja" > /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys'

echo "harden-server.sh (3 runs; the first includes the full upgrade, a few minutes)..."
send harden1 server/harden-server.sh --swap-mb 0 "${quick[@]}"
if has harden1 'needs a yes, but there is no terminal' && has harden1 'WARNING: SSH: left as is' \
   && inct 'sshd -T | grep -q "passwordauthentication yes"'; then ok "no terminal, no --yes: SSH untouched, warning given"
else bad "no terminal, no --yes"; fi
has harden1 'WARNING: Firewall: inactive' && ok "no --yes: firewall not enabled" || bad "firewall without confirmation"

send harden2 server/harden-server.sh --yes --swap-mb 0 --reboot-time 03:30 "${quick[@]}"
[[ "$(cat "$tmp/harden2.rc")" -eq 0 ]] && has harden2 'Status: COMPLETED' && ok "--yes run completes" || bad "--yes run"
inct 'sshd -T | grep -q "passwordauthentication no" && sshd -T | grep -q "maxauthtries 3"' && ok "SSH key-only (effective)" || bad "SSH not hardened"
inct 'ufw status | grep -q "Status: active"' && ok "firewall active" || bad "firewall inactive"
inct 'ufw status verbose | grep -q "^Logging: off"' && ok "firewall drop logging off (L43)" || bad "firewall logging still on"
inct 'grep -q "SystemMaxUse=200M" /etc/systemd/journald.conf.d/50-vpn-ninja.conf' && ok "journald capped" || bad "journald cap"
inct 'apt-config dump | grep -q "Automatic-Reboot-Time \"03:30\""' && ok "automatic reboot time 03:30" || bad "reboot time"
inct 'test -f /etc/vpn-ninja/baseline' && ok "baseline marker written" || bad "marker missing"
inct 'systemctl is-active vnstat >/dev/null' && ok "vnstat active" || bad "vnstat"
inct 'fail2ban-client status sshd >/dev/null' && ok "fail2ban sshd jail" || bad "fail2ban jail"

before=$(inct 'find /etc/ssh/sshd_config.d /etc/apt/apt.conf.d /etc/systemd/journald.conf.d /etc/fail2ban/jail.d /etc/sysctl.d -type f -newer /etc/vpn-ninja/baseline | wc -l')
send harden3 server/harden-server.sh --swap-mb 0 --reboot-time 03:30 "${quick[@]}"
if ! has harden3 'needs a yes' && has harden3 'SSH: already key-only' && has harden3 'Firewall: active'; then ok "re-run: nothing to confirm"
else bad "re-run asked again"; fi
after=$(inct 'find /etc/ssh/sshd_config.d /etc/apt/apt.conf.d /etc/systemd/journald.conf.d /etc/fail2ban/jail.d /etc/sysctl.d -type f -newer /etc/vpn-ninja/baseline -not -name baseline | wc -l')
[[ "$before" == "$after" ]] && { [[ "${#quick[@]}" -gt 0 ]] || has harden3 'Upgrade: nothing to upgrade'; } && ok "re-run: idempotent (no config rewritten, nothing to upgrade)" || bad "re-run changed files ($before -> $after)"
grep -h 'WARNING' "$tmp/harden3.out" | sed 's/^/     (container) /' || true   # e.g. time sync, BBR in a container

echo "test-web-start.sh / test-web-stop.sh (Phase 2a helpers, after the baseline: firewall active, 22 only)..."
ufw_rules() { inct 'ufw status | awk "/ALLOW/ {print \$1}" | sort -u | tr "\n" " "'; }
rules_before=$(ufw_rules)
send web1 server/test-web-start.sh
if [[ "$(cat "$tmp/web1.rc")" -eq 0 ]] && has web1 'TEST SERVER RUNNING' \
   && inct 'test "$(curl -s -o /dev/null -w "%{size_download}" http://127.0.0.1/test.bin)" -eq 8000000 && test "$(curl -sk -o /dev/null -w "%{size_download}" https://127.0.0.1/test.bin)" -eq 8000000'; then
  ok "test web server: 8 MB over HTTP and HTTPS"
else bad "test web server start"; tail -n 15 "$tmp/web1.out"; fi
ufw_rules | grep -q '80/tcp' && ufw_rules | grep -q '443/tcp' && ok "test web server: firewall opened 80 and 443" || bad "firewall not opened: $(ufw_rules)"
send web2 server/test-web-start.sh
[[ "$(cat "$tmp/web2.rc")" -eq 0 ]] && has web2 'already running' && ok "test web server: second start changes nothing" || bad "second start"
send webstop server/test-web-stop.sh
if [[ "$(cat "$tmp/webstop.rc")" -eq 0 ]] && has webstop 'TEST SERVER STOPPED' && ! inct 'ss -Hltn "( sport = :80 or sport = :443 )" | grep -q .'; then
  ok "test web server stopped, ports 80 and 443 free"
else bad "test web server stop"; tail -n 10 "$tmp/webstop.out"; fi
[[ "$(ufw_rules)" == "$rules_before" ]] && ok "test web server: firewall back to '$rules_before'" || bad "firewall rules left: $(ufw_rules) (before: $rules_before)"
inct 'ls /root/EVIDENCE-phase2a-testweb-start-*.txt /root/EVIDENCE-phase2a-testweb-stop-*.txt >/dev/null' && ok "test web server: evidence written" || bad "test web evidence"
send webstop2 server/test-web-stop.sh
[[ "$(cat "$tmp/webstop2.rc")" -eq 0 ]] && has webstop2 'not running' && ok "test web server: second stop changes nothing" || bad "second stop"

echo "setup-server.sh..."
docker exec -d "$cid" python3 -m http.server 443; sleep 2   # -d: a background job inside 'docker exec' would keep it open
send setup-busy server/setup-server.sh --camouflage "$camo"
has setup-busy "port 443 is held by 'python3'" && [[ "$(cat "$tmp/setup-busy.rc")" -ne 0 ]] && ok "refuses when 443 is taken (L27)" || bad "busy port not refused"
# Anchored pattern: an unanchored one would also match (and kill) this command's own shell (LESSONS L22).
inct 'pkill -f "^python3 -m http.server"; sleep 1' || true   # already stopped is fine
send setup server/setup-server.sh --camouflage "$camo"
if [[ "$(cat "$tmp/setup.rc")" -eq 0 ]] && has setup 'Xray itself listens on 443'; then ok "setup completes, Xray serves 443/8443"
else bad "setup failed (see below)"; tail -n 20 "$tmp/setup.out"; fi
! has setup 'vless://' && ok "setup prints no link" || bad "setup printed a link"
inct 'test -s /root/vpn-links.txt && grep -c "^vless://" /root/vpn-links.txt | grep -q 2' && ok "links file has 2 links" || bad "links file"
xray_access() { inct 'python3 -c "import json; print(json.load(open(\"/usr/local/etc/xray/config.json\")).get(\"log\", {}).get(\"access\", \"unset\"))"'; }
[[ "$(xray_access)" == none ]] && ok "setup: Xray access log off (L43)" || bad "setup: access log is '$(xray_access)'"

echo "xray-access-log-off.sh..."
inct 'python3 - <<PY
import json
p = "/usr/local/etc/xray/config.json"
c = json.load(open(p)); c["log"] = {"loglevel": "warning"}; json.dump(c, open(p, "w"), indent=2)
PY
systemctl restart xray'
send alog server/xray-access-log-off.sh
if [[ "$(cat "$tmp/alog.rc")" -eq 0 ]] && has alog 'switched off' && [[ "$(xray_access)" == none ]] && inct 'systemctl is-active xray >/dev/null'; then
  ok "access log switched off on a v1.4 config, Xray running"
else bad "xray-access-log-off"; tail -n 15 "$tmp/alog.out"; fi
send alog2 server/xray-access-log-off.sh
[[ "$(cat "$tmp/alog2.rc")" -eq 0 ]] && has alog2 'already off' && ok "access-log fix: second run changes nothing" || bad "second run"

echo "rotate-keys.sh..."
send rotate server/rotate-keys.sh
[[ "$(cat "$tmp/rotate.rc")" -eq 0 ]] && ! has rotate 'vless://' && ok "rotation completes, prints no link" || { bad "rotate-keys"; tail -n 15 "$tmp/rotate.out"; }

echo "mac/load-test.sh (router container with the kit's sing-box -> this Xray server -> Cloudflare)..."
if ! ls "$root"/.private/work/downloads/router-kit/apk-*/sing-box-*.apk >/dev/null 2>&1; then
  echo "     (skipped: no offline kit; run bash tools/fetch-router-kit.sh)"
else
  srv_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$cid")
  # A download source answering HTTP 429 (rate limit) is the environment, not the client under test: such a run counts
  # when the tunnel came up and 429 is the only failure.
  only429() { grep -q 'HTTP 429' "$1" && ! grep -E 'FAILED \(HTTP|download HTTP' "$1" | grep -qv 'HTTP 429'; }
  # the Mac scripts' required parameters, given once through VPN_<FLAG> variables (lib/params.sh); no terminal
  touch "$tmp/key"
  export P_NONINTERACTIVE=1 VPN_KEY="$tmp/key" VPN_KNOWN_HOSTS="$tmp/kh" VPN_LOG_DIR="$tmp/loadlogs"
  VPN_XRAY=$(find "$root/.private/work/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1); export VPN_XRAY
  VPN_SING_BOX=$(ls "$root"/.private/work/downloads/router-kit/podkop-engine/podkop-engine_*_aarch64_cortex-a53.apk 2>/dev/null | tail -n 1 || true); export VPN_SING_BOX
  mkdir -p "$tmp/sshstub"
  # ssh stub: run the last argument (the remote command) inside the server container
  printf '#!/bin/sh\nfor a; do last="$a"; done\nexec docker exec -i %s sh -c "$last"\n' "$cid" > "$tmp/sshstub/ssh"
  chmod +x "$tmp/sshstub/ssh"
  lrc=0
  PATH="$tmp/sshstub:$PATH" bash "$root/mac/load-test.sh" T "$srv_ip" --bytes 3M --chunk 1M --streams 2 --direct \
    > "$tmp/load.out" 2>&1 || lrc=$?
  if [[ "$lrc" -eq 0 ]] && grep -q '^Status: PASS: 3M through the VPN' "$tmp/load.out" && grep -q 'received 3,000,000 bytes (asked 3,000,000)' "$tmp/load.out"; then
    ok "load test (xray client): 3 MB through the server, all data arrived"
  else bad "load test (exit $lrc)"; tail -n 20 "$tmp/load.out"; fi
  llog=$(find "$tmp/loadlogs" -name 'EVIDENCE-load-T-*.txt' | sort | tail -n 1)
  # v1.1 printed the result lines on screen only: they must be in the log too
  [[ -n "$llog" ]] && grep -q 'received 3,000,000 bytes' "$llog" && grep -q 'Mbit/s overall' "$llog" \
    && ok "load test: speed results in the log" || bad "load test: speed results missing from the log"
  # progress: one timestamped line per finished request, with the running total
  grep -qE '^   [0-9]{2}:[0-9]{2}:[0-9]{2}  request 3/3 .* total 3\.0 MB' "$tmp/load.out" && grep -qE 'request 1/3' "$llog" \
    && ok "load test: progress lines with time and running total" || { bad "load test: no progress lines"; grep -n 'request' "$tmp/load.out" | head -3; }
  # server snapshot at start and end, and the difference (memory, Xray, disk)
  grep -qE '^   server at start: memory [0-9]+ MB available of [0-9]+ MB, Xray [0-9]+ MB, restarts [0-9]+; disk [0-9]+ MB used, [0-9]+ MB free' "$llog" \
    && grep -qE '^   server at end:   memory' "$llog" \
    && grep -qE '^Change on the server: memory available [+-][0-9]+ MB, Xray [+-][0-9]+ MB, restarts [+-][0-9]+, disk used [+-][0-9]+ MB' "$llog" \
    && ok "load test: server snapshots and their difference" || { bad "load test: server snapshots"; grep -n 'server at\|Change on' "$llog" | head -4; }
  grep -q 'without the VPN (comparison)' "$tmp/load.out" && ok "load test: comparison without the VPN ran" || bad "load test: no comparison"
  ! grep -rq 'vless://' "$tmp/load.out" "$tmp/loadlogs" && ok "load test: no link in its output or log" || bad "load test leaked a link"
  [[ -z "$(docker ps -aq --filter label=vpn-ninja-test=1 --filter ancestor=openwrt/rootfs:aarch64_generic-25.12.6)" ]] \
    && ok "load test: router container removed" || bad "load test left its container"
  # sing-box 1.13.21 (OpenWrt 25.12.6) cannot pass Reality on Xray 26.9.8+ (L50): expect the failure, so a fix shows up
  sb13=$(find "$root/.private/work/downloads/router-kit" -name 'sing-box-1.13*.apk' 2>/dev/null | sort | tail -n 1)
  if [[ -n "$sb13" ]]; then
    lrc=0; PATH="$tmp/sshstub:$PATH" bash "$root/mac/load-test.sh" T "$srv_ip" --bytes 1M --chunk 1M --client sing-box --sing-box "$sb13" > "$tmp/load-sb.out" 2>&1 || lrc=$?
    [[ "$lrc" -eq 3 ]] && grep -q 'reality verification failed' "$tmp/load-sb.out" && ok "load test: OpenWrt's sing-box 1.13 fails Reality as known (L50)" \
      || { bad "load test: sing-box 1.13 result changed (exit $lrc): re-check L50"; tail -n 5 "$tmp/load-sb.out"; }
  fi
  # the kit's default sing-box (podkop-engine) must pass
  lrc=0; PATH="$tmp/sshstub:$PATH" bash "$root/mac/load-test.sh" T "$srv_ip" --bytes 2M --chunk 1M --client sing-box > "$tmp/load-kit.out" 2>&1 || lrc=$?
  { [[ "$lrc" -eq 0 ]] || { [[ "$lrc" -eq 1 ]] && only429 "$tmp/load-kit.out"; }; } && ok "load test: the kit's sing-box ($(grep -o 'sing-box version [^ ]*' "$tmp/load-kit.out" | head -n 1)) passes" \
    || { bad "load test: the kit's sing-box (exit $lrc)"; grep -E 'FAILED|version|Status' "$tmp/load-kit.out" | head -6; }
  sb14=$(ls "$root"/.private/work/downloads/sing-box-1.14.*/sing-box-*-linux-arm64-musl.tar.gz 2>/dev/null | tail -n 1 || true)
  if [[ -n "$sb14" ]]; then
    lrc=0; PATH="$tmp/sshstub:$PATH" bash "$root/mac/load-test.sh" T "$srv_ip" --bytes 2M --chunk 1M --client sing-box --sing-box "$sb14" > "$tmp/load-sb14.out" 2>&1 || lrc=$?
    { [[ "$lrc" -eq 0 ]] || { [[ "$lrc" -eq 1 ]] && only429 "$tmp/load-sb14.out"; }; } && ok "load test: upstream $(basename "$sb14" .tar.gz) passes$(only429 "$tmp/load-sb14.out" && echo ' (tunnel up; source rate-limited)')" || { bad "load test: upstream sing-box (exit $lrc)"; grep -E 'FAILED|Status' "$tmp/load-sb14.out" | head -6; }
  fi
  pe=$(ls "$root"/.private/work/downloads/router-kit/podkop-engine/podkop-engine_*_aarch64_cortex-a53.apk 2>/dev/null | tail -n 1 || true)
  if [[ -n "$pe" ]]; then   # the build Podkop recommends; it must pass where OpenWrt's sing-box fails (L50)
    lrc=0; PATH="$tmp/sshstub:$PATH" bash "$root/mac/load-test.sh" T "$srv_ip" --bytes 2M --chunk 1M --client sing-box --sing-box "$pe" > "$tmp/load-pe.out" 2>&1 || lrc=$?
    { [[ "$lrc" -eq 0 ]] || { [[ "$lrc" -eq 1 ]] && only429 "$tmp/load-pe.out"; }; } && grep -q 'sing-box version 1.14.6-pdk' "$tmp/load-pe.out" && ok "load test: podkop-engine $(basename "$pe" | cut -d_ -f2) passes" \
      || { bad "load test: podkop-engine (exit $lrc)"; grep -E 'FAILED|Status' "$tmp/load-pe.out" | head -6; }
  fi
  if [[ -n "$pe" ]]; then   # vless links -> a proxy-mode config.json (keeps XHTTP; tun mode is test-vless-to-singbox.sh's), then each outbound tested
    lrc=0; docker exec "$cid" grep '^vless://' /root/vpn-links.txt | bash "$root/mac/vless-to-singbox.sh" --mode proxy - > "$tmp/sb-T.json" 2> "$tmp/sbc.err" || lrc=$?
    if [[ "$lrc" -eq 0 ]] && grep -qE 'converted [0-9]+ link\(s\), mode proxy, checked with .*: OK' "$tmp/sbc.err" \
       && python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); t=sorted(o["tag"] for o in c["outbounds"]); assert t == ["auto", "direct", "vision", "xhttp"], t' "$tmp/sb-T.json"; then
      ok "vless-to-singbox --mode proxy: two links -> config with vision, xhttp, auto and direct"
    else bad "vless-to-singbox (exit $lrc)"; tail -n 5 "$tmp/sbc.err"; fi
    ! grep -q 'vless://' "$tmp/sbc.err" && ok "vless-to-singbox: no link in its messages" || bad "vless-to-singbox printed a link"
    lrc=0; bash "$root/mac/vless-to-singbox.sh" --mode proxy 'vless://not-a-link' > /dev/null 2> "$tmp/sbc-bad.err" || lrc=$?
    [[ "$lrc" -eq 2 ]] && grep -q 'cannot be used' "$tmp/sbc-bad.err" && ok "vless-to-singbox: a broken link is refused (exit 2)" || bad "vless-to-singbox: broken link (exit $lrc)"
    lrc=0; bash "$root/mac/test-singbox-config.sh" "$tmp/sb-T.json" --server "$srv_ip" > "$tmp/sbt.out" 2>&1 || lrc=$?
    if grep -qE '(PASS  vision \(port 443\)|FAIL  vision \(port 443\): download HTTP 429)' "$tmp/sbt.out" \
       && grep -qE '(PASS  xhttp \(port 8443\)|FAIL  xhttp \(port 8443\): download HTTP 429)' "$tmp/sbt.out" && ! grep -q 'no connection' "$tmp/sbt.out"; then
      ok "test-singbox-config: Vision (443) and XHTTP (8443) each carry traffic"
    else bad "test-singbox-config (exit $lrc)"; tail -n 6 "$tmp/sbt.out"; fi
    ! grep -rq 'vless://' "$tmp/sbt.out" "$tmp/loadlogs" && ok "test-singbox-config: no link printed or logged" || bad "test-singbox-config leaked a link"
  fi
  # a site that refuses (here: a Cloudflare size it does not serve) must stop the run early, not try every request
  lrc=0; PATH="$tmp/sshstub:$PATH" bash "$root/mac/load-test.sh" T "$srv_ip" --bytes 20M --chunk 1M \
    --url 'https://speed.cloudflare.com/__down?bytes=150000000&x={bytes}' --max-failures 2 > "$tmp/load-stop.out" 2>&1 || lrc=$?
  if [[ "$lrc" -eq 1 ]] && grep -q 'stopped after 2 failed requests in a row' "$tmp/load-stop.out" && ! grep -q 'request 20/20' "$tmp/load-stop.out"; then
    ok "load test: stops after repeated failures, with the reason"
  else bad "load test: no early stop (exit $lrc)"; tail -n 6 "$tmp/load-stop.out"; fi
  # default sources are whole files fetched in ranges: exactly --bytes arrives even when it is not a multiple of a file
  grep -q 'HTTP 206\|request 3/3  OK' "$tmp/load.out" && ok "load test: default mirrors served (range requests)" || bad "load test: default mirrors"
  lrc=0; bash "$root/mac/load-test.sh" T "$srv_ip" --url 'https://speed.cloudflare.com/__down?bytes={bytes}' --chunk 150M > "$tmp/load-bad.out" 2>&1 || lrc=$?
  [[ "$lrc" -eq 2 ]] && ok "load test: a chunk over 99M is rejected" || bad "load test: bad chunk accepted (exit $lrc)"
fi

echo "health-check.sh..."
# The updater's log as on server A: an install run, then a download-only run that ends at "Initial whitelist".
inct 'mkdir -p /var/log/unattended-upgrades; printf "%s\n" \
  "2026-12-02 06:31:10,100 INFO Initial whitelist (not strict): " \
  "2026-12-02 06:31:15,200 INFO No packages found that can be upgraded unattended and no pending auto-removals" \
  "2026-12-02 07:47:56,990 INFO Initial whitelist (not strict): " > /var/log/unattended-upgrades/unattended-upgrades.log'
send health server/health-check.sh
has health '^Last install run: 2026-12-02 06:31:15 No packages found' && ok "health shows the last install run, not the download-only run" \
  || { bad "last install run"; grep -n 'unattended\|install run' "$tmp/health.out" | head -5; }
has health '^Next install run: ' && ok "health shows the next install run" || bad "next install run"
has health '^Pending \(full upgrade\): [0-9]+ packages, [0-9]+ from security' && ok "health counts pending with a full upgrade (new kernels included)" || bad "pending line"
# A clean server gives zero warnings, and that must still exit 0 (v1.3 exited 1: grep -c of no lines; server C).
# Stubs make the container clean: its clock cannot sync and it has pending updates.
inct 'printf "#!/bin/sh\necho yes\n" > /usr/local/sbin/timedatectl; printf "#!/bin/sh\nexit 0\n" > /usr/local/sbin/apt-get; chmod +x /usr/local/sbin/timedatectl /usr/local/sbin/apt-get'
send health-clean server/health-check.sh --no-network
inct 'rm -f /usr/local/sbin/timedatectl /usr/local/sbin/apt-get'
if [[ "$(cat "$tmp/health-clean.rc")" -eq 0 ]] && has health-clean '^Status: +OK \(read-only report; 0 warning'; then ok "health: zero warnings exits 0"
else bad "health with zero warnings: exit $(cat "$tmp/health-clean.rc")"; grep '^WARNING' "$tmp/health-clean.out" | head -5 || true; fi   # no warnings is a normal case here
has health '^Package lists: newest repository index from ' && ok "health names the package-list date for what it is" || bad "package-list label"
# Stale package lists (as on a fresh image, server C 2026-12-02): the pending count cannot be trusted.
inct 'find /var/lib/apt/lists -maxdepth 1 -name "*Release" -exec touch -d "10 days ago" {} +'
send health-stale server/health-check.sh --no-network
has health-stale '^WARNING: package lists are 10 days old' && ok "health warns on stale package lists" \
  || { bad "stale package lists not flagged"; grep -n 'Package lists\|package lists' "$tmp/health-stale.out"; }
inct 'apt-get update -qq >/dev/null 2>&1' || true   # fresh lists again for the steps after this
if [[ "$(cat "$tmp/health.rc")" -eq 0 ]] && has health '^Status: +OK' && has health 'Security: SSH' && has health 'Traffic per day'; then ok "health report complete"
else bad "health report"; tail -n 20 "$tmp/health.out"; fi
grep -h '^WARNING' "$tmp/health.out" | sort -u | sed 's/^/     (container) /' || true

echo "journal-report.sh..."
inct 'for i in $(seq 1 300); do echo "noise line $i"; done | systemd-cat -t vpnninja-noise; journalctl --rotate >/dev/null 2>&1; sleep 1' || true
# Kernel lines shaped like firewall drops, and an unreadable leftover file (as found on server A).
inct 'for i in $(seq 1 40); do echo "<4>[UFW BLOCK] IN=eth0 OUT= SRC=198.51.100.$i DST=192.0.2.1 LEN=40 PROTO=TCP SPT=$((40000 + i)) DPT=23" > /dev/kmsg; done; d=$(ls -d /var/log/journal/*/ | head -n 1); printf "junk" > "${d}system@leftover-test.journal"; sleep 1' || true
files_before=$(inct 'find /var/log/journal /run/log/journal -name "*.journal" 2>/dev/null | wc -l')
send journal server/journal-report.sh --top 5
if [[ "$(cat "$tmp/journal.rc")" -eq 0 ]] && has journal '^Status: +OK' && has journal '^---- Per day' \
   && has journal '^---- Journal files' && has journal 'Head: [0-9]{4}-'; then ok "journal report complete"
else bad "journal report"; tail -n 20 "$tmp/journal.out"; fi
awk '/^---- Top sources/{f=1; next} /^----/{f=0} f' "$tmp/journal.out" | grep -q 'vpnninja-noise' && ok "noisy source in the top list" \
  || { bad "noisy source missing"; grep -n -A8 'Top sources' "$tmp/journal.out" | head -12; }
has journal '\[UFW BLOCK\] IN=eth# OUT= SRC=#' && ok "message kinds group the firewall lines" \
  || { bad "message kinds"; grep -n -A6 'Message kinds' "$tmp/journal.out" | head -10; }
grep 'system@leftover-test.journal' "$tmp/journal.out" | grep -q 'Head: unknown' && ! has journal 'Head: \|' \
  && ok "unreadable journal file shown as unknown" || { bad "unreadable file line"; grep -n 'leftover\|Head: |' "$tmp/journal.out"; }
files_after=$(inct 'find /var/log/journal /run/log/journal -name "*.journal" 2>/dev/null | wc -l')
[[ "$files_after" -ge "$files_before" ]] && ok "journal report deleted nothing ($files_before -> $files_after files)" || bad "journal files removed"
! has journal '^---- Sieved timeline' && ok "no sieve view unless asked" || bad "sieve view shown without --sieve"
inct 'for i in $(seq 1 30); do echo "burst line $i"; done | systemd-cat -t vpnninja-sieve; echo "single other event" | systemd-cat -t vpnninja-sieve; sleep 1' || true
send sieve server/journal-report.sh --sieve 1h --source vpnninja-sieve
if [[ "$(cat "$tmp/sieve.rc")" -eq 0 ]] && has sieve '^---- Sieved timeline \(window 1h' \
   && has sieve '^ +30  [0-9:]+-[0-9:]+  vpnninja-sieve: burst line #$' && has sieve '^ +1  [0-9:]+-[0-9:]+  vpnninja-sieve: single other event$'; then
  ok "sieve: 30 similar lines folded into one line with their count, the odd one kept"
else bad "sieve view"; grep -n -A6 'Sieved timeline' "$tmp/sieve.out" | head -12; fi
awk '/^---- Sieved timeline/{f=1; next} /^----/{f=0} f' "$tmp/sieve.out" | grep -v 'vpnninja-sieve' | grep -qE '^ +[0-9]+  ' \
  && bad "sieve: --source let other sources through" || ok "sieve: --source shows only that source"
send sieve-max server/journal-report.sh --sieve 1h --max-lines 1
has sieve-max 'more lines not shown' && ok "sieve: --max-lines cuts and says so" || bad "sieve: no cut notice"
send sieve-bad server/journal-report.sh --sieve 5x
[[ "$(cat "$tmp/sieve-bad.rc")" -eq 2 ]] && ok "sieve: a bad window is rejected" || bad "bad window accepted"
send journal-bad server/journal-report.sh --top abc
[[ "$(cat "$tmp/journal-bad.rc")" -eq 2 ]] && ok "journal report rejects a bad --top" || bad "bad --top accepted"

[[ "$keep" -eq 1 ]] && echo "Container kept: $cid (remove with: docker rm -f $cid)"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
