#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2034,SC2154  # params.sh is found at run time and sets the parameters
# find-camouflage.sh v1.1 - list and rank camouflage-site candidates next to this server. Read-only.
#
# Why: Reality contacts its camouflage site for every client connection (CAMOUFLAGE.md). A small real website can
# ban the server for that load (server C's first site, 2026-12-05) or vanish (another customer's VPS, C's second
# site, failed in windows the same evening); a one-page "self-steal" site on its owner's own domain (like server
# A's) is built for such traffic. This lists every candidate in this server's /24 (one TLS visit per address, the
# light scan setup-server.sh also does; no wider scans) whose certificate name points back to its own address, with:
#   TLS 1.3 + HTTP/2, the X25519 key exchange (REALITY accepts X25519 or X25519MLKEM768; this OpenSSL may not offer
#   MLKEM, then that part is "not testable here"), the certificate (trusted, days left), the response time, the page
#   (HTTP code, size, links, server header), and a "self-steal-like" mark: a small page with at most 2 links, served
#   on its own name. Ranked: self-steal-like first, then trusted certificates with time left, then the fastest.
# Apply a pick with server/change-camouflage.sh --camouflage NAME (it re-checks the site 3 times before changing).
# Evidence: /root/EVIDENCE-find-camouflage-<time>.txt.
#
# v1.1: also stores the ranked list in /var/lib/vpn-ninja for change-camouflage.sh's fast swap (user's idea);
#       self-steal-like needs HTTP 200 and a trusted certificate (v1.0 also marked 301/401/403 pages and a self-signed
#       OpenVPN page on server C); the scan is stored in /var/lib/vpn-ninja and reused for --max-age days (user's idea).
# Usage (as root):  bash find-camouflage.sh [--net A.B.C] [--top N] [--rescan] [--max-age DAYS]
# From the Mac:     bash mac/run-on-server.sh --name C --ip <ip> --script server/find-camouflage.sh
# Time: about 2 minutes (the scan about 1, skipped when a stored scan is reused; then a few seconds per candidate).
# Exit: 0 at least one candidate, 1 none, 2 wrong usage.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
if [ -f "$here/params.sh" ]; then . "$here/params.sh"; else . "$here/../lib/params.sh"; fi
p_def net  --net opt text -  "the /24 to scan as A.B.C (default: this server's own)"
p_def top  --top opt int:1-254 15 "how many ranked candidates to show in detail"
p_def rescan  --rescan  bool -  -  "scan the /24 again even when a recent scan is stored"
p_def maxage  --max-age opt int:0-365 7 "days a stored scan is reused (0 = always scan)"
p_def cachedir --cache-dir opt text /var/lib/vpn-ninja "where the scan result is stored on this server"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
SCRIPT_VERSION="1.1"
STAMP=$(date -u +%Y%m%d-%H%M%S)
EVIDENCE="/root/EVIDENCE-find-camouflage-$STAMP.txt"
[ -w /root ] || EVIDENCE="/tmp/EVIDENCE-find-camouflage-$STAMP.txt"
exec > >(tee "$EVIDENCE") 2>&1
TEE_PID=$!   # waited for at the end: over SSH the session closes when this script exits, cutting tee's last lines
end() { echo; echo "Status: $1"; echo "==== END ===="; echo "EVIDENCE FILE: $EVIDENCE"; exec >&- 2>&-; wait "$TEE_PID" 2>/dev/null; exit "$2"; }
echo "==== EVIDENCE ===="
echo "Script:     find-camouflage.sh v$SCRIPT_VERSION"
echo "Run ID:     $STAMP"
echo "Host:       $(hostname -s)"
echo "Time:       $(date -u +%Y-%m-%dT%H:%M:%SZ) UTC"
echo "$P_SUMMARY"
echo "Expected time: about 2 minutes."

me=$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | grep -v '^10\.\|^172\.\(1[6-9]\|2[0-9]\|3[01]\)\.\|^192\.168\.' | head -n 1)
[ -n "$me" ] || me=$(curl -s -4 --max-time 8 https://checkip.amazonaws.com | tr -d '[:space:]')
if [ -z "$net" ]; then net=${me%.*}; fi
[[ "$net" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || end "FAILED: --net '$net' is not like A.B.C" 2
current=$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(sorted({(i["streamSettings"]["realitySettings"].get("dest") or "").rsplit(":",1)[0] for i in c["inbounds"] if i.get("streamSettings",{}).get("realitySettings")})[0])' /usr/local/etc/xray/config.json 2>/dev/null)
echo "This server: ${me:-unknown}; scanning $net.0/24; current camouflage: ${current:-none found}"

echo
echo "---- 1. Scan: TLS 1.3 + HTTP/2 sites whose name points back to their address ----"
cache="$cachedir/camouflage-scan-$net.tsv"   # lines "address name"; the details below are always checked fresh
cands=""
if [ "$rescan" -eq 0 ] && [ "$maxage" -gt 0 ] && [ -s "$cache" ] && [ -n "$(find "$cache" -mtime "-$maxage" 2>/dev/null)" ]; then
  cands=$(grep -E '^[0-9.]+ [^ ]+$' "$cache")
  echo "  reused the scan stored on $(date -u -r "$cache" +%Y-%m-%dT%H:%MZ) ($cache; younger than $maxage days; --rescan scans again)"
fi
if [ -z "$cands" ]; then
# shellcheck disable=SC2016  # the scan body runs in its own shell per address
cands=$(for i in $(seq 1 254); do [ "$net.$i" != "$me" ] && echo "$net.$i"; done | xargs -P 8 -I{} sh -c '
  out=$(echo | timeout 4 openssl s_client -connect "{}:443" -tls1_3 -alpn h2 2>/dev/null) || exit 0
  echo "$out" | grep -q "ALPN protocol: h2" || exit 0
  cn=$(printf "%s\n" "$out" | openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null | sed -n "s/.*CN=\([^,]*\).*/\1/p")
  case "$cn" in ""|\**|*" "*|localhost*) exit 0;; esac
  echo "$cn" | grep -q "\." || exit 0
  getent ahostsv4 "$cn" | awk "{print \$1}" | grep -qx "{}" && echo "{} $cn"' 2>/dev/null | sort -t. -k4,4n)
  if [ -n "$cands" ] && mkdir -p "$cachedir" 2>/dev/null; then
    t=$(mktemp "$cachedir/.scan.XXXXXX") && printf '%s\n' "$cands" > "$t" && mv -f "$t" "$cache" && echo "  scan stored in $cache (reused for $maxage days)"
  fi
fi
n=$(grep -c . <<< "$cands")
echo "  candidates: $n"
[ "$n" -gt 0 ] || end "NONE: no TLS 1.3 + h2 site in $net.0/24 whose name points back to it" 1

echo
echo "---- 2. Each candidate ----"
rows=""
while read -r ip cn; do
  [ -n "${cn:-}" ] || continue
  x25519=no; echo | timeout 6 openssl s_client -connect "$ip:443" -servername "$cn" -tls1_3 -groups X25519 >/dev/null 2>&1 && x25519=yes
  mlkem="not testable here"
  if openssl list -kem-algorithms 2>/dev/null | grep -qi mlkem768; then
    mlkem=no; echo | timeout 6 openssl s_client -connect "$ip:443" -servername "$cn" -tls1_3 -groups X25519MLKEM768 >/dev/null 2>&1 && mlkem=yes
  fi
  vr=$(echo | timeout 6 openssl s_client -connect "$ip:443" -servername "$cn" -verify_hostname "$cn" 2>/dev/null | sed -n 's/^Verify return code: \([0-9]*\).*/\1/p' | head -n 1)
  trusted=$([ "${vr:-1}" = 0 ] && echo yes || echo no)
  end_date=$(echo | timeout 6 openssl s_client -connect "$ip:443" -servername "$cn" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
  days=$(( ( $(date -d "$end_date" +%s 2>/dev/null || echo 0) - $(date +%s) ) / 86400 ))
  issuer=$(echo | timeout 6 openssl s_client -connect "$ip:443" -servername "$cn" 2>/dev/null | openssl x509 -noout -issuer -nameopt RFC2253 2>/dev/null | sed -n 's/.*O=\([^,]*\).*/\1/p;s/.*CN=\([^,]*\).*/\1/p' | head -n 1)
  page=$(mktemp)
  meta=$(curl -sk --max-time 10 --resolve "$cn:443:$ip" -o "$page" -D "$page.h" -w '%{http_code} %{size_download} %{time_appconnect} %{time_total}' "https://$cn/" 2>/dev/null || echo "000 0 0 0")
  read -r code size tls total <<< "$meta"
  links=$(grep -oi '<a [^>]*href' "$page" 2>/dev/null | wc -l | tr -d ' ')
  server=$(sed -n 's/^[Ss]erver: *//p' "$page.h" 2>/dev/null | tr -d '\r' | head -n 1)
  rm -f "$page" "$page.h"
  names=$(getent ahostsv4 "$cn" | awk '{print $1}' | sort -u | wc -l | tr -d ' ')
  selfsteal=no
  # a real self-steal page answers 200 with a trusted certificate (a 301, 401 or 403 page, or a self-signed one, is not)
  if [ "$code" = 200 ] && [ "$trusted" = yes ] && [ "${size%.*}" -gt 0 ] && [ "${size%.*}" -lt 20000 ] && [ "$links" -le 2 ] && [ "$names" -eq 1 ]; then selfsteal=yes; fi
  mark=""; [ "$cn" = "$current" ] && mark=" (current)"
  printf '  %-15s %s%s\n    TLS 1.3+h2 yes; X25519 %s; X25519MLKEM768 %s; certificate trusted %s, %s days left (%s)\n    page: HTTP %s, %s bytes, %s links, server "%s", TLS %.2fs, total %.2fs; name has %s address(es); self-steal-like: %s\n' \
    "$ip" "$cn" "$mark" "$x25519" "$mlkem" "$trusted" "$days" "${issuer:-?}" "$code" "${size%.*}" "$links" "${server:-none}" "$tls" "$total" "$names" "$selfsteal"
  score=$(( ( $([ "$selfsteal" = yes ] && echo 4 || echo 0) + $([ "$trusted" = yes ] && echo 2 || echo 0) + $([ "$days" -gt 30 ] && echo 1 || echo 0) ) * 100000 - $(awk -v t="$tls" 'BEGIN { printf "%d", t * 1000 }') ))
  [ "$x25519" = yes ] || score=-999999
  rows="$rows$score $cn $ip selfsteal=$selfsteal trusted=$trusted days=$days tls=${tls}s
"
done <<< "$cands"

echo
echo "---- 3. Ranking (self-steal-like first, then a trusted certificate with time left, then the fastest) ----"
ranked=$(sort -rn <<< "$rows" | sed '/^$/d' | head -n "$top")
i=0
while read -r score cn ip rest; do
  [ -n "${cn:-}" ] || continue
  i=$((i + 1))
  [ "$score" -lt 0 ] && rest="$rest  NOT USABLE: no X25519"
  printf '  %2d. %-40s %-15s %s%s\n' "$i" "$cn" "$ip" "$rest" "$([ "$cn" = "$current" ] && echo '  (current)')"
done <<< "$ranked"
best=$(awk '$1 >= 0 {print $2; exit}' <<< "$ranked")
# the ranked list, for change-camouflage.sh: it tries these in order for a fast swap (one line per usable candidate)
rankfile="$cachedir/camouflage-ranked-$net.tsv"
if mkdir -p "$cachedir" 2>/dev/null && t=$(mktemp "$cachedir/.rank.XXXXXX"); then
  { echo "# name address selfsteal trusted days - written by find-camouflage.sh $STAMP, read by change-camouflage.sh"
    sort -rn <<< "$rows" | awk '$1 >= 0 { for (i = 4; i <= 6; i++) sub(/^[a-z]+=/, "", $i); print $2, $3, $4, $5, $6 }'; } > "$t" && mv -f "$t" "$rankfile"
  echo "Ranked list stored in $rankfile (change-camouflage.sh uses it for $maxage days)."
fi
echo
if [ -n "$best" ]; then
  echo "To apply the first one (it is checked 3 times again before anything changes):"
  echo "  bash mac/run-on-server.sh --name <name> --ip <ip> --script server/change-camouflage.sh -- --camouflage $best"
  end "FOUND: $n candidate(s); first: $best" 0
fi
end "NONE USABLE: $n candidate(s), none with X25519" 1
