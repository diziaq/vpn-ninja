#!/bin/sh
# podkop-set.sh v1.0 - Podkop set for "everything from the router's LAN through one Vision link" (Router setup step 5),
# instead of the browser form. POSIX sh, not bash: it runs on the router. From the computer:
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-set.sh --secret "Vision link (port 443)"
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-set.sh --secret "Vision link (port 443)" -- --dns-type udp --dns-server 77.88.8.8
# Needs: router/podkop-check.sh
#
# The link comes on standard input (run-on-router.sh --secret asks it hidden on the computer). It is never printed and
# never put on a command line or into a file other than Podkop's own settings (/etc/config/podkop).
# Checked before anything changes: vless://, port 443, security=reality, pbk= and sni= present; a fingerprint other than
# firefox (fp=chrome, or none) is set to fp=firefox (L52, L59, L72) and said so. Refused: the settings storage not
# ready (L61), unapplied changes in podkop (a LuCI page saved without Save & Apply).
# Sets: main.connection_type proxy, main.proxy_config_type url, main.proxy_string the link, no community lists,
# main.fully_routed_ips exactly the LAN range, settings.source_network_interfaces exactly br-lan, settings.dns_type,
# dns_server, bootstrap_dns_server 77.88.8.8. Then commits, enables Podkop at boot, restarts it and runs Podkop's global
# check summarised (router/podkop-check.sh, copied along by run-on-router.sh). With the same values again: nothing
# written, no restart ("ALREADY SET"), the check still runs. Paused by the MODE switch: saved, not started.
# Usage: sh podkop-set.sh [--lan-range A.B.C.0/24] [--dns-type dot|doh|udp] [--dns-server ADDR]  < link
#   --lan-range   default: the router's LAN address (network.lan.ipaddr) as x.y.z.0/24
#   --dns-type    default dot; --dns-server default 1.1.1.1 (fallback when DoT is unstable: --dns-type udp --dns-server 77.88.8.8)
# Exit: 0 applied or already set and the global check passed, 1 refused or the check failed, 2 wrong usage or Podkop
#       not installed.

lan_range=""; dns_type="dot"; dns_server="1.1.1.1"; bootstrap="77.88.8.8"
while [ $# -gt 0 ]; do
  case "$1" in
    --lan-range) lan_range="${2:-}"; shift 2 ;;
    --dns-type) dns_type="${2:-}"; shift 2 ;;
    --dns-server) dns_server="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "error: unknown option $1 (accepted: --lan-range A.B.C.0/24, --dns-type dot|doh|udp, --dns-server ADDR)"; exit 2 ;;
  esac
done
case "$dns_type" in dot|doh|udp) ;; *) echo "error: --dns-type must be dot, doh or udp"; exit 2 ;; esac
case "$dns_server" in ""|*[\ \']*) echo "error: --dns-server must be one address or name"; exit 2 ;; esac
if [ -z "$lan_range" ]; then
  lan_ip=$(uci -q get network.lan.ipaddr | sed 's|/.*||')
  lan_range=$(echo "$lan_ip" | sed -n 's/^\([0-9]*\.[0-9]*\.[0-9]*\)\.[0-9]*$/\1.0\/24/p')
fi
echo "$lan_range" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$' || { echo "error: --lan-range '$lan_range' is not like 10.77.0.0/24 (and network.lan.ipaddr gave none)"; exit 2; }
[ -x /usr/bin/podkop ] && [ -f /etc/config/podkop ] || { echo "error: Podkop is not installed (Router setup step 5: mac/router-kit-install.sh)"; exit 2; }

echo "==== EVIDENCE ===="
echo "Script:     router/podkop-set.sh v1.0"
echo "Parameters: --lan-range=$lan_range --dns-type=$dns_type --dns-server=$dns_server (bootstrap $bootstrap), link: hidden"
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }

state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
if [ "$state" != 2 ]; then
  echo "The settings storage is not marked ready (.fs_state $state): changes now could be discarded. Run router/state.sh;"
  echo "wait until it says READY. Never unplug the power meanwhile."
  end "REFUSED: storage not ready" 1
fi
if [ -n "$(uci changes podkop 2>/dev/null)" ]; then   # never shown: it may hold a link
  echo "Podkop has settings saved in the browser but not applied. Open Services -> Podkop and use Save & Apply, or"
  echo "discard them: in the browser 'Unsaved Changes' -> Revert, or on the router: uci revert podkop. Then run this again."
  end "REFUSED: unapplied changes in podkop" 1
fi

# the link: from standard input only (a terminal here would echo it, L63)
if [ -t 0 ]; then echo "The link is read from standard input. Run it from the computer: bash mac/run-on-router.sh ... --secret \"Vision link (port 443)\""; exit 2; fi
IFS= read -r link
link=$(printf '%s' "$link" | tr -d '\r')
why=""
case "$link" in vless://*) ;; *) why="not a vless:// link" ;; esac
case "$link" in *\'*) why="${why:-it contains a single quote}" ;; esac
hostport=$(printf '%s\n' "$link" | sed -e 's|^vless://||' -e 's|[?/#].*||' -e 's|^.*@||')
port=${hostport##*:}
q=$(printf '%s\n' "$link" | sed -e 's|#.*||' -e 's|^[^?]*||' -e 's|^?|\&|')   # the query, each parameter after an &
has() { case "$q&" in *"&$1"*) return 0 ;; esac; return 1; }
[ -n "$why" ] || [ "$port" = 443 ] || why="port ${port:-none}, not 443 (only the Vision link on port 443; 8443 is the XHTTP test link)"
[ -n "$why" ] || has 'security=reality&' || why="no security=reality"
[ -n "$why" ] || { has 'pbk=' && ! has 'pbk=&'; } || why="no pbk= (the server's public key)"
[ -n "$why" ] || { has 'sni=' && ! has 'sni=&'; } || why="no sni= (the camouflage name)"
if [ -n "$why" ]; then link=""; echo "The link was refused: $why. Nothing was changed."; end "REFUSED: link ($why)" 1; fi
fp=$(printf '%s&\n' "$q" | sed -n 's/.*&fp=\([^&]*\)&.*/\1/p')
if [ "$fp" != firefox ]; then
  if [ -n "$fp" ]; then link=$(printf '%s\n' "$link" | sed 's/\([?&]\)fp=[^&#]*/\1fp=firefox/')
  else link=$(printf '%s\n' "$link" | sed 's/^\([^#]*\)/\1\&fp=firefox/'); fi
  echo "Fingerprint ${fp:-none} changed to fp=firefox (only firefox passes on every network, L52/L59/L72); the link is not shown."
fi

# what is set, compared with the values in force (the link compared, never shown)
cur() { uci -q get "podkop.$1"; }
want() { [ "$(cur "$1")" = "$2" ] || printf "set podkop.%s='%s'\n" "$1" "$2"; }
batch=$(
  want main.connection_type proxy
  want main.proxy_config_type url
  [ "$(cur main.proxy_string)" = "$link" ] || printf "set podkop.main.proxy_string='%s'\n" "$link"
  [ -z "$(cur main.community_lists)" ] || echo "delete podkop.main.community_lists"
  [ "$(cur main.fully_routed_ips)" = "$lan_range" ] || printf "delete podkop.main.fully_routed_ips\nadd_list podkop.main.fully_routed_ips='%s'\n" "$lan_range"
  [ "$(cur settings.source_network_interfaces)" = br-lan ] || printf "delete podkop.settings.source_network_interfaces\nadd_list podkop.settings.source_network_interfaces='br-lan'\n"
  want settings.dns_type "$dns_type"
  want settings.dns_server "$dns_server"
  want settings.bootstrap_dns_server "$bootstrap"
)
names=$(printf '%s\n' "$batch" | sed -n -E 's/^(set|delete|add_list) podkop\.([a-z_.]*).*/\2/p' | sort -u | tr '\n' ' ')
paused=""; [ -f /etc/mode-switch.paused ] && paused=1
enabled=1; [ -n "$paused" ] || /etc/init.d/podkop enabled 2>/dev/null || enabled=""
echo "Settings: proxy, Connection URL with the link, Fully Routed IPs $lan_range only, source br-lan, no community lists,"
echo "          DNS $dns_type $dns_server, bootstrap $bootstrap."
if [ -z "$batch" ] && [ -n "$enabled" ]; then
  link=""; batch=""
  echo "Every value was already in place: nothing written, Podkop not restarted."
  result="ALREADY SET: nothing changed"
else
  if [ -n "$batch" ]; then
    if ! { printf '%s\n' "$batch" | uci batch && uci commit podkop; }; then
      link=""; batch=""; uci revert podkop 2>/dev/null; end "FAILED: uci could not write the settings" 1
    fi
    sync
    echo "Changed: $names"
  fi
  link=""; batch=""
  if [ -n "$paused" ]; then
    echo "The VPN is paused by the MODE switch since $(cat /etc/mode-switch.paused): settings saved, Podkop not started."
    end "APPLIED, Podkop paused by the MODE switch: flip it back (router/mode-switch.sh --show), then router/podkop-check.sh" 0
  fi
  [ -n "$enabled" ] || { /etc/init.d/podkop enable; echo "Podkop enabled at boot."; }
  /etc/init.d/podkop restart >/dev/null 2>&1
  echo "Podkop restarted; waiting 15 seconds for sing-box..."
  sleep 15
  result="APPLIED"
fi
link=""

echo
echo "---- Podkop's global check (router/podkop-check.sh) ----"
chk="$(dirname "$0")/podkop-check.sh"
if [ ! -f "$chk" ]; then
  echo "  router/podkop-check.sh is not next to this script: run it yourself (bash mac/run-on-router.sh ... --script router/podkop-check.sh)"
  end "$result; global check NOT RUN" 1
fi
out=$(sh "$chk" 2>&1); crc=$?
printf '%s\n' "$out" | sed -e '/^==== /d' -e '/^Script:/d' -e 's/^Status: /Check: /' -e 's/^/  /'
verdict=$(printf '%s\n' "$out" | sed -n 's/^Status: *//p' | tail -n 1)
[ "$crc" -eq 0 ] && end "$result; global check $verdict" 0
end "$result, BUT the global check: ${verdict:-no result}; a fresh start may need a minute: router/podkop-check.sh again" 1
