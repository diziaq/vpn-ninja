#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2034,SC2154  # params.sh is found at run time and sets the parameters
# change-camouflage.sh v1.3 - give a server a new Reality camouflage site, keeping its keys and client IDs.
#
# For a server whose camouflage site it can no longer reach: every client handshake then hangs (server C,
# 2026-12-05, LESSONS L55; found by server/reality-check.sh). Steps:
#   1. the new site: --camouflage NAME, or a scan of this server's /24 for TLS 1.3 + h2 sites whose name points
#      back to their address (as setup-server.sh does), skipping the current one; a candidate must answer from
#      this server 3 times in a row;
#   2. with --yes (or a "yes" typed at the question): backup of the config and the links file, the new site as
#      "dest" and "serverNames" of every Reality inbound, "xray run -test", restart, and proof that each port
#      passes a TLS visit on to the new site; any failure restores the backup and restarts Xray;
#   3. the links file: only the sni= value changes. The clients need the new links (or just the new SNI) from
#      the password manager afterwards: read them in an SSH session with cat /root/vpn-links.txt.
# Nothing secret is printed. Evidence: /root/EVIDENCE-camouflage-<time>.txt.
#
# v1.3: a closed SSH session no longer stops the change half-way (on C the restart cut the session before the proof
#       and the links update); the site already set: verifies the relays and brings the links' sni in line.
# v1.2: without --camouflage it tries find-camouflage.sh's stored ranked list first (fast swap to a healthy site,
#       user's idea, 2026-12-05); the /24 scan only when no list is younger than --max-age days.
# v1.1: waits for its log copy before exiting (v1.0's last lines, the result, were lost over SSH on server C).
# Usage (as root):  bash change-camouflage.sh [--camouflage NAME] [--yes] [--dry-run]
# From the Mac:     bash mac/run-on-server.sh --name C --ip <ip> --script server/change-camouflage.sh [-- --dry-run]
# Time: with --camouflage or a stored ranked list about 30 seconds; with the scan about 2 minutes more.
# Exit: 0 changed (or, with --dry-run, a site found), 1 no change made (reason printed), 2 wrong usage.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
if [ -f "$here/params.sh" ]; then . "$here/params.sh"; else . "$here/../lib/params.sh"; fi
p_def camo    --camouflage opt  text - "new camouflage site name (default: scan this server's /24)"
p_def yes     --yes        bool -    - "apply without asking"
p_def dry     --dry-run    bool -    - "only find and check a site; change nothing"
p_def conf    --config     opt  file /usr/local/etc/xray/config.json "Xray config"
p_def links   --links      opt  text /root/vpn-links.txt "client links file (sni= is updated)"
p_def net     --net        opt  text - "the /24 whose ranked list or scan is used, as A.B.C (default: this server's own)"
p_def cachedir --cache-dir opt  text /var/lib/vpn-ninja "where find-camouflage.sh stores its ranked list"
p_def maxage  --max-age    opt  int:0-365 7 "days a stored ranked list is used (0 = always scan)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
SCRIPT_VERSION="1.3"
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-camouflage-$STAMP.txt"
[ -w /root ] || EVIDENCE="/tmp/EVIDENCE-camouflage-$STAMP.txt"
XRAY=$(command -v xray || echo /usr/local/bin/xray)
exec > >(tee "$EVIDENCE") 2>&1
TEE_PID=$!   # waited for at the end: over SSH the session closes when this script exits, cutting tee's last lines
echo "==== EVIDENCE ===="
echo "Script:     change-camouflage.sh v$SCRIPT_VERSION"
echo "Run ID:     $STAMP"
echo "Host:       $(hostname -s)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
echo "$P_SUMMARY"
end() { echo; echo "Status: $1"; echo "==== END ===="; echo "EVIDENCE FILE: $EVIDENCE"; exec >&- 2>&-; wait "$TEE_PID" 2>/dev/null; exit "$2"; }
[ "$(id -u)" -eq 0 ] || end "FAILED: run as root" 2
[ -x "$XRAY" ] || end "FAILED: xray not found" 1

check_target() {   # NAME [ADDRESS] -> TLS 1.3 + HTTP/2 with this name as SNI, from this server (8 s)
  local out
  out=$(echo | timeout 8 openssl s_client -connect "${2:-$1}:443" -servername "$1" -tls1_3 -alpn h2 2>/dev/null) || return 1
  grep -q "ALPN protocol: h2" <<< "$out" && grep -q "TLSv1.3" <<< "$out"
}
steady() {   # NAME -> answers 3 times in a row, and a page comes back over HTTPS
  local i
  for i in 1 2 3; do check_target "$1" || return 1; done
  curl -s -o /dev/null --max-time 8 -w '%{http_code}' "https://$1/" | grep -Eq '^[23]'
}
relay_ok() {   # PORT NAME -> a TLS visit to this server's port is passed on to NAME
  curl -s -o /dev/null --connect-timeout 8 --max-time 10 --resolve "$2:$1:127.0.0.1" "https://$2:$1/"
}
sync_links() {   # NAME -> every link's sni= set to NAME (the links belong to this server); prints the count
  [ -f "$links" ] || { echo "  links file $links: not found"; return 0; }
  sed -i "s/sni=[^&#]*/sni=$1/g" "$links"
  echo "  links file: sni = $1 in $(grep -c "sni=$1" "$links") link(s) (not printed)"
}

old=$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(sorted({(i["streamSettings"]["realitySettings"].get("dest") or i["streamSettings"]["realitySettings"]["target"]).rsplit(":",1)[0] for i in c["inbounds"] if i.get("streamSettings",{}).get("realitySettings")})[0])' "$conf" 2>/dev/null)
ports=$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(" ".join(str(i["port"]) for i in c["inbounds"] if i.get("streamSettings",{}).get("realitySettings")))' "$conf" 2>/dev/null)
[ -n "$old" ] && [ -n "$ports" ] || end "FAILED: no Reality inbound in $conf" 2
echo "Current camouflage site: $old (ports $ports)"
echo "Expected time: about 30 seconds$([ -z "$camo" ] && echo ', plus about 2 minutes for the scan')."

echo
echo "---- 1. The new camouflage site ----"
new=""
if [ -n "$camo" ]; then
  if [ "$camo" = "$old" ]; then   # idempotent: verify the effective state and bring the links in line
    echo "  $camo is already the camouflage site: checking Xray, the relay per port and the links file"
    [ "$(systemctl is-active xray)" = active ] || end "ALREADY SET, BUT Xray is not active" 1
    for p in $ports; do relay_ok "$p" "$camo" || end "ALREADY SET, BUT port $p does not pass a TLS visit on to $camo" 1
      echo "  port $p: a TLS visit is passed on to $camo"; done
    sync_links "$camo"
    end "ALREADY SET: $camo (ports $ports relay; links in line)" 0
  fi
  if steady "$camo"; then new="$camo"; echo "  $camo answers TLS 1.3 + h2 from this server, 3 of 3, and serves a page"
  else end "NO CHANGE: $camo does not answer TLS 1.3 + h2 steadily from this server" 1; fi
else
  pub=$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | grep -v '^10\.\|^172\.\(1[6-9]\|2[0-9]\|3[01]\)\.\|^192\.168\.' | head -n 1)
  [ -n "$pub" ] || pub=$(curl -s -4 --max-time 8 https://checkip.amazonaws.com | tr -d '[:space:]')
  [ -n "$net" ] || net=${pub%.*}
  rankfile="$cachedir/camouflage-ranked-$net.tsv"
  cands=""
  if [ "$maxage" -gt 0 ] && [ -s "$rankfile" ] && [ -n "$(find "$rankfile" -mtime "-$maxage" 2>/dev/null)" ]; then
    cands=$(awk '!/^#/ && NF >= 2 {print $2, $1}' "$rankfile")   # "address name", best first
    echo "  using the ranked list of find-camouflage.sh from $(date -u -r "$rankfile" +%Y-%m-%dT%H:%MZ) ($rankfile): $(grep -c . <<< "$cands") candidate(s), best first"
  fi
fi
if [ -z "$camo" ] && [ -z "$cands" ]; then
  echo "  scanning $net.0/24 for TLS 1.3 sites hosted next to this server (about 1 minute)..."
  # shellcheck disable=SC2016  # the scan body runs in its own shell per address
  cands=$(for i in $(seq 1 254); do [ "$net.$i" != "$pub" ] && echo "$net.$i"; done | xargs -P 8 -I{} sh -c '
    out=$(echo | timeout 4 openssl s_client -connect "{}:443" -tls1_3 -alpn h2 2>/dev/null) || exit 0
    echo "$out" | grep -q "ALPN protocol: h2" || exit 0
    cn=$(printf "%s\n" "$out" | openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null | sed -n "s/.*CN=\([^,]*\).*/\1/p")
    case "$cn" in ""|\**|*" "*|localhost*) exit 0;; esac
    echo "$cn" | grep -q "\." || exit 0
    getent ahostsv4 "$cn" | awk "{print \$1}" | grep -qx "{}" && echo "{} $cn"' 2>/dev/null)
  echo "  candidates (address and name whose name points back to it): $(grep -c . <<< "$cands")"
fi
if [ -z "$camo" ]; then
  while read -r ip cn; do
    [ -n "${cn:-}" ] && [ "$cn" != "$old" ] || continue
    if steady "$cn"; then new="$cn"; echo "  chosen: $cn ($ip): TLS 1.3 + h2 from this server, 3 of 3, serves a page"; break
    else echo "  skipped: $cn ($ip): not steady from this server"; fi
  done <<< "$cands"
  [ -n "$new" ] || end "NO CHANGE: no neighbour qualifies; rerun with --camouflage NAME (a TLS 1.3 + h2 site)" 1
fi
[ "$dry" -eq 1 ] && end "DRY RUN: $new would replace $old; nothing changed" 0

if [ "$yes" -ne 1 ]; then
  if [ -t 0 ]; then
    printf '\nReplace the camouflage site %s with %s on ports %s, and restart Xray? Clients then need the new sni. [yes/no] ' "$old" "$new" "$ports"
    read -r answer
    [ "$answer" = yes ] || end "NO CHANGE: not confirmed" 1
  else end "NO CHANGE: no terminal to confirm; rerun with --yes" 1; fi
fi

echo
echo "---- 2. Change, test, restart, prove ----"
# Restarting Xray can cut this very SSH session (when the operator's VPN runs through this server, as on C
# 2026-12-05). From here on a hang-up must not stop the job half-way: keep going, write to the evidence file only.
trap '' PIPE
trap 'exec >&- 2>&-; wait "$TEE_PID" 2>/dev/null; exec >>"$EVIDENCE" 2>&1; echo "  (the SSH session closed; going on, the result is in $EVIDENCE)"' HUP
cp -p "$conf" "$conf.bak-$STAMP" && echo "  backup: $conf.bak-$STAMP"
[ -f "$links" ] && cp -p "$links" "$links.bak-$STAMP" && echo "  backup: $links.bak-$STAMP"
rollback() {
  echo "  ROLLBACK: $1"
  cp -p "$conf.bak-$STAMP" "$conf"; [ -f "$links.bak-$STAMP" ] && cp -p "$links.bak-$STAMP" "$links"
  systemctl restart xray; sleep 2
  echo "  restored the backup; Xray: $(systemctl is-active xray)"
  end "FAILED, ROLLED BACK: $1" 1
}
python3 - "$conf" "$new" <<'PY' || rollback "could not edit the config"
import json, os, sys
p, new = sys.argv[1], sys.argv[2]
c = json.load(open(p))
for i in c["inbounds"]:
    r = i.get("streamSettings", {}).get("realitySettings")
    if r:
        r.pop("target", None)
        r["dest"] = f"{new}:443"
        r["serverNames"] = [new]
st = os.stat(p)
tmp = p + ".new"
json.dump(c, open(tmp, "w"), indent=2)
os.chown(tmp, st.st_uid, st.st_gid); os.chmod(tmp, st.st_mode & 0o777)
os.replace(tmp, p)
PY
"$XRAY" run -test -c "$conf" >/dev/null 2>&1 || rollback "xray run -test rejected the new config"
echo "  config: dest and serverNames set to $new; xray run -test: OK"
systemctl restart xray; sleep 3
[ "$(systemctl is-active xray)" = active ] || rollback "Xray did not start"
for p in $ports; do
  relay_ok "$p" "$new" || rollback "port $p does not pass a TLS visit on to $new"
  echo "  port $p: a TLS visit is passed on to $new"
done
sync_links "$new"
echo
echo "Next: in an SSH session, cat $links; replace the links in the password manager and in every client"
echo "(in v2rayN: edit the server, SNI = $new; or delete and re-import the link)."
end "CHANGED: $old -> $new (ports $ports)" 0
