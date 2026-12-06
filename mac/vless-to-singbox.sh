#!/usr/bin/env bash
# shellcheck disable=SC2154  # engine, listen, image are set by p_def/p_complete (lib/params.sh)
# vless-to-singbox.sh v2.1 - convert vless:// links into a sing-box config.json, printed to standard output.
#
# Input (mandatory): one or more links as arguments, or "-" to read them from standard input, one per line
# (standard input keeps them out of the shell history). Output: a complete config on standard output, nothing else.
#
# Default (--mode tun): the safe whole-machine config. Every connection of the computer, DNS included, goes through the
# server; nothing leaks around the tunnel:
#   - a TUN interface (IPv4 and IPv6, auto_route, strict_route): all traffic enters sing-box, IPv6 cannot go around it;
#   - every DNS query is caught (hijack-dns) and answered by DNS over TLS to 1.1.1.1 *through the tunnel*, so the
#     local network and provider see no lookups and cannot fake answers; only IPv4 answers (no IPv6 detour);
#   - private and local addresses (router page, printers, Remote Desktop on the LAN) go direct;
#   - outbounds bind to the real interface (auto_detect_interface), so the tunnel never loops into itself;
#   - a local proxy on 127.0.0.1 only (mixed SOCKS/HTTP, default port 1080) for apps that want one.
#   macOS sends lookups to a resolver on the local subnet (the home router) around any TUN: while using this config,
#   set a resolver off the subnet: networksetup -setdnsservers Wi-Fi 1.1.1.1 (undo: ... Wi-Fi Empty).
#   It is for upstream sing-box (the macOS release; podkop-engine has no TUN), which has no XHTTP: XHTTP links are
#   left out with a note. Checked with --upstream (the upstream sing-box linux-arm64-musl release, in the container).
#   Run it as root (sudo sing-box run -c config.json). Do NOT use it on the employer's laptop next to GlobalProtect
#   or on the Russian PC (a full tunnel cuts Remote Desktop): there use --mode proxy.
# --mode proxy: only the local proxy (no TUN, no root); DNS of proxied connections is still resolved through the
# tunnel (DNS over TLS via the server), but apps that ignore the proxy go direct.
# One outbound per link (tag "vision" for TCP/Vision, "xhttp" for XHTTP); with two or more links an automatic choice
# between them (urltest "auto").
# Each link is converted by podkop-engine's own "sing-box tools decode-link" (the router kit's sing-box build, the
# parser Podkop uses on the router), run in an OpenWrt container; the result is checked with "sing-box check".
# XHTTP needs podkop-engine to run (upstream sing-box has no XHTTP). The output holds the server's keys: redirect
# it to a private file (chmod 600), never into git or a chat. Messages go to standard error.
#
# Usage:  bash mac/vless-to-singbox.sh --sing-box ENGINE.apk --upstream SING-BOX.tar.gz - < links.txt > config.json
#         bash mac/vless-to-singbox.sh --sing-box ENGINE.apk --mode proxy 'vless://...' ['vless://...'] > config.json
#         [--listen HOST:PORT]; no link given on a terminal: asked one by one, hidden;
#         VPN_SING_BOX and VPN_UPSTREAM also supply --sing-box and --upstream)
# Test the result: bash mac/test-singbox-config.sh config.json --sing-box ENGINE.apk --log-dir DIR
# Needs: Docker running.
# v2.1: --fingerprint sets the TLS fingerprint of every link (C's links say chrome; firefox is the one that worked on
#       2026-12-05, L59); the default keeps the link's.
# v2.0: default is the safe TUN config (all traffic and DNS through the server, IPv6 caught, LAN direct);
#       XHTTP links left out in tun mode (upstream sing-box has none); --upstream checks the tun config;
#       --mode proxy keeps a proxy-only config, now with DNS through the tunnel too; --listen must be a loopback address.
# v1.1: parameters via lib/params.sh: --sing-box is required (no lookup in .private/); links asked when missing.
# Exit: 0 config printed, 2 wrong usage or a link that cannot be used, 3 Docker/kit problem.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
p_def engine --sing-box opt  file "-" "podkop-engine (the router kit's sing-box build), an OpenWrt .apk"
p_def mode   --mode     opt  enum:tun\|proxy tun "tun: whole machine, DNS included, through the server (needs root); proxy: local proxy only"
p_def upstream --upstream opt file - "upstream sing-box release for linux-arm64-musl (.tar.gz): checks the tun config"
p_def fp     --fingerprint opt enum:link\|chrome\|firefox\|safari\|ios\|android\|edge\|360\|qq\|random\|randomized link "TLS fingerprint for every link (link: as the link says)"
p_def listen --listen   opt  port 127.0.0.1:1080 "local proxy address in the config (loopback only)"
p_def image  --image    opt  text openwrt/rootfs:aarch64_generic-25.12.6 "container image for the converter"
p_rest
P_USAGE_EXTRA="Links: one or more vless:// arguments, or - to read them from standard input (one per line); asked (hidden) when none is given."
p_kind --sing-box req
p_parse "$@"
[[ "$(p_value --mode)" == proxy ]] || p_kind --upstream req
links=(); from_stdin=0
for a in "${P_REST[@]+"${P_REST[@]}"}"; do
  case "$a" in -) from_stdin=1 ;; vless://*) links+=("$a") ;; *) echo "error: '$a' is neither a vless:// link nor '-'" >&2; exit 2 ;; esac
done
P_REST=()   # the links are secrets: keep them out of the summary line
p_complete
case "${listen%:*}" in 127.*|localhost|\[::1\]) ;; *) echo "error: --listen '$listen' is not a loopback address (an open proxy would let others use the tunnel)" >&2; exit 2 ;; esac
if [[ "$from_stdin" -eq 1 ]]; then
  while IFS= read -r l; do l="${l%$'\r'}"; [[ -n "$l" ]] && links+=("$l"); done
fi
if [[ "${#links[@]}" -eq 0 ]] && p_interactive; then   # pre-flight question for the link, hidden like a password
  while :; do
    printf '  vless:// link (input hidden; Enter on an empty line ends): ' >&2; IFS= read -rs l < /dev/tty || l=""; echo >&2
    [[ -z "$l" ]] && break
    [[ "$l" == vless://* ]] && links+=("$l") || echo "  not a vless:// link" >&2
  done
fi
[[ "${#links[@]}" -gt 0 ]] || { echo "error: no link given (arguments, - with standard input, or the question on a terminal)" >&2; exit 2; }
for l in "${links[@]}"; do [[ "$l" == vless://* ]] || { echo "error: not a vless:// link on standard input" >&2; exit 2; }; done
echo "Links: ${#links[@]} (not shown)" >&2
docker info >/dev/null 2>&1 || { echo "error: Docker is not running (open -a Docker)" >&2; exit 3; }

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
if [[ "$mode" == tun ]]; then   # unpack upstream sing-box: it checks the tun config (podkop-engine has no TUN)
  docker cp "$upstream" "$cid:/tmp/upstream.tar.gz" >/dev/null
  docker exec "$cid" sh -c 'mkdir -p /u && tar -xzf /tmp/upstream.tar.gz -C /u && mv /u/*/sing-box /u/sing-box && /u/sing-box version >/dev/null' \
    || { echo "error: could not run $(basename "$upstream") (needs the linux-arm64-musl release)" >&2; exit 3; }
fi

python3 - "$work" "$i" "$listen" "$mode" "$fp" > "$work/config.json" <<'PY' || exit 2
import json, os, sys
work, n, listen, mode, fp = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
obs, seen = [], {}
for k in range(1, n + 1):
    o = json.load(open(os.path.join(work, f"ob{k}.json")))
    if fp != "link" and o.get("tls", {}).get("utls") is not None:
        o["tls"]["utls"]["fingerprint"] = fp
    kind = "xhttp" if o.get("transport", {}).get("type") == "xhttp" else "vision"
    if mode == "tun" and kind == "xhttp":
        print(f"link {k}: XHTTP left out (upstream sing-box, which runs the tun config, has no XHTTP)", file=sys.stderr)
        continue
    seen[kind] = seen.get(kind, 0) + 1
    o["tag"] = kind if seen[kind] == 1 else f"{kind}-{seen[kind]}"
    obs.append(o)
if not obs:
    sys.exit("error: no link usable in tun mode (only XHTTP); use --mode proxy with podkop-engine")
tags = [o["tag"] for o in obs]
proxy = "auto" if len(obs) > 1 else tags[0]
host, port = listen.rsplit(":", 1)
inbounds = [{"type": "mixed", "tag": "in", "listen": host.strip("[]"), "listen_port": int(port)}]
if mode == "tun":
    inbounds.insert(0, {"type": "tun", "tag": "tun-in", "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
                        "auto_route": True, "strict_route": True})
outbounds = list(obs)
if len(obs) > 1:
    outbounds.append({"type": "urltest", "tag": "auto", "outbounds": tags,
                      "url": "https://www.gstatic.com/generate_204", "interval": "3m"})
outbounds.append({"type": "direct", "tag": "direct"})
cfg = {"log": {"level": "warn"},
       # remote: every lookup, DNS over TLS through the tunnel. bootstrap: only for a server given by name in a link
       # (the server's own name is the one lookup that cannot go through the tunnel it is needed for).
       "dns": {"servers": [{"type": "tls", "tag": "remote", "server": "1.1.1.1", "detour": proxy},
                           {"type": "udp", "tag": "bootstrap", "server": "1.1.1.1"}],
               "final": "remote", "strategy": "ipv4_only"},
       "inbounds": inbounds,
       "outbounds": outbounds,
       "route": {"rules": [{"action": "sniff"},
                           {"protocol": "dns", "action": "hijack-dns"},
                           {"ip_is_private": True, "outbound": "direct"}],
                 "final": proxy,
                 "default_domain_resolver": "bootstrap"}}
if mode == "tun":
    cfg["route"]["auto_detect_interface"] = True
print(json.dumps(cfg, indent=2))
PY
docker cp "$work/config.json" "$cid:/tmp/config.json" >/dev/null
checker=/x/usr/bin/sing-box; [[ "$mode" == tun ]] && checker=/u/sing-box
if ! docker exec "$cid" "$checker" check -c /tmp/config.json > "$work/check.txt" 2>&1; then
  echo "error: sing-box check rejected the config: $(head -n 2 "$work/check.txt" | tr '\n' ' ')" >&2; exit 2
fi
cat "$work/config.json"
echo "converted $i link(s), mode $mode, checked with $(docker exec "$cid" "$checker" version | head -n 1): OK" >&2
