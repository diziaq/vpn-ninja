#!/usr/bin/env bash
# shellcheck disable=SC2154  # parameters are set by p_def/p_complete (lib/params.sh)
# tools/private-lock.sh v1.0 - keep the private folder's layout and locks (user, 2026-12-08). Run by the user only:
# the agent never changes the private folder.
#
# Layout:  <private>/README.md   locked
#          <private>/sealed/     locked, everything inside (macOS flag uchg, "Locked" in Finder, and read-only):
#                                secrets/, servers.md, redact-map.tsv, evidence-raw/, billing/, archive/
#          <private>/work/       writable: downloads/, logs/ (every script's --log-dir), known_hosts, paths.env
#
# Usage:   bash tools/private-lock.sh status     --private DIR
#          bash tools/private-lock.sh unlock     --private DIR [--recursive] PATH...
#          bash tools/private-lock.sh lock       --private DIR [--recursive] PATH...
#          bash tools/private-lock.sh seal       --private DIR PATH...
#          bash tools/private-lock.sh lock-all   --private DIR
#          bash tools/private-lock.sh unlock-all --private DIR
#          bash tools/private-lock.sh migrate    --private DIR [--apply]
#   PATH: relative to the private folder (sealed/redact-map.tsv, work/logs/run-1) or an absolute path inside it.
#   status:     every path whose state differs from the layout (inside a folder named secrets only a count); exit 0/1.
#   unlock:     a sealed file can be changed; a sealed folder takes new entries (--recursive: its contents too); it
#               prints the matching lock command. lock: the reverse.
#   seal:       moves a file or folder from work/ into sealed/evidence-raw/ and locks it (raw logs, once redacted and
#               committed). A name that exists there already is refused.
#   lock-all:   the layout's locks again, whatever was unlocked. unlock-all: everything writable (for a backup or a
#               reorganisation); lock-all afterwards.
#   migrate:    from the old flat layout (secrets/, servers.md, ..., downloads/ at the top) into sealed/ and work/; a
#               dry run listing every move unless --apply, then lock-all. A second run moves nothing.
# Changes only permissions, flags and (seal, migrate) places; prints every change; writes no log (no instance data).
# Needs no admin. Without chflags (Linux) only permissions are set, and status says so.
set -euo pipefail
S="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/params.sh
. "$S/lib/params.sh"
p_def action    --action    pos1 "enum:status|unlock|lock|seal|lock-all|unlock-all|migrate" - "what to do"
p_def priv      --private   req  dir  -  "the private folder (usually .private)"
p_def recursive --recursive bool -    -  "unlock or lock a folder together with everything inside it"
p_def apply     --apply     bool -    -  "migrate: make the moves (without it: a dry run)"
p_rest
p_parse "$@"; p_complete

root=$(cd "$priv" && pwd -P) || { echo "error: cannot open $priv" >&2; exit 2; }
has_flags=1; command -v chflags >/dev/null 2>&1 || has_flags=0
SEALED_NAMES="secrets servers.md redact-map.tsv evidence-raw billing archive"
WORK_NAMES="downloads known_hosts paths.env"

rel() { if [ "$1" = "$root" ]; then echo .; else echo "${1#"$root"/}"; fi; }
resolve() {   # PATH -> absolute path inside root, or an error
  local p="$1" d
  case "$p" in /*) ;; *) p="$root/$p" ;; esac
  [ -L "$p" ] && { echo "error: $1 is a link; give the real path" >&2; return 1; }
  [ -e "$p" ] || { echo "error: not found: $1" >&2; return 1; }
  if [ -d "$p" ]; then p=$(cd "$p" && pwd -P); else d=$(cd "$(dirname "$p")" && pwd -P); p="$d/$(basename "$p")"; fi
  case "$p" in "$root"|"$root"/*) echo "$p" ;; *) echo "error: $1 is outside the private folder $root" >&2; return 1 ;; esac
}
in_work() { case "$1" in "$root/work"|"$root/work"/*) return 0 ;; *) return 1 ;; esac; }
open_up() {   # PATH [R] -> writable, flag cleared (R: with everything inside)
  local r=(); [ "${2:-}" = R ] && r=(-R)
  if [ "$has_flags" -eq 1 ]; then chflags "${r[@]}" nouchg "$1"; fi
  chmod "${r[@]}" u+w "$1"
}
shut() {   # PATH [R] -> read-only and flagged (R: with everything inside)
  local r=(); [ "${2:-}" = R ] && r=(-R)
  if [ "$has_flags" -eq 1 ]; then chflags "${r[@]}" nouchg "$1"; fi
  chmod "${r[@]}" a-w "$1"
  if [ "$has_flags" -eq 1 ]; then chflags "${r[@]}" uchg "$1"; fi
}
is_locked() {   # ABS -> 0 when read-only and (where flags exist) carrying the lock flag
  [ ! -w "$1" ] || return 1
  [ "$has_flags" -eq 0 ] && return 0
  [ -n "$(find "$1" -maxdepth 0 -flags +uchg 2>/dev/null)" ]
}
need_layout() {
  [ -d "$root/sealed" ] && [ -d "$root/work" ] && return 0
  echo "error: $root has no sealed/ and work/: run migrate first" >&2; exit 2
}

lock_all() {
  need_layout
  open_up "$root" R
  chmod -R a-w "$root"
  chmod -R u+w "$root/work"
  if [ "$has_flags" -eq 1 ]; then find "$root" -path "$root/work" -prune -o -exec chflags uchg {} +; fi
  echo "LOCKED   everything in $root except work/"
  [ "$has_flags" -eq 1 ] || echo "note: no chflags on this system: read-only permissions only, no lock flag"
}

lock_paths() {   # unlock|lock PATH...
  local act="$1" a p rec="" again done_paths="" rc=0; shift
  [ "$#" -gt 0 ] || { echo "error: give the paths to $act, e.g.: $act sealed/redact-map.tsv" >&2; exit 2; }
  [ "$recursive" -eq 1 ] && rec=R
  for a in "$@"; do
    p=$(resolve "$a") || { rc=2; continue; }
    if in_work "$p"; then echo "skip     $(rel "$p"): work/ is always writable"; continue; fi
    if [ "$act" = unlock ]; then open_up "$p" "$rec" || rc=1; echo "UNLOCKED $(rel "$p")${rec:+ (and everything inside)}"
    else shut "$p" "$rec" || rc=1; echo "LOCKED   $(rel "$p")${rec:+ (and everything inside)}"; fi
    done_paths="$done_paths $(rel "$p")"
  done
  if [ "$act" = unlock ] && [ -n "$done_paths" ]; then
    again="bash tools/private-lock.sh lock --private $priv"; [ "$recursive" -eq 1 ] && again="$again --recursive"
    echo "Lock again when done:  $again$done_paths"
  fi
  return "$rc"
}

seal() {   # PATH...
  local a p dest rc=0
  need_layout
  [ "$#" -gt 0 ] || { echo "error: give what to seal, e.g.: seal work/logs/run-1" >&2; exit 2; }
  [ -d "$root/sealed/evidence-raw" ] || { echo "error: $root/sealed/evidence-raw is missing" >&2; exit 2; }
  for a in "$@"; do
    p=$(resolve "$a") || { rc=2; continue; }
    if ! in_work "$p" || [ "$p" = "$root/work" ] || [ "$p" = "$root/work/logs" ] || [ "$p" = "$root/work/downloads" ]; then
      echo "error: $a: only a file or folder inside work/ (not work/, logs/ or downloads/ itself) can be sealed" >&2; rc=2; continue
    fi
    dest="$root/sealed/evidence-raw/$(basename "$p")"
    [ -e "$dest" ] && { echo "error: $(rel "$dest") exists already; rename $a first" >&2; rc=2; continue; }
    open_up "$root/sealed/evidence-raw"
    if mv -- "$p" "$dest"; then shut "$dest" R; echo "SEALED   $(rel "$p") -> $(rel "$dest")"; else rc=1; fi
    shut "$root/sealed/evidence-raw"
  done
  return "$rc"
}

migrate() {
  local n m src dst moves=() planned=0
  for n in $SEALED_NAMES; do moves+=("$n:sealed/$n"); done
  for n in $WORK_NAMES; do moves+=("$n:work/$n"); done
  for m in "${moves[@]}"; do   # check everything before the first move
    src="$root/${m%%:*}"; dst="$root/${m#*:}"
    [ -e "$src" ] || continue
    [ -e "$dst" ] && { echo "error: both $(rel "$src") and $(rel "$dst") exist: move one by hand" >&2; exit 1; }
    echo "move     $(rel "$src") -> $(rel "$dst")"; planned=$((planned + 1))
  done
  [ "$planned" -gt 0 ] || echo "nothing to move: the layout is in place"
  if [ "$apply" -eq 0 ]; then echo "Dry run: nothing changed. To make the moves and lock: add --apply"; return 0; fi
  open_up "$root" R
  mkdir -p "$root/sealed" "$root/work/logs"
  for m in "${moves[@]}"; do
    src="$root/${m%%:*}"; dst="$root/${m#*:}"
    if [ -e "$src" ]; then mv -- "$src" "$dst"; fi
  done
  mkdir -p "$root/sealed/evidence-raw"   # after the moves: an old evidence-raw/ must not land inside a new one
  lock_all
}

status() {
  local p why bad=0 secret_n=0
  need_layout
  while IFS= read -r p; do
    case "$p" in
      "$root/work"|"$root/work"/*) [ -w "$p" ] && continue; why="read-only, but work/ is writable" ;;
      "$root"|"$root/README.md"|"$root/sealed"|"$root/sealed"/*)
        is_locked "$p" && continue
        if [ -w "$p" ]; then why="writable"; else why="read-only, not locked"; fi ;;
      *) why="outside sealed/ and work/" ;;
    esac
    case "/$(rel "$p")/" in */secrets/*) secret_n=$((secret_n + 1)); bad=1; continue ;; esac
    echo "  $why: $(rel "$p")"; bad=1
  done < <(find "$root" -name .DS_Store -prune -o -print)   # Finder files are not judged
  [ "$secret_n" -eq 0 ] || echo "  $secret_n item(s) inside a secrets folder differ from the layout (names not shown)"
  [ "$has_flags" -eq 1 ] || echo "note: no chflags on this system: only permissions are checked"
  if [ "$bad" -eq 0 ]; then echo "Status: OK: sealed/ locked, work/ writable"; return 0; fi
  echo "Status: DIFFERS from the layout (above). Locks back: bash tools/private-lock.sh lock-all --private $priv"
  return 1
}

case "$action" in
  status)      status ;;
  unlock|lock) need_layout; lock_paths "$action" "${P_REST[@]+"${P_REST[@]}"}" ;;
  seal)        seal "${P_REST[@]+"${P_REST[@]}"}" ;;
  lock-all)    lock_all ;;
  unlock-all)  open_up "$root" R; echo "UNLOCKED everything in $root (lock again: lock-all)" ;;
  migrate)     migrate ;;
esac
