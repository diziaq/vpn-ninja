#!/usr/bin/env bash
# Tests for tools/privacy.py: redaction keeps bytes (CRLF), replaces mapped and unknown values,
# keeps allowlisted IPs; the scanner blocks private values and passes clean files.
# Uses a temporary private map; needs no network and writes only under a temp dir.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf -- "$T"' EXIT
export VPN_NINJA_PRIVATE="$T/private"
mkdir -p "$VPN_NINJA_PRIVATE/sealed"
printf '%s\t%s\n' '203\.0\.113\.7' '<SERVER_X_IP>' '(?i)acme corp' 'the employer' > "$VPN_NINJA_PRIVATE/sealed/redact-map.tsv"
P="python3 $ROOT/tools/privacy.py"
fail() { echo "FAIL: $*" >&2; exit 1; }
# Sample values are assembled at runtime so this file itself passes the commit guard.
ip_mapped="203.0.113.$((3 + 4))"            # RFC 5737 documentation range
ip_other="100.64.$((1 + 1)).9"            # shared address space: not allowlisted
uuid="36a6a1b2-1111-2222-3333-$((4444 * 100000000 + 55556666))"

# 1. redaction: mapped value, unknown IP, allowlisted IP, CRLF preserved
printf 'server %s\r\nother %s\r\nlocal 127.0.0.1 at ACME Corp\r\n' "$ip_mapped" "$ip_other" > "$T/in.txt"
$P redact "$T/in.txt" "$T/out.txt"
expected=$'server <SERVER_X_IP>\r\nother <ip>\r\nlocal 127.0.0.1 at the employer\r\n'
[ "$(cat "$T/out.txt"; printf x)" = "${expected}x" ] || fail "redaction output differs: $(od -c "$T/out.txt" | head -5)"

# 2. scanner blocks the original, passes the redacted copy
if $P scan "$T/in.txt" > "$T/scan1.log" 2>&1; then fail "scanner passed a file with private values"; fi
grep -q 'private value' "$T/scan1.log" || fail "mapped value not reported"
grep -q 'IPv4 not in' "$T/scan1.log" || fail "unknown IPv4 not reported"
$P scan "$T/out.txt" > "$T/scan2.log" 2>&1 || fail "scanner blocked a clean file: $(cat "$T/scan2.log")"

# 2b. a network-prefix rule must not leave the rest of the address behind; the scanner blocks such leftovers
printf '%s\t%s\n' '198\.51\.' '<X_NET>' >> "$VPN_NINJA_PRIVATE/sealed/redact-map.tsv"
printf 'from 198.51.%s.4 port 22\n' "$((50 * 2))" > "$T/net.txt"
$P redact "$T/net.txt" "$T/net-out.txt"
[ "$(cat "$T/net-out.txt")" = "from <X_NET> port 22" ] || fail "prefix rule left digits: $(cat "$T/net-out.txt")"
printf 'from <X_NET>%s.4\n' "$((50 * 2))" > "$T/leftover.txt"
if $P scan "$T/leftover.txt" > "$T/scan4.log" 2>&1; then fail "scanner passed a placeholder followed by address digits"; fi
grep -q 'digits after a placeholder' "$T/scan4.log" || fail "leftover digits not reported"

# 2c. systemd machine and boot IDs (32 hex digits) are replaced; 40-hex git commit ids stay
mid=$(printf 'c5b7%028d' 4)
sha=$(printf 'ab12%036d' 7)
printf ' -1 %s Tue\n/var/log/journal/%s/system.journal\ncommit %s\n' "$mid" "$mid" "$sha" > "$T/ids.txt"
$P redact "$T/ids.txt" "$T/ids-out.txt"
[ "$(cat "$T/ids-out.txt")" = "$(printf ' -1 <id> Tue\n/var/log/journal/<id>/system.journal\ncommit %s' "$sha")" ] \
  || fail "IDs not redacted as expected: $(cat "$T/ids-out.txt")"

# 2d. a macOS home path loses the user name
printf 'Identity file /Users/%s/.ssh/k not found\n' "jdoe" > "$T/home.txt"
$P redact "$T/home.txt" "$T/home-out.txt"
[ "$(cat "$T/home-out.txt")" = "Identity file ~/.ssh/k not found" ] || fail "home path kept: $(cat "$T/home-out.txt")"

# 2e. MAC addresses (any written form) and IPv6 addresses: blocked unless allowlisted, masked as <mac> / <ipv6>;
# allowlisted examples and documentation addresses stay; clock times and short forms like ::F are not addresses
mac_c="52:54:00:12:34:$((50 + 6))"; mac_d="52-54-00-12-34-$((50 + 7))"; mac_dot="5254.0012.$((3400 + 58))"
v6="2a01:4f8:c0c:$((1000 + 234))::1"
printf 'wan %s\nlan %s\nold %s\nv6 %s\nexample AA:BB:CC:DD:EE:FF and 02:00:00:00:00:01\ndoc 2001:db8::10 dns 2606:4700:4700::1111\ntime 16:51:48 key ::F\n' "$mac_c" "$mac_d" "$mac_dot" "$v6" > "$T/mac.txt"
if $P scan "$T/mac.txt" > "$T/scan5.log" 2>&1; then fail "scanner passed unknown MAC/IPv6 addresses"; fi
[ "$(grep -c 'MAC address not in' "$T/scan5.log")" -eq 3 ] || fail "not every MAC form reported: $(cat "$T/scan5.log")"
grep -q 'IPv6 not in' "$T/scan5.log" || fail "unknown IPv6 not reported"
grep -q ':5:\|:6:\|:7:' "$T/scan5.log" && fail "an example, documentation address, time or ::F was reported: $(cat "$T/scan5.log")"
$P redact "$T/mac.txt" "$T/mac-out.txt"
[ "$(sed -n 1,4p "$T/mac-out.txt")" = "$(printf 'wan <mac>\nlan <mac>\nold <mac>\nv6 <ipv6>')" ] || fail "MAC/IPv6 not masked: $(cat "$T/mac-out.txt")"
grep -q 'AA:BB:CC:DD:EE:FF and 02:00:00:00:00:01' "$T/mac-out.txt" && grep -q '2001:db8::10 dns 2606:4700:4700::1111' "$T/mac-out.txt" && grep -q 'time 16:51:48 key ::F' "$T/mac-out.txt" \
  || fail "allowlisted values changed: $(cat "$T/mac-out.txt")"
$P scan "$T/mac-out.txt" > "$T/scan6.log" 2>&1 || fail "scanner blocked the masked copy: $(cat "$T/scan6.log")"

# 3. generic checks work without any map
rm "$VPN_NINJA_PRIVATE/sealed/redact-map.tsv"
printf 'id %s\n' "$uuid" > "$T/uuid.txt"
if $P scan "$T/uuid.txt" > "$T/scan3.log" 2>&1; then fail "UUID not blocked without map"; fi
grep -q 'missing' "$T/scan3.log" || fail "missing-map warning not shown"

# 4. redaction refuses to run without the map (never 'redact' with nothing to redact)
if $P redact "$T/in.txt" "$T/out2.txt" 2>/dev/null; then fail "redact ran without a map"; fi

echo "privacy tests: PASS"
