#!/usr/bin/env bash
# Test for server/syn-watch.sh in Docker (Ubuntu, root, real tcpdump): --start returns at once and the capture keeps
# running in the background; connection attempts to a port with a listener (answered) and to one without (no answer)
# are counted per source; --report stops a capture still running; the three readings (ARRIVE, ANSWERED / ARRIVE, NO
# ANSWER / NONE ARRIVE); a second --start while one runs is refused; wrong usage. Needs Docker; no other network use.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
command -v docker > /dev/null || { echo "Docker is needed" >&2; exit 2; }
docker run --rm -i -v "$root:/repo:ro" ubuntu:24.04 bash -s <<'IN'
set -u
apt-get -qq update < /dev/null > /dev/null && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y tcpdump python3 curl < /dev/null > /dev/null 2>&1 || { echo "FAIL apt"; exit 1; }
fails=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fails=$((fails + 1)); }
mkdir -p /t && cp /repo/server/syn-watch.sh /t/ && cp /repo/lib/params.sh /t/params.sh
sw() { bash /t/syn-watch.sh "$@" < /dev/null; }
python3 -m http.server 8443 --bind 127.0.0.1 > /dev/null 2>&1 &
sleep 1

t0=$(date +%s); sw --start --seconds 60 --ports 22,8443 --dir /t/a > out1 2>&1; rc=$?; t1=$(date +%s)
[ "$rc" = 0 ] && grep -q "^Status:     STARTED" out1 && ok "--start: STARTED" || bad "--start: $(tail -n 4 out1)"
[ $((t1 - t0)) -lt 10 ] && ok "--start returns at once" || bad "--start took $((t1 - t0)) s"
sw --start --seconds 60 --dir /t/a > out2 2>&1; grep -q "already running" out2 && ok "second --start refused" || bad "second start"
sleep 2
for i in 1 2 3; do curl -s -o /dev/null --max-time 2 http://127.0.0.1:8443/ || true; done   # answered
for i in 1 2; do curl -s -o /dev/null --max-time 2 http://127.0.0.1:22/ || true; done      # nothing listens: no SYN-ACK
sleep 2
sw --report --src 127.0.0.1 --dir /t/a > out3 2>&1
grep -q "stopped" out3 && ok "--report stops a running capture" || bad "report did not stop it"
grep -q "^Status:     ARRIVE, ANSWERED" out3 && ok "answered attempts: ARRIVE, ANSWERED" || bad "answered: $(grep -E 'from|Status' out3)"
grep -qE "from 127.0.0.1: 5 attempts, 3 answers" out3 && ok "counts: 5 attempts, 3 answers" || bad "counts: $(grep 'from 127' out3)"
pgrep -x tcpdump > /dev/null && bad "tcpdump still running after --report" || ok "no tcpdump left running"

sw --start --seconds 60 --ports 22 --dir /t/b > /dev/null 2>&1; sleep 2
for i in 1 2; do curl -s -o /dev/null --max-time 2 http://127.0.0.1:22/ || true; done; sleep 2
sw --report --src 127.0.0.1 --dir /t/b > out4 2>&1
grep -q "^Status:     ARRIVE, NO ANSWER" out4 && ok "unanswered attempts: ARRIVE, NO ANSWER" || bad "no answer: $(grep -E 'from|Status' out4)"
sw --report --src 198.51.100.7 --dir /t/b > out5 2>&1
grep -q "^Status:     NONE ARRIVE" out5 && ok "another network: NONE ARRIVE" || bad "none: $(grep Status out5)"
ls /t/b/EVIDENCE-syn-watch-*.txt > /dev/null 2>&1 && ok "evidence files written" || bad "no evidence files"

sw --start --report --dir /t/c > /dev/null 2>&1; [ $? = 2 ] && ok "--start with --report: exit 2" || bad "both flags"
sw --report --dir /t/empty > out6 2>&1; grep -q "FAILED (no capture)" out6 && ok "--report without a capture: FAILED" || bad "no capture"
echo; [ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
IN
