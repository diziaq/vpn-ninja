# lib/params.sh v1.1 - one way for every script to take its parameters (sourced, not run). Works with bash 3.2.
#
# A script declares each parameter once, then calls p_parse "$@" and p_complete:
#   p_def VAR --flag KIND CHECK DEFAULT "description" [secret]
#     KIND: req (required), opt (optional), bool (flag without value, 0/1), list (repeatable, newline-separated),
#           pos1 / pos2 / ... (required, may also be given as the 1st, 2nd ... plain argument)
#     CHECK: ip name file dir newfile logdir size port hhmm url text int:MIN-MAX enum:a|b|c  ("-" = text)
#     DEFAULT: used for opt/list when the parameter is not given ("-" = none)
#     secret: the value is masked in the summary line
#   p_rest  - the script accepts further arguments after its last positional (or after "--"), kept in P_REST
#   p_kind FLAG KIND / p_value FLAG - between p_parse and p_complete: make a parameter required depending on another
# Sources of a value, in order: command line, environment variable VPN_<FLAG> (e.g. VPN_KNOWN_HOSTS for
# --known-hosts), then a question on the terminal for a missing required parameter (one by one, re-asked until the
# check passes). Without a terminal, or with P_NONINTERACTIVE=1, a missing required parameter ends the script with
# exit 2 and its name. Then one line lists every parameter as set, with its source; it goes to standard error
# (not with P_SUMMARY_QUIET=1) and is kept in P_SUMMARY for the script's log. --help prints the generated usage.

P_VARS=(); P_FLAGS=(); P_KINDS=(); P_CHECKS=(); P_DEFS=(); P_DESCS=(); P_SECRETS=(); P_SRC=(); P_REST=(); P_ACCEPTS_REST=0
P_SUMMARY=""; P_USAGE_EXTRA="${P_USAGE_EXTRA:-}"

p_def() {   # VAR FLAG KIND CHECK DEFAULT DESCRIPTION [secret]
  # v1.1: names the functions below use as locals are refused: a parameter stored in one of them is set inside the
  # function and lost (2026-12-10: syn-watch.sh --src went into p_set's local "src" and was never seen).
  case " a i pos val f v src var env missing asked lo hi c line " in *" $1 "*)
    echo "error: p_def: the variable name '$1' is used inside params.sh; choose another name for $2" >&2; exit 2 ;; esac
  P_VARS+=("$1"); P_FLAGS+=("$2"); P_KINDS+=("$3"); P_CHECKS+=("$4"); P_DEFS+=("$5"); P_DESCS+=("$6"); P_SECRETS+=("${7:-}"); P_SRC+=("")
  case "$3" in bool) printf -v "$1" '%s' 0 ;; *) printf -v "$1" '%s' "" ;; esac
}
p_rest() { P_ACCEPTS_REST=1; }
p_kind() {   # FLAG KIND - change a parameter's kind after p_parse (e.g. required only when another value says so)
  local i; i=$(p_index "$1") || { echo "error: p_kind: unknown flag $1" >&2; exit 2; }
  P_KINDS[$i]="$2"
}
p_value() {   # FLAG -> the value as given so far (command line or environment), else the default
  local i env var; i=$(p_index "$1") || return 1; var="${P_VARS[$i]}"
  if [ -n "${P_SRC[$i]}" ]; then echo "${!var}"; return 0; fi
  env="VPN_$(echo "${1#--}" | tr 'a-z-' 'A-Z_')"
  if [ -n "${!env:-}" ]; then echo "${!env}"; else [ "${P_DEFS[$i]}" != - ] && echo "${P_DEFS[$i]}"; fi
}

p_hint() {   # CHECK -> short human hint
  case "$1" in
    ip) echo "IPv4 address" ;; name) echo "short name: letters, digits, - or _" ;; file) echo "existing file" ;;
    dir) echo "existing folder" ;; newfile) echo "file to write; its folder must exist" ;; logdir) echo "folder for the log (created if missing)" ;;
    size) echo "size like 500K, 200M, 1G" ;; port) echo "HOST:PORT" ;; hhmm) echo "time HH:MM" ;; url) echo "http(s) URL" ;;
    int:*) echo "number ${1#int:}" ;; enum:*) echo "one of: $(echo "${1#enum:}" | sed 's/|/, /g')" ;; *) echo "text" ;;
  esac
}

p_valid() {   # CHECK VALUE -> 0 when the value passes
  local c="$1" v="$2" lo hi
  case "$c" in
    ip) [[ "$v" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] ;;
    name) [[ "$v" =~ ^[A-Za-z0-9_-]{1,32}$ ]] ;;
    file) [ -f "$v" ] ;;
    dir) [ -d "$v" ] ;;
    newfile) [ -n "$v" ] && [ -d "$(dirname "$v")" ] ;;
    logdir) [ -n "$v" ] && { [ -d "$v" ] || mkdir -p "$v" 2>/dev/null; } ;;
    size) [[ "$v" =~ ^[0-9]+[KMG]?$ ]] ;;
    port) [[ "$v" =~ ^([0-9.]+|localhost|\[[0-9a-fA-F:]+\]):[0-9]{1,5}$ ]] ;;
    hhmm) [[ "$v" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] ;;
    url) [[ "$v" =~ ^https?://[^[:space:]\'\"]+$ ]] ;;
    int:*) lo="${c#int:}"; hi="${lo#*-}"; lo="${lo%-*}"; [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge "$lo" ] && [ "$v" -le "$hi" ] ;;
    enum:*) case "|${c#enum:}|" in *"|$v|"*) return 0 ;; *) return 1 ;; esac ;;
    *) [ -n "$v" ] ;;
  esac
}

p_index() {   # FLAG -> index of the parameter, or nothing
  local i
  for i in "${!P_FLAGS[@]}"; do [ "${P_FLAGS[$i]}" = "$1" ] && { echo "$i"; return 0; }; done
  return 1
}

p_set() {   # INDEX VALUE SOURCE -> sets the variable after checking; exits 2 on a bad value from the command line
  local i="$1" v="$2" src="$3" var="${P_VARS[$1]}"
  if [ "${P_KINDS[$i]}" != bool ] && ! p_valid "${P_CHECKS[$i]}" "$v"; then
    echo "error: ${P_FLAGS[$i]} '$v' is not valid ($(p_hint "${P_CHECKS[$i]}"))" >&2; exit 2
  fi
  if [ "${P_KINDS[$i]}" = list ] && [ -n "${!var}" ] && [ "${P_SRC[$i]}" = "$src" ]; then printf -v "$var" '%s\n%s' "${!var}" "$v"
  else printf -v "$var" '%s' "$v"; fi
  P_SRC[$i]="$src"
}

p_note() {   # INDEX -> "; required" / "; flag" / "; default X" (a function: bash 3.2 cannot parse case inside $(...))
  case "${P_KINDS[$1]}" in
    req|pos*) echo "; required" ;;
    bool) echo "; flag" ;;
    *) if [ "${P_DEFS[$1]}" != - ]; then echo "; default ${P_DEFS[$1]}"; fi ;;
  esac
}

p_usage() {
  local i line="usage: ${P_PROG:-$(basename "$0")}"
  for i in "${!P_FLAGS[@]}"; do
    case "${P_KINDS[$i]}" in
      req|pos*) line="$line ${P_FLAGS[$i]} VALUE" ;; bool) line="$line [${P_FLAGS[$i]}]" ;; *) line="$line [${P_FLAGS[$i]} VALUE]" ;;
    esac
  done
  [ "$P_ACCEPTS_REST" -eq 1 ] && line="$line [-- MORE...]"
  echo "$line"
  for i in "${!P_FLAGS[@]}"; do
    printf '  %-16s %s (%s)%s\n' "${P_FLAGS[$i]}" "${P_DESCS[$i]}" "$(p_hint "${P_CHECKS[$i]}")" "$(p_note "$i")"
  done
  [ -n "$P_USAGE_EXTRA" ] && echo "$P_USAGE_EXTRA"
  echo "Missing required values are asked on the terminal; environment variables VPN_<FLAG> also supply values."
}

p_parse() {
  local a i pos=1 val f
  while [ $# -gt 0 ]; do
    a="$1"; shift
    case "$a" in
      -h|--help) p_usage; exit 0 ;;
      --) if [ "$P_ACCEPTS_REST" -eq 1 ]; then P_REST=("$@"); return 0; fi; echo "error: '--' is not accepted here" >&2; exit 2 ;;
      --*=*) f="${a%%=*}"; val="${a#*=}"
             i=$(p_index "$f") || { echo "error: unknown option '$f' (accepted: ${P_FLAGS[*]})" >&2; exit 2; }
             [ "${P_KINDS[$i]}" = bool ] && { echo "error: $f takes no value" >&2; exit 2; }
             p_set "$i" "$val" cli ;;
      --*) i=$(p_index "$a") || {
             if [ "$P_ACCEPTS_REST" -eq 1 ] && [ "$pos" -gt "$(p_npos)" ]; then P_REST=("$a" "$@"); return 0; fi
             echo "error: unknown option '$a' (accepted: ${P_FLAGS[*]})" >&2; exit 2; }
           if [ "${P_KINDS[$i]}" = bool ]; then printf -v "${P_VARS[$i]}" '%s' 1; P_SRC[$i]=cli
           else [ $# -gt 0 ] || { echo "error: $a needs a value ($(p_hint "${P_CHECKS[$i]}"))" >&2; exit 2; }
                p_set "$i" "$1" cli; shift; fi ;;
      *) i=$(p_posindex "$pos") || {
           if [ "$P_ACCEPTS_REST" -eq 1 ]; then P_REST=("$a" "$@"); return 0; fi
           echo "error: unexpected argument '$a'" >&2; exit 2; }
         p_set "$i" "$a" cli; pos=$((pos + 1)) ;;
    esac
  done
}
p_npos() { local i n=0; for i in "${!P_KINDS[@]}"; do case "${P_KINDS[$i]}" in pos*) n=$((n + 1)) ;; esac; done; echo "$n"; }
p_posindex() { local i; for i in "${!P_KINDS[@]}"; do [ "${P_KINDS[$i]}" = "pos$1" ] && { echo "$i"; return 0; }; done; return 1; }

p_interactive() { [ "${P_NONINTERACTIVE:-0}" != 1 ] && { : < /dev/tty; } 2>/dev/null && [ -t 2 ]; }

p_complete() {   # fill from environment, ask for missing required ones, apply defaults, print the summary line
  local i var env v missing="" asked=0
  for i in "${!P_FLAGS[@]}"; do
    var="${P_VARS[$i]}"; [ -n "${P_SRC[$i]}" ] && continue
    env="VPN_$(echo "${P_FLAGS[$i]#--}" | tr 'a-z-' 'A-Z_')"
    if [ -n "${!env:-}" ]; then p_set "$i" "${!env}" env; continue; fi
    case "${P_KINDS[$i]}" in
      req|pos*)
        if p_interactive; then
          [ "$asked" -eq 0 ] && { echo "Pre-flight: $(basename "$0") needs a few values (Enter repeats the question)." >&2; asked=1; }
          while :; do
            printf '  %s (%s, %s): ' "${P_DESCS[$i]}" "${P_FLAGS[$i]}" "$(p_hint "${P_CHECKS[$i]}")" >&2
            if [ -n "${P_SECRETS[$i]}" ]; then IFS= read -rs v < /dev/tty || v=$'\004'; echo >&2; else IFS= read -r v < /dev/tty || v=$'\004'; fi
            if [ "$v" = $'\004' ]; then echo "error: no answer for ${P_FLAGS[$i]} (end of input)" >&2; exit 2; fi
            if [ -n "$v" ] && p_valid "${P_CHECKS[$i]}" "$v"; then printf -v "$var" '%s' "$v"; P_SRC[$i]=asked; break; fi
            echo "  not valid: $(p_hint "${P_CHECKS[$i]}")" >&2
          done
        else missing="$missing ${P_FLAGS[$i]}"; fi ;;
      bool) P_SRC[$i]=default ;;
      *) if [ "${P_DEFS[$i]}" != - ]; then printf -v "$var" '%s' "${P_DEFS[$i]}"; fi; P_SRC[$i]=default ;;
    esac
  done
  if [ -n "$missing" ]; then echo "error: missing required parameter(s):$missing (no terminal to ask; see --help)" >&2; exit 2; fi
  P_SUMMARY="Parameters:"
  for i in "${!P_FLAGS[@]}"; do
    var="${P_VARS[$i]}"; v="${!var}"
    [ "${P_KINDS[$i]}" = bool ] && { [ "$v" = 1 ] && v=yes || v=no; }
    [ "${P_KINDS[$i]}" = list ] && v=$(printf '%s' "$v" | tr '\n' ',')
    [ -n "${P_SECRETS[$i]}" ] && [ -n "$v" ] && v="****"
    [ -z "$v" ] && v="(none)"
    P_SUMMARY="$P_SUMMARY ${P_FLAGS[$i]}=$v"
    [ "${P_SRC[$i]}" != cli ] && P_SUMMARY="$P_SUMMARY(${P_SRC[$i]})"
  done
  [ "${#P_REST[@]}" -gt 0 ] && P_SUMMARY="$P_SUMMARY -- ${P_REST[*]}"
  [ "${P_SUMMARY_QUIET:-0}" = 1 ] || echo "$P_SUMMARY" >&2   # quiet: the script prints it into its own log
}
