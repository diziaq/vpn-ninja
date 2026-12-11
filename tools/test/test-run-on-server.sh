#!/usr/bin/env bash
# Test for mac/run-on-server.sh: stubs ssh on PATH, needs no network or credentials, writes only
# under a temporary directory. Cases: upload then run with quoted options, remote exit code passed
# through, upload failure reported, wrong script path and bad address rejected.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
runner="$root/mac/run-on-server.sh"
tmp=$(mktemp -d) || { echo "error: mktemp failed" >&2; exit 2; }
export VPN_SSH_SESSION_DIR="$tmp/sess"   # the session connection folder (lib-ssh-session.sh), not the real /tmp
trap 'rm -rf -- "$tmp"' EXIT
touch "$tmp/key"   # stand-in key file
fails=0

make_ssh() {   # $1 = exit code of the upload call, $2 = exit code of the run call
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/ssh" <<EOF
#!/bin/sh
printf '%s\n' "ssh \$*" >> "$tmp/calls"
case "\$*" in
  *" -tt "*) echo "remote output"; exit $2 ;;
  *params.sh*) cat > "$tmp/uploaded-lib"; exit $1 ;;
  *) cat > "$tmp/uploaded"; exit $1 ;;
esac
EOF
  chmod +x "$tmp/bin/ssh"
  : > "$tmp/calls"; rm -f "$tmp/uploaded" "$tmp/uploaded-lib"
}
run() {   # $1 = expected exit code, rest = runner arguments; sets $rc and $logf
  local want="$1"; shift
  rc=0
  PATH="$tmp/bin:$PATH" P_NONINTERACTIVE=1 bash "$runner" --key "$tmp/key" --known-hosts "$tmp/kh" --log-dir "$tmp/logs" "$@" > "$tmp/out" 2>&1 || rc=$?
  # shellcheck disable=SC2034  # read by the check expressions below
  logf=$(find "$tmp/logs" -name 'EVIDENCE-run-*.txt' 2>/dev/null | sort | tail -n 1)
  [[ "$rc" -eq "$want" ]]
}
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

make_ssh 0 0
run 0 B 192.0.2.7 server/health-check.sh --expect-ports "22 443" || true
check "good run exits 0" '[[ $rc -eq 0 ]]'
check "script uploaded unchanged" 'cmp -s "$tmp/uploaded" "$root/server/health-check.sh"'
check "run call has a terminal and quoted options" 'grep -q -- "-tt root@192.0.2.7 bash /root/vpn-ninja/health-check.sh --expect-ports 22\\\\ 443" "$tmp/calls"'
check "the --key file is used" 'grep -q -- "-i $tmp/key " "$tmp/calls"'
check "lib/params.sh uploaded next to the script" 'cmp -s "$tmp/uploaded-lib" "$root/lib/params.sh"'
check "parameter summary in the log" 'grep -q "^Parameters: --name=B --ip=192.0.2.7 --key=$tmp/key" "$logf"'
check "log written with remote output and exit code" 'grep -q "remote output" "$logf" && grep -q "Remote exit code: 0" "$logf"'

make_ssh 0 7
run 7 B 192.0.2.7 server/health-check.sh || true
check "remote exit code passed through" '[[ $rc -eq 7 ]]'

make_ssh 255 0
run 4 B 192.0.2.7 server/health-check.sh || true
check "upload failure reported (exit 4), script not run" '[[ $rc -eq 4 ]] && ! grep -q -- "-tt" "$tmp/calls"'

run 2 B 192.0.2.7 /etc/passwd || true
check "non-repository script rejected" '[[ $rc -eq 2 ]]'
run 2 B not-an-ip server/health-check.sh || true
check "bad address rejected" '[[ $rc -eq 2 ]]'
run 2 'bad name' 192.0.2.7 server/health-check.sh || true
check "bad name rejected" '[[ $rc -eq 2 ]]'

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
