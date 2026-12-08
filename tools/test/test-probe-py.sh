#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2329  # "check && ok || bad": ok never fails; cleanup runs from the EXIT trap
# End-to-end test of the Python probe package (probe/, built by tools/build-probe.py) against a throwaway Xray
# server, the menu driven by scripted input exactly as a person would type it:
#   mac   on this Mac with the darwin programs under /usr/bin/python3 (3.9): the zip unpacked with ditto and marked
#         as downloaded; server from lib-test-xray.sh (127.0.0.1 ports, exit address not comparable: exit_check off)
#   linux in a Linux container (Ubuntu 24.04, its python3) with the linux-arm64 programs; the server in a second
#         container on a private network, so the exit address is compared for real (exit_check server)
# Scenario in each: check (links pasted into the window and written into probe.ini), smoke GO, full test PASS,
# the monitor in the foreground of its window, a second window (second monitor refused, status, stop explained),
# Ctrl+C in the monitor's window (evidence complete, lock gone), summary,
# pack (no secret in the zip), server down: smoke STOP within 2 min, silent server: smoke STOP within 2 min,
# Ctrl+C during the full test: evidence INCOMPLETE and back to the menu. Download, sites and exit page come from a
# local test server (tools/test/probe-test-server.py), never a public test file (L70); the Xray server allows its
# own subnet (L69). Windows cannot run here: START.cmd and the Windows programs are not tested.
# Needs Docker and, in .private/work/downloads (of the main checkout when run from a worktree; PRIVATE_DIR overrides),
# the archives pinned in probe/probe_lib/bins.json for mac and linux-arm64 (the builder downloads missing ones),
# xray-v26.10.31/Xray-linux-arm64-v8a.zip for the test server, and internet for the camouflage site of the server.
# Usage: bash tools/test/test-probe-py.sh [mac|linux|all]   (default all)
set -uo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
what="${1:-all}"
case "$what" in mac|linux|all) ;; *) echo "usage: $0 [mac|linux|all]" >&2; exit 2 ;; esac
common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
privroot="${PRIVATE_DIR:+$(dirname "$PRIVATE_DIR")}"; [[ -n "$privroot" ]] || privroot=$root
[[ -d "$privroot/.private/work/downloads" ]] || privroot=$(dirname "$common")
priv="$privroot/.private"
tmp=$(mktemp -d) || exit 2
helper=""; p=""; net="vpn-ninja-probepy-test"; srv=""; cli=""; image="vpn-ninja-test/python-probe:24.04"
# shellcheck source=tools/test/lib-test-xray.sh
. "$root/tools/test/lib-test-xray.sh"
stop_monitor() {   # DIR -> stop a monitor this test left running (by its lock file, never pkill -f: L22)
  local pid
  pid=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["pid"])' "$1/.work/monitor.lock" 2>/dev/null) && kill -INT "$pid" 2>/dev/null
  true
}
cleanup() {
  set +e
  [[ -n "$p" ]] && stop_monitor "$p"
  [[ -n "$helper" ]] && kill "$helper" 2>/dev/null
  [[ -n "$xs_cid" ]] && docker rm -f "$xs_cid" >/dev/null 2>&1
  [[ -n "$srv" ]] && docker rm -f "$srv" >/dev/null 2>&1
  [[ -n "$cli" ]] && docker rm -f "$cli" >/dev/null 2>&1
  docker network rm "$net" >/dev/null 2>&1
  rm -rf -- "$tmp"; true
}
trap cleanup EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
docker info >/dev/null 2>&1 || { echo "error: Docker is not running" >&2; exit 3; }

# mkini TEMPLATE OUT KEY=VALUE... : the shipped probe.ini with keys replaced (site lists become one URL each)
mkini() {
  python3 -I - "$@" <<'EOF'
import re, sys
src, out, pairs = sys.argv[1], sys.argv[2], sys.argv[3:]
t = open(src, encoding="utf-8").read()
for kv in pairs:
    k, v = kv.split("=", 1)
    t, n = re.subn(r"(?m)^%s =.*\n(?:[ \t]+\S.*\n)*" % re.escape(k), lambda m: "%s = %s\n" % (k, v), t)
    assert n == 1, k
open(out, "w", encoding="utf-8").write(t)
EOF
}
# test_keys BASE: the [tests] and [sites] values pointing at the local test server (short series, short monitor)
test_keys() {
  local b="$1"
  echo "label=T" "download_url=$b/__down?bytes={bytes}" "exit_ip_url=$b/ip" "alive_url=$b/204" "series_url=$b/series" \
    "series_count=2" "series_gap_seconds=1" "control=$b/control" "blocked=$b/blocked" "foreign=$b/foreign" "local=$b/local" \
    "monitor_interval_seconds=8" "monitor_large_every=2" "monitor_large_bytes=3M" "monitor_min_hours=0.01" \
    "monitor_min_evening_hours=0"
}
newest() { find "$1" -maxdepth 1 -name "EVIDENCE-$2-*.txt" | sort | tail -n 1; }

# scenario RUN DIR VISION_LINK XHTTP_LINK EXIT_NOTE SILENT_INI : the menu scenario. RUN "CMD" runs the probe in
# DIR with stdin from a file ($1 of RUN), output to $2 of RUN; DIR is seen by this shell at $p.
scenario() {
  local tag="$1" el t0 e s z
  # 1. links pasted into the window (written into probe.ini after confirming), then smoke and full test
  {
    echo y; echo "$vlink"; echo y      # paste the Vision link, write it
    echo y; echo "$xlink"; echo y      # paste the XHTTP link, write it
    echo ""                            # check again: all OK -> menu
    echo ""; echo ""                   # Enter = recommended (0 smoke); Enter after it
    echo ""; echo ""                   # Enter = recommended (1 full test); Enter after it
    echo q
  } > "$tmp/in1"
  run in1 out1
  [[ "$(grep -c 'Written into .*probe.ini\.$' "$tmp/out1")" -eq 2 ]] && grep -q '^Everything is ready.$' "$tmp/out1" \
    && ok "$tag: both links pasted, written into probe.ini, check all OK" || { bad "$tag: paste/check"; head -n 60 "$tmp/out1"; }
  grep -q '^SMOKE: GO - at least one link carries traffic' "$tmp/out1" && [[ "$(grep -c "PASS  $exitnote" "$tmp/out1")" -eq 3 ]] \
    && ok "$tag: smoke GO, three tunnels ($exitnote)" || { bad "$tag: smoke"; grep -E 'SMOKE|PASS|FAIL' "$tmp/out1" | head; }
  e=$(newest "$p/evidence" phase2b-tunnel)
  grep -q '^Status:     PASS$' "$e" && grep -q '^Result tunnel-xray: PASS (5 of 5 Xray variants pass, 3 of them Vision)' "$e" \
    && grep -q '^Result tunnel-sing-box: PASS (3 of 3' "$e" && grep -q '^Failing variants: none$' "$e" \
    && [[ "$(grep -cE '^   PASS   [0-9]{2}:[0-9]{2}:[0-9]{2}  (xray|sing-box) ' "$e")" -eq 8 ]] \
    && ok "$tag: full test PASS, 8 variant lines with start times" || { bad "$tag: full test"; grep -E 'Status|Result|Variant verdict|ERROR' "$e" | head -n 20; }
  grep -q 'Traceback' "$tmp/out1" && bad "$tag: a traceback on screen" || ok "$tag: no traceback on screen"

  # 2. the monitor in the foreground of its own window (stage 2, confirmed with Enter)
  { echo 2; echo ""; echo ""; echo q; } > "$tmp/inM"
  run_bg inM outM
  for _ in $(seq 1 60); do e=$(newest "$p/evidence" phase2c-monitor); grep -q ' #2 direct=ok' "$e" 2>/dev/null && break; sleep 1; done
  grep -q ' #1 direct=ok .*L=ok' "$e" && grep -q ' #2 direct=ok ' "$e" && ! grep -q ' #2 .*L=' "$e" \
    && ok "$tag: monitor runs in its window: cycles 1 (with the large download) and 2" || { bad "$tag: monitor cycles"; tail -n 5 "$e"; }

  # 3. a second window: a second monitor is refused, the status and the stop explanation are shown
  { echo 2; echo ""; echo ""; echo 3; echo ""; echo 4; echo ""; echo q; } > "$tmp/in2"
  run in2 out2
  grep -q 'Next: the monitor is running in another window' "$tmp/out2" && grep -q 'ALREADY RUNNING' "$tmp/out2" \
    && grep -q 'The monitor is running in another window since' "$tmp/out2" && grep -q 'press Ctrl+C' "$tmp/out2" \
    && ok "$tag: second window: second monitor refused, status shown, stop explained" || { bad "$tag: second window"; tail -n 40 "$tmp/out2"; }

  # 4. Ctrl+C in the monitor's window: evidence complete, lock gone, summary written; then pack
  interrupt; fetch_out outM
  e=$(newest "$p/evidence" phase2c-monitor)
  grep -q '^Status:     .*(run STOPPED (Ctrl+C))$' "$e" && grep -q '^Result monitor: ' "$e" && [[ ! -e "$p/.work/monitor.lock" ]] \
    && grep -q "^Keep-awake: $awake" "$tmp/outM" && grep -q 'Leave this window open' "$tmp/outM" && grep -q 'Bye\.$' "$tmp/outM" \
    && ok "$tag: Ctrl+C stops the monitor: evidence complete, lock gone, keep-awake reported, clean exit" || { bad "$tag: monitor stop"; grep -E '^(Status|Result)' "$e"; tail -n 20 "$tmp/outM"; }
  { echo 4; echo ""; echo 5; echo ""; echo q; } > "$tmp/in2b"
  run in2b out2
  grep -q 'The monitor is not running. Writing the summary' "$tmp/out2" && ok "$tag: stage 4 without a monitor writes the summary" || bad "$tag: stage 4"
  s=$(find "$p/evidence" -name 'SUMMARY-*.txt');
  [[ "$(echo "$s" | wc -l | tr -d ' ')" -eq 1 ]] && grep -q '^0 smoke test .* GO' "$s" && grep -q '^1 tunnel test, Xray *PASS' "$s" \
    && grep -q '^2 router-engine test, sing-box Vision *PASS' "$s" && grep -q 'Failing variants: none' "$s" \
    && ok "$tag: one SUMMARY: smoke GO, Xray PASS, sing-box PASS, failing variants listed" || { bad "$tag: summary"; cat "$s"; }
  z=$(find "$p" -maxdepth 1 -name 'probe-evidence-*.zip' | head -n 1)
  [[ -n "$z" ]] && python3 -m zipfile -l "$z" | grep -q 'evidence/SUMMARY-' && python3 -m zipfile -l "$z" | grep -q 'evidence/EVIDENCE-pack-' \
    && ok "$tag: evidence packed into $(basename "$z")" || { bad "$tag: pack"; tail -n 10 "$tmp/out2"; }
  mkdir -p "$tmp/zx-$tag"; python3 -m zipfile -e "$z" "$tmp/zx-$tag" 2>/dev/null
  ! grep -rqF -e "$uuid" -e "$pub" "$tmp/zx-$tag" "$p/evidence" && ! grep -rqwF -e "$sid" "$tmp/zx-$tag" "$p/evidence" \
    && ok "$tag: no client ID, public key or short id in evidence/ or the zip" || bad "$tag: a secret in the evidence"

  # 3. server down: smoke STOP within 2 minutes
  server_down
  { echo 0; echo ""; echo q; } > "$tmp/in3"
  t0=$(date +%s); run in3 out3; el=$(( $(date +%s) - t0 ))
  grep -q '^SMOKE: STOP - no link carries traffic' "$tmp/out3" && [[ "$el" -lt 120 ]] \
    && ok "$tag: server down: smoke STOP in ${el} s" || { bad "$tag: server down (${el} s)"; grep -E 'SMOKE|TCP|FAIL' "$tmp/out3"; }
  grep -q 'Next: the smoke test said STOP: pack the evidence' "$tmp/out3" && ok "$tag: after STOP the menu recommends packing" || bad "$tag: STOP recommendation"

  # 4. a server that takes connections and never answers (a second config file)
  { echo 0; echo ""; echo q; } > "$tmp/in4"
  t0=$(date +%s); run in4 out4 --config "$silent_ini"; el=$(( $(date +%s) - t0 ))
  grep -q '^SMOKE: STOP' "$tmp/out4" && grep -q 'TCP connect: OK' "$tmp/out4" && [[ "$el" -lt 120 ]] \
    && ok "$tag: silent server: TCP OK, smoke STOP in ${el} s" || { bad "$tag: silent server (${el} s)"; grep -E 'SMOKE|TCP|FAIL' "$tmp/out4"; }

  # 5. server back; Ctrl+C during the full test: evidence INCOMPLETE, back to the menu, clean exit
  server_up
  { echo 1; echo y; echo ""; echo q; } > "$tmp/in5"
  run_bg in5 out5
  for _ in $(seq 1 60); do grep -q '== Variant 1 of' "$tmp/out5" 2>/dev/null && break; sleep 1; fetch_out out5; done
  sleep 3; interrupt; sleep 5; fetch_out out5
  e=$(newest "$p/evidence" phase2b-tunnel)
  grep -q 'Smoke test said STOP\|The smoke test said STOP' "$tmp/out5" && grep -q 'Stopped. The evidence so far is written. Back to the menu.' "$tmp/out5" \
    && grep -q '^Status:     INCOMPLETE (interrupted' "$e" && grep -q 'Bye\.$' "$tmp/out5" \
    && ok "$tag: Ctrl+C in the full test: evidence INCOMPLETE, back to the menu, clean exit" || { bad "$tag: Ctrl+C"; tail -n 15 "$tmp/out5"; grep '^Status' "$e"; }
  leftovers && ok "$tag: no client program left running" || bad "$tag: client programs left running"
}

# ---------------- mac ----------------
if [[ "$what" != linux ]]; then
  echo "== mac: build, unpack, quarantine =="
  python3 "$root/tools/build-probe.py" phase2b2c-c --os mac --arch both --private "$priv" --dist-dir "$tmp/dist" > "$tmp/build-mac.out" 2>&1 \
    && [[ "$(grep -c '^verified: ' "$tmp/build-mac.out")" -eq 4 ]] && ok "mac: zip built, 4 archives verified" || { bad "mac build"; cat "$tmp/build-mac.out"; exit 1; }
  ditto -x -k "$tmp/dist/probe-phase2b2c-c-mac-ru.zip" "$tmp/u"
  p="$tmp/u/probe-phase2b2c-c-mac-ru"
  [[ -x "$p/START.command" && -x "$p/probe.py" && -d "$p/evidence" && -f "$p/bin/mac-arm64/Xray-macos-arm64-v8a.zip" && -f "$p/bin/mac-amd64/Xray-macos-64.zip" ]] \
    && [[ ! -e "$p/START.cmd" && ! -e "$p/start.sh" && ! -d "$p/bin/linux-arm64" ]] && ! grep -q 'START.cmd' "$p/README.txt" \
    && ok "mac: folder named like the zip, both Mac CPUs, only the Mac launcher and README" || bad "mac: layout"
  find "$p" -exec xattr -w com.apple.quarantine '0083;00000000;Safari;' {} \;
  root="$privroot" xs_start 20743 28743   # lib-test-xray.sh reads the server program from <root>/.private/work/downloads
  python3 -I "$root/tools/test/probe-test-server.py" 127.0.0.1 20791 >/dev/null 2>&1 & helper=$!
  vlink=$(grep '^vless.*type=tcp' "$tmp/links.txt"); xlink=$(grep '^vless.*type=xhttp' "$tmp/links.txt")
  uuid=$(sed -E 's#^vless://([^@]*)@.*#\1#' <<< "$vlink"); pub=$(sed -E 's#.*pbk=([^&]*).*#\1#' <<< "$vlink"); sid=ab12   # lib-test-xray.sh's short id: checked as a whole word (L9)
  # shellcheck disable=SC2046  # the key list is one word per key on purpose
  mkini "$p/probe.ini" "$tmp/mac.ini" $(test_keys http://host.docker.internal:20791) exit_check=off direct_url=http://127.0.0.1:20791/direct
  cp "$tmp/mac.ini" "$p/probe.ini"
  # shellcheck disable=SC2046
  mkini "$p/probe.ini" "$tmp/silent.ini" $(test_keys http://host.docker.internal:20791) exit_check=off direct_url=http://127.0.0.1:20791/direct \
    "link_vision=$(xs_link vision 127.0.0.1 20744)" "link_xhttp=$(xs_link xhttp 127.0.0.1 20745)"
  silent_ini="$tmp/silent.ini"; spid1=$(xs_silent 20744); spid2=$(xs_silent 20745)
  exitnote="exit not compared"; awake="yes (caffeinate"
  run() { local f="$1" o="$2"; shift 2; (cd "$p" && /usr/bin/python3 probe.py "$@" < "$tmp/$f" > "$tmp/$o" 2>&1); }
  run_bg() { (cd "$p" && exec /usr/bin/python3 probe.py < "$tmp/$1" > "$tmp/$2" 2>&1) & bgpid=$!; }
  fetch_out() { :; }
  interrupt() { kill -INT "$bgpid"; for _ in $(seq 1 20); do kill -0 "$bgpid" 2>/dev/null || break; sleep 1; done; }
  server_down() { xs_down; }
  server_up() { xs_up; }
  leftovers() { ! pgrep -f "$p/.work/bin" >/dev/null; }
  scenario mac
  xattr -r "$p/bin" 2>/dev/null | grep -q quarantine && bad "mac: quarantine left on bin/" || ok "mac: the check removed the download mark"
  kill "$spid1" "$spid2" 2>/dev/null
  stop_monitor "$p"; kill "$helper" 2>/dev/null; helper=""; docker rm -f "$xs_cid" >/dev/null 2>&1; xs_cid=""
fi

# ---------------- linux ----------------
if [[ "$what" != mac ]]; then
  echo "== linux: build, image, server and client containers =="
  python3 "$root/tools/build-probe.py" phase2b2c-c --os linux --arch arm64 --private "$priv" --dist-dir "$tmp/dist" > "$tmp/build-linux.out" 2>&1 \
    && [[ "$(grep -c '^verified: ' "$tmp/build-linux.out")" -eq 2 ]] && ok "linux: arm64 zip built, 2 archives verified" || { bad "linux build"; cat "$tmp/build-linux.out"; exit 1; }
  python3 -m zipfile -l "$tmp/dist/probe-phase2b2c-c-linux-arm64-ru.zip" > "$tmp/lzip.txt"
  grep -q '/start.sh ' "$tmp/lzip.txt" && grep -q '/bundle.json ' "$tmp/lzip.txt" && ! grep -qE 'START\.cmd|START\.command|/bin/(win|mac)-|linux-amd64' "$tmp/lzip.txt" \
    && ok "linux: only start.sh and the linux-arm64 programs in the bundle" || bad "linux: files of another OS or CPU in the bundle"
  docker image inspect "$image" >/dev/null 2>&1 || docker build -q -t "$image" -f "$root/tools/test/docker/python-probe.Dockerfile" "$root/tools/test/docker" >/dev/null
  docker network create "$net" >/dev/null 2>&1 || true
  srv=$(docker run -d --init --label vpn-ninja-test=1 --network "$net" "$image" sleep 7200)
  cli=$(docker run -d --init --label vpn-ninja-test=1 --network "$net" "$image" sleep 7200)
  sip=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$net\").IPAddress}}" "$srv")
  subnet=$(docker network inspect -f "{{(index .IPAM.Config 0).Subnet}}" "$net")
  unzip -q -o "$priv/work/downloads/xray-v26.10.31/Xray-linux-arm64-v8a.zip" xray -d "$tmp/sx"
  docker cp "$tmp/sx/xray" "$srv:/usr/bin/xray" >/dev/null
  keys=$(docker exec "$srv" /usr/bin/xray x25519)
  priv_key=$(sed -nE 's/^Private[^:]*: *//p' <<< "$keys" | head -n 1)
  pub=$(sed -nE 's/^(Password|Public)[^:]*: *//p' <<< "$keys" | head -n 1)
  uuid=$(docker exec "$srv" /usr/bin/xray uuid)
  sid=$(python3 -c 'import secrets; print(secrets.token_hex(8))')
  cat > "$tmp/server.json" <<EOF
{"log": {"loglevel": "warning"},
 "inbounds": [
  {"port": 443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
   "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"dest": "www.microsoft.com:443",
     "serverNames": ["www.microsoft.com"], "privateKey": "$priv_key", "shortIds": ["$sid"]}}},
  {"port": 8443, "protocol": "vless", "settings": {"clients": [{"id": "$uuid"}], "decryption": "none"},
   "streamSettings": {"network": "xhttp", "xhttpSettings": {"path": "/t123", "mode": "auto"}, "security": "reality",
     "realitySettings": {"dest": "www.microsoft.com:443", "serverNames": ["www.microsoft.com"], "privateKey": "$priv_key", "shortIds": ["$sid"]}}}],
 "outbounds": [{"protocol": "freedom", "settings": {"finalRules": [{"action": "allow", "ip": ["$subnet"]}]}}]}
EOF
  cat > "$tmp/silent.py" <<'EOF'
import socket, threading
def serve(port):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", port)); s.listen(50); keep = []
    while True: keep.append(s.accept())
for p in (9443, 9444): threading.Thread(target=serve, args=(p,), daemon=True).start()
threading.Event().wait()
EOF
  docker cp "$tmp/server.json" "$srv:/tmp/server.json" >/dev/null
  docker cp "$tmp/silent.py" "$srv:/tmp/silent.py" >/dev/null
  docker cp "$root/tools/test/probe-test-server.py" "$srv:/tmp/web.py" >/dev/null
  docker exec "$srv" /usr/bin/xray run -test -c /tmp/server.json >/dev/null || { bad "linux: server config rejected"; exit 1; }
  docker exec -d "$srv" sh -c '/usr/bin/xray run -c /tmp/server.json > /tmp/xray.log 2>&1'
  docker exec -d "$srv" python3 -I /tmp/web.py 0.0.0.0 8080
  docker exec -d "$srv" python3 /tmp/silent.py
  sleep 2
  vlink="vless://$uuid@$sip:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=$sid&type=tcp#L-vision"
  xlink="vless://$uuid@$sip:8443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=$pub&sid=$sid&type=xhttp&path=%2Ft123&mode=auto#L-xhttp"
  docker cp "$tmp/dist/probe-phase2b2c-c-linux-arm64-ru.zip" "$cli:/tmp/p.zip" >/dev/null
  docker exec "$cli" sh -c 'mkdir -p /u && cd /u && python3 -m zipfile -e /tmp/p.zip .'
  cp_out() {   # the evidence, the packed zips and the monitor's PID file of the container's package, into $p
    docker exec "$cli" sh -c "cd $pd && tar cf - evidence \$(ls probe-evidence-*.zip .work/monitor.lock 2>/dev/null)" | tar xf - -C "$p" 2>/dev/null; true; }
  pd=/u/probe-phase2b2c-c-linux-arm64-ru; p="$tmp/lx"; mkdir -p "$p"
  docker cp "$cli:$pd/probe.ini" "$tmp/tpl.ini" >/dev/null
  # shellcheck disable=SC2046
  mkini "$tmp/tpl.ini" "$tmp/lin.ini" $(test_keys "http://$sip:8080") exit_check=server direct_url="http://$sip:8080/direct"
  # shellcheck disable=SC2046
  mkini "$tmp/tpl.ini" "$tmp/lsilent.ini" $(test_keys "http://$sip:8080") exit_check=server direct_url="http://$sip:8080/direct" \
    "link_vision=${vlink/:443?/:9443?}" "link_xhttp=${xlink/:8443?/:9444?}"
  docker cp "$tmp/lin.ini" "$cli:$pd/probe.ini" >/dev/null; docker cp "$tmp/lsilent.ini" "$cli:/tmp/silent.ini" >/dev/null
  silent_ini=/tmp/silent.ini
  exitnote="exit = server"; awake="no (Linux"
  run() { local f="$1" o="$2"; shift 2; docker cp "$tmp/$f" "$cli:/tmp/$f" >/dev/null
          docker exec "$cli" sh -c "cd $pd && sh start.sh $* < /tmp/$f > /tmp/$o 2>&1"; docker cp "$cli:/tmp/$o" "$tmp/$o" >/dev/null; rm -rf "$p"; mkdir -p "$p"; cp_out; }
  run_bg() { docker cp "$tmp/$1" "$cli:/tmp/$1" >/dev/null
             docker exec -d "$cli" sh -c "cd $pd && python3 probe.py < /tmp/$1 > /tmp/$2 2>&1 & echo \$! > /tmp/bg.pid; wait"; sleep 1; }
  fetch_out() { docker cp "$cli:/tmp/$1" "$tmp/$1" >/dev/null 2>&1; }
  interrupt() { docker exec "$cli" sh -c 'kill -INT $(cat /tmp/bg.pid); for i in $(seq 1 20); do kill -0 $(cat /tmp/bg.pid) 2>/dev/null || break; sleep 1; done'; rm -rf "$p"; mkdir -p "$p"; cp_out; }
  server_down() { docker exec "$srv" sh -c 'kill $(pidof xray) 2>/dev/null; true'; sleep 1; }
  server_up() { docker exec -d "$srv" sh -c '/usr/bin/xray run -c /tmp/server.json > /tmp/xray.log 2>&1'; sleep 2; }
  leftovers() { ! docker exec "$cli" pgrep -f "$pd/.work/bin" >/dev/null; }
  # the monitor wait in scenario() reads $p/evidence: keep it fresh while it waits
  newest() { [[ "$1" == "$p/evidence" ]] && { rm -rf "$p"; mkdir -p "$p"; cp_out; }; find "$1" -maxdepth 1 -name "EVIDENCE-$2-*.txt" | sort | tail -n 1; }
  stop_monitor() { docker exec "$cli" sh -c "python3 -c 'import json; print(json.load(open(\"$pd/.work/monitor.lock\"))[\"pid\"])' 2>/dev/null | xargs -r kill -INT" >/dev/null 2>&1; true; }
  scenario linux
fi

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; exit 0; else echo "$fails FAILED"; exit 1; fi
