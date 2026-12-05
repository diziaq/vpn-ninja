#!/usr/bin/env bash
# shellcheck disable=SC2015  # "check && ok || bad": ok never fails
# Test for server/find-camouflage.sh on a private Docker network that stands in for a server's /24.
# Three TLS 1.3 + HTTP/2 sites (nginx): a one-page site on its own name (self-steal-like), a big page with many
# links, and one whose name does not point back to its address (must be left out). The scanner runs in the server
# test image with those names in /etc/hosts. Checks: the right two candidates, the self-steal-like one ranked first,
# the details (X25519, certificate days, links), the apply hint, and a /24 with no site. Needs Docker and the
# nginx:alpine image (pulled once).
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
image="vpn-ninja-test/ubuntu-systemd:24.04"
net="vpn-ninja-fc-$$"; sub=10.88.5
tmp=$(mktemp -d) || exit 2
ids=()
cleanup() { for c in "${ids[@]+"${ids[@]}"}"; do docker rm -f "$c" >/dev/null 2>&1; done; docker network rm "$net" >/dev/null 2>&1; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
docker build -q -t "$image" -f "$root/tools/test/docker/ubuntu-systemd.Dockerfile" "$root/tools/test/docker" >/dev/null
docker network create --subnet "$sub.0/24" "$net" >/dev/null

site() {   # IP NAME PAGE-FILE
  local d="$tmp/$2"; mkdir -p "$d"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 90 -subj "/CN=$2" \
    -addext "subjectAltName=DNS:$2" -keyout "$d/key.pem" -out "$d/cert.pem" >/dev/null 2>&1
  cp "$3" "$d/index.html"
  printf 'server { listen 443 ssl; http2 on; server_name %s; ssl_protocols TLSv1.3;\n  ssl_certificate /s/cert.pem; ssl_certificate_key /s/key.pem; root /s; }\n' "$2" > "$d/site.conf"
  ids+=("$(docker run -d --label vpn-ninja-test=1 --network "$net" --ip "$1" -v "$d:/s:ro" \
    -v "$d/site.conf:/etc/nginx/conf.d/default.conf:ro" nginx:alpine)")
}
printf '<html><body><p>Hello.</p></body></html>\n' > "$tmp/small.html"
{ echo '<html><body>'; for i in $(seq 1 400); do echo "<p><a href=\"/p$i\">page $i</a> some text to make the page bigger than twenty kilobytes</p>"; done; echo '</body></html>'; } > "$tmp/big.html"
site "$sub.10" small.test "$tmp/small.html"
site "$sub.11" big.test "$tmp/big.html"
site "$sub.12" mismatch.test "$tmp/small.html"
scanner=$(docker run -d --label vpn-ninja-test=1 --network "$net" --ip "$sub.200" "$image" sleep 900); ids+=("$scanner")
docker exec "$scanner" sh -c "printf '%s small.test\n%s big.test\n%s mismatch.test\n' $sub.10 $sub.11 $sub.99 >> /etc/hosts; mkdir -p /root/vpn-ninja"
docker cp "$root/server/find-camouflage.sh" "$scanner:/root/vpn-ninja/find-camouflage.sh" >/dev/null
docker cp "$root/lib/params.sh" "$scanner:/root/vpn-ninja/params.sh" >/dev/null
sleep 2

rc=0; docker exec "$scanner" bash /root/vpn-ninja/find-camouflage.sh --net "$sub" < /dev/null > "$tmp/run.out" 2>&1 || rc=$?
has() { grep -qE -- "$1" "$tmp/run.out"; }
[[ "$rc" -eq 0 ]] && has 'candidates: 2$' && has 'Status: FOUND: 2 candidate\(s\); first: small.test' \
  && ok "two candidates found, the name that does not point back left out" || { bad "scan (exit $rc)"; tail -n 30 "$tmp/run.out"; }
has '^ +1\. small\.test +10\.88\.5\.10 +selfsteal=yes' && has '^ +2\. big\.test +10\.88\.5\.11 +selfsteal=no' \
  && ok "ranking: the one-page site on its own name first" || { bad "ranking"; sed -n '/Ranking/,$p' "$tmp/run.out"; }
has 'small\.test' && has 'X25519 yes' && has 'certificate trusted no, (89|90) days left' && has '400 links' \
  && ok "details: X25519, certificate days, link count" || { bad "details"; sed -n '/Each candidate/,/Ranking/p' "$tmp/run.out"; }
! has 'mismatch\.test' && ok "mismatch.test never listed" || bad "mismatch.test listed"
has 'change-camouflage.sh -- --camouflage small.test' && ok "apply hint names the first pick" || bad "apply hint"
docker exec "$scanner" sh -c 'ls /root/EVIDENCE-find-camouflage-*.txt' >/dev/null 2>&1 && ok "evidence file in /root" || bad "no evidence"
rc=0; docker exec "$scanner" bash /root/vpn-ninja/find-camouflage.sh --net 10.88.6 < /dev/null > "$tmp/none.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'Status: NONE' "$tmp/none.out" && ok "an empty /24: NONE, exit 1" || { bad "empty net (exit $rc)"; tail -n 5 "$tmp/none.out"; }

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
