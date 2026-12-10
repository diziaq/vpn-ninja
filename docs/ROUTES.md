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

## AWS: personal and work accounts

Routing goes by **destination name**, and personal and employer AWS accounts use the same names (`*.amazonaws.com`,
`*.aws.amazon.com`), so the list cannot tell them apart. It matters for another reason: AWS records the address every
sign-in and API call comes from (CloudTrail), so the employer would see the VPN server's country instead of yours. The
project never hides the work location from the employer (CLAUDE.md, gate 0.1). So: AWS names may go through the VPN for
your **personal** devices only; the **work laptop** is excluded from the VPN as a whole device (Podkop's
`routing_excluded_ips`, by its fixed address on the router's network: not built yet), and whether work AWS may be used
from Russia at all is the employer's decision (G4).
