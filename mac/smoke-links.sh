#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329  # parameters are set by p_def/p_complete (lib/params.sh), link fields by links_parse; trap handlers
# smoke-links.sh v1.2 - a quick check (under 2 minutes in every case) of every vless:// link of a file: is the full
# test (diagnose-links.sh) worth running from this network?
#
# Per link: TCP connect to the port (1 try, 5 s); one tunnel with Xray, fingerprint firefox (the one the router uses),
# exit address and a 1 MB download, 20 s for the whole tunnel; for a Vision link also sing-box (same limits).
# Every step has a hard time limit, so a server that takes connections and never answers cannot stretch the run; a
# watchdog ends the run at --budget seconds whatever happens (the log is still written, marked INCOMPLETE).
# Ends with exactly one verdict line:
#   SMOKE: GO - at least one link carries traffic; run the full test (step 1).
#   SMOKE: PARTIAL - <which link/client failed>; run the full test, it tells why.
#   SMOKE: STOP - no link carries traffic; send the evidence file now, do not run the full test.
# Writes one log without secrets: --log-dir/EVIDENCE-smoke-<time>.txt (Status PASS for GO, PARTIAL, FAIL for STOP).
# Client programs: as diagnose-links.sh (--bin-dir with release archives and SHA256SUMS, or v2rayN's bin folder).
# Works with the bash macOS ships (3.2) and built-in tools (curl, nc, unzip, tar, perl).
# Usage:  bash mac/smoke-links.sh [--links] links.txt --bin-dir DIR --log-dir DIR [--probe-url URL] [--budget 110]
# v1.2: a TLS link is tested with its own fingerprint (what the router uses), a Reality link with firefox as before.
# v1.1: also links with plain TLS (security=tls, e.g. behind a web host's HTTPS), 2026-12-10.
# Exit: 0 GO, 1 PARTIAL, 4 STOP, 2 wrong usage, 3 programs missing, 143 stopped by the watchdog or a signal.
set -u

SCRIPT_VERSION="1.2"
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-links.sh
. "$root/mac/lib-links.sh"
p_def input     --links     pos1 file   -   "file with vless:// links, one per line (empty lines and # lines skipped)"
p_def bin_dir   --bin-dir   req  dir    -   "folder with the client programs: release archives with SHA256SUMS, or v2rayN's bin folder"
p_def out_dir   --log-dir   req  logdir -   "folder for this run's log"
p_def probe_url --probe-url opt  url    https://proof.ovh.net/files/1Gb.dat "download source: a large file (the first 1 MB is asked), or a URL with {bytes}"
p_def budget    --budget    opt  int:30-115 110 "seconds after which the run is ended whatever happens"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
TUNNEL_CAP=20; TCP_CAP=5; FP=firefox; BYTES=1000000
t_start=$(date +%s); deadline=$((t_start + budget - 5))   # 5 s kept for the verdict and the log

stamp=$(date +%Y%m%d-%H%M%S)
started="$(date '+%Y-%m-%d %H:%M:%S %z')"
log="$out_dir/EVIDENCE-smoke-$stamp.txt"
work=$(mktemp -d /tmp/smoke.XXXXXX) || exit 3
chmod 700 "$work"
pid=""; dog=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; [ -n "$dog" ] && kill "$dog" 2>/dev/null; rm -rf "$work"; }
finish() {   # $1 status
  { echo "==== EVIDENCE ===="; echo "Script:     mac/smoke-links.sh v$SCRIPT_VERSION"; echo "Run ID:     smoke-$stamp"
    echo "Machine:    $(links_machine) (hash of the computer name)"
    echo "Started:    $started"; echo "Ended:      $(date '+%Y-%m-%d %H:%M:%S %z') ($(( $(date +%s) - t_start )) s)"; echo "Status:     $1"; echo
    cat "$log.tmp" 2>/dev/null; echo "==== END ===="; } > "$log"
  rm -f "$log.tmp"
  echo "LOG: $log"
}
trap cleanup EXIT
verdict() {   # [NOTE] -> sets verdict, status, rc from carried and failed (NOTE: why the run ended early)
  local f="${failed#; }${1:+${failed:+; }$1}"
  if [ "$carried" -gt 0 ] && [ -z "$f" ]; then verdict="SMOKE: GO - at least one link carries traffic; run the full test (step 1)."; status=PASS; rc=0
  elif [ "$carried" -gt 0 ]; then verdict="SMOKE: PARTIAL - failed: $f; run the full test, it tells why."; status=PARTIAL; rc=1
  else verdict="SMOKE: STOP - no link carries traffic; send the evidence file now, do not run the full test."; status=FAIL; rc=4; fi
}
ended() {   # SIGNAL-NOTE - the verdict from what was found so far, the log marked INCOMPLETE
  cleanup; verdict "$1"; say ""; say "$verdict"; finish "INCOMPLETE ($1; ${verdict%% -*})"
}
n=0; carried=0; failed=""
trap 'ended "interrupted"; trap - INT EXIT; kill -INT $$' INT
trap 'ended "run ended early: time limit, closed window or kill"; trap - TERM HUP EXIT; exit 143' TERM HUP
say() { echo "$*" | tee -a "$log.tmp"; }
: > "$log.tmp"
perl -e 'sleep shift; kill "TERM", shift' "$budget" $$ & dog=$!   # the hard limit for the whole run (one process)

links_clients "$bin_dir" "xray sing-box" "$work" || exit 3
xray="$LINKS_XRAY"; singbox="$LINKS_SINGBOX"

left() { local r=$(( $1 - $(date +%s) )); [ "$r" -lt 1 ] && r=1; echo "$r"; }   # DEADLINE -> seconds left, at least 1
smoke_tunnel() {   # $1 client -> one result line; returns 0 when the tunnel carried the 1 MB download
  local port cfg end up=0 ip r note
  end=$(( $(date +%s) + TUNNEL_CAP )); [ "$end" -gt "$deadline" ] && end=$deadline
  port=$(links_free_port 21200); cfg="$work/c.json"
  fp="$FP"; [ "$lsec" = tls ] && fp="${lfp:-chrome}"   # a TLS front: the link's own fingerprint, as the router keeps it (podkop-set.sh v1.1)
  ( umask 077; if [ "$1" = xray ]; then links_xray_config "$port" "$fp"; else links_singbox_config "$port" "$fp"; fi > "$cfg" )
  if [ "$1" = xray ]; then "$xray" run -c "$cfg" > "$work/client.log" 2>&1 & else "$singbox" run -c "$cfg" > "$work/client.log" 2>&1 & fi
  pid=$!
  while [ "$(date +%s)" -lt "$end" ]; do
    if curl -s -o /dev/null --max-time "$(left "$end")" -x "socks5h://127.0.0.1:$port" https://www.gstatic.com/generate_204; then up=1; break; fi
    sleep 1
  done
  rm -f "$cfg"
  if [ "$up" -ne 1 ]; then
    r=$(links_client_reason "$work/client.log"); kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; pid=""
    say "     FAIL  $1 fp=${fp:-$FP}: no tunnel within ${TUNNEL_CAP} s${r:+ ($r)}"; return 1
  fi
  ip=$(curl -s --max-time "$(left "$end")" -x "socks5h://127.0.0.1:$port" https://api.ipify.org 2>/dev/null) || ip=""
  note=""; [ -n "$ip" ] && [ "$ip" = "$lhostaddr" ] && note=" (= server)"
  # shellcheck disable=SC2046  # the range option is two words or none
  r=$(curl -s $(links_dl_range "$BYTES" "$probe_url") --max-time "$(left "$end")" -o /dev/null -w '%{http_code} %{size_download} %{speed_download}' \
      -x "socks5h://127.0.0.1:$port" "$(links_dl_url "$BYTES" "$probe_url")" 2>/dev/null) || true
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; pid=""
  # shellcheck disable=SC2086  # split curl's three fields on purpose
  set -- "$1" ${r:-000 0 0}
  if { [ "$2" = 200 ] || [ "$2" = 206 ]; } && [ "${3%.*}" -eq "$BYTES" ]; then
    say "$(printf '     OK    %s fp=%s: exit %s%s, 1 MB at %.1f Mbit/s' "$1" "${fp:-$FP}" "${ip:-?}" "$note" "$(echo "${4%.*} * 8 / 1000000" | bc -l)")"
    return 0
  fi
  say "     FAIL  $1 fp=${fp:-$FP}: tunnel up (exit ${ip:-?}$note) but the 1 MB download stopped at ${3%.*} bytes (HTTP $2) within ${TUNNEL_CAP} s"
  return 1
}

say "$P_SUMMARY"
say "smoke-links.sh v$SCRIPT_VERSION  macOS $(sw_vers -productVersion 2>/dev/null) $(uname -m); clients: $("$xray" version | head -n 1 | cut -d' ' -f1-2), $("$singbox" version | head -n 1)"
say "limits: TCP ${TCP_CAP} s, ${TUNNEL_CAP} s per tunnel, the whole run ${budget} s"
while IFS= read -r line || [ -n "$line" ]; do
  line=$(links_trim "$line")
  [ -n "$line" ] || continue
  case "$line" in '#'*) continue ;; esac
  n=$((n + 1))
  if ! links_parse "$line" || ! links_supported; then say ""; say "== link $n: not a vless:// Reality or TLS link, skipped"; failed="$failed; link $n (not a Reality or TLS link)"; continue; fi
  say ""; say "== link $n: ${lname:-unnamed}"; say "   $(links_describe)"; say "   $(links_secrets)"
  if [ $(( deadline - $(date +%s) )) -lt 10 ]; then say "   not tested: the time limit is reached"; failed="$failed; link $n ${lname:-unnamed} (not tested: time limit)"; continue; fi
  if links_limited $((TCP_CAP + 1)) nc -z -G "$TCP_CAP" "$lhostaddr" "$lport" 2>/dev/null; then say "   TCP: connected"
  else say "   TCP: no connection within ${TCP_CAP} s (address or port blocked from this network, or the server is down)"
    failed="$failed; link $n ${lname:-unnamed} (no TCP)"; continue; fi
  cl="xray"; links_is_vision && cl="xray sing-box"
  for c in $cl; do
    if [ $(( deadline - $(date +%s) )) -lt 5 ]; then say "     skip  $c: the time limit is reached"; failed="$failed; link $n ${lname:-unnamed} $c (not tested: time limit)"; continue; fi
    if smoke_tunnel "$c"; then carried=$((carried + 1)); else failed="$failed; link $n ${lname:-unnamed} $c"; fi
  done
done < "$input"

say ""
[ "$n" -gt 0 ] || failed="no link in $(basename "$input")"
verdict
say "time: $(( $(date +%s) - t_start )) s"
say "$verdict"
kill "$dog" 2>/dev/null; dog=""
finish "$status (${verdict%% -*}: ${verdict#* - })"
exit "$rc"
