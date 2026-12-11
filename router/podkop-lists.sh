#!/bin/sh
# podkop-lists.sh v1.2 - which sites Podkop sends through the VPN (split routing, D-30): show them, or set them.
# POSIX sh, not bash: it runs on the router. From the computer (mac/routes.sh calls it):
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-lists.sh -- --show
#   bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-lists.sh -- --apply --domains "a.com b.org" [--community youtube]
# --show   read-only: everything or split, paused by the MODE switch or not, Podkop's own lists (community), our list
#          file and every domain in it. Machine-readable lines: MODE, PAUSED, COMMUNITY <name>, FILE <path>, LIST <domain>.
# --apply  split routing with exactly these domains (written to /etc/podkop/vpn-domains.lst, one per line, Podkop's
#          local_domain_lists) plus Podkop's lists named by --community (default youtube, maintained by Podkop); removes
#          "Fully Routed IPs" (everything through the VPN); Podkop restarted only when something changed (not while the
#          MODE switch pauses the VPN: then it takes effect on resume). Refuses while the settings storage is not ready
#          or unsaved changes are pending. Running it again with the same values changes nothing.
# v1.2: --direct-domains: a black list, sent direct even when a broader entry is on the VPN list (vk.com under com):
#       /etc/podkop/direct-domains.lst in a Podkop section vpnn_direct of type exclusion, whose rule Podkop 0.7.24 puts
#       before the VPN lists (configure_common_direct_route_rule); an empty black list removes the section (D-31).
# v1.1: a one-label suffix such as aws is accepted, as Podkop's own check does (AWS sign-in uses <region>.signin.aws);
#       an empty list is written (v1.0 failed on it: grep found no line, 2026-12-11 review).
# Exit: 0 shown / applied / unchanged, 1 refused or failed, 2 wrong usage or Podkop not installed.

LIST_FILE=/etc/podkop/vpn-domains.lst
DIRECT_FILE=/etc/podkop/direct-domains.lst   # the black list (v1.2)
DSEC=vpnn_direct                             # its Podkop section, type exclusion
MARK=/etc/mode-switch.paused
action=""; domains=""; direct=""; community="youtube"
while [ $# -gt 0 ]; do
  case "$1" in
    --show) action=show ;;
    --apply) action=apply ;;
    --domains) shift; domains="${1:-}" ;;
    --community) shift; community="${1:-}" ;;
    --direct-domains) shift; direct="${1:-}" ;;
    *) echo "error: unknown option '$1' (accepted: --show, --apply, --domains, --direct-domains, --community)"; exit 2 ;;
  esac
  shift
done
[ -n "$action" ] || { echo "error: give --show or --apply"; exit 2; }
[ -x /usr/bin/podkop ] || { echo "error: Podkop is not installed (Router setup step 5)"; exit 2; }
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
echo "==== EVIDENCE ===="
echo "Script:     router/podkop-lists.sh v1.2 ($action)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"

show() {
  if [ -n "$(uci -q get podkop.main.fully_routed_ips)" ]; then echo "MODE everything"; else echo "MODE split"; fi
  if [ -f "$MARK" ]; then echo "PAUSED yes"; else echo "PAUSED no"; fi
  for c in $(uci -q get podkop.main.community_lists); do echo "COMMUNITY $c"; done
  for f in $(uci -q get podkop.main.local_domain_lists); do
    echo "FILE $f"
    [ -f "$f" ] && grep -v '^[[:space:]]*$' "$f" | sed 's/^/LIST /'
  done
  if [ "$(uci -q get "podkop.$DSEC.connection_type")" = exclusion ]; then
    for f in $(uci -q get "podkop.$DSEC.local_domain_lists"); do [ -f "$f" ] && grep -v '^[[:space:]]*$' "$f" | sed 's/^/DIRECT /'; done
  fi
}

if [ "$action" = show ]; then
  show
  end SHOWN 0
fi

# --apply: check the values first
for d in $domains $direct; do
  case "$d" in ""|.*|*.|*..*|-*|*[!a-z0-9.-]*) echo "error: '$d' is not a domain: lower-case letters, digits, dots and dashes only"; exit 2 ;; esac   # one label is allowed (aws), as in Podkop
done
for c in $community; do
  case "$c" in *[!a-z0-9_]*) echo "error: '$c' is not a Podkop list name"; exit 2 ;; esac
done
state=$(readlink /overlay/.fs_state 2>/dev/null || cat /overlay/.fs_state 2>/dev/null || echo "?")
[ "$state" = 2 ] || { echo "  the settings storage is not ready (state $state): a change now would be lost; wait and run again"; end "REFUSED (storage not ready)" 1; }
[ -z "$(uci changes podkop 2>/dev/null)" ] || { echo "  Podkop has unsaved changes (from the browser?): revert them first (uci revert podkop)"; end "REFUSED (unsaved changes)" 1; }

new=$(for d in $domains; do echo "$d"; done | sort -u)
old=$( [ -f "$LIST_FILE" ] && sort -u "$LIST_FILE")
cur_comm=$(uci -q get podkop.main.community_lists | tr ' ' '\n' | sort -u | tr '\n' ' ')
want_comm=$(for c in $community; do echo "$c"; done | sort -u | tr '\n' ' ')
cur_files=$(uci -q get podkop.main.local_domain_lists)
newd=$(for d in $direct; do echo "$d"; done | sort -u)
oldd=$( [ -f "$DIRECT_FILE" ] && [ "$(uci -q get "podkop.$DSEC.connection_type")" = exclusion ] && sort -u "$DIRECT_FILE")
changed=""
[ "$new" = "$old" ] || changed="$changed list"
[ "$cur_comm" = "$want_comm" ] || changed="$changed community"
[ "$cur_files" = "$LIST_FILE" ] || changed="$changed list-file"
[ -z "$(uci -q get podkop.main.fully_routed_ips)" ] || changed="$changed everything->split"
[ "$newd" = "$oldd" ] || changed="$changed black-list"
if [ -z "$changed" ]; then show; end "UNCHANGED" 0; fi

echo "  changing:$changed"
mkdir -p /etc/podkop
tmpf="$LIST_FILE.new.$$"
{ for d in $new; do echo "$d"; done; } > "$tmpf" && mv -f "$tmpf" "$LIST_FILE" || { rm -f "$tmpf"; end "FAILED (list file)" 1; }   # v1.1: an empty list too
uci -q delete podkop.main.fully_routed_ips
uci -q delete podkop.main.community_lists
for c in $community; do uci add_list podkop.main.community_lists="$c"; done
uci -q delete podkop.main.local_domain_lists
uci add_list podkop.main.local_domain_lists="$LIST_FILE"
if [ -n "$newd" ]; then   # the black list: its own section of type exclusion (direct, ahead of the VPN lists)
  tmpd="$DIRECT_FILE.new.$$"
  { for d in $newd; do echo "$d"; done; } > "$tmpd" && mv -f "$tmpd" "$DIRECT_FILE" || { rm -f "$tmpd"; end "FAILED (black list file)" 1; }
  uci set "podkop.$DSEC=section"
  uci set "podkop.$DSEC.connection_type=exclusion"
  uci -q delete "podkop.$DSEC.local_domain_lists"
  uci add_list "podkop.$DSEC.local_domain_lists=$DIRECT_FILE"
else
  uci -q delete "podkop.$DSEC"; rm -f "$DIRECT_FILE"
fi
uci commit podkop || end "FAILED (uci commit)" 1
sync
if [ -f "$MARK" ]; then
  echo "  the VPN is paused by the MODE switch: Podkop not restarted; the new lists apply when it is resumed"
else
  /etc/init.d/podkop restart >/dev/null 2>&1 || end "FAILED (Podkop did not restart)" 1
  echo "  Podkop restarted"
fi
show
end "APPLIED ($(printf '%s\n' "$new" | grep -c .) domains, $(printf '%s\n' "$newd" | grep -c .) direct; community: ${community:-none})" 0
