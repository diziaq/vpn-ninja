#!/usr/bin/env bash
# shellcheck disable=SC2015  # "check && ok || bad": ok never fails
# Test for guide/src/build_guide.py and tools/guide-lint.py with two tiny pages written into a temporary folder
# (no network): links between pages become tab links, a link to a missing page or anchor fails the build and is
# named, the lint catches one planted hit per rule and passes a clean page. Writes only under a temporary folder.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d) || exit 2
trap 'rm -rf -- "$tmp"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
build() { python3 -I "$root/guide/src/build_guide.py" --pages "$1" --out "$2"; }
lint() { python3 -I "$root/tools/guide-lint.py" --paths "$@"; }

p="$tmp/pages"; mkdir -p "$p"
cat > "$p/00-start.md" <<'EOF'
# Start here

For a reader with no network knowledge; at the end they know the order of the steps.

See [the flash step](10-router.md#flash), the [router page](10-router.md) and [below](#order).

<a id="order"></a>
## The order

On the computer:

```
bash server/setup-server.sh --help
```

Example address 192.0.2.10, router LAN 10.77.0.1, loopback 127.0.0.1. The travel router has a MAC address.
Resolvers 1.1.1.1 and 8.8.8.8, mask 255.255.255.0. Its readme is `windows/phase2b2c-EXECUTED/README-RU.txt`.

On the VPN server (as root):

```
bash /root/rotate-keys.sh
```

On the computer:

```
bash -c "echo hello"
```
EOF
cat > "$p/10-router.md" <<'EOF'
# Travel router

Who this page is for.

<a id="flash"></a>
## Flash

Back to [the order](00-start.md#order).

- **Act:**

  On the computer:
  ```
  echo one
  echo two
  ```
EOF

# --- build ---
rc=0; build "$p" "$tmp/out.html" > "$tmp/log" 2>&1 || rc=$?
[[ "$rc" -eq 0 && -s "$tmp/out.html" ]] && ok "two pages build" || { bad "build (rc $rc)"; cat "$tmp/log"; }
grep -q '<a href="#tab-00-start" role="tab"[^>]*>Start here</a>' "$tmp/out.html" \
  && grep -q '<a href="#tab-10-router" role="tab"[^>]*>Travel router</a>' "$tmp/out.html" \
  && ok "one tab per page in file-name order, labelled by the page's title" || bad "tab labels"
grep -q '<a id="10-router-flash"></a>' "$tmp/out.html" && grep -q '<h2>Flash</h2>' "$tmp/out.html" \
  && ok "a written anchor before a heading of the same name keeps one id" || bad "anchor before heading"
grep -q 'href="#10-router-flash"' "$tmp/out.html" && grep -q 'href="#tab-10-router"' "$tmp/out.html" \
  && grep -q 'href="#00-start-order"' "$tmp/out.html" && grep -q 'id="10-router-flash"' "$tmp/out.html" \
  && ! grep -q 'href="[^"#]*\.md' "$tmp/out.html" \
  && ok "page and anchor links become tab links; no .md link left" || bad "tab links"
grep -q '<pre><code>echo one$' "$tmp/out.html" && grep -q '^echo two</code></pre>' "$tmp/out.html" \
  && ok "a code block indented in a list item stays a code block, one line per command" || bad "indented code block"
grep -q 'class="nojs-note"' "$tmp/out.html" && ! grep -Eq '<(link|img|script) [^>]*src="https?:' "$tmp/out.html" \
  && grep -q '@font-face' "$tmp/out.html" \
  && ok "offline single file: fonts embedded, nothing loaded from the network, readable without JavaScript" || bad "offline"

cp -R "$p" "$tmp/broken"
echo 'Also [a missing anchor](10-router.md#nope).' >> "$tmp/broken/00-start.md"
rc=0; build "$tmp/broken" "$tmp/broken.html" > "$tmp/log" 2>&1 || rc=$?
{ [[ "$rc" -eq 1 && ! -e "$tmp/broken.html" ]] && grep -q "00-start.md: link '10-router.md#nope': 10-router.md has no anchor 'nope'" "$tmp/log"; } \
  && ok "a link to a missing anchor fails the build, names file and link, writes nothing" || { bad "missing anchor (rc $rc)"; cat "$tmp/log"; }
cp "$p/10-router.md" "$tmp/broken/10-router.md"
sed 's/10-router.md#nope/20-gone.md/' "$p/00-start.md" > "$tmp/broken/00-start.md"
echo 'And [a missing page](20-gone.md).' >> "$tmp/broken/00-start.md"
rc=0; build "$tmp/broken" "$tmp/broken.html" > "$tmp/log" 2>&1 || rc=$?
{ [[ "$rc" -eq 1 ]] && grep -q "00-start.md: link '20-gone.md': no such page" "$tmp/log"; } \
  && ok "a link to a missing page fails the build and is named" || { bad "missing page (rc $rc)"; cat "$tmp/log"; }

# --- lint ---
rc=0; lint "$p/00-start.md" "$p/10-router.md" > "$tmp/log" 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] && ok "lint passes the clean pages (documentation and private addresses, the two resolvers and the mask, MAC address, existing script, a denylisted word inside an existing repository path, bash -c, a server-side bash path)" \
  || { bad "lint on clean pages (rc $rc)"; cat "$tmp/log"; }
plant() {   # plant <rule> <line>: one page with one planted line must give exactly one hit of that rule
  local rule=$1 line=$2 f="$tmp/plant.md" rc=0
  # shellcheck disable=SC2016  # the backticks are a Markdown code fence, not a command
  printf '# Planted\n\nText.\n\n```\n%s\n```\n' "$line" > "$f"
  [[ "$rule" == bash-path ]] || printf '# Planted\n\n%s\n' "$line" > "$f"
  lint "$f" > "$tmp/log" 2> /dev/null || rc=$?
  { [[ "$rc" -eq 1 && "$(wc -l < "$tmp/log")" -eq 1 ]] && grep -q "^$f:[0-9]*:$rule:" "$tmp/log"; } \
    && ok "lint: $rule caught in '$line'" || { bad "lint: $rule not caught once in '$line' (rc $rc)"; cat "$tmp/log"; }
}
plant denylist  "A server in Russia works."
plant denylist  "Ask the user first."
plant denylist  "Order at Hetzner."
plant denylist  "Use srvA for this."
plant date      "It stopped on 2026-12-05."
plant record-id "As decided in D-21."
plant record-id "See lesson L55."
plant record-id "Gate G2 passed."
plant ipv4      "Use the resolver 172.19.0.1 now."
plant denylist  "Never on an employer-managed computer."
plant denylist  "Check with checkip.amazonaws.com first."
plant denylist  "The file windows/phase2b2c-EXECUTED/README-RU-GONE.txt does not exist."
plant mac-word  "On the Mac, open a terminal."
plant mac-word  "Set the WAN MAC to the old one."
plant bash-path "bash server/no-such-script.sh --help"
plant bash-path "bash -x server/no-such-script.sh"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASSED"; else echo "$fails FAILED"; exit 1; fi
