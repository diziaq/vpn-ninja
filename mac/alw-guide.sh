#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2329,SC2034  # parameters from lib/params.sh; steps are called as st_$cur
# alw-guide.sh v1.2 - the emergency entry on alwaysdata (docs/EMERGENCY-ALWAYSDATA.md), guided step by step: upload,
# the port from the panel, install as your own user, start the site, fetch the link, test from Russia; --off removes it.
#
# READ THE WARNING IN docs/EMERGENCY-ALWAYSDATA.md FIRST: a proxy breaks alwaysdata's rules (its SSH login message
# forbids "proxies"); the account can be suspended without notice. Emergency bridge only; --off the same day.
# Every step shows PREPARE, ACT, EXPECTED and IF UNEXPECTED, runs what it can itself and checks the result; on a failure:
# r = try again, s = skip (noted), q = quit. --from STEP resumes; --list prints the step cards and runs nothing.
# One SSH connection for the whole run (the alwaysdata password is asked once), closed at the end and on Ctrl+C.
# Writes <log-dir>/EVIDENCE-alw-guide-<time>.txt (no secrets: the link is never shown, only written to --links-out).
#
# Usage:  bash mac/alw-guide.sh --account NAME --links-out FILE --bin-dir DIR --known-hosts FILE --log-dir DIR
#                               [--ssh-host HOST] [--listen-ip ::] [--port 8100] [--from STEP] [--list] [--off]
# Steps:  upload port install site front link test
# Time: about 15 minutes, most of it in the alwaysdata panel.
# Works with the bash macOS ships (3.2).
# v1.2: one SSH session connection for the whole run and beyond (mac/lib-ssh-session.sh): the password is asked once;
#       v1.1's own connection did not hold through scp, so it was asked at every step (user, 2026-12-11).
# v1.1: matches server/user-xray.sh v1.2 (2026-12-11, a review): the SSH control path is short (macOS temporary
#       folders plus %C made 104 characters, which ssh refuses: every call failed); two sites: the Snake game in the
#       default site's www/ folder and Xray in a new site bound to the secret path; the command and address parsed
#       from 'site command:' and 'site address:'; step site checks that address, not the front page; new step front.
# Exit: 0 every step passed or was skipped on purpose, 1 quit at a failed step, 2 wrong usage.
set -u
root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
# shellcheck source=lib/params.sh
. "$root/lib/params.sh"
# shellcheck source=mac/lib-field.sh
. "$root/mac/lib-field.sh"
# shellcheck source=mac/lib-ssh-session.sh
. "$root/mac/lib-ssh-session.sh"
STEPS="upload port install site front link test"
p_def acct    --account     req  name   -    "the alwaysdata account name (the part before .alwaysdata.net)"
p_def shost   --ssh-host    opt  text   -    "the SSH host from the panel (default ssh-ACCOUNT.alwaysdata.net)"
p_def lip     --listen-ip   opt  text   ::   "the address from the site form's help text"
p_def lport   --port        opt  int:1-65535 - "the port from the site form's help text (asked at step port)"
p_def links   --links-out   req  newfile -   "where the link is written on this computer (keep it in .private/work/)"
p_def bindir  --bin-dir     req  dir    -    "client programs for the test (.private/work/downloads/macos)"
p_def known   --known-hosts req  newfile -   "known_hosts file for SSH (.private/work/known_hosts)"
p_def from    --from        opt  text   -    "start at this step ($STEPS)"
p_def list    --list        bool -      -    "print the step cards, run nothing"
p_def off     --off         bool -      -    "switch the entry off and remove it (after the emergency)"
p_def out_dir --log-dir     req  logdir -    "folder for the logs"
p_def sroot   --scripts-root opt dir "$root" "where the repository's scripts are (tests only)"
p_parse "$@"
P_SUMMARY_QUIET=1
p_complete
if [ -n "$from" ]; then case " $STEPS " in *" $from "*) ;; *) echo "error: --from '$from' is not one of: $STEPS" >&2; exit 2 ;; esac; fi
[ -n "$shost" ] || shost="ssh-$acct.alwaysdata.net"
pub="$acct.alwaysdata.net"
S="$sroot"

tty_in() { if [ -t 0 ]; then read -r "$1"; elif [ -r /dev/tty ] && [ -z "${GUIDE_NO_TTY:-}" ]; then read -r "$1" < /dev/tty; else read -r "$1" || eval "$1=q"; fi; }
confirm() { printf '  -> %s [y = yes, n = no]: ' "$1"; local ans; tty_in ans; [ "$ans" = y ] || [ "$ans" = Y ]; }
hr() { printf '\n============================================================================\n'; }
card() {   # STEP TITLE; the card text on stdin
  hr; echo "STEP $1: $2"; sed 's/^/  /'; }

card_upload() { card upload "the setup script onto the account" <<EOF
PREPARE: a free alwaysdata account ($acct); its password at hand (asked once for the whole run).
ACT:     the guide copies server/user-xray.sh and lib/params.sh (as params.sh) into the account's home folder, and
         the Snake game (server/front/index.html) into www/, the default site's folder (it answers at $pub/).
EXPECTED: the three files there.
IF UNEXPECTED: "Permission denied": wrong password, or SSH login off (panel: Remote access -> SSH).
              "Could not resolve": check --ssh-host against the panel (Remote access -> SSH).
EOF
}
card_port() { card port "the address and port alwaysdata assigns (browser)" <<EOF
ACT:     panel: Web -> Sites -> Add a site (a second site; the default one keeps the game) -> Configuration -> Type:
         User program (type "User" in the list's search box; it is the last entry). Under the Command field a help
         text names an address (::) and a port (for example 8100). Keep this form open: the address and command
         come from the next step.
EXPECTED: you type the port here.
EOF
}
card_install() { card install "Xray as your own user (over SSH)" <<EOF
ACT:     the guide runs on alwaysdata: bash user-xray.sh --listen-ip $lip --listen-port <port> --host $pub
         (pinned Xray 26.11.9 checked by SHA-256, config checked by xray run -test, the link into ~/vpn-links.txt).
EXPECTED: "Status: DONE", the site command (run.sh) and the site address (the name plus the secret path).
IF UNEXPECTED: "FAILED (download ...)": alwaysdata cannot reach GitHub: upload the pinned Xray-linux-64.zip and run
              user-xray.sh by hand with --zip (EMERGENCY-ALWAYSDATA.md section 4).
EOF
}
card_site() { card site "start it (browser)" <<EOF
ACT:     in the new site's form: Addresses = the site address the install step printed; Type User program;
         Command = the site command it printed; Advanced: "Exclude the path" UNticked, Idle time 1800 (never 0: a
         process running for days breaks their rules). Submit.
CHECK:   the guide asks the site address (the first request starts run.sh; a few tries).
EXPECTED: an answer without a web page in it (Xray's own short reply, or the off responder's 404).
IF UNEXPECTED: a web page (HTML): the address is not bound to the new site (the default site answered). 502/503: the
              program does not start: check the command and the port; the site's log in the panel says why.
EOF
}
card_front() { card front "the game at the front" <<EOF
CHECK:   the guide asks https://$pub/ .
EXPECTED: HTTP 200 and the Snake page (from www/index.html, served by the default site: no program of ours runs).
EOF
}
card_link() { card link "the link onto this computer" <<EOF
ACT:     the guide copies ~/vpn-links.txt from alwaysdata to $links (mode 600). The link is never shown.
EXPECTED: one vless:// line with mode=packet-up.
AFTER:   put it into the password manager; delete the file when the emergency ends (--off does it).
EOF
}
card_test() { card test "the link from the Russian line" <<EOF
PREPARE: EVERY VPN OFF: v2rayN and any other VPN app quit, the router's VPN paused (MODE switch), no hotspot through a VPN.
ACT:     the guide runs mac/smoke-links.sh on the link (under 2 minutes).
EXPECTED: SMOKE: GO with the exit address and a speed.
IF UNEXPECTED: STOP once: run again (the first request starts Xray). STOP twice: is the site saved with the command
              (step site)? Through a tunnel the guide refuses to test.
EOF
}

log="$out_dir/EVIDENCE-alw-guide-$(date -u +%Y%m%d-%H%M%S).txt"
if [ "$list" -eq 1 ]; then for st in $STEPS; do "card_$st"; done; echo; echo "--off: the Xray site deleted in the panel, its files removed (the game stays)."; exit 0; fi
f_begin alw-guide.sh 1.2 "$log" "account: $acct"
echo "WARNING: a proxy on alwaysdata breaks its rules (its SSH login message forbids \"proxies\"); the account can be"
echo "suspended without notice. Emergency bridge only. Read docs/EMERGENCY-ALWAYSDATA.md first; run --off the same day."
cm=$(mktemp -d) || exit 2
ssh_session_prepare || exit 2
SSHO=(-o "UserKnownHostsFile=$known" "${SSH_SESSION_OPTS[@]}")   # one connection for the session (lib-ssh-session.sh)
cleanup() { rm -rf -- "$cm"; }   # the session connection stays open for the next script (30 minutes idle)
trap cleanup EXIT
rsh() { ssh "${SSHO[@]}" "$acct@$shost" "$@"; }
if [ "$list" -eq 0 ]; then echo; echo "Connecting to $shost (the alwaysdata password is asked once, if at all):"; ssh_session_open "${SSHO[@]}" "$acct@$shost" || f_end "FAILED (no SSH connection to $shost)" 1; fi

st_upload() { scp -q "${SSHO[@]}" "$S/server/user-xray.sh" "$acct@$shost:user-xray.sh" && scp -q "${SSHO[@]}" "$S/lib/params.sh" "$acct@$shost:params.sh" \
  && rsh 'mkdir -p www' && scp -q "${SSHO[@]}" "$S/server/front/index.html" "$acct@$shost:www/index.html" \
  && rsh 'test -s user-xray.sh && test -s params.sh && test -s www/index.html' && echo "  the three files are on the account"; }
st_port() {
  if [ -z "$lport" ]; then printf '  -> the port from the help text: '; tty_in lport; fi
  case "$lport" in ''|*[!0-9]*) echo "  not a port number: '$lport'"; lport=""; return 1 ;; esac
  echo "  listening on [$lip]:$lport"; }
st_install() {
  [ -n "$lport" ] || { echo "  no port yet: run step port first"; return 1; }
  ssh "${SSHO[@]}" -t "$acct@$shost" "bash user-xray.sh --listen-ip '$lip' --listen-port '$lport' --host '$pub'" 2>&1 | tr -d '\r' | tee "$cm/install.out" | sed 's/^/    /'
  grep -q '^Status: *DONE' "$cm/install.out" || return 1
  cmdline=$(sed -n 's/^ *site command: *//p' "$cm/install.out" | head -n 1)
  siteaddr=$(sed -n 's/^ *site address: *\([^ ]*\).*/\1/p' "$cm/install.out" | head -n 1)
  [ -n "$cmdline" ] && [ -n "$siteaddr" ] || { echo "  the install printed no site command or address (user-xray.sh older than v1.2?)"; return 1; }
  echo "  site command: $cmdline"
  echo "  site address: $siteaddr   (secret: type it into the form, do not share it)"; }
st_site() {
  if [ -z "${siteaddr:-}" ]; then printf '  -> the site address the install step printed (name/path): '; tty_in siteaddr; fi
  case "${siteaddr:-}" in */*) ;; *) echo "  not a name with a path: '${siteaddr:-}'"; siteaddr=""; return 1 ;; esac
  confirm "Saved the new site with that address, Type User program and that command (Submit)?" || return 1
  local n code=000 html=0
  for n in 1 2 3 4 5; do
    code=$(curl -s -o "$cm/site.body" --max-time 15 -w '%{http_code}' "https://$siteaddr" 2>/dev/null || true)
    html=0; grep -qi '<html' "$cm/site.body" 2>/dev/null && html=1
    echo "  try $n: the site address answered HTTP ${code:-000}$([ "$html" = 1 ] && echo ", a web page")"
    case "$code" in 50*|000|"") ;; *) [ "$html" = 0 ] && return 0 ;; esac
    sleep 3
  done
  if [ "$html" = 1 ]; then echo "  a web page: the default site answered: the address is not bound to the new site"
  else echo "  the program does not start: check the command and the port; the site's log says why"; fi
  return 1; }
st_front() {
  local code
  code=$(curl -s -o "$cm/front.body" --max-time 15 -w '%{http_code}' "https://$pub/" 2>/dev/null || true)
  echo "  https://$pub/ answered HTTP ${code:-000}"
  [ "$code" = 200 ] && grep -q '<title>Snake</title>' "$cm/front.body" && echo "  the game is there"; }
st_link() {
  ( umask 077; scp -q "${SSHO[@]}" "$acct@$shost:vpn-links.txt" "$links" ) || return 1
  chmod 600 "$links"
  local n; n=$(grep -c '^vless://' "$links" || true)
  echo "  $links: $n link(s), mode $(grep -o 'mode=[a-z-]*' "$links" | head -n 1 | cut -d= -f2) (the link itself is not shown)"
  [ "$n" -ge 1 ]; }
st_test() {
  local via gw
  via=$(route -n get "$pub" 2>/dev/null | awk '/interface:/ {print $2}'); gw=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2}')
  echo "  traffic to $pub goes through: ${via:-?}; gateway: ${gw:-?}; websites see: $(f_public_ip)"
  case "$via" in utun*) echo "  THROUGH A TUNNEL: quit every VPN app, then r"; return 1 ;; esac
  confirm "Is every VPN off, the router's VPN paused too?" || return 1
  bash "$S/mac/smoke-links.sh" "$links" --bin-dir "$bindir" --log-dir "$out_dir" < /dev/null | sed 's/^/    /'
  [ "${PIPESTATUS[0]}" -eq 0 ]; }

if [ "$off" -eq 1 ]; then
  hr; echo "OFF: remove the emergency entry"
  echo "  1. Browser, panel: Web -> Sites -> delete the site bound to the secret path (the game's site stays). This stops Xray."
  confirm "Done?" || f_end "INCOMPLETE (site not switched back)" 1
  rsh 'rm -rf ~/xray ~/vpn-links.txt ~/user-xray.sh ~/params.sh ~/EVIDENCE-user-xray-*.txt; ls -d ~/xray 2>/dev/null; true' | grep -q xray \
    && f_end "FAILED (files still on the account)" 1
  echo "  2. files removed from the account"
  rm -f -- "$links"; echo "  3. $links removed; delete the entry in the password manager and the clients too"
  f_end "OFF" 0
fi

passed=""; skipped=""; started=0
for cur in $STEPS; do
  [ -n "$from" ] && [ "$started" -eq 0 ] && [ "$cur" != "$from" ] && continue
  started=1
  "card_$cur"
  while :; do
    if "st_$cur"; then echo "  OK: $cur"; passed="$passed $cur"; break; fi
    printf '  -> step %s did not pass: r = try again, s = skip, q = quit: ' "$cur"; tty_in ans
    case "$ans" in s) skipped="$skipped $cur"; break ;; q) echo; echo "passed:${passed:- none}; skipped:${skipped:- none}"; f_end "QUIT at $cur" 1 ;; *) ;; esac
  done
done
echo; echo "passed:${passed:- none}; skipped:${skipped:- none}"
echo "When the emergency ends: bash mac/alw-guide.sh ... --off (the same parameters)."
f_end "$([ -z "$skipped" ] && echo DONE || echo "DONE with skips:$skipped")" 0
