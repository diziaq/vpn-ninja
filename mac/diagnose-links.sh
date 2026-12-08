#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh), link fields by links_parse
# diagnose-links.sh v1.6 - diagnose every vless:// link of a file from the network the computer is on (e.g. in Russia).
#
# For each non-empty line of the input file (lines starting with # are comments):
#   1. the link's settings, secrets masked (address, port, type, camouflage name, fingerprint);
#   2. TCP: can the port be reached (3 tries, time to connect);
#   3. TLS through the address: does the server pass a plain TLS visit on to its camouflage site (certificate checked
#      against the camouflage name), and does a download stall near 16 KB (the "freeze" of Russian filtering);
#   4. the tunnel, for each client and fingerprint: Xray (Vision and XHTTP links) and sing-box (Vision links only;
#      the engine the router runs): connection, exit address, download of --bytes with time and speed, and with
#      --services the service list through the tunnel (groups X controls, A blocked in Russia, C foreign services that
#      refuse Russian addresses, B Russian services, informational).
# Ends with a summary per link and one criterion line per client for Vision links. Writes one log without secrets to
# --log-dir as EVIDENCE-<--name>-<time>.txt (also on Ctrl+C, marked INCOMPLETE).
# Client programs come from --bin-dir, either release archives (Xray-macos-arm64-v8a.zip or Xray-macos-64.zip,
# sing-box-<v>-darwin-arm64.tar.gz or -darwin-amd64.tar.gz, checked against the folder's SHA256SUMS; the archive for
# this Mac's processor is picked), or the programs v2rayN ships: --bin-dir "$HOME/Library/Application Support/v2rayN/bin"
# (xray/xray, sing_box/sing-box; copied, never changed). sing-box older than 1.14.5 cannot pass our servers' Reality
# (L50): its lines then fail by design.
#
# Works with the bash macOS ships (3.2) and built-in tools (curl, nc, openssl, unzip, tar, perl); no Docker.
# Time: about 10 seconds per working tunnel test (plus about 70 s with --services: the series takes 50 s), up to about
# 3 minutes for a test that fails (timeouts); with 2 links and the defaults typically 2-4 minutes, with --services about 15.
# Usage:  bash mac/diagnose-links.sh [--links] links.txt --bin-dir DIR --log-dir DIR [--fingerprints "chrome firefox safari"]
#                                    [--bytes 2M] [--clients "xray sing-box"] [--probe-url URL] [--services FILE] [--name NAME]
#                                    [--series 6] [--series-gap 10] [--series-url URL] [--exit-check server|off]
#         (missing required values are asked; VPN_<FLAG> variables also supply them)
# A variant (client + fingerprint) PASSES when its tunnel carries the full download. With --services the rule of the
# Windows kit (phase2b-tunnel.ps1 v1.1) applies instead: the exit address is the server, --series-url opens (HTTP 2xx
# or 3xx) in at least --series minus 1 of --series tries, the download completes (95 % or more), and at least 80 % of
# the group A services open (2xx or 3xx). Controls (X), C and B are reported, not judged.
# v1.6: the log is also written when the script ends on an unexpected error; with --services the variant rule of the Windows kit (above): series, exit address, A >= 80 %; X no longer
#       required, a service opens only with 2xx/3xx. Why: both kits must judge test 1 the same way (coordinator).
# v1.5: --services (the Windows tunnel test's service list), --name (evidence file name), --probe-url may hold {bytes}
#       (speed.cloudflare.com/__down, as the Windows kit), lines starting with #
#       skipped, machine hash and end time in the header, exit address compared with the server, Status
#       PASS|PARTIAL|FAIL, one "Criterion" line per client for Vision links; shared parts moved to mac/lib-links.sh.
#       Why: the Russian-PC kit for macOS (macos-probe/) runs the same tests as the Windows kit.
# v1.4: the fingerprints android, 360 and qq too (all of v2rayN's list; 360, qq and random failed on 2026-12-05).
# v1.3: a server that takes the connection and never answers no longer hangs the run (the certificate read had no
#       time limit; server C, 2026-12-05); such a server gets one tunnel try per client; one parameter line.
# v1.2: --bin-dir may be v2rayN's own program folder; the log is written on Ctrl+C, a closed window or kill too; runs with macOS bash 3.2.
# v1.1: parameters via lib/params.sh; --bin-dir and --log-dir required (no defaults into .private/).
# Keep links.txt private (it holds the links); the log holds none of their secrets.
# Exit: 0 every link had at least one working tunnel (with --services: a passing variant), 1 at least one link
#       had none, 2 wrong usage, 3 programs missing.
set -u

SCRIPT_VERSION="1.6"
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-links.sh
. "$root/mac/lib-links.sh"
p_def input     --links        pos1 file   -   "file with vless:// links, one per line (empty lines and # lines skipped)"
p_def bin_dir   --bin-dir      req  dir    -   "folder with the client programs: release archives with SHA256SUMS, or v2rayN's bin folder"
p_def out_dir   --log-dir      req  logdir -   "folder for this run's log"
p_def fps       --fingerprints opt  text   "chrome firefox safari" "fingerprints to try (space-separated)"
p_def bytes_arg --bytes        opt  size   2M  "download per tunnel test (K or M)"
p_def clients   --clients      opt  text   "xray sing-box" "clients to try (space-separated: xray, sing-box)"
p_def probe_url --probe-url    opt  url    https://proof.ovh.net/files/1Gb.dat "download source: a large file (a range is asked), or a URL with {bytes}"
p_def svc_file  --services     opt  file   -   "service list (lines 'GROUP URL', groups X A C B) to open through every tunnel"
p_def name      --name         opt  name   diagnose-links "evidence file name: EVIDENCE-<name>-<time>.txt"
p_def series    --series       opt  int:1-100 6 "with --services: tries of --series-url per variant"
p_def series_gap --series-gap  opt  int:0-600 10 "with --services: seconds between the tries"
p_def series_url --series-url  opt  url    https://www.instagram.com/ "with --services: a blocked site opened --series times"
p_def exit_check --exit-check  opt  "enum:server|off" server "with --services: the exit address must be the server's (off: not compared, for test servers)"
p_parse "$@"
P_SUMMARY_QUIET=1   # printed once below, into the log too
p_complete
case "$bytes_arg" in
  *K) bytes=$(( ${bytes_arg%K} * 1000 )) ;; *M) bytes=$(( ${bytes_arg%M} * 1000000 )) ;;
  *) echo "error: --bytes '$bytes_arg' is not like 500K or 2M" >&2; exit 2 ;;
esac
for f in $fps; do case "$f" in chrome|firefox|safari|ios|android|edge|360|qq|random|randomized) ;; *) echo "error: unknown fingerprint '$f'" >&2; exit 2 ;; esac; done
for c in $clients; do case "$c" in xray|sing-box) ;; *) echo "error: unknown client '$c' (xray, sing-box)" >&2; exit 2 ;; esac; done
arch=$(uname -m)
UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15'

stamp=$(date +%Y%m%d-%H%M%S)
started="$(date '+%Y-%m-%d %H:%M:%S %z')"
log="$out_dir/EVIDENCE-$name-$stamp.txt"
work=$(mktemp -d /tmp/diag.XXXXXX) || exit 3
chmod 700 "$work"
pid=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$work"; }   # work holds client configs (secrets)
finish() {   # $1 status: the evidence file from what was said so far
  { echo "==== EVIDENCE ===="; echo "Script:     mac/diagnose-links.sh v$SCRIPT_VERSION"; echo "Run ID:     $name-$stamp"
    echo "Machine:    $(links_machine) (hash of the computer name)"
    echo "Started:    $started"; echo "Ended:      $(date '+%Y-%m-%d %H:%M:%S %z')"; echo "Status:     $1"; echo
    cat "$log.tmp" 2>/dev/null; echo "==== END ===="; } > "$log"
  rm -f "$log.tmp"; finished=1
  echo "LOG: $log"
}
finished=0
trap 'cleanup; [ "$finished" = 1 ] || finish "INCOMPLETE (ended unexpectedly: see the window for the error)"' EXIT
trap 'cleanup; finish "INCOMPLETE (interrupted)"; trap - INT EXIT; kill -INT $$' INT
trap 'cleanup; finish "INCOMPLETE (stopped: terminal closed or killed)"; trap - TERM HUP EXIT; exit 143' TERM HUP
say() { echo "$*" | tee -a "$log.tmp"; }

links_clients "$bin_dir" "$clients" "$work" || exit 3
xray="$LINKS_XRAY"; singbox="$LINKS_SINGBOX"

# --- helpers ---
start_client() {   # $1 binary kind, $2 config -> sets pid
  if [ "$1" = xray ]; then "$xray" run -c "$2" > "$work/client.log" 2>&1 & else "$singbox" run -c "$2" > "$work/client.log" 2>&1 & fi
  pid=$!
}
stop_client() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; pid=""; }

services_check() {   # $1 local port -> prints group counts and failures; sets svc_a_ok, svc_a_tot (group A)
  local g u r rc code good line="" fails="" grp okn totn
  for grp in X A C B; do eval "okn_$grp=0 totn_$grp=0"; done
  while read -r g u _; do
    case "$g" in X|A|C|B) ;; *) continue ;; esac
    case "$u" in http://*|https://*) ;; *) continue ;; esac
    rc=0; r=$(curl -s -o /dev/null --connect-timeout 10 --max-time 12 -A "$UA" -w '%{http_code}' -x "socks5h://127.0.0.1:$1" "$u" 2>/dev/null) || rc=$?
    code="${r:-000}"; good=0; [ "$rc" -eq 0 ] && case "$code" in [23][0-9][0-9]) good=1 ;; esac   # as the Windows kit: 2xx or 3xx
    eval "totn_$g=\$((totn_$g + 1)); okn_$g=\$((okn_$g + good))"
    [ "$good" -eq 1 ] || fails="$fails $g:$u(HTTP $code)"
  done < <(tr -d '\r' < "$svc_file")
  for grp in X A C B; do eval "okn=\$okn_$grp totn=\$totn_$grp"; [ "$totn" -gt 0 ] && line="$line${line:+, }$grp $okn/$totn"; done
  svc_a_ok=$okn_A; svc_a_tot=$totn_A
  say "           services: ${line:-none listed}${fails:+; not opened:$fails}"
}
series_check() {   # $1 local port -> prints the series; sets series_ok (as the Windows kit: --series tries, --series-gap apart)
  local i rc r marks=""
  series_ok=0
  for i in $(seq 1 "$series"); do
    rc=0; r=$(curl -s -o /dev/null --connect-timeout 10 --max-time 20 -A "$UA" -w '%{http_code}' -x "socks5h://127.0.0.1:$1" "$series_url" 2>/dev/null) || rc=$?
    if [ "$rc" -eq 0 ] && case "$r" in [23][0-9][0-9]) true ;; *) false ;; esac; then series_ok=$((series_ok + 1)); marks="$marks $r"; else marks="$marks x$rc"; fi
    [ "$i" -lt "$series" ] && sleep "$series_gap"
  done
  say "           series to $series_url: $series_ok/$series OK [${marks# }]"
}
kit_verdict() {   # $1 client, $2 fp, $3 port, $4 exit address, $5 curl exit, $6 size, $7 speed -> the Windows kit's variant rule
  local ipok=0 dcls a80=0 iptxt="NOT the server"
  if [ "$exit_check" = off ]; then ipok=1; iptxt="not compared: --exit-check off"
  elif [ -n "$4" ] && [ "$4" = "$lhostaddr" ]; then ipok=1; iptxt="the server"; fi
  if [ "$5" -eq 0 ] && [ $(( ${6%.*} * 100 )) -ge $(( bytes * 95 )) ]; then dcls=OK; elif [ "${6%.*}" -ge 1000000 ]; then dcls=SLOW
  elif [ "${6%.*}" -gt 0 ]; then dcls=FREEZE; else dcls=FAIL; fi
  say "$(printf '           exit %s (%s), download %s: %s (%s bytes, %.1f Mbit/s)' "${4:-no answer}" "$iptxt" "$bytes_arg" "$dcls" "${6%.*}" "$(echo "${7%.*} * 8 / 1000000" | bc -l)")"
  series_check "$3"; services_check "$3"
  [ "$svc_a_tot" -gt 0 ] && [ $(( svc_a_ok * 100 )) -ge $(( svc_a_tot * 80 )) ] && a80=1
  if [ "$ipok" -eq 1 ] && [ "$series_ok" -ge $((series - 1)) ] && [ "$dcls" = OK ] && [ "$a80" -eq 1 ]; then
    say "     PASS  $1 fp=$2: exit, series $series_ok/$series, download, blocked (A) $svc_a_ok/$svc_a_tot"; vpass=1
  elif [ "$ipok" -eq 1 ] && [ "$series_ok" -gt 0 ]; then
    say "     PART  $1 fp=$2: exit ok, series $series_ok/$series, download $dcls, blocked (A) $svc_a_ok/$svc_a_tot (PASS needs series >= $((series - 1)), download OK, A >= 80 %)"
  else
    say "     FAIL  $1 fp=$2: exit $([ "$ipok" -eq 1 ] && echo ok || echo 'not the server'), series $series_ok/$series, download $dcls, blocked (A) $svc_a_ok/$svc_a_tot"
  fi
}

tunnel_test() {   # $1 client kind, $2 fingerprint -> one result line; returns 0 when the tunnel carried traffic
  local port cfg up r rc exit_ip ipnote           # sets vpass=1 when the variant fully passes
  vpass=0
  port=$(links_free_port); cfg="$work/c.json"
  ( umask 077; if [ "$1" = xray ]; then links_xray_config "$port" "$2"; else links_singbox_config "$port" "$2"; fi > "$cfg" )
  start_client "$1" "$cfg"
  up=0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if curl -s -o /dev/null --max-time 6 -x "socks5h://127.0.0.1:$port" https://www.gstatic.com/generate_204; then up=1; break; fi
    sleep 1
  done
  if [ "$up" -ne 1 ]; then
    r=$(links_client_reason "$work/client.log")
    say "     FAIL  $1 fp=$2: no tunnel${r:+ ($r)}"; stop_client; return 1
  fi
  exit_ip=$(curl -s --max-time 15 -x "socks5h://127.0.0.1:$port" https://api.ipify.org)
  ipnote=""; [ -n "$exit_ip" ] && [ "$exit_ip" = "$lhostaddr" ] && ipnote=" (= server)"
  rc=0
  # shellcheck disable=SC2046  # the range option is two words or none
  r=$(curl -s $(links_dl_range "$bytes" "$probe_url") --connect-timeout 10 --max-time 120 -o /dev/null -w '%{http_code} %{size_download} %{speed_download} %{time_starttransfer}' \
      -x "socks5h://127.0.0.1:$port" "$(links_dl_url "$bytes" "$probe_url")") || rc=$?
  [ "$(echo "$r" | wc -w)" -eq 4 ] || r="000 0 0 0"
  # shellcheck disable=SC2086  # split curl's four fields on purpose
  set -- "$1" "$2" $r
  if [ -n "$svc_file" ]; then   # the kit: the Windows package's variant rule
    say "     ....  $1 fp=$2: tunnel up"
    kit_verdict "$1" "$2" "$port" "$exit_ip" "$rc" "$4" "$5"; stop_client
    return 0
  fi
  stop_client
  if { [ "$3" = 200 ] || [ "$3" = 206 ]; } && [ "${4%.*}" -eq "$bytes" ]; then
    say "$(printf '     PASS  %s fp=%s: exit %s%s, %s in %.1f s first byte, %.1f Mbit/s' "$1" "$2" "${exit_ip:-?}" "$ipnote" "$bytes_arg" "$6" "$(echo "${5%.*} * 8 / 1000000" | bc -l)")"
    vpass=1; return 0
  fi
  say "     PART  $1 fp=$2: tunnel up (exit ${exit_ip:-?}$ipnote) but download HTTP $3, ${4%.*} of $bytes bytes"
  return 0
}

# --- main ---
: > "$log.tmp"
say "$P_SUMMARY"
say "diagnose-links.sh v$SCRIPT_VERSION  $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  macOS $(sw_vers -productVersion 2>/dev/null) $arch"
say "network: $(curl -s --max-time 8 https://api.ipify.org || echo 'public address unknown') (this computer's public address)"
say "clients: ${xray:+$("$xray" version | head -n 1 | cut -d' ' -f1-2)} ${singbox:+$("$singbox" version | head -n 1)}; fingerprints: $fps; download $bytes_arg${svc_file:+; service list $(basename "$svc_file")}"
if [ -n "$singbox" ]; then
  sbv=$("$singbox" version | head -n 1 | sed -n 's/.*version \([0-9]*\)\.\([0-9]*\)\.\([0-9]*\).*/\1 \2 \3/p')
  # shellcheck disable=SC2086  # three numbers
  set -- $sbv
  if [ -n "$sbv" ] && [ $(( $1 * 10000 + $2 * 100 + $3 )) -lt 11405 ]; then
    say "WARNING: sing-box $1.$2.$3 is older than 1.14.5: it cannot pass our servers' Reality (L50); its tests fail by design."
  fi
fi
n=0; bad=0; good=0; summary=""; crit_xray=""; crit_sb=""; vision_n=0
while IFS= read -r line || [ -n "$line" ]; do
  line=$(links_trim "$line")
  [ -n "$line" ] || continue
  case "$line" in '#'*) continue ;; esac
  n=$((n + 1))
  if ! links_parse "$line"; then say ""; say "== link $n: not a vless:// link, skipped"; bad=$((bad + 1)); continue; fi
  say ""
  say "== link $n: ${lname:-unnamed}"
  say "   $(links_describe)"
  say "   $(links_secrets)"
  if [ "$lsec" != reality ] || [ -z "$lpbk" ]; then say "   not a Reality link: skipped"; bad=$((bad + 1)); continue; fi
  vision=0; links_is_vision && { vision=1; vision_n=$((vision_n + 1)); }

  ok=0; for _ in 1 2 3; do nc -z -G 5 "$lhostaddr" "$lport" 2>/dev/null && ok=$((ok + 1)); done
  tcon=$(curl -s -o /dev/null --connect-timeout 5 --max-time 6 -w '%{time_connect}' "telnet://$lhostaddr:$lport" 2>/dev/null </dev/null || true)
  say "   TCP: $ok/3 connected${tcon:+, connect ${tcon} s}"
  if [ "$ok" -eq 0 ]; then say "   no TCP connection: address or port blocked from this network"; bad=$((bad + 1)); summary="$summary
link $n ${lname:-unnamed}: TCP blocked"; continue; fi

  tls=$(curl -s --resolve "$lsni:$lport:$lhostaddr" --connect-timeout 10 --max-time 20 -o "$work/page" -w '%{http_code} %{time_appconnect} %{size_download} %{ssl_verify_result}' "https://$lsni:$lport/" 2>/dev/null || echo "000 0 0 1")
  # shellcheck disable=SC2086  # split curl's four fields on purpose
  set -- $tls
  hang=0; cert=""
  if awk -v t="$2" 'BEGIN { exit !(t > 0) }'; then   # a handshake happened: read the certificate, 10 s at most
    cert=$(echo | links_limited 10 openssl s_client -connect "$lhostaddr:$lport" -servername "$lsni" 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed 's/^subject=//')
  elif [ "$1" = 000 ] && [ "${3%.*}" -eq 0 ]; then hang=1; fi
  if [ "$1" != 000 ] && [ "$4" = 0 ]; then
    say "   TLS via the address: camouflage answers (HTTP $1, handshake ${2} s, certificate valid for $lsni: ${cert:-?}), page ${3} bytes"
  else
    say "   TLS via the address: no valid answer (HTTP $1, ${3} bytes, verify result $4${cert:+, certificate: $cert})"
  fi
  [ "$hang" -eq 1 ] && say "   the server took the connection but never answered the TLS handshake: every client times out too (server side: server/reality-check.sh)"
  sz=${3%.*}
  if [ "$1" = 000 ] && [ "$sz" -ge 12000 ] && [ "$sz" -le 20000 ]; then say "   WARNING: transfer stopped at $sz bytes: looks like the ~16 KB freeze"; fi

  best=""; tried=0
  for c in $clients; do
    if [ "$c" = sing-box ] && [ "$ltype" = xhttp ]; then say "     skip  sing-box: no XHTTP in upstream sing-box (the router's podkop-engine has it)"; continue; fi
    tried=1
    tfps="$fps"; [ "$hang" -eq 1 ] && tfps="${fps%% *}"   # a silent server: one try per client is proof enough
    for f in $tfps; do
      # with --services a link counts as working only through a variant that fully passes
      tunnel_test "$c" "$f" && { [ -z "$svc_file" ] || [ "$vpass" -eq 1 ]; } && best="$best $c/$f"
      if [ "$vpass" -eq 1 ] && [ "$vision" -eq 1 ]; then
        if [ "$c" = xray ]; then crit_xray="$crit_xray link$n/$f"; else crit_sb="$crit_sb link$n/$f"; fi
      fi
    done
    [ "$tfps" != "$fps" ] && say "     skip  $c: other fingerprints (the server does not answer handshakes)"
  done
  if [ "$tried" -eq 0 ]; then summary="$summary
link $n ${lname:-unnamed}: TCP $ok/3, not tested (no chosen client handles $ltype)"
  elif [ -n "$best" ]; then good=$((good + 1)); summary="$summary
link $n ${lname:-unnamed}: TCP $ok/3, tunnel works with:$best"
  else summary="$summary
link $n ${lname:-unnamed}: TCP $ok/3, NO working tunnel"; bad=$((bad + 1)); fi
done < "$input"

say ""
say "== summary ($n links)$summary"
crit() {   # $1 client, $2 passing variants
  case " $clients " in *" $1 "*) ;; *) echo "NOT RUN"; return ;; esac
  if [ "$vision_n" -eq 0 ]; then echo "NOT RUN (no Vision link)"; elif [ -n "$2" ]; then echo "PASS (passing:$2)"; else echo "FAIL (no Vision variant passed)"; fi
}
say "Criterion xray-vision: $(crit xray "$crit_xray")"
say "Criterion sing-box-vision: $(crit sing-box "$crit_sb")"
if [ "$bad" -eq 0 ] && [ "$good" -gt 0 ]; then status="PASS: every link has a working tunnel"
elif [ "$good" -gt 0 ]; then status="PARTIAL: $bad of $n link(s) without a working tunnel"
else status="FAIL: no link has a working tunnel ($n link(s))"; fi
say "Status: $status"
finish "$status"
[ "$bad" -eq 0 ] && [ "$good" -gt 0 ]
