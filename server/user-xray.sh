#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# user-xray.sh v1.1 - Xray as an ordinary user on a managed web host (no root), behind the host's own HTTPS front.
#
# Only on a host whose rules allow a proxy (alwaysdata does NOT: its login message forbids proxies, L85).
# Written for hosts like alwaysdata's free plan (2026-12-10): no root, no raw public port, only websites; a website of type
# "User program" runs a command that must listen on the address and port the host names, and the host's reverse proxy
# terminates HTTPS for <account>.alwaysdata.net and passes plain HTTP to it. So no Reality here: VLESS over XHTTP
# (default; plain HTTP requests, which any reverse proxy passes) or WebSocket (--transport ws), TLS by the host.
# What it does, all inside --dir (default ~/xray), idempotent:
#   1. Xray: the pinned release for this CPU, checked against its SHA-256 (from GitHub, or --zip when GitHub is
#      unreachable); kept if the version already there is the pinned one.
#   2. config.json: one VLESS inbound on --listen-ip:--listen-port, a client ID and a secret path made once and kept on
#      re-runs (--new makes new ones: old links stop working); checked with "xray run -test" before it replaces the old.
#   3. The link: written to ~/vpn-links.txt (mode 600, one line per transport), never printed; shown masked.
#   4. The command to paste into the host's website settings.
# Changes nothing outside --dir and ~/vpn-links.txt; starts nothing (the host starts the program on the first request).
# Writes <log-dir>/EVIDENCE-user-xray-<time>.txt (no secrets).
#
# Usage:  bash user-xray.sh --host ACCOUNT.alwaysdata.net --listen-ip :: --listen-port 8100 [--transport xhttp|ws]
#                           [--dir ~/xray] [--zip FILE] [--new] [--log-dir ~]
# Exit: 0 done, 1 failed (old config kept), 2 wrong usage.
# v1.1: the XHTTP link uses mode=packet-up (plain short requests): the mode that passed alwaysdata's front from Russia
#       on 2026-12-10 (docs/EMERGENCY-ALWAYSDATA.md); the server accepts every mode.
set -u
XRAY_VERSION="26.11.9"   # the same release as probe/probe_lib/bins.json; change both together
SHA_AMD64="b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82"   # Xray-linux-64.zip
SHA_ARM64="64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be"   # Xray-linux-arm64-v8a.zip

here=$(cd "$(dirname "$0")" && pwd)
params="$here/params.sh"; [ -f "$params" ] || params="$here/../lib/params.sh"
# shellcheck source=lib/params.sh
. "$params"
p_def host      --host        req str  -        "the public name the host serves, e.g. ACCOUNT.alwaysdata.net"
p_def lip       --listen-ip   req str  -        "the address the host's help text says to listen on, e.g. ::"
p_def lport     --listen-port req int:1-65535 -      "the port the host's help text says to listen on, e.g. 8100"
p_def transport --transport   opt 'enum:xhttp|ws' xhttp    "xhttp or ws"
p_def dir       --dir         opt str  "$HOME/xray" "folder for Xray and its config"
p_def zip       --zip         opt str  -        "a local Xray-linux zip instead of the download"
p_def new       --new         bool -   - "make a new client ID and path (old links stop working)"
p_def out_dir   --log-dir     opt logdir "$HOME" "folder for the log"
p_parse "$@"
p_complete
case "$host" in *.*) ;; *) echo "--host: a full name such as ACCOUNT.alwaysdata.net" >&2; exit 2 ;; esac
[ "$(id -u)" -eq 0 ] && echo "note: running as root; this script is meant for an ordinary user" >&2

log="$out_dir/EVIDENCE-user-xray-$(date -u +%Y%m%d-%H%M%S).txt"
exec > >(tee "$log") 2>&1
echo "==== EVIDENCE ===="
echo "Script:     server/user-xray.sh v1.1"
echo "Run ID:     $(date -u +%Y%m%d-%H%M%S)"
echo "Machine:    $(hostname | sha256sum | cut -c1-12)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC  ($(uname -sm), user $(id -un))"
echo "$P_SUMMARY"
finish() { echo; echo "Status:     $1"; echo "==== END ===="; echo "LOG: $log"; exit "$2"; }

echo; echo "---- 1. Xray v$XRAY_VERSION ----"
case "$(uname -m)" in
  x86_64) file=Xray-linux-64.zip; sha=$SHA_AMD64 ;;
  aarch64|arm64) file=Xray-linux-arm64-v8a.zip; sha=$SHA_ARM64 ;;
  *) echo "  CPU $(uname -m) has no pinned release"; finish "FAILED (cpu)" 1 ;;
esac
mkdir -p -- "$dir" && chmod 700 "$dir" || finish "FAILED (folder $dir)" 1
have=$("$dir/xray" version 2>/dev/null | awk 'NR == 1 {print $2}')
if [ "$have" = "$XRAY_VERSION" ]; then
  echo "  already there: $have"
else
  tmpd=$(mktemp -d) || finish "FAILED (temp)" 1
  trap 'rm -rf -- "$tmpd"' EXIT
  if [ -n "$zip" ] && [ "$zip" != "-" ]; then cp -- "$zip" "$tmpd/x.zip" || finish "FAILED (--zip $zip)" 1
  else
    url="https://github.com/XTLS/Xray-core/releases/download/v$XRAY_VERSION/$file"
    curl -fsSL --max-time 120 -o "$tmpd/x.zip" "$url" || { echo "  download failed: $url"; finish "FAILED (download; try --zip)" 1; }
  fi
  got=$(sha256sum "$tmpd/x.zip" | awk '{print $1}')
  [ "$got" = "$sha" ] || { echo "  SHA-256 $got is not the pinned $sha"; finish "FAILED (checksum)" 1; }
  echo "  $file: SHA-256 matches the pin"
  if command -v unzip > /dev/null; then unzip -q -o "$tmpd/x.zip" xray -d "$tmpd" || finish "FAILED (unzip)" 1
  else python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extract("xray", sys.argv[2])' "$tmpd/x.zip" "$tmpd" || finish "FAILED (unzip)" 1
  fi
  chmod 700 "$tmpd/xray" && mv -f "$tmpd/xray" "$dir/xray" || finish "FAILED (install)" 1
  echo "  installed: $("$dir/xray" version | head -n 1)"
fi

echo; echo "---- 2. Config ----"
state="$dir/client.env"   # ID and path, kept between runs
if [ "$new" = 1 ] || [ ! -s "$state" ]; then
  id=$("$dir/xray" uuid) || finish "FAILED (uuid)" 1
  path="/$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  ( umask 077; printf 'ID=%s\nWPATH=%s\n' "$id" "$path" > "$state.new" ) && mv -f "$state.new" "$state"
  echo "  new client ID and path"
else
  echo "  client ID and path kept from the last run"
fi
id=$(sed -n 's/^ID=//p' "$state"); path=$(sed -n 's/^WPATH=//p' "$state")
if [ "$transport" = ws ]; then
  stream='{"network": "ws", "wsSettings": {"path": "'"$path"'"}}'
else
  stream='{"network": "xhttp", "xhttpSettings": {"path": "'"$path"'", "mode": "auto"}}'
fi
umask 077
cat > "$dir/config.new.json" <<EOF
{
  "log": {"loglevel": "warning", "access": "none"},
  "inbounds": [{
    "listen": "$lip", "port": $lport, "protocol": "vless",
    "settings": {"clients": [{"id": "$id"}], "decryption": "none"},
    "streamSettings": $stream
  }],
  "outbounds": [{"protocol": "freedom"}]
}
EOF
if "$dir/xray" run -test -c "$dir/config.new.json" > "$dir/test.out" 2>&1; then
  mv -f "$dir/config.new.json" "$dir/config.json"; echo "  config.json: valid (xray run -test), $transport on [$lip]:$lport"
else
  sed 's/^/  /' "$dir/test.out"; rm -f "$dir/config.new.json"; finish "FAILED (config test; old config kept)" 1
fi

echo; echo "---- 3. Link ----"
enc_path=$(printf %s "$path" | sed 's#/#%2F#g')
if [ "$transport" = ws ]; then q="type=ws&host=$host&path=$enc_path"; else q="type=xhttp&host=$host&path=$enc_path&mode=packet-up"; fi
link="vless://$id@$host:443?encryption=none&security=tls&sni=$host&fp=chrome&alpn=h2%2Chttp%2F1.1&$q#ALW-$transport"
links="$HOME/vpn-links.txt"
( umask 077; touch "$links"; grep -v "#ALW-$transport\$" "$links" > "$links.new"; echo "$link" >> "$links.new" ) && mv -f "$links.new" "$links"
echo "  written to $links (mode 600): vless://${id:0:4}...@$host:443 ... $transport  (copy it into the password manager)"

echo; echo "---- 4. Website command (paste into the host's site settings, type User program) ----"
echo "  $dir/xray run -c $dir/config.json"
finish DONE 0
