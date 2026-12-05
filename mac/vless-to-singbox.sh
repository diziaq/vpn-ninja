#!/usr/bin/env bash
# vless-to-singbox.sh v1.0 - convert vless:// links into a sing-box config.json, printed to standard output.
#
# Input (mandatory): one or more links as arguments, or "-" to read them from standard input, one per line
# (standard input keeps them out of the shell history). Output: a complete config on standard output, nothing else:
#   a local proxy (mixed SOCKS/HTTP, default 127.0.0.1:1080), one outbound per link (tag "vision" for TCP/Vision,
#   "xhttp" for XHTTP), and with two or more links an automatic choice between them (urltest "auto").
# Each link is converted by podkop-engine's own "sing-box tools decode-link" (the router kit's sing-box build, the
# parser Podkop uses on the router), run in an OpenWrt container; the result is checked with "sing-box check".
# XHTTP needs podkop-engine to run (upstream sing-box has no XHTTP). The output holds the server's keys: redirect
# it to a private file (chmod 600), never into git or a chat. Messages go to standard error.
#
# Usage:  bash mac/vless-to-singbox.sh - [--listen HOST:PORT] < links.txt > config.json
#         bash mac/vless-to-singbox.sh 'vless://...' ['vless://...'] [--listen HOST:PORT] > config.json
# Test the result: bash mac/test-singbox-config.sh config.json
# Needs: Docker running, the router kit (bash tools/fetch-router-kit.sh), or --sing-box FILE.apk.
# Exit: 0 config printed, 2 wrong usage or a link that cannot be used, 3 Docker/kit problem.
set -euo pipefail

links=(); listen="127.0.0.1:1080"; engine=""; from_stdin=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --listen) listen="${2:?--listen needs HOST:PORT}"; shift ;;
    --sing-box) engine="${2:?--sing-box needs an .apk}"; shift ;;
    -) from_stdin=1 ;;
    vless://*) links+=("$1") ;;
    *) echo "error: '$1' is neither a vless:// link, '-' nor an option (--listen, --sing-box)" >&2; exit 2 ;;
  esac
  shift
done
if [[ "$from_stdin" -eq 1 ]]; then
  while IFS= read -r l; do l="${l%$'\r'}"; [[ -n "$l" ]] && links+=("$l"); done
fi
[[ "${#links[@]}" -gt 0 ]] || { echo "usage: bash mac/vless-to-singbox.sh 'vless://...' [...] | - < links.txt  [--listen HOST:PORT]" >&2; exit 2; }
for l in "${links[@]}"; do [[ "$l" == vless://* ]] || { echo "error: not a vless:// link on standard input" >&2; exit 2; }; done
[[ "$listen" =~ ^([0-9.]+|\[[0-9a-fA-F:]+\]|localhost):([0-9]{1,5})$ ]] || { echo "error: --listen '$listen' is not HOST:PORT" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
[[ -n "$engine" ]] || engine=$(find "$root/.private/downloads/router-kit" -name 'podkop-engine_*_aarch64_cortex-a53.apk' 2>/dev/null | sort | tail -n 1)
[[ -n "$engine" && -f "$engine" ]] || { echo "error: no podkop-engine package (run: bash tools/fetch-router-kit.sh)" >&2; exit 3; }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running (open -a Docker)" >&2; exit 3; }
image="${LOAD_IMAGE:-openwrt/rootfs:aarch64_generic-25.12.6}"

work=$(mktemp -d) || exit 3
cid=""
cleanup() { [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1; rm -rf -- "$work"; true; }   # work holds secrets
trap cleanup EXIT
chmod 700 "$work"

cid=$(docker run -d --network none --label vpn-ninja-test=1 "$image" sleep 600 2>/dev/null) || { echo "error: could not start the converter container" >&2; exit 3; }
docker cp "$engine" "$cid:/tmp/engine.apk" >/dev/null
docker exec "$cid" sh -c 'mkdir -p /x && apk extract --allow-untrusted --destination /x /tmp/engine.apk >/dev/null 2>&1 && test -x /x/usr/bin/sing-box' \
  || { echo "error: could not unpack $(basename "$engine")" >&2; exit 3; }

i=0
for l in "${links[@]}"; do   # each link goes in on standard input, never on a command line
  i=$((i + 1))
  if ! printf '%s\n' "$l" | docker exec -i "$cid" /x/usr/bin/sing-box tools decode-link > "$work/ob$i.json" 2> "$work/ob$i.err"; then
    echo "error: link $i cannot be used: $(grep -o 'error: .*' "$work/ob$i.err" | head -n 1 || true)" >&2; exit 2
  fi
  grep -h '^warning:' "$work/ob$i.err" | sed "s/^/link $i: /" >&2 || true   # what the link asks for and sing-box cannot do
done

python3 - "$work" "$i" "$listen" > "$work/config.json" <<'PY' || { echo "error: could not build the config" >&2; exit 2; }
import json, os, sys
work, n, listen = sys.argv[1], int(sys.argv[2]), sys.argv[3]
obs, seen = [], {}
for k in range(1, n + 1):
    o = json.load(open(os.path.join(work, f"ob{k}.json")))
    kind = "xhttp" if o.get("transport", {}).get("type") == "xhttp" else "vision"
    seen[kind] = seen.get(kind, 0) + 1
    o["tag"] = kind if seen[kind] == 1 else f"{kind}-{seen[kind]}"
    obs.append(o)
tags = [o["tag"] for o in obs]
host, port = listen.rsplit(":", 1)
cfg = {"log": {"level": "warn"},
       "inbounds": [{"type": "mixed", "tag": "in", "listen": host.strip("[]"), "listen_port": int(port)}],
       "outbounds": list(obs)}
if len(obs) > 1:
    cfg["outbounds"].append({"type": "urltest", "tag": "auto", "outbounds": tags,
                             "url": "https://www.gstatic.com/generate_204", "interval": "3m"})
cfg["route"] = {"final": "auto" if len(obs) > 1 else tags[0]}
print(json.dumps(cfg, indent=2))
PY
docker cp "$work/config.json" "$cid:/tmp/config.json" >/dev/null
if ! docker exec "$cid" /x/usr/bin/sing-box check -c /tmp/config.json > "$work/check.txt" 2>&1; then
  echo "error: sing-box check rejected the config: $(head -n 2 "$work/check.txt" | tr '\n' ' ')" >&2; exit 2
fi
cat "$work/config.json"
echo "converted $i link(s) with $(docker exec "$cid" /x/usr/bin/sing-box version | head -n 1); sing-box check: OK" >&2
