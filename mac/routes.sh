#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2086,SC2034  # parameters are set by p_def/p_complete (lib/params.sh); curl's numbers split on purpose
# routes.sh v1.6 - split routing (D-30) kept up to date: which sites need the VPN from this network, and Podkop's list.
#
# One state file (--state, a TSV kept in .private/work/; copy it into the repository when you want it recorded) holds
# one line per site: site, want, verdict, detail, checked. Three actions:
#   --check   check sites straight from this network (--site NAME, repeatable, or --file with one site per line):
#             reachable (ok; also with a certificate this computer does not trust), slow (a stall or under --min-kbps on
#             the first --bytes), blocked (no connection, no TLS, no answer) or unknown (the name does not resolve); each result replaces that site's previous line, new sites are added
#             (want auto). Refused through a VPN tunnel; with --router it also refuses while the router's VPN is on.
#   --compare the state against the router's list (router/podkop-lists.sh --show): what to add, what to remove.
#   --push    the router's list set to the state: want vpn, or want auto with verdict slow or blocked; never want
#             direct. Podkop's maintained lists come from --community (default youtube). Changes BERYL's routing to
#             split (D-30) if it still sends everything.
# want: auto (follow the check), vpn (always through the VPN), direct (never), vpn-ru (a Russian site through the VPN,
# set deliberately). Set it with --set (or by hand).
# Russian sites (v1.4, user 2026-12-11): the Russian zones (.ru .su .рф .moscow .москва .tatar) and the Russian services
# on other domains named in mac/routes-russian.txt go through the VPN only with want vpn-ru, set by --set vpn-ru; never
# automatically (a check finding one blocked reports it as a decision), and --set vpn refuses them. --compare audits
# the router: a Russian domain on its list without want vpn-ru is NOT DELIBERATE and fails the compare.
# Site: a domain (example.com covers its subdomains in Podkop) or a URL to probe (https://example.com/path); the
# domain of a URL is what goes into Podkop's list.
# Writes <log-dir>/EVIDENCE-routes-<action>-<time>.txt.
#
# Usage:  bash mac/routes.sh --check [--site NAME]... [--file FILE] --state FILE [--router IP] --log-dir DIR
#         bash mac/routes.sh --compare --state FILE --router IP --log-dir DIR
#         bash mac/routes.sh --push --state FILE --router IP [--community "youtube"] --log-dir DIR
#         bash mac/routes.sh --set vpn|direct|auto|vpn-ru [--site NAME]... [--file FILE] --state FILE --log-dir DIR
# Time: --check about --timeout seconds per --parallel sites; --compare and --push a few seconds.
# Works with the bash macOS ships (3.2).
# Exit: 0 done, 1 refused or failed, 2 wrong usage.
# v1.6: white and black list (D-31): want vpn entries are the white list (a suffix such as com covers every .com
#       name), want direct entries the black list, pushed as Podkop's exclusion list, which wins over a broader white
#       entry (vk.com direct under com). Russian services named in routes-russian.txt that a white entry covers go on the
#       black list by themselves, unless set vpn-ru. --compare shows both lists.
# v1.5: --push --site NAME... pushes only those (each must be in the VPN set), for a first push of test markers
#       (plan R4); --community none leaves Podkop's own lists out.
# v1.4: Russian sites only deliberately (want vpn-ru), audited by --compare (user, 2026-12-11).
# v1.3: --set vpn|direct|auto: the want of the given sites set without a check (a new site is added unchecked), for
#       rules the user decides, such as all of AWS through the VPN even where reachable (user, 2026-12-11).
# v1.2: an untrusted certificate (curl 60: Russian services use Russia's own authority, which macOS does not carry)
#       is ok (the server answered), and a name that does not resolve is unknown, never routed (2026-12-11: v1.1 called
#       gosuslugi.ru blocked and would have put it on the VPN list; L86).
# v1.1: the router calls' own logs are kept in --log-dir (v1.0 kept them in a temporary folder that was removed, so a
#       failed call's cause was lost, 2026-12-11); a failure shows the last 12 lines and that log's path.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
p_def do_check   --check     bool -          -   "check sites from this network"
p_def do_compare --compare   bool -          -   "compare the state with the router's list"
p_def do_push    --push      bool -          -   "set the router's list from the state"
p_def setw       --set       opt  'enum:vpn|direct|auto|vpn-ru' - "set the want of the given sites, no check (vpn-ru: a Russian site, deliberately)"
p_def sites      --site      list text       -   "a site to check (repeatable)"
p_def sfile      --file      opt  file       -   "a file with sites to check, one per line (# comments)"
p_def state      --state     req  newfile    -   "the state file (TSV, kept in .private/work/)"
p_def router     --router    opt  ip         -   "the router (needed for --compare and --push)"
p_def community  --community opt  text       youtube "Podkop's maintained lists to use (space-separated; none for no list)"
p_def tmo        --timeout   opt  int:3-60   12  "seconds per check"
p_def nbytes     --bytes     opt  int:16384-4194304 524288 "bytes read per site for the speed"
p_def minkbps    --min-kbps  opt  int:1-100000 150 "slower than this (KB/s) over a full read counts as slow"
p_def par        --parallel  opt  int:1-16   6   "checks at the same time"
p_def out_dir    --log-dir   req  logdir     -   "folder for the log"
p_def sroot      --scripts-root opt dir "$root" "where the repository's scripts are (tests only)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
n_act=$((do_check + do_compare + do_push)); [ -n "$setw" ] && n_act=$((n_act + 1))
[ "$n_act" -eq 1 ] || { echo "error: give exactly one of --check, --compare, --push, --set" >&2; exit 2; }
if { [ "$do_compare" -eq 1 ] || [ "$do_push" -eq 1 ]; } && [ -z "$router" ]; then echo "error: --compare and --push need --router" >&2; exit 2; fi
act=check; [ "$do_compare" -eq 1 ] && act=compare; [ "$do_push" -eq 1 ] && act=push; [ -n "$setw" ] && act="set"
log="$out_dir/EVIDENCE-routes-$act-$(date -u +%Y%m%d-%H%M%S).txt"
f_begin routes.sh 1.6 "$log" "$act"
sec() { printf '\n---- %s ----\n' "$1"; }
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT
TAB=$(printf '\t')

# ---- the state file: header, then site<TAB>want<TAB>verdict<TAB>detail<TAB>checked
HEADER="# site	want	verdict	detail	checked   (routes.sh state; want: auto | vpn | direct)"
state_load() {   # validates; copies the data lines to $work/state
  : > "$work/state"
  [ -f "$state" ] || return 0
  local n=0 bad=0 site want rest
  while IFS="$TAB" read -r site want rest; do
    n=$((n + 1))
    case "$site" in ''|'#'*) continue ;; esac
    case "$want" in auto|vpn|direct|vpn-ru) ;; *) echo "error: $state line $n: want '$want' is not auto, vpn, direct or vpn-ru" >&2; bad=1 ;; esac
    printf '%s\t%s\t%s\n' "$site" "$want" "$rest" >> "$work/state"
  done < "$state"
  [ "$bad" -eq 0 ] || f_end "FAILED (state file: fix the lines named above)" 1
}
state_save() {   # atomically, header first, sorted by site
  local tmpf="$state.new.$$"
  { echo "$HEADER"; sort -t "$TAB" -k1,1 "$work/state"; } > "$tmpf" && mv -f "$tmpf" "$state"
}
domain_of() { local s="${1#*://}"; s="${s%%/*}"; s="${s%%:*}"; printf '%s' "$s" | tr 'A-Z' 'a-z'; }
RU_ZONES="ru su xn--p1ai moscow xn--80adxhks tatar"   # .ru .su .рф .moscow .москва .tatar
RU_NAMED="$sroot/mac/routes-russian.txt"               # Russian services on other domains
is_russian() {   # domain -> 0 when it is a Russian site
  local d="$1" z n
  for z in $RU_ZONES; do case "$d" in "$z"|*".$z") return 0 ;; esac; done
  [ -f "$RU_NAMED" ] || return 1
  for n in $(grep -v -E '^[[:space:]]*(#|$)' "$RU_NAMED" | awk '{print $1}'); do case "$d" in "$n"|*".$n") return 0 ;; esac; done
  return 1
}
vpn_set() {   # the domains that belong in Podkop's list, from the state
  awk -F "$TAB" '$2 == "vpn" || $2 == "vpn-ru" || ($2 == "auto" && ($3 == "slow" || $3 == "blocked")) {print $2 "\t" $1}' "$work/state" \
    | while IFS="$TAB" read -r w s; do d=$(domain_of "$s")
        if [ "$w" != vpn-ru ] && is_russian "$d"; then continue; fi   # a Russian site only deliberately
        echo "$d"; done | grep -v '^$' | sort -u
}
direct_set() {   # the black list: want direct, plus named Russian services a white entry covers (unless vpn-ru)
  local w n
  {
    awk -F "$TAB" '$2 == "direct" {print $1}' "$work/state" | while read -r s; do domain_of "$s"; echo; done
    if [ -f "$RU_NAMED" ]; then
      vpn_set > "$work/white.tmp"
      for n in $(grep -v -E '^[[:space:]]*(#|$)' "$RU_NAMED" | awk '{print $1}'); do
        awk -F "$TAB" -v s="$n" '$1 == s && $2 == "vpn-ru" {f = 1} END {exit !f}' "$work/state" && continue
        while read -r w; do case "$n" in "$w"|*".$w") echo "$n"; break ;; esac; done < "$work/white.tmp"
      done
    fi
  } | grep -v '^$' | sort -u
}
ru_waiting() {   # Russian sites a check found blocked or slow, not set: a decision for the user
  awk -F "$TAB" '$2 == "auto" && ($3 == "slow" || $3 == "blocked") {print $1}' "$work/state" \
    | while read -r s; do d=$(domain_of "$s"); is_russian "$d" && echo "$d"; done | sort -u
}
router_show() {   # -> $work/router.out; machine lines kept
  bash "$sroot/mac/run-on-router.sh" --router "$router" --script router/podkop-lists.sh --log-dir "$out_dir" -- --show < /dev/null > "$work/router.raw" 2>&1
  tr -d '\r' < "$work/router.raw" > "$work/router.out"
  grep -q '^Status: *SHOWN' "$work/router.out"
}

state_load

if [ "$act" = set ]; then
  : > "$work/todo"
  [ -n "$sites" ] && printf '%s\n' "$sites" >> "$work/todo"
  [ -n "$sfile" ] && grep -v -E '^[[:space:]]*(#|$)' "$sfile" | awk '{print $1}' >> "$work/todo"
  [ -s "$work/todo" ] || { echo "error: no site: give --site or --file" >&2; f_end "FAILED (no sites)" 2; }
  sec "want $setw"
  if [ "$setw" = vpn ]; then
    ru=$(while read -r s; do d=$(domain_of "$s"); is_russian "$d" && echo "$d"; done < <(sort -u "$work/todo"))
    if [ -n "$ru" ]; then
      echo "  Russian sites go through the VPN only deliberately: $(echo "$ru" | tr '\n' ' ')"
      echo "  if you mean it: the same command with --set vpn-ru"
      f_end "REFUSED (Russian sites need --set vpn-ru)" 1
    fi
  fi
  if [ "$setw" = vpn-ru ]; then
    nr=$(while read -r s; do d=$(domain_of "$s"); is_russian "$d" || echo "$d"; done < <(sort -u "$work/todo"))
    [ -z "$nr" ] || { echo "  not Russian sites, use --set vpn for them: $(echo "$nr" | tr '\n' ' ')"; f_end "REFUSED (vpn-ru is for Russian sites)" 1; }
  fi
  while read -r s; do
    old=$(awk -F "$TAB" -v s="$s" '$1 == s' "$work/state")
    if [ -n "$old" ]; then
      awk -F "$TAB" -v OFS="$TAB" -v s="$s" -v w="$setw" '$1 == s {$2 = w} {print}' "$work/state" > "$work/state.n" && mv "$work/state.n" "$work/state"
      echo "  $s: $(printf '%s' "$old" | cut -f2) -> $setw"
    else
      printf '%s\t%s\t%s\t%s\t%s\n' "$s" "$setw" "-" "set by hand, not checked" "-" >> "$work/state"
      echo "  $s: added, $setw"
    fi
  done < <(sort -u "$work/todo")
  state_save
  echo "  would go through the VPN: $(vpn_set | tr '\n' ' ')"
  rul=$(vpn_set | while read -r d; do is_russian "$d" && echo "$d"; done | tr '\n' ' ')
  [ -z "$rul" ] || echo "  Russian sites among them (deliberate, want vpn-ru): $rul"
  f_end "SET $(sort -u "$work/todo" | wc -l | tr -d ' ') sites to $setw" 0
fi

if [ "$act" = check ]; then
  sec "The way out"
  via=$(route -n get 1.1.1.1 2>/dev/null | awk '/interface:/ {print $2}'); gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
  echo "  traffic goes through: ${via:-?}; gateway: ${gw:-?}; websites see: $(f_public_ip)"
  case "$via" in utun*) echo "  THROUGH A TUNNEL: quit every VPN app, then run again"; f_end "REFUSED (VPN tunnel)" 1 ;; esac
  if [ -n "$router" ]; then
    router_show || { sed 's/^/    /' "$work/router.out" | tail -n 12; f_end "FAILED (router not readable: its log is named above)" 1; }
    grep -q '^PAUSED yes' "$work/router.out" || { echo "  the router's VPN is ON: listed sites would go through it. Pause it (MODE switch), then run again."; f_end "REFUSED (router VPN on)" 1; }
    echo "  the router's VPN is paused (its own mark): the checks see the provider's line"
  else
    echo "  NOTE: no --router: that the router's VPN is paused is not checked (give --router to check it)"
  fi
  : > "$work/todo"
  [ -n "$sites" ] && printf '%s\n' "$sites" >> "$work/todo"   # a list parameter: one value per line
  [ -n "$sfile" ] && grep -v -E '^[[:space:]]*(#|$)' "$sfile" | awk '{print $1}' >> "$work/todo"
  [ -s "$work/todo" ] || { echo "error: no site to check: give --site or --file" >&2; f_end "FAILED (no sites)" 2; }
  sec "Checks ($(sort -u "$work/todo" | wc -l | tr -d ' ') sites, $par at a time, $tmo s each, the first $nbytes bytes)"
  probe() {   # site -> one line: site<TAB>verdict<TAB>detail
    local s="$1" url out rc code size tt spd tc ta v d
    case "$s" in *://*) url="$s" ;; *) url="https://$s/" ;; esac
    out=$(curl -s -o /dev/null -L --max-redirs 5 -r "0-$((nbytes - 1))" --max-time "$tmo" \
      -w '%{http_code} %{size_download} %{time_total} %{speed_download} %{time_connect} %{time_appconnect}' "$url" 2>/dev/null); rc=$?
    set -- $out; code=${1:-000}; size=${2:-0}; tt=${3:-0}; spd=${4:-0}; tc=${5:-0}; ta=${6:-0}
    local kbps; kbps=$(awk -v b="$spd" 'BEGIN {printf "%d", b / 1024}')
    case "$rc" in
      0) if [ "$size" -ge "$nbytes" ] && [ "$kbps" -lt "$minkbps" ]; then v=slow; d="HTTP $code, ${kbps} KB/s on $size bytes"
         else v=ok; d="HTTP $code, $size bytes in ${tt}s (${kbps} KB/s)"; fi ;;
      6) v=unknown; d="name not resolved (no such name, or blocked by name: not routed; set want vpn by hand)" ;;
      7) v=blocked; d="connection refused" ;;
      60) v=ok; d="answered with a certificate this computer does not trust (Russian services use Russia's own authority)" ;;
      35) v=blocked; d="TLS failed (curl 35)" ;;
      28) if [ "$size" -gt 0 ]; then v=slow; d="stalled after $size bytes in ${tt}s"
          elif awk -v c="$tc" 'BEGIN {exit !(c == 0)}'; then v=blocked; d="no connection in ${tmo}s"
          elif awk -v a="$ta" 'BEGIN {exit !(a == 0)}'; then v=blocked; d="connected, no TLS answer in ${tmo}s"
          else v=blocked; d="TLS up, no data in ${tmo}s"; fi ;;
      *) v=blocked; d="curl error $rc" ;;
    esac
    printf '%s\t%s\t%s\n' "$s" "$v" "$d"
  }
  n=0
  sort -u "$work/todo" > "$work/todo.u"
  while read -r s; do
    n=$((n + 1)); ( probe "$s" > "$work/r.$n" ) &
    [ $((n % par)) -eq 0 ] && wait
  done < "$work/todo.u"
  wait
  now=$(date -u +%Y-%m-%dT%H:%MZ)
  cat "$work"/r.* 2>/dev/null | sort > "$work/results"
  awk -F "$TAB" '{printf "  %-8s %-40s %s\n", $2, $1, $3}' "$work/results"
  # merge: a checked site keeps its want, gets the new verdict; a new site comes in as auto
  while IFS="$TAB" read -r s v d; do
    w=$(awk -F "$TAB" -v s="$s" '$1 == s {print $2; exit}' "$work/state"); [ -n "$w" ] || w=auto
    awk -F "$TAB" -v s="$s" '$1 != s' "$work/state" > "$work/state.n" && mv "$work/state.n" "$work/state"
    printf '%s\t%s\t%s\t%s\t%s\n' "$s" "$w" "$v" "$d" "$now" >> "$work/state"
  done < "$work/results"
  state_save
  echo; echo "  state saved: $state ($(grep -vc '^#' "$state") sites)"
  echo "  would go through the VPN: $(vpn_set | tr '\n' ' ')"
  w=$(ru_waiting | tr '\n' ' ')
  [ -z "$w" ] || echo "  Russian sites found blocked or slow, NOT routed (your decision: --set vpn-ru, or --set direct): $w"
  f_end "CHECKED $(wc -l < "$work/results" | tr -d ' '): $(grep -c "${TAB}ok${TAB}" "$work/results" || true) ok, $(grep -c "${TAB}slow${TAB}" "$work/results" || true) slow, $(grep -c "${TAB}blocked${TAB}" "$work/results" || true) blocked, $(grep -c "${TAB}unknown${TAB}" "$work/results" || true) unknown" 0
fi

# ---- compare and push need the router's view
router_show || { sed 's/^/    /' "$work/router.out" | tail -n 12; f_end "FAILED (router not readable: its log is named above)" 1; }
sed -n 's/^LIST //p' "$work/router.out" | sort -u > "$work/have"
sed -n 's/^DIRECT //p' "$work/router.out" | sort -u > "$work/dhave"
vpn_set > "$work/want"
direct_set > "$work/dwant"
sec "The router ($router)"
echo "  $(grep '^MODE' "$work/router.out"), $(grep '^PAUSED' "$work/router.out"), community lists: $(sed -n 's/^COMMUNITY //p' "$work/router.out" | tr '\n' ' ')"
echo "  its list: $(wc -l < "$work/have" | tr -d ' ') domains; the state wants: $(wc -l < "$work/want" | tr -d ' ')"
add=$(comm -13 "$work/have" "$work/want"); del=$(comm -23 "$work/have" "$work/want")
echo "  to add (needed, not on the router): ${add:-none}" | tr '\n' ' '; echo
echo "  to remove (on the router, not needed): ${del:-none}" | tr '\n' ' '; echo
dadd=$(comm -13 "$work/dhave" "$work/dwant"); ddel=$(comm -23 "$work/dhave" "$work/dwant")
echo "  black list (always direct): the state wants $(wc -l < "$work/dwant" | tr -d ' '), the router has $(wc -l < "$work/dhave" | tr -d ' ')"
echo "  black list to add: ${dadd:-none}" | tr '\n' ' '; echo
echo "  black list to remove: ${ddel:-none}" | tr '\n' ' '; echo
sec "Russian sites (audit)"
deliberate=$(awk -F "$TAB" '$2 == "vpn-ru" {print $1}' "$work/state" | while read -r s; do domain_of "$s"; echo; done | grep -v '^$' | sort -u)
notdel=""
while read -r d; do
  [ -n "$d" ] || continue; is_russian "$d" || continue
  if printf '%s\n' "$deliberate" | grep -qx -- "$d"; then echo "  $d: on the router, deliberate (want vpn-ru)"
  else echo "  $d: on the router, NOT DELIBERATE (no want vpn-ru in the state)"; notdel="$notdel $d"; fi
done < "$work/have"
for d in $deliberate; do grep -qx -- "$d" "$work/have" || echo "  $d: deliberate (want vpn-ru), not on the router yet"; done
[ -n "$(printf '%s\n' "$deliberate" "$(cat "$work/have")" | grep -v '^$' | while read -r d; do is_russian "$d" && echo x; done)" ] || echo "  none: no Russian site goes through the VPN"
w=$(ru_waiting | tr '\n' ' '); [ -z "$w" ] || echo "  waiting for your decision (found blocked or slow, not routed): $w"
if [ "$act" = compare ]; then
  [ -z "$notdel" ] || f_end "FAILED: Russian sites on the router not set deliberately:$notdel (--set vpn-ru, or --push to remove them)" 1
  if [ -z "$add$del$dadd$ddel" ] && grep -q '^MODE split' "$work/router.out"; then f_end "IN STEP" 0; fi
  f_end "DIFFERS: run --push to set the router's list" 0
fi

# ---- push
sec "Push"
if [ -n "$sites" ]; then   # only the named sites (plan R4: the markers first)
  : > "$work/only"
  for s in $sites; do d=$(domain_of "$s"); grep -qx -- "$d" "$work/want" || f_end "REFUSED ($d is not in the VPN set: --set it first)" 1; echo "$d" >> "$work/only"; done
  sort -u "$work/only" > "$work/want"; echo "  only: $(tr '\n' ' ' < "$work/want")"
fi
doms=$(tr '\n' ' ' < "$work/want")
[ "$community" = none ] && community=""   # none: no Podkop list (a push of test markers only)
bash "$sroot/mac/run-on-router.sh" --router "$router" --script router/podkop-lists.sh --log-dir "$out_dir" -- --apply --domains "$doms" --direct-domains "$(tr '\n' ' ' < "$work/dwant")" --community "$community" < /dev/null > "$work/apply.raw" 2>&1
tr -d '\r' < "$work/apply.raw" | sed 's/^/    /'
res=$(tr -d '\r' < "$work/apply.raw" | sed -n 's/^Status: *//p' | head -n 1)
case "$res" in APPLIED*|UNCHANGED*) f_end "PUSHED: $res" 0 ;; *) f_end "FAILED (router: ${res:-no answer})" 1 ;; esac
