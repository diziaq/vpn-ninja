#!/bin/sh
# podkop-lists.sh v1.1 - which sites Podkop sends through the VPN (split routing, D-30): show them, or set them.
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
# v1.1: a one-label suffix such as aws is accepted, as Podkop's own check does (AWS sign-in uses <region>.signin.aws);
#       an empty list is written (v1.0 failed on it: grep found no line, 2026-12-11 review).
# Exit: 0 shown / applied / unchanged, 1 refused or failed, 2 wrong usage or Podkop not installed.

LIST_FILE=/etc/podkop/vpn-domains.lst
MARK=/etc/mode-switch.paused
action=""; domains=""; community="youtube"
while [ $# -gt 0 ]; do
  case "$1" in
    --show) action=show ;;
    --apply) action=apply ;;
    --domains) shift; domains="${1:-}" ;;
    --community) shift; community="${1:-}" ;;
    *) echo "error: unknown option '$1' (accepted: --show, --apply, --domains, --community)"; exit 2 ;;
  esac
  shift
done
[ -n "$action" ] || { echo "error: give --show or --apply"; exit 2; }
[ -x /usr/bin/podkop ] || { echo "error: Podkop is not installed (Router setup step 5)"; exit 2; }
end() { echo; echo "Status:     $1"; echo "==== END ===="; exit "$2"; }
echo "==== EVIDENCE ===="
echo "Script:     router/podkop-lists.sh v1.1 ($action)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"

show() {
  if [ -n "$(uci -q get podkop.main.fully_routed_ips)" ]; then echo "MODE everything"; else echo "MODE split"; fi
  if [ -f "$MARK" ]; then echo "PAUSED yes"; else echo "PAUSED no"; fi
  for c in $(uci -q get podkop.main.community_lists); do echo "COMMUNITY $c"; done
  for f in $(uci -q get podkop.main.local_domain_lists); do
    echo "FILE $f"
    [ -f "$f" ] && grep -v '^[[:space:]]*$' "$f" | sed 's/^/LIST /'
  done
}

if [ "$action" = show ]; then
  show
  end SHOWN 0
fi

# --apply: check the values first
for d in $domains; do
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
changed=""
[ "$new" = "$old" ] || changed="$changed list"
[ "$cur_comm" = "$want_comm" ] || changed="$changed community"
[ "$cur_files" = "$LIST_FILE" ] || changed="$changed list-file"
[ -z "$(uci -q get podkop.main.fully_routed_ips)" ] || changed="$changed everything->split"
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
uci commit podkop || end "FAILED (uci commit)" 1
sync
if [ -f "$MARK" ]; then
  echo "  the VPN is paused by the MODE switch: Podkop not restarted; the new lists apply when it is resumed"
else
  /etc/init.d/podkop restart >/dev/null 2>&1 || end "FAILED (Podkop did not restart)" 1
  echo "  Podkop restarted"
fi
show
end "APPLIED ($(printf '%s\n' "$new" | grep -c .) domains; community: ${community:-none})" 0
