# Split routing: which sites go through the VPN (D-30)

For the user. The routers send only what needs it through the VPN; everything else, Russian services above all, goes
direct (D-30; Russian services are reported to pass VPN addresses on for blocking, FACTS 2026-12-01). The list is kept
by [`mac/routes.sh`](../mac/routes.sh) in one state file; [`router/podkop-lists.sh`](../router/podkop-lists.sh) applies
it on the router. Terms: [glossary](GLOSSARY.md).

## The state file

`.private/work/routes.tsv`, one line per site: `site`, `want`, `verdict`, `detail`, `checked` (tab-separated, a header
line first). `want` is yours to edit: `auto` (follow the checks), `vpn` (always through the VPN), `direct` (never).
`verdict` is the last check: `ok`, `slow` (stalled, or under 150 KB/s on the first 512 KB) or `blocked`. To keep a
record in the repository, copy it now and then (the commit check blocks anything private in it):
`cp .private/work/routes.tsv docs/routes-known.tsv`.

## The three actions (Mac, repository folder)

1. **Check** sites from your provider's line: every VPN app quit, the router's VPN paused (MODE switch). With
   `--router` the tool reads the router's own pause mark and refuses while its VPN is on.
   ```
   bash mac/routes.sh --check --file mac/routes-seed.txt --state .private/work/routes.tsv --router 10.77.0.1 --log-dir .private/work/logs/routes
   ```
   One site: `--site example.com` (repeatable). Each result replaces that site's line; a new site comes in as `auto`.
2. **Compare** the state with the router's list (read-only): what to add, what to remove.
   ```
   bash mac/routes.sh --compare --state .private/work/routes.tsv --router 10.77.0.1 --log-dir .private/work/logs/routes
   ```
3. **Push**: the router's list becomes the state's VPN set (want `vpn`, or `auto` with `slow`/`blocked`) plus Podkop's
   maintained `youtube` list. The first push switches the router from "everything" to split routing. Podkop restarts
   only when something changed. BERYL-150F first; BERYL-7C95 is frozen (D-29).
   ```
   bash mac/routes.sh --push --state .private/work/routes.tsv --router 10.77.0.1 --log-dir .private/work/logs/routes
   ```
Each asks the router's root password once per call. A new site later: check it, then push.

## White list and black list (D-31)

- **White list** (through the VPN): `--set vpn --site com` routes every `.com` name; `--site ai` every `.ai` name; a
  single site (`example.org`) only that site and its sub-names.
- **Black list** (always direct, even under a white entry): `--set direct --site vk.com`. Pushed as Podkop's exclusion
  section, which Podkop applies before the VPN lists.
- **Automatic:** a known Russian service under a white entry (from `mac/routes-russian.txt`: vk.com, yandex.com,
  sberbank.com, kaspersky.com, ...) goes on the black list by itself, unless you set it `vpn-ru`.
- `--compare` shows both lists; `--push` sends both (Podkop restarts once if anything changed).

## Russian sites: only deliberately

Russian services must normally never see a VPN address (D-30; FACTS 2026-12-01), but a Russian site may go through
the VPN when you decide so (user, 2026-12-11). Russian means the zones `.ru .su .рф .moscow .москва .tatar` and the
services on other domains listed in [`mac/routes-russian.txt`](../mac/routes-russian.txt) (vk.com, yandex.com, ...).
- **Add one:** `--set vpn-ru --site example.ru` (plain `--set vpn` refuses a Russian site and says so).
- **Never automatically:** a check that finds a Russian site blocked or slow only reports it ("NOT routed, your
  decision").
- **Remove one:** `--set direct --site example.ru` (never through the VPN) or `--set auto`, then `--push`.
- **Audit:** `--compare` lists every Russian domain on the router's list as deliberate (want `vpn-ru`) or **NOT
  DELIBERATE**; one not deliberate fails the compare. Run it after any change to the router.

## AWS: personal and work accounts

**All of AWS goes through the VPN** on personal devices, even where a part is reachable (user, 2026-12-11):
`bash mac/routes.sh --set vpn --file mac/routes-aws.txt --state .private/work/routes.tsv --log-dir .private/work/logs/routes`
(four domain suffixes: `amazonaws.com`, `aws.amazon.com`, `awsstatic.com`, `awsapps.com`; each covers every name ending in
it). Pushed only after the work laptop is excluded (plan R5).

Routing goes by **destination name**, and personal and employer AWS accounts use the same names (`*.amazonaws.com`,
`*.aws.amazon.com`), so the list cannot tell them apart. It matters for another reason: AWS records the address every
sign-in and API call comes from (CloudTrail), so the employer would see the VPN server's country instead of yours. The
project never hides the work location from the employer (CLAUDE.md, gate 0.1). So: AWS names may go through the VPN for
your **personal** devices only; the **work laptop** is excluded from the VPN as a whole device (Podkop's
`routing_excluded_ips`, by its fixed address on the router's network: `router/exclude-device.sh`, below), and whether work AWS may be used
from Russia at all is the employer's decision (G4).

## The work laptop: always direct (plan R5)

Every packet from the work laptop goes direct, listed sites too, so the employer always sees where you are.
`router/exclude-device.sh` reserves a fixed address for the laptop on the router and puts it on Podkop's
`routing_excluded_ips` (Podkop's first routing rule: from that address, direct). On the Mac, repository folder:
1. Find the laptop (connected to the router): `bash mac/run-on-router.sh --router 10.77.0.1 --script router/exclude-device.sh -- --show`
   (address, MAC, name of each device).
2. Exclude it: `bash mac/run-on-router.sh --router 10.77.0.1 --script router/exclude-device.sh -- --add --mac <its MAC> --ip 10.77.0.50 --name worklaptop`,
   then switch the laptop's Wi-Fi off and on, so it takes the reserved address.
3. Undo: the same with `--remove --mac <its MAC>`.
Only then may AWS names be pushed to the router (plan R7).
