#!/usr/bin/env bash
# shellcheck disable=SC2015  # ok and bad always return 0, so A && ok || bad is a safe if-then-else here
# Test tools/private-lock.sh on a throwaway folder shaped like the old private folder (never the real one): migrate
# (dry run, apply, second run), the locks, unlock/lock, seal, status, unlock-all, refusals. Runs on macOS (chflags).
set -euo pipefail
S="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/private-lock-test.XXXXXX")
unlock_tree() { if command -v chflags >/dev/null 2>&1; then chflags -R nouchg "$T" 2>/dev/null || true; fi; chmod -R u+w "$T" 2>/dev/null || true; }
trap 'unlock_tree; rm -rf -- "$T"' EXIT
P="$T/priv"; L=(bash "$S/tools/private-lock.sh")
export P_NONINTERACTIVE=1 P_SUMMARY_QUIET=1
mkdir -p "$P/downloads/kit" "$P/evidence-raw/run1" "$P/archive" "$P/secrets" "$P/billing/h"
echo a > "$P/known_hosts"; echo b > "$P/servers.md"; echo m > "$P/redact-map.tsv"; echo r > "$P/README.md"
echo c > "$P/evidence-raw/run1/log.txt"; echo d > "$P/downloads/kit/x.zip"; echo k > "$P/secrets/hidden-name-key"
echo z > "$P/archive/old.zip"; echo e > "$P/paths.env"
chmod a-w "$P/servers.md" "$P/archive"   # the old layout had read-only and locked parts
if command -v chflags >/dev/null 2>&1; then chflags uchg "$P/archive"; fi
fails=0; n=0
ok()  { n=$((n + 1)); echo "ok   $1"; }
bad() { n=$((n + 1)); fails=$((fails + 1)); echo "FAIL $1"; }
can_write()  { ( echo x >> "$1" ) 2>/dev/null; }
can_create() { ( echo x > "$1/new-$RANDOM" ) 2>/dev/null; }
run() { set +e; out=$("${L[@]}" "$@" 2>&1); rc=$?; set -e; }

run status --private "$P"; [ "$rc" -eq 2 ] && echo "$out" | grep -q "run migrate first" && ok "status before migrate: exit 2, says migrate" || bad "status before migrate: $rc $out"
run migrate --private "$P"; [ "$rc" -eq 0 ] && echo "$out" | grep -q "Dry run" && [ -f "$P/servers.md" ] && ok "migrate dry run moves nothing" || bad "dry run: $rc $out"
echo "$out" | grep -q "move     servers.md -> sealed/servers.md" && echo "$out" | grep -q "move     downloads -> work/downloads" && ok "dry run lists the moves" || bad "dry run list: $out"
run migrate --private "$P" --apply; [ "$rc" -eq 0 ] && ok "migrate --apply" || bad "migrate --apply: $rc $out"
[ -f "$P/sealed/servers.md" ] && [ -f "$P/sealed/redact-map.tsv" ] && [ -f "$P/sealed/secrets/hidden-name-key" ] \
  && [ -f "$P/sealed/evidence-raw/run1/log.txt" ] && [ -d "$P/sealed/billing/h" ] && [ -f "$P/sealed/archive/old.zip" ] \
  && [ -f "$P/work/downloads/kit/x.zip" ] && [ -f "$P/work/known_hosts" ] && [ -f "$P/work/paths.env" ] && [ -d "$P/work/logs" ] \
  && [ -f "$P/README.md" ] && ok "every item in its new place, work/logs created" || bad "new places: $(cd "$P" && find . | sort | tr '\n' ' ')"
run status --private "$P"; [ "$rc" -eq 0 ] && ok "status OK after migrate" || bad "status after migrate: $out"
run migrate --private "$P" --apply; [ "$rc" -eq 0 ] && echo "$out" | grep -q "nothing to move" && ok "second migrate moves nothing" || bad "second migrate: $rc $out"

can_write "$P/sealed/servers.md" && bad "sealed file locked" || ok "sealed file locked"
can_create "$P/sealed/evidence-raw" && bad "sealed folder takes no new file" || ok "sealed folder takes no new file"
can_create "$P" && bad "top level takes no new file" || ok "top level takes no new file"
can_write "$P/README.md" && bad "README locked" || ok "README locked"
can_create "$P/work/logs" && can_write "$P/work/known_hosts" && can_create "$P/work/downloads/kit" && ok "work/ writable" || bad "work/ writable"
rm -f -- "$P/sealed/archive/old.zip" 2>/dev/null || true   # expected to fail
[ -f "$P/sealed/archive/old.zip" ] && ok "sealed file not deletable" || bad "sealed file not deletable"

run unlock --private "$P" sealed/redact-map.tsv; [ "$rc" -eq 0 ] && can_write "$P/sealed/redact-map.tsv" && ok "unlock a sealed file" || bad "unlock: $rc $out"
echo "$out" | grep -q "Lock again when done: .*lock --private .* sealed/redact-map.tsv" && ok "unlock prints the lock command" || bad "lock command: $out"
can_write "$P/sealed/servers.md" && bad "other sealed files stay locked" || ok "other sealed files stay locked"
run status --private "$P"; [ "$rc" -eq 1 ] && echo "$out" | grep -q "writable: sealed/redact-map.tsv" && ok "status names the unlocked file, exit 1" || bad "status unlocked: $rc $out"
run lock --private "$P" sealed/redact-map.tsv; ! can_write "$P/sealed/redact-map.tsv" && ok "lock again" || bad "lock again: $out"
run unlock --private "$P" sealed/evidence-raw; can_create "$P/sealed/evidence-raw" && ! can_write "$P/sealed/evidence-raw/run1/log.txt" && ok "unlock a folder: new entries, contents stay locked" || bad "unlock folder: $out"
run lock --private "$P" --recursive sealed/evidence-raw; run status --private "$P"; [ "$rc" -eq 0 ] && ok "lock --recursive restores (new file included)" || bad "lock --recursive: $out"
run unlock --private "$P" work/known_hosts; echo "$out" | grep -q "skip .*work/ is always writable" && ok "unlock inside work/ skipped" || bad "work skip: $out"

mkdir -p "$P/work/logs/run2"; echo raw > "$P/work/logs/run2/EVIDENCE-x.txt"
run seal --private "$P" work/logs/run2; [ "$rc" -eq 0 ] && [ -f "$P/sealed/evidence-raw/run2/EVIDENCE-x.txt" ] && [ ! -e "$P/work/logs/run2" ] && ok "seal moves a log folder into sealed/evidence-raw" || bad "seal: $rc $out"
can_write "$P/sealed/evidence-raw/run2/EVIDENCE-x.txt" && bad "sealed log locked" || ok "sealed log locked"
run status --private "$P"; [ "$rc" -eq 0 ] && ok "status OK after seal" || bad "status after seal: $out"
mkdir -p "$P/work/logs/run2"; run seal --private "$P" work/logs/run2; [ "$rc" -eq 2 ] && echo "$out" | grep -q "exists already" && [ -d "$P/work/logs/run2" ] && ok "seal refuses an existing name" || bad "seal existing: $rc $out"
run seal --private "$P" work/logs; [ "$rc" -eq 2 ] && ok "seal refuses work/logs itself" || bad "seal logs itself: $rc"
run seal --private "$P" sealed/servers.md; [ "$rc" -eq 2 ] && ok "seal refuses a path outside work/" || bad "seal outside work: $rc"

run unlock --private "$P" --recursive sealed/secrets; run status --private "$P"
echo "$out" | grep -q "hidden-name-key" && bad "status hides names inside secrets" || ok "status hides names inside secrets"
echo "$out" | grep -q "inside a secrets folder differ" && ok "status counts the secrets items" || bad "status counts secrets: $out"
if command -v chflags >/dev/null 2>&1; then chflags nouchg "$P"; fi; chmod u+w "$P"; echo y > "$P/stray"
run lock-all --private "$P"; run status --private "$P"; [ "$rc" -eq 1 ] && echo "$out" | grep -q "outside sealed/ and work/: stray" && ok "status names a file outside the layout" || bad "stray: $rc $out"
run unlock-all --private "$P"; can_write "$P/sealed/servers.md" && can_create "$P/sealed/archive" && ok "unlock-all opens everything" || bad "unlock-all: $out"
rm -f -- "$P/stray"; run lock-all --private "$P"; run status --private "$P"; [ "$rc" -eq 0 ] && ok "lock-all restores the layout" || bad "lock-all after unlock-all: $out"

# edit: one sealed file writable until Enter, then locked again (also after an editor's replace-by-rename)
( sleep 1; echo added >> "$P/sealed/servers.md"; echo ) | "${L[@]}" edit --private "$P" sealed/servers.md > "$T/e1.out" 2>&1 && rc=0 || rc=$?
[ "$rc" -eq 0 ] && grep -q added "$P/sealed/servers.md" && ok "edit: the file was writable while waiting" || bad "edit in place: $rc $(cat "$T/e1.out")"
! can_write "$P/sealed/servers.md" && ok "edit: locked again after Enter" || bad "edit: not locked again"
run status --private "$P"; [ "$rc" -eq 0 ] && ok "edit: status OK afterwards (folder locked too)" || bad "edit status: $out"
( sleep 1; printf 'new\n' > "$P/sealed/.tmp-edit" 2>/dev/null && mv -f "$P/sealed/.tmp-edit" "$P/sealed/servers.md" 2>/dev/null; echo ) | "${L[@]}" edit --private "$P" sealed/servers.md > "$T/e2.out" 2>&1 && rc=0 || rc=$?
[ "$rc" -eq 0 ] && [ "$(cat "$P/sealed/servers.md")" = new ] && ok "edit: an editor's replace-by-rename works" || bad "edit rename: $rc $(cat "$T/e2.out")"
run status --private "$P"; [ "$rc" -eq 0 ] && ok "edit: the replaced file is locked too" || bad "edit rename status: $out"
( sleep 30 ) | "${L[@]}" edit --private "$P" sealed/redact-map.tsv > "$T/e3.out" 2>&1 & epid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q "WRITABLE" "$T/e3.out" 2>/dev/null && break; sleep 0.5; done
kill -TERM "$epid" 2>/dev/null || true; wait "$epid" 2>/dev/null || true
run status --private "$P"; [ "$rc" -eq 0 ] && ok "edit: locked again when stopped (TERM)" || bad "edit stopped: $out"
run edit --private "$P" sealed/archive; [ "$rc" -eq 2 ] && ok "edit: a folder is refused" || bad "edit folder: $rc"
run edit --private "$P" sealed/servers.md sealed/redact-map.tsv; [ "$rc" -eq 2 ] && ok "edit: one file at a time" || bad "edit two: $rc"
run edit --private "$P" work/known_hosts; [ "$rc" -eq 0 ] && echo "$out" | grep -q "always writable" && ok "edit: a work/ file needs nothing" || bad "edit work: $rc $out"

# paths: relative to the current folder, absolute, or relative to the private folder; the folder from VPN_PRIVATE
(cd "$T" && "${L[@]}" unlock --private priv priv/sealed/servers.md >/dev/null 2>&1) && can_write "$P/sealed/servers.md" && ok "a path relative to the current folder" || bad "cwd-relative path"
run lock "$P/sealed/servers.md" --private "$P"; ! can_write "$P/sealed/servers.md" && ok "an absolute path" || bad "absolute path: $out"
VPN_PRIVATE="$P" run status; [ "$rc" -eq 0 ] && ok "no --private: the folder from VPN_PRIVATE" || bad "VPN_PRIVATE status: $rc $out"
( sleep 1; echo ) | VPN_PRIVATE="$P" "${L[@]}" edit "$P/sealed/redact-map.tsv" > "$T/e4.out" 2>&1 && rc=0 || rc=$?
[ "$rc" -eq 0 ] && grep -q "LOCKED   sealed/redact-map.tsv" "$T/e4.out" && ok "edit with an absolute path, no --private" || bad "edit abs: $rc $(cat "$T/e4.out")"
echo x > "$T/outside-file"; run edit --private "$P" "$T/outside-file"; [ "$rc" -eq 2 ] && echo "$out" | grep -q "outside the private folder" && ok "a file outside the private folder is rejected" || bad "outside file: $rc $out"

run unlock --private "$P" ../outside; rc1=$rc
mkdir -p "$T/outside"; run unlock --private "$P" "$T/outside"; rc2=$rc
run unlock --private "$P" sealed/no-such-file; rc3=$rc
run unlock --private "$P"; rc4=$rc
run frobnicate --private "$P"; rc5=$rc
ln -s "$P/work/known_hosts" "$P/work/link"; run unlock --private "$P" work/link; rc6=$rc
[ "$rc1" -eq 2 ] && [ "$rc2" -eq 2 ] && ok "paths outside the folder refused (exit 2)" || bad "outside: $rc1 $rc2"
[ "$rc3" -eq 2 ] && ok "a missing path refused (exit 2)" || bad "missing: $rc3"
[ "$rc4" -eq 2 ] && ok "unlock without paths refused (exit 2)" || bad "no paths: $rc4"
[ "$rc5" -eq 2 ] && ok "unknown action refused (exit 2)" || bad "unknown action: $rc5"
[ "$rc6" -eq 2 ] && ok "a link is refused" || bad "link: $rc6"

echo "$((n - fails))/$n passed"
[ "$fails" -eq 0 ] && echo "ALL PASSED" || exit 1
