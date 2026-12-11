#!/usr/bin/env bash
# lib-links.sh v1.2 - shared pieces for the scripts that test vless:// links through local clients (sourced, not run):
# diagnose-links.sh, smoke-links.sh, link-monitor.sh. Works with the bash macOS ships (3.2) and built-in tools.
# Link fields after links_parse: lname luuid lhostaddr lport ltype lsec lsni lfp lpbk lsid lflow lpath lmode lhost lalpn.
# v1.2: WebSocket links (type=ws: path and Host header) get a WebSocket client config; before, they were tested as
#       plain TCP and failed as if the server were down (2026-12-11 review).
# v1.1: links with security=tls (no Reality, e.g. behind a web host's HTTPS) get a TLS client config (2026-12-10).
# Client configs hold the link's secrets: write them with umask 077 into a private work folder.
# no test of its own: covered by tools/test/test-diagnose-links.sh, test-smoke-links.sh and test-link-monitor.sh.
# shellcheck disable=SC2034  # the link fields are read by the sourcing scripts

links_limited() {   # SECONDS COMMAND... - run with a time limit (macOS has no timeout command; perl is built in)
  perl -e 'alarm shift; exec @ARGV' "$@"
}
links_urldecode() { local s="${1//+/ }"; printf '%b' "${s//%/\\x}"; }
links_mask() { local v="$1"; [ ${#v} -le 4 ] && echo "****" || echo "${v:0:4}..."; }
links_machine() { hostname -s 2>/dev/null | shasum -a 256 | cut -c1-12; }   # a hash, never the name
links_free_port() {   # [FROM] -> the first local port from FROM (default 21080) that nothing listens on
  local p from="${1:-21080}"
  for p in $(seq "$from" $((from + 100))); do nc -z 127.0.0.1 "$p" 2>/dev/null || { echo "$p"; return; }; done
  echo $((from + 101))
}
links_trim() { printf '%s' "$1" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'; }

links_parse() {   # LINE -> sets the link fields; returns 1 when the line is not a vless:// link
  local rest userhost query hostport kv k v oldifs
  case "$1" in vless://*) ;; *) return 1 ;; esac
  rest="${1#vless://}"; lname=""; case "$rest" in *'#'*) lname=$(links_urldecode "${rest#*#}"); rest="${rest%%#*}" ;; esac
  userhost="${rest%%\?*}"; query=""; case "$rest" in *'?'*) query="${rest#*\?}" ;; esac
  luuid="${userhost%%@*}"; hostport="${userhost#*@}"; lhostaddr="${hostport%:*}"; lport="${hostport##*:}"
  ltype=tcp; lsec=""; lsni=""; lfp=chrome; lpbk=""; lsid=""; lflow=""; lpath="/"; lmode=""; lhost=""; lalpn=""
  oldifs=$IFS; IFS='&'
  for kv in $query; do
    k="${kv%%=*}"; v=$(links_urldecode "${kv#*=}")
    case "$k" in type) ltype="$v" ;; security) lsec="$v" ;; sni) lsni="$v" ;; fp) lfp="$v" ;; pbk) lpbk="$v" ;;
      sid) lsid="$v" ;; flow) lflow="$v" ;; path) lpath="$v" ;; mode) lmode="$v" ;; host) lhost="$v" ;; alpn) lalpn="$v" ;; esac
  done
  IFS=$oldifs
  return 0
}
links_supported() { { [ "$lsec" = reality ] && [ -n "$lpbk" ]; } || [ "$lsec" = tls ]; }   # Reality, or plain TLS (v1.1)
links_is_vision() { [ "$ltype" != xhttp ] && case "$lflow" in *vision*) true ;; *) false ;; esac; }
links_describe() {   # one line about the parsed link, secrets masked
  echo "server $lhostaddr port $lport, type $ltype, security ${lsec:-none}, camouflage ${lsni:-?}, link fingerprint $lfp, flow ${lflow:-none}"
}
links_secrets() {   # the masked secrets of the parsed link
  echo "id $(links_mask "$luuid"), public key $(links_mask "$lpbk"), short id $(links_mask "$lsid")$([ "$ltype" = xhttp ] && echo ", path $(links_mask "$lpath")")"
}

links_xray_config() {   # PORT FINGERPRINT -> Xray client JSON (socks on 127.0.0.1:PORT) for the parsed link
  local stream sec
  if [ "$lsec" = tls ]; then
    sec="\"security\": \"tls\", \"tlsSettings\": {\"serverName\": \"${lsni:-$lhostaddr}\", \"fingerprint\": \"$2\"$( if [ -n "$lalpn" ]; then printf ', "alpn": ["%s"]' "$(echo "$lalpn" | sed 's/,/", "/g')"; fi )}"
  else
    sec="\"security\": \"reality\", \"realitySettings\": {\"serverName\": \"$lsni\", \"fingerprint\": \"$2\", \"publicKey\": \"$lpbk\", \"shortId\": \"$lsid\"}"
  fi
  if [ "$ltype" = ws ]; then
    local hdr=""; if [ -n "$lhost" ]; then hdr=", \"headers\": {\"Host\": \"$lhost\"}"; fi   # no \} inside ${..:+..}: bash 3.2 keeps the backslash
    stream="\"network\": \"ws\", \"wsSettings\": {\"path\": \"$lpath\"$hdr},"
  elif [ "$ltype" = xhttp ]; then
    stream="\"network\": \"xhttp\", \"xhttpSettings\": {\"path\": \"$lpath\", \"mode\": \"${lmode:-auto}\"${lhost:+, \"host\": \"$lhost\"}},"
  else stream="\"network\": \"tcp\","; fi
  cat <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [{"listen": "127.0.0.1", "port": $1, "protocol": "socks", "settings": {"udp": false}}],
 "outbounds": [{"protocol": "vless",
   "settings": {"vnext": [{"address": "$lhostaddr", "port": $lport, "users": [{"id": "$luuid", "encryption": "none", "flow": "$lflow"}]}]},
   "streamSettings": {$stream $sec}}]}
EOF
}
links_singbox_config() {   # PORT FINGERPRINT -> sing-box client JSON (mixed on 127.0.0.1:PORT) for the parsed Vision link
  cat <<EOF
{"log": {"level": "warn"},
 "inbounds": [{"type": "mixed", "listen": "127.0.0.1", "listen_port": $1}],
 "outbounds": [{"type": "vless", "server": "$lhostaddr", "server_port": $lport, "uuid": "$luuid", "flow": "$lflow",
   "tls": {"enabled": true, "server_name": "$lsni", "utls": {"enabled": true, "fingerprint": "$2"},
           "reality": {"enabled": true, "public_key": "$lpbk", "short_id": "$lsid"}}}]}
EOF
}

# Client programs from BIN_DIR: release archives for this Mac's processor (Xray-macos-arm64-v8a.zip or Xray-macos-64.zip,
# sing-box-<v>-darwin-arm64.tar.gz or -darwin-amd64.tar.gz; checked against BIN_DIR/SHA256SUMS when present), or the
# programs as v2rayN keeps them (xray/xray, sing_box/sing-box). Unpacked or copied into WORK (never changed in place).
links_clients() {   # BIN_DIR "CLIENTS" WORK -> sets LINKS_XRAY, LINKS_SINGBOX; prints an error and returns 3 when missing
  local bin_dir="$1" clients="$2" work="$3" xzip sbtgz p b arch
  arch=$(uname -m); LINKS_XRAY=""; LINKS_SINGBOX=""
  # shellcheck disable=SC2012,SC2086  # $1 is a glob on purpose; release file names are plain
  pick() { ls "$bin_dir"/$1 2>/dev/null | sort | tail -n 1; }
  plain() { local c; for c in "$bin_dir/$1/$2" "$bin_dir/$2"; do [ -f "$c" ] && [ -x "$c" ] && { echo "$c"; return 0; }; done; return 1; }
  if [ "$arch" = arm64 ]; then xzip=$(pick 'Xray-macos-arm64-v8a.zip'); sbtgz=$(pick 'sing-box-*-darwin-arm64.tar.gz')
  else xzip=$(pick 'Xray-macos-64.zip'); sbtgz=$(pick 'sing-box-*-darwin-amd64.tar.gz'); fi
  if [ -f "$bin_dir/SHA256SUMS" ]; then
    (cd "$bin_dir" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1) || { echo "error: files in $bin_dir do not match SHA256SUMS" >&2; return 3; }
  fi
  case " $clients " in *" xray "*)
    if [ -n "$xzip" ]; then unzip -q -o "$xzip" xray -d "$work/xray" && LINKS_XRAY="$work/xray/xray"
    elif p=$(plain xray xray); then mkdir -p "$work/xray" && cp "$p" "$work/xray/xray" && LINKS_XRAY="$work/xray/xray"
    else echo "error: no Xray for macOS ($arch) in $bin_dir" >&2; return 3; fi ;; esac
  case " $clients " in *" sing-box "*)
    if [ -n "$sbtgz" ]; then mkdir -p "$work/sb" && tar -C "$work/sb" -xzf "$sbtgz" && for b in "$work"/sb/*/sing-box; do LINKS_SINGBOX="$b"; done
    elif p=$(plain sing_box sing-box); then mkdir -p "$work/sb" && cp "$p" "$work/sb/sing-box" && LINKS_SINGBOX="$work/sb/sing-box"
    else echo "error: no sing-box for macOS ($arch) in $bin_dir" >&2; return 3; fi ;; esac
  for b in $LINKS_XRAY $LINKS_SINGBOX; do xattr -d com.apple.quarantine "$b" 2>/dev/null; chmod 755 "$b"; done   # own copies; Gatekeeper would block
  [ -z "$LINKS_XRAY" ] || [ -x "$LINKS_XRAY" ] || { echo "error: could not unpack Xray from $bin_dir" >&2; return 3; }
  [ -z "$LINKS_SINGBOX" ] || [ -x "$LINKS_SINGBOX" ] || { echo "error: could not unpack sing-box from $bin_dir" >&2; return 3; }
  return 0
}
# A download source: a URL with {bytes} (e.g. https://speed.cloudflare.com/__down?bytes={bytes}) gets the size put in
# and no Range header; any other URL is a large file of which the first N bytes are asked with Range.
links_dl_url() { local u="$2"; echo "${u//\{bytes\}/$1}"; }                               # BYTES URL -> the URL to fetch
links_dl_range() { case "$2" in *'{bytes}'*) ;; *) echo "-r 0-$(( $1 - 1 ))" ;; esac; }   # BYTES URL -> curl's range option, or nothing
links_client_reason() {   # CLIENT_LOG -> a short reason from a client's log (Reality, timeouts), or nothing
  sed 's/\x1b\[[0-9;]*m//g' "$1" 2>/dev/null | grep -o 'reality verification failed\|REALITY[^"]*\|failed to[^"]\{0,60\}\|timeout' | head -n 1
}
