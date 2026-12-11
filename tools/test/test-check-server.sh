#!/usr/bin/env bash
# Test for mac/check-server.sh: stubs route, nc and ssh on PATH, needs no network or credentials,
# writes only under a temporary directory. Cases: tunnel route warns, good run, SSH failure, bad IP.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
script="$root/mac/check-server.sh"
tmp=$(mktemp -d) || { echo "error: mktemp failed" >&2; exit 2; }
export VPN_SSH_SESSION_DIR="$tmp/sess"   # the session connection folder (lib-ssh-session.sh), not the real /tmp
touch "$tmp/key"   # a stand-in key file: --key must name an existing file
trap 'rm -rf -- "$tmp"' EXIT
fails=0

make_stubs() {   # $1 = route interface, $2 = ssh exit code, $3 = optional file with the health report to print
  mkdir -p "$tmp/bin"
  # shellcheck disable=SC2016  # $3 must stay literal: the stub expands it when it runs
  printf '#!/bin/sh\necho "   route to: $3"\necho "interface: %s"\n' "$1" > "$tmp/bin/route"
  printf '#!/bin/sh\necho "nc $*" >> "%s/calls"\nexit 0\n' "$tmp" > "$tmp/bin/nc"
  if [[ -n "${3:-}" ]]; then
    printf '#!/bin/sh\necho "ssh $*" >> "%s/calls"\ncat > /dev/null\ncat "%s"\nexit %s\n' "$tmp" "$3" "$2" > "$tmp/bin/ssh"
  else
    printf '#!/bin/sh\necho "ssh $*" >> "%s/calls"\ncat > /dev/null\necho "==== EVIDENCE ==== (stub)"\nexit %s\n' "$tmp" "$2" > "$tmp/bin/ssh"
  fi
  chmod +x "$tmp/bin/"*
  : > "$tmp/calls"
}

run_case() {   # $1 = label, $2 = expected exit, $3 = expected status prefix, rest = args
  local label="$1" want_rc="$2" want_status="$3" rc=0 logf
  shift 3
  rm -rf -- "$tmp/logs"
  PATH="$tmp/bin:$PATH" P_NONINTERACTIVE=1 bash "$script" --key "$tmp/key" --known-hosts "$tmp/kh" --log-dir "$tmp/logs" "$@" > "$tmp/out" 2>&1 || rc=$?
  if [[ "$rc" -ne "$want_rc" ]]; then
    echo "FAIL $label: exit $rc, want $want_rc"; cat "$tmp/out"; fails=$((fails + 1)); return 0
  fi
  if [[ "$want_rc" -ne 2 ]]; then
    logf=$(find "$tmp/logs" -name 'EVIDENCE-check-*.txt' | head -n 1)
    if [[ -z "$logf" ]] || ! grep -q "^Status:     $want_status" "$logf"; then
      echo "FAIL $label: log missing or status not '$want_status'"; fails=$((fails + 1)); return 0
    fi
  fi
  echo "ok   $label"
}

make_stubs utun4 0
run_case "route through tunnel only warns" 0 "OK: ports open 3/3, route via tunnel utun4" t 192.0.2.10

make_stubs en0 0
run_case "first-contact host key accepted" 0 "OK: ports open 3/3, health snapshot taken" t 192.0.2.10
grep -q 'StrictHostKeyChecking=accept-new' "$tmp/calls" || { echo "FAIL: ssh without accept-new"; fails=$((fails + 1)); }
grep -q -- "-i $tmp/key " "$tmp/calls" || { echo "FAIL: ssh not using the --key file"; fails=$((fails + 1)); }
grep -q "UserKnownHostsFile=$tmp/kh" "$tmp/calls" || { echo "FAIL: ssh not using the --known-hosts file"; fails=$((fails + 1)); }
logf=$(find "$tmp/logs" -name 'EVIDENCE-check-*.txt' | head -n 1)
grep -q "^Parameters: --name=t --ip=192.0.2.10 --key=$tmp/key --known-hosts=$tmp/kh --log-dir=$tmp/logs" "$logf" \
  || { echo "FAIL: no parameter summary in the log"; fails=$((fails + 1)); }

make_stubs en0 0
run_case "good run" 0 "OK: ports open 3/3" t 192.0.2.10
[[ $(grep -c '^nc' "$tmp/calls") -eq 9 ]] || { echo "FAIL good run: expected 9 nc calls"; fails=$((fails + 1)); }

# health-check.sh repeats each warning: once in its summary, once in its section. Count it once.
cat > "$tmp/report" <<'EOF'
==== EVIDENCE ====
Status:     OK (read-only report; 1 warning(s))
---- Summary ----
WARNING: Xray 1.0 installed, 1.1 released
---- Xray ----
WARNING: Xray 1.0 installed, 1.1 released
==== END ====
EOF
make_stubs en0 0 "$tmp/report"
run_case "server warning counted once" 0 "OK: ports open 3/3, health snapshot taken, server warnings: 1$" t 192.0.2.10

# A report without a status line (cut off, or another script) must not read as zero warnings.
printf '==== EVIDENCE ====\nWARNING: something\n' > "$tmp/report2"
make_stubs en0 0 "$tmp/report2"
run_case "missing server status is unknown" 0 "OK: ports open 3/3, health snapshot taken, server warnings: unknown" t 192.0.2.10

make_stubs en0 255
run_case "ssh failure is reported" 4 "PARTIAL: ports open 3/3, health check failed (exit 255)" t 192.0.2.10

make_stubs en0 0
run_case "bad address rejected" 2 "" t not-an-ip
rc=0; PATH="$tmp/bin:$PATH" P_NONINTERACTIVE=1 bash "$script" t 192.0.2.10 > "$tmp/out" 2>&1 || rc=$?
if [[ "$rc" -eq 2 ]] && grep -q 'missing required parameter(s): --key --known-hosts --log-dir' "$tmp/out"; then echo "ok   missing key, known-hosts and log-dir named (no terminal)"
else echo "FAIL missing parameters (exit $rc)"; cat "$tmp/out"; fails=$((fails + 1)); fi
make_stubs en0 0
run_case "health options after -- pass through" 0 "OK: ports open 3/3" t 192.0.2.10 -- --no-network
grep -q 'bash "$f" --no-network' "$tmp/calls" || { echo "FAIL: health option not passed through"; fails=$((fails + 1)); }

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
