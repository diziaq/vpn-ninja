#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2329  # "check && ok || bad": ok never fails; cleanup runs from the EXIT trap
# Test for mac/diagnose-links.sh (bash from Homebrew, as the script requires).
# A throwaway Xray server (Vision on 443, XHTTP on 8443, Reality with www.microsoft.com as camouflage) runs in a
# container with both ports published on 127.0.0.1; its links are generated here (no real secrets). Needs Docker,
# internet (camouflage site, download source) and the macOS client programs in .private/work/downloads/macos/.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
cid=""; rs=""; stall=""
# shellcheck source=tools/test/lib-test-xray.sh
. "$root/tools/test/lib-test-xray.sh"   # xs_range_server only
cleanup() { set +e; [[ -n "$cid" ]] && docker rm -f "$cid" >/dev/null 2>&1; [[ -n "$rs" ]] && kill "$rs" 2>/dev/null; [[ -n "$stall" ]] && kill "$stall" 2>/dev/null; rm -rf -- "$tmp"; true; }
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }
zip=$(find "$root/.private/work/downloads" -maxdepth 2 -name 'Xray-linux-arm64-v8a.zip' | sort | tail -n 1)
[[ -n "$zip" ]] || { echo "error: no Xray-linux-arm64-v8a.zip under .private/work/downloads" >&2; exit 3; }
unzip -q -o "$zip" xray -d "$tmp/srv"

rs=$(xs_range_server 20490)   # downloads from this Mac, not from a public test file (HTTP 429 when asked too often)
export VPN_PROBE_URL="http://host.docker.internal:20490/1Gb.dat"
echo "Throwaway Xray server..."
cid=$(docker run -d --label vpn-ninja-test=1 -p 127.0.0.1:20443:443 -p 127.0.0.1:28443:8443 openwrt/rootfs:aarch64_generic-25.12.6 sleep 1800 2>/dev/null)
docker cp "$tmp/srv/xray" "$cid:/usr/bin/xray" >/dev/null
keys=$(docker exec "$cid" /usr/bin/xray x25519)
priv=$(sed -nE 's/^Private[^:]*: *//p' <<< "$keys" | head -n 1)
pub=$(sed -nE 's/^(Password|Public)[^:]*: *//p' <<< "$keys" | head -n 1)
uuid=$(docker exec "$cid" /usr/bin/xray uuid)
[[ -n "$priv" && -n "$pub" && -n "$uuid" ]] || { echo "error: could not make test keys" >&2; exit 3; }
cat > "$tmp/server.json" <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "www.microsoft.com:443",
     "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123", "mode": "auto"}, "security": "reality",
     "realitySettings": {"dest": "www.microsoft.com:443", "serverNames": ["www.microsoft.com"], "privateKey": "$priv", "shortIds": ["ab12"]}}}],
 "outbounds": [{"protocol": "freedom", "settings": {"finalRules": [{"action": "allow", "ip": ["192.168.65.0/24"]}]}}]}
EOF
docker cp "$tmp/server.json" "$cid:/tmp/server.json" >/dev/null
docker exec -d "$cid" sh -c '/usr/bin/xray run -c /tmp/server.json > /tmp/xray.log 2>&1'
sleep 2
{ echo ""
  echo "vless://$uuid@127.0.0.1:20443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=ab12&type=tcp#test-vision"
  echo "   "
  echo "vless://$uuid@127.0.0.1:28443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=ab12&type=xhttp&path=%2Ft123&mode=auto#test-xhttp"
  echo ""; } > "$tmp/links.txt"

echo "diagnose-links.sh (bash $BASH_VERSION)..."
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints "chrome" --bytes 500K --bin-dir "$root/.private/work/downloads/macos" --log-dir "$tmp/out" > "$tmp/run.out" 2>&1 || rc=$?
log=$(find "$tmp/out" -name 'EVIDENCE-diagnose-links-*.txt' | head -n 1)
[[ "$rc" -eq 0 ]] && grep -q '^Status: PASS: every link has a working tunnel' "$tmp/run.out" && ok "two links, empty lines skipped: PASS" || { bad "run (exit $rc)"; tail -n 25 "$tmp/run.out"; }
[[ "$(grep -c '^== link' "$tmp/run.out")" -eq 2 ]] && ok "exactly 2 links diagnosed" || bad "link count"
[[ "$(grep -c 'TCP: 3/3 connected' "$tmp/run.out")" -eq 2 ]] && ok "TCP reachability for both" || bad "TCP lines"
grep -q 'TLS via the address: camouflage answers .*certificate valid for www.microsoft.com' "$tmp/run.out" && ok "TLS through the address reaches the camouflage site" || bad "TLS check"
grep -q 'PASS  xray fp=chrome' "$tmp/run.out" && [[ "$(grep -c 'PASS  xray fp=chrome' "$tmp/run.out")" -eq 2 ]] && ok "Xray tunnel: Vision and XHTTP" || bad "Xray tunnels"
grep -q 'PASS  sing-box fp=chrome' "$tmp/run.out" && grep -q 'skip  sing-box: no XHTTP' "$tmp/run.out" && ok "sing-box: Vision passes, XHTTP skipped with the reason" || bad "sing-box lines"
[[ -n "$log" ]] && ! grep -q "$uuid\|$pub" "$log" "$tmp/run.out" && ok "id and public key appear nowhere in output or log" || bad "secret in output or log"
printf 'not-a-link\n' > "$tmp/bad.txt"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/bad.txt" --bin-dir "$root/.private/work/downloads/macos" --log-dir "$tmp/out2" > "$tmp/bad.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'not a vless:// link, skipped' "$tmp/bad.out" && ok "a non-link line is reported and fails the run" || bad "non-link line (exit $rc)"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints opera --bin-dir "$root/.private/work/downloads/macos" --log-dir "$tmp/out3" > /dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] && ok "unknown fingerprint rejected" || bad "unknown fingerprint (exit $rc)"

# v1.5/v1.6: --services and --name; a comment line is skipped; criterion lines per client; with --services the
# Windows kit's variant rule (exit = server, series >= N-1 of N, download, A >= 80 %); X, C, B are only reported.
# The test server's exit address is this Mac's, not 127.0.0.1: --exit-check off, except in the exit-check case.
kit=(--bytes 500K --series 2 --series-gap 1 --series-url https://www.wikipedia.org/ --bin-dir "$root/.private/work/downloads/macos")
printf '# test list\nX https://www.wikipedia.org/\nA https://www.example.com/\nB http://127.0.0.1:9/\n' > "$tmp/svc.txt"
{ echo "# a comment line"; cat "$tmp/links.txt"; } > "$tmp/links-c.txt"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links-c.txt" --fingerprints chrome --services "$tmp/svc.txt" --name phase2b-tunnel --exit-check off \
  "${kit[@]}" --log-dir "$tmp/out8" > "$tmp/svc.out" 2>&1 || rc=$?
slog=$(find "$tmp/out8" -name 'EVIDENCE-phase2b-tunnel-*.txt' | head -n 1)
[[ "$rc" -eq 0 && -n "$slog" ]] && grep -q '^Status:     PASS' "$slog" && grep -q '^Machine:    [0-9a-f]\{12\}' "$slog" && [[ "$(grep -c '^== link' "$slog")" -eq 2 ]] \
  && ok "--name, comment line skipped, header with machine hash, PASS" || { bad "services run (exit $rc)"; tail -n 20 "$tmp/svc.out"; }
[[ "$(grep -c 'services: X 1/1, A 1/1, B 0/1' "$slog")" -eq 3 ]] && [[ "$(grep -c 'series to https://www.wikipedia.org/: 2/2 OK' "$slog")" -eq 3 ]] \
  && grep -q 'Criterion xray-vision: PASS (passing: link1/chrome)' "$slog" && grep -q 'Criterion sing-box-vision: PASS (passing: link1/chrome)' "$slog" \
  && [[ "$(grep -c 'PASS  .* fp=chrome: exit, series 2/2, download, blocked (A) 1/1' "$slog")" -eq 3 ]] \
  && ok "3 tunnels: series, services, PASS by the Windows rule; criterion lines for xray and sing-box" || { bad "service lines"; grep -n 'services\|series\|Criterion\|PASS\|PART\|FAIL' "$slog"; }
G=https://www.example.com/
printf 'X http://127.0.0.1:9/\nA %s\nA %s\nA %s\nA %s\nA http://127.0.0.1:9/\n' "$G" "$G" "$G" "$G" > "$tmp/svc80.txt"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints chrome --clients xray --services "$tmp/svc80.txt" --exit-check off \
  "${kit[@]}" --log-dir "$tmp/out9" > "$tmp/svc80.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && [[ "$(grep -c 'PASS  xray fp=chrome: .*blocked (A) 4/5' "$tmp/svc80.out")" -eq 2 ]] && grep -q 'services: X 0/1, A 4/5' "$tmp/svc80.out" \
  && grep -q 'Criterion sing-box-vision: NOT RUN' "$tmp/svc80.out" \
  && ok "A 4 of 5 (80 %) with the control unreachable: PASS (controls are not judged, as in the Windows kit)" || { bad "80 % (exit $rc)"; tail -n 15 "$tmp/svc80.out"; }
printf 'A %s\nA %s\nA %s\nA http://127.0.0.1:9/\n' "$G" "$G" "$G" > "$tmp/svc75.txt"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints chrome --clients xray --services "$tmp/svc75.txt" --exit-check off \
  "${kit[@]}" --log-dir "$tmp/out10" > "$tmp/svc75.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'PART  xray fp=chrome: exit ok, series 2/2, download OK, blocked (A) 3/4' "$tmp/svc75.out" \
  && grep -q 'Criterion xray-vision: FAIL' "$tmp/svc75.out" && grep -q '^Status: FAIL' "$tmp/svc75.out" && grep -q 'not opened: A:http://127.0.0.1:9/' "$tmp/svc75.out" \
  && ok "A 3 of 4 (75 %): variant PART, criterion FAIL, run FAIL" || { bad "75 % (exit $rc)"; tail -n 15 "$tmp/svc75.out"; }
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints chrome --clients xray --services "$tmp/svc.txt" \
  "${kit[@]}" --log-dir "$tmp/out11" > "$tmp/exit.out" 2>&1 || rc=$?
[[ "$rc" -eq 1 ]] && [[ "$(grep -c "FAIL  xray fp=chrome: exit not the server, series 2/2" "$tmp/exit.out")" -eq 2 ]] && grep -q 'Criterion xray-vision: FAIL' "$tmp/exit.out" \
  && ok "exit address not the server (--exit-check server, the default): FAIL" || { bad "exit check (exit $rc)"; tail -n 15 "$tmp/exit.out"; }

# v1.6: an early end (here: no client programs, exit 3) still leaves an evidence file
mkdir -p "$tmp/nobin"
rc=0; bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --bin-dir "$tmp/nobin" --log-dir "$tmp/out12" > "$tmp/nobin.out" 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] && grep -q '^Status:     INCOMPLETE (ended unexpectedly' "$(find "$tmp/out12" -name 'EVIDENCE-*.txt' | head -n 1)" \
  && ok "no client programs: exit 3, evidence written (INCOMPLETE)" || { bad "early end (exit $rc)"; cat "$tmp/nobin.out"; }

# v1.2: the programs as v2rayN keeps them (bin/xray/xray, bin/sing_box/sing-box), run by the bash macOS ships
mkdir -p "$tmp/v2bin/xray" "$tmp/v2bin/sing_box"
mz=$(find "$root/.private/work/downloads/macos" -name "Xray-macos-$([[ "$(uname -m)" == arm64 ]] && echo arm64-v8a || echo 64).zip" | head -n 1)
mt=$(find "$root/.private/work/downloads/macos" -name "sing-box-*-darwin-$([[ "$(uname -m)" == arm64 ]] && echo arm64 || echo amd64).tar.gz" | head -n 1)
unzip -q -o "$mz" xray -d "$tmp/v2bin/xray"; tar -xzf "$mt" -C "$tmp/v2bin/sing_box"; mv "$tmp"/v2bin/sing_box/*/sing-box "$tmp/v2bin/sing_box/sing-box"
rc=0; /bin/bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints firefox --bytes 500K --bin-dir "$tmp/v2bin" --log-dir "$tmp/out4" > "$tmp/v2.out" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'PASS  sing-box fp=firefox' "$tmp/v2.out" && [[ "$(grep -c 'PASS  xray fp=firefox' "$tmp/v2.out")" -eq 2 ]] \
  && ok "v2rayN-style program folder, macOS bash $(/bin/bash -c 'echo $BASH_VERSION'): Vision and XHTTP pass" || { bad "v2rayN folder (exit $rc)"; tail -n 15 "$tmp/v2.out"; }
# Ctrl+C mid-run: the log is still written, marked INCOMPLETE, without secrets. The download source never answers, so
# the run is surely still going when the signal comes (with the fast local source it could end within 6 s). Ctrl+C goes
# to the whole process group: bash ignores an INT that only it got while its child (curl) runs on (bash 3.2).
stall=$(xs_silent 20491); slow=(--probe-url "http://host.docker.internal:20491/x")
set -m   # job control: a background job keeps Ctrl+C (INT) as a terminal would deliver it; without it bash ignores INT there
/bin/bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints "chrome firefox safari" --bin-dir "$tmp/v2bin" --log-dir "$tmp/out5" "${slow[@]}" > "$tmp/int.out" 2>&1 &
dpid=$!; sleep 6; kill -INT -- "-$dpid" 2>/dev/null; wait "$dpid" 2>/dev/null || true   # to the job's process group, as a terminal does
set +m
# a closed Terminal window (HUP) or kill (TERM): the log is written too
/bin/bash "$root/mac/diagnose-links.sh" "$tmp/links.txt" --fingerprints "chrome firefox safari" --bin-dir "$tmp/v2bin" --log-dir "$tmp/out6" "${slow[@]}" > "$tmp/term.out" 2>&1 &
tpid=$!; sleep 6; kill -TERM "$tpid" 2>/dev/null; wait "$tpid" 2>/dev/null || true
kill "$stall" 2>/dev/null || true
tlog=$(find "$tmp/out6" -name 'EVIDENCE-diagnose-links-*.txt' | head -n 1)
[[ -n "$tlog" ]] && grep -q '^Status:     INCOMPLETE (stopped' "$tlog" && ok "kill/closed window: log written, marked INCOMPLETE" || { bad "TERM run log"; ls "$tmp/out6"; tail -n 5 "$tmp/term.out"; }
ilog=$(find "$tmp/out5" -name 'EVIDENCE-diagnose-links-*.txt' | head -n 1)
[[ -n "$ilog" ]] && grep -q '^Status:     INCOMPLETE (interrupted)' "$ilog" && grep -q '== link 1' "$ilog" && ! grep -q "$uuid\|$pub" "$ilog" \
  && ok "Ctrl+C: log written, marked INCOMPLETE, no secrets" || { bad "interrupted run log"; ls "$tmp/out5"; tail -n 5 "$tmp/int.out"; }
pgrep -f "$tmp/" >/dev/null && bad "a client process survived Ctrl+C" || ok "no client process left after Ctrl+C"

# v1.3: a server that takes the connection and never answers (server C, 2026-12-05) must not hang the run
python3 -c 'import socket; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", 20999)); s.listen(50); c=[]; [c.append(s.accept()) for _ in iter(int, 1)]' &
silent=$!
echo "vless://$uuid@127.0.0.1:20999?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=ab12&type=tcp#silent" > "$tmp/silent.txt"
t0=$(date +%s); rc=0
/bin/bash "$root/mac/diagnose-links.sh" "$tmp/silent.txt" --fingerprints "chrome firefox safari" --bin-dir "$tmp/v2bin" --log-dir "$tmp/out7" > "$tmp/silent.out" 2>&1 || rc=$?
el=$(( $(date +%s) - t0 )); kill "$silent" 2>/dev/null || true
[[ "$rc" -eq 1 ]] && grep -q 'never answered the TLS handshake' "$tmp/silent.out" && grep -q 'skip  xray: other fingerprints' "$tmp/silent.out" \
  && grep -q 'NO working tunnel' "$tmp/silent.out" && [[ "$el" -lt 240 ]] \
  && ok "silent server: run ends by itself in ${el} s, says the handshake is never answered, one try per client" \
  || { bad "silent server (exit $rc, ${el} s)"; tail -n 12 "$tmp/silent.out"; }
[[ "$(grep -c '^Parameters:' "$tmp/silent.out")" -eq 1 ]] && ok "one parameter line" || bad "parameter line printed $(grep -c '^Parameters:' "$tmp/silent.out") times"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; exit 0; else echo "$fails FAILED"; exit 1; fi
