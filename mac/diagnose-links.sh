#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# diagnose-links.sh v1.4 - diagnose every vless:// link of a file from the network the computer is on (e.g. in Russia).
#
# For each non-empty line of the input file:
#   1. the link's settings, secrets masked (address, port, type, camouflage name, fingerprint);
#   2. TCP: can the port be reached (3 tries, time to connect);
#   3. TLS through the address: does the server pass a plain TLS visit on to its camouflage site (certificate checked
#      against the camouflage name), and does a download stall near 16 KB (the "freeze" of Russian filtering);
#   4. the tunnel, for each client and fingerprint: Xray (Vision and XHTTP links) and sing-box (Vision links only;
#      the engine the router runs): connection, exit address, download of --bytes with time and speed.
# Ends with a summary per link. Writes one log without secrets to --log-dir (also on Ctrl+C, marked INCOMPLETE).
# Client programs come from --bin-dir, either release archives (Xray-macos-arm64-v8a.zip or Xray-macos-64.zip,
# sing-box-<v>-darwin-arm64.tar.gz or -darwin-amd64.tar.gz, checked against the folder's SHA256SUMS), or the programs
# v2rayN ships: --bin-dir "$HOME/Library/Application Support/v2rayN/bin" (xray/xray, sing_box/sing-box; copied, never
# changed). sing-box older than 1.14.5 cannot pass our servers' Reality (L50): its lines then fail by design.
#
# Works with the bash macOS ships (3.2) and built-in tools (curl, nc, openssl, unzip, tar); no Docker.
# Time: about 10 seconds per working tunnel test, up to about 3 minutes for a test that fails (timeouts); with 2 links
# and the defaults (2 links x 3 fingerprints, Xray and sing-box for Vision) typically 2-4 minutes.
# Usage:  bash mac/diagnose-links.sh [--links] links.txt --bin-dir DIR --log-dir DIR [--fingerprints "chrome firefox safari"]
#                                    [--bytes 2M] [--clients "xray sing-box"] [--probe-url URL]
#         (missing required values are asked; VPN_<FLAG> variables also supply them)
# v1.4: the fingerprints android, 360 and qq too (all of v2rayN's list; 360, qq and random failed on 2026-12-05).
# v1.3: a server that takes the connection and never answers no longer hangs the run (the certificate read had no
#       time limit; server C, 2026-12-05); such a server gets one tunnel try per client; one parameter line.
# v1.2: --bin-dir may be v2rayN's own program folder; the log is written on Ctrl+C, a closed window or kill too; runs with macOS bash 3.2.
# v1.1: parameters via lib/params.sh; --bin-dir and --log-dir required (no defaults into .private/).
# Keep links.txt private (it holds the links); the log holds none of their secrets.
# Exit: 0 every link had at least one working tunnel, 1 at least one link had none, 2 wrong usage, 3 programs missing.
set -u

SCRIPT_VERSION="1.4"
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
p_def input     --links        pos1 file   -   "file with vless:// links, one per line (empty lines skipped)"
p_def bin_dir   --bin-dir      req  dir    -   "folder with the client programs: release archives with SHA256SUMS, or v2rayN's bin folder"
p_def out_dir   --log-dir      req  logdir -   "folder for this run's log"
p_def fps       --fingerprints opt  text   "chrome firefox safari" "fingerprints to try (space-separated)"
p_def bytes_arg --bytes        opt  size   2M  "download per tunnel test (K or M)"
p_def clients   --clients      opt  text   "xray sing-box" "clients to try (space-separated: xray, sing-box)"
p_def probe_url --probe-url    opt  url    https://proof.ovh.net/files/1Gb.dat "file to download a range of"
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

stamp=$(date -u +%Y%m%d-%H%M%S)
log="$out_dir/EVIDENCE-diagnose-links-$stamp.txt"
work=$(mktemp -d /tmp/diag.XXXXXX) || exit 3
chmod 700 "$work"
pid=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$work"; }   # work holds client configs (secrets)
finish() {   # $1 status: the evidence file from what was said so far
  { echo "==== EVIDENCE ===="; echo "Script:     mac/diagnose-links.sh v$SCRIPT_VERSION"; echo "Run ID:     $stamp"; echo "Status:     $1"; echo
    cat "$log.tmp" 2>/dev/null; echo "==== END ===="; } > "$log"
  rm -f "$log.tmp"
  echo "LOG: $log"
}
trap cleanup EXIT
trap 'cleanup; finish "INCOMPLETE (interrupted)"; trap - INT EXIT; kill -INT $$' INT
trap 'cleanup; finish "INCOMPLETE (stopped: terminal closed or killed)"; trap - TERM HUP EXIT; exit 143' TERM HUP
say() { echo "$*" | tee -a "$log.tmp"; }

# --- client programs (checked against SHA256SUMS, unpacked into the work folder) ---
# shellcheck disable=SC2012,SC2086  # $1 is a glob on purpose; release file names are plain
pick() { ls "$bin_dir"/$1 2>/dev/null | sort | tail -n 1; }
if [ "$arch" = arm64 ]; then xzip=$(pick 'Xray-macos-arm64-v8a.zip'); sbtgz=$(pick 'sing-box-*-darwin-arm64.tar.gz')
else xzip=$(pick 'Xray-macos-64.zip'); sbtgz=$(pick 'sing-box-*-darwin-amd64.tar.gz'); fi
if [ -f "$bin_dir/SHA256SUMS" ]; then
  (cd "$bin_dir" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1) || { echo "error: files in $bin_dir do not match SHA256SUMS" >&2; exit 3; }
fi
plain() {   # $1 subfolder, $2 program -> path of a program as v2rayN keeps it (bin/xray/xray, bin/sing_box/sing-box)
  local c; for c in "$bin_dir/$1/$2" "$bin_dir/$2"; do [ -f "$c" ] && [ -x "$c" ] && { echo "$c"; return 0; }; done; return 1
}
xray=""; singbox=""
case " $clients " in *" xray "*)
  if [ -n "$xzip" ]; then unzip -q -o "$xzip" xray -d "$work/xray" && xray="$work/xray/xray"
  elif p=$(plain xray xray); then mkdir -p "$work/xray" && cp "$p" "$work/xray/xray" && xray="$work/xray/xray"
  else echo "error: no Xray for macOS ($arch) in $bin_dir" >&2; exit 3; fi ;; esac
case " $clients " in *" sing-box "*)
  if [ -n "$sbtgz" ]; then mkdir -p "$work/sb" && tar -C "$work/sb" -xzf "$sbtgz" && for b in "$work"/sb/*/sing-box; do singbox="$b"; done
  elif p=$(plain sing_box sing-box); then mkdir -p "$work/sb" && cp "$p" "$work/sb/sing-box" && singbox="$work/sb/sing-box"
  else echo "error: no sing-box for macOS ($arch) in $bin_dir" >&2; exit 3; fi ;; esac
for b in $xray $singbox; do xattr -d com.apple.quarantine "$b" 2>/dev/null; chmod 755 "$b"; done   # own copies; Gatekeeper would block

# --- helpers ---
limited() {   # SECONDS COMMAND... - run with a time limit (macOS has no timeout command; perl is built in)
  perl -e 'alarm shift; exec @ARGV' "$@"
}
urldecode() { local s="${1//+/ }"; printf '%b' "${s//%/\\x}"; }
mask() { local v="$1"; [ ${#v} -le 4 ] && echo "****" || echo "${v:0:4}..."; }
free_port() { local p; for p in $(seq 21080 21180); do nc -z 127.0.0.1 "$p" 2>/dev/null || { echo "$p"; return; }; done; echo 21181; }
start_client() {   # $1 binary kind, $2 config -> sets pid, waits until the local port answers
  if [ "$1" = xray ]; then "$xray" run -c "$2" > "$work/client.log" 2>&1 & else "$singbox" run -c "$2" > "$work/client.log" 2>&1 & fi
  pid=$!
}
stop_client() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; pid=""; }

xray_config() {   # $1 local port, $2 fingerprint -> JSON on stdout (uses the parsed link fields)
  local stream
  if [ "$ltype" = xhttp ]; then
    stream="\"network\": \"xhttp\", \"xhttpSettings\": {\"path\": \"$lpath\", \"mode\": \"${lmode:-auto}\"${lhost:+, \"host\": \"$lhost\"}},"
  else stream="\"network\": \"tcp\","; fi
  cat <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [{"listen": "127.0.0.1", "port": $1, "protocol": "socks", "settings": {"udp": false}}],
 "outbounds": [{"protocol": "vless",
   "settings": {"vnext": [{"address": "$lhostaddr", "port": $lport, "users": [{"id": "$luuid", "encryption": "none", "flow": "$lflow"}]}]},
   "streamSettings": {$stream "security": "reality",
     "realitySettings": {"serverName": "$lsni", "fingerprint": "$2", "publicKey": "$lpbk", "shortId": "$lsid"}}}]}
EOF
}
singbox_config() {   # $1 local port, $2 fingerprint
  cat <<EOF
{"log": {"level": "warn"},
 "inbounds": [{"type": "mixed", "listen": "127.0.0.1", "listen_port": $1}],
 "outbounds": [{"type": "vless", "server": "$lhostaddr", "server_port": $lport, "uuid": "$luuid", "flow": "$lflow",
   "tls": {"enabled": true, "server_name": "$lsni", "utls": {"enabled": true, "fingerprint": "$2"},
           "reality": {"enabled": true, "public_key": "$lpbk", "short_id": "$lsid"}}}]}
EOF
}

tunnel_test() {   # $1 client kind, $2 fingerprint -> one result line; returns 0 when the tunnel carried traffic
  local port cfg up r exit_ip
  port=$(free_port); cfg="$work/c.json"
  ( umask 077; if [ "$1" = xray ]; then xray_config "$port" "$2"; else singbox_config "$port" "$2"; fi > "$cfg" )
  start_client "$1" "$cfg"
  up=0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if curl -s -o /dev/null --max-time 6 -x "socks5h://127.0.0.1:$port" https://www.gstatic.com/generate_204; then up=1; break; fi
    sleep 1
  done
  if [ "$up" -ne 1 ]; then
    r=$(sed 's/\x1b\[[0-9;]*m//g' "$work/client.log" | grep -o 'reality verification failed\|REALITY[^"]*\|failed to[^"]\{0,60\}\|timeout' | head -n 1)
    say "     FAIL  $1 fp=$2: no tunnel${r:+ ($r)}"; stop_client; return 1
  fi
  exit_ip=$(curl -s --max-time 10 -x "socks5h://127.0.0.1:$port" https://api.ipify.org)
  r=$(curl -s -r "0-$((bytes - 1))" --max-time 120 -o /dev/null -w '%{http_code} %{size_download} %{speed_download} %{time_starttransfer}' \
      -x "socks5h://127.0.0.1:$port" "$probe_url" || echo "000 0 0 0")
  stop_client
  # shellcheck disable=SC2086  # split curl's four fields on purpose
  set -- "$1" "$2" $r
  if { [ "$3" = 200 ] || [ "$3" = 206 ]; } && [ "${4%.*}" -eq "$bytes" ]; then
    say "$(printf '     PASS  %s fp=%s: exit %s, %s in %.1f s first byte, %.1f Mbit/s' "$1" "$2" "${exit_ip:-?}" "$bytes_arg" "$6" "$(echo "${5%.*} * 8 / 1000000" | bc -l)")"
    return 0
  fi
  say "     PART  $1 fp=$2: tunnel up (exit ${exit_ip:-?}) but download HTTP $3, ${4%.*} of $bytes bytes"
  return 0
}

# --- main ---
: > "$log.tmp"
say "$P_SUMMARY"
say "diagnose-links.sh v$SCRIPT_VERSION  $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  macOS $(sw_vers -productVersion 2>/dev/null) $arch"
say "network: $(curl -s --max-time 8 https://api.ipify.org || echo 'public address unknown') (this computer's public address)"
say "clients: ${xray:+$("$xray" version | head -n 1 | cut -d' ' -f1-2)} ${singbox:+$("$singbox" version | head -n 1)}; fingerprints: $fps; download $bytes_arg"
if [ -n "$singbox" ]; then
  sbv=$("$singbox" version | head -n 1 | sed -n 's/.*version \([0-9]*\)\.\([0-9]*\)\.\([0-9]*\).*/\1 \2 \3/p')
  # shellcheck disable=SC2086  # three numbers
  set -- $sbv
  if [ -n "$sbv" ] && [ $(( $1 * 10000 + $2 * 100 + $3 )) -lt 11405 ]; then
    say "WARNING: sing-box $1.$2.$3 is older than 1.14.5: it cannot pass our servers' Reality (L50); its tests fail by design."
  fi
fi
n=0; bad=0; summary=""
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"; line="$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [ -n "$line" ] || continue
  n=$((n + 1))
  case "$line" in vless://*) ;; *) say ""; say "== link $n: not a vless:// link, skipped"; bad=$((bad + 1)); continue ;; esac
  rest="${line#vless://}"; lname=""; case "$rest" in *'#'*) lname=$(urldecode "${rest#*#}"); rest="${rest%%#*}" ;; esac
  userhost="${rest%%\?*}"; query=""; case "$rest" in *'?'*) query="${rest#*\?}" ;; esac
  luuid="${userhost%%@*}"; hostport="${userhost#*@}"; lhostaddr="${hostport%:*}"; lport="${hostport##*:}"
  ltype=tcp; lsec=""; lsni=""; lfp=chrome; lpbk=""; lsid=""; lflow=""; lpath="/"; lmode=""; lhost=""
  oldifs=$IFS; IFS='&'
  for kv in $query; do
    k="${kv%%=*}"; v=$(urldecode "${kv#*=}")
    case "$k" in type) ltype="$v" ;; security) lsec="$v" ;; sni) lsni="$v" ;; fp) lfp="$v" ;; pbk) lpbk="$v" ;;
      sid) lsid="$v" ;; flow) lflow="$v" ;; path) lpath="$v" ;; mode) lmode="$v" ;; host) lhost="$v" ;; esac
  done
  IFS=$oldifs
  say ""
  say "== link $n: ${lname:-unnamed}"
  say "   server $lhostaddr port $lport, type $ltype, security ${lsec:-none}, camouflage ${lsni:-?}, link fingerprint $lfp, flow ${lflow:-none}"
  say "   id $(mask "$luuid"), public key $(mask "$lpbk"), short id $(mask "$lsid")$([ "$ltype" = xhttp ] && echo ", path $(mask "$lpath")")"
  if [ "$lsec" != reality ] || [ -z "$lpbk" ]; then say "   not a Reality link: skipped"; bad=$((bad + 1)); continue; fi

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
    cert=$(echo | limited 10 openssl s_client -connect "$lhostaddr:$lport" -servername "$lsni" 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed 's/^subject=//')
  elif [ "$1" = 000 ] && [ "${3%.*}" -eq 0 ]; then hang=1; fi
  if [ "$1" != 000 ] && [ "$4" = 0 ]; then
    say "   TLS via the address: camouflage answers (HTTP $1, handshake ${2} s, certificate valid for $lsni: ${cert:-?}), page ${3} bytes"
  else
    say "   TLS via the address: no valid answer (HTTP $1, ${3} bytes, verify result $4${cert:+, certificate: $cert})"
  fi
  [ "$hang" -eq 1 ] && say "   the server took the connection but never answered the TLS handshake: every client times out too (server side: server/reality-check.sh)"
  sz=${3%.*}
  if [ "$1" = 000 ] && [ "$sz" -ge 12000 ] && [ "$sz" -le 20000 ]; then say "   WARNING: transfer stopped at $sz bytes: looks like the ~16 KB freeze"; fi

  best=""
  for c in $clients; do
    if [ "$c" = sing-box ] && [ "$ltype" = xhttp ]; then say "     skip  sing-box: no XHTTP in upstream sing-box (the router's podkop-engine has it)"; continue; fi
    tfps="$fps"; [ "$hang" -eq 1 ] && tfps="${fps%% *}"   # a silent server: one try per client is proof enough
    for f in $tfps; do tunnel_test "$c" "$f" && best="$best $c/$f"; done
    [ "$tfps" != "$fps" ] && say "     skip  $c: other fingerprints (the server does not answer handshakes)"
  done
  if [ -n "$best" ]; then summary="$summary
link $n ${lname:-unnamed}: TCP $ok/3, tunnel works with:$best"
  else summary="$summary
link $n ${lname:-unnamed}: TCP $ok/3, NO working tunnel"; bad=$((bad + 1)); fi
done < "$input"

say ""
say "== summary ($n links)$summary"
status=$([ "$bad" -eq 0 ] && [ "$n" -gt 0 ] && echo "PASS: every link has a working tunnel" || echo "FAIL: $bad of $n link(s) without a working tunnel")
say "Status: $status"
finish "$status"
[ "$bad" -eq 0 ] && [ "$n" -gt 0 ]
