# Plan: split routing on the router, and the alwaysdata fallback with an on/off switch (2026-12-11)

For the user, to approve before anything starts. Two tracks run in parallel; each step names who acts, what it
changes, how it is checked, and what it waits for. Nothing in this plan starts without the user's explicit approval.
Background: server C's address is blocked from Russia (STATUS); split routing is D-30; the fallback is
[EMERGENCY-ALWAYSDATA.md](EMERGENCY-ALWAYSDATA.md) (breaks alwaysdata's rules: the user accepts that risk, 2026-12-10/11);
the tools are in [ROUTES.md](ROUTES.md). Terms: [glossary](GLOSSARY.md).

## Track R: split routing on BERYL-150F, a simple list first

| Step | Who | What | Changes | Check, expected | Waits for |
|---|---|---|---|---|---|
| R1 | user | `mac/routes.sh --check` of `mac/routes-seed.txt` (YouTube, AWS console and command-line names, two Russian controls) from the home line, router VPN paused | nothing (state file in `.private/work/`) | log: a verdict per site; the Russian controls `ok` | approval |
| R2 | agent, user | read the verdicts together; set `want` where the check cannot see it (YouTube video is throttled while its front page loads: `vpn`); add a test marker: one IP-echo site as `vpn`, one Russian IP-echo site as `direct` | the state file only | the proposed VPN list, agreed | R1 |
| R3 | user | `mac/routes.sh --push` to BERYL-150F (BERYL-7C95 stays frozen, D-29) | BERYL-150F: Podkop from "everything" to split, our list plus Podkop's `youtube` list; Podkop restarts once | the log ends `PUSHED: APPLIED`; `--compare` then says `IN STEP` | R2 |
| R4 | agent builds, user runs | BUILD `mac/route-check.sh`: behind the router with its VPN on, the test marker sites: the Russian echo shows the provider's address (direct), the listed echo goes into the VPN | a new read-only script, tested | Russian sites direct now; listed sites go to the server: they fail while C is blocked, and work once a working server is set (R6) | R3 |
| R5 | agent builds, user decides | BUILD the work laptop's exclusion: the whole device direct (`routing_excluded_ips`, its fixed address on BERYL's network by a DHCP reservation), so work traffic (GlobalProtect, AWS Client VPN, work AWS) never goes through our VPN | BERYL-150F: one reservation, one Podkop setting | from the work laptop: every site direct, also the listed ones | the laptop's address; R3 |
| R6 | user | give BERYL a working server link (the fallback's WebSocket link from F3 if alwaysdata passes it, later server B) | Podkop's link | R4's check: listed sites work through the server | F3 or server B |

## Track F: the alwaysdata fallback, dormant, with a switch

| Step | Who | What | Changes | Check, expected | Waits for |
|---|---|---|---|---|---|
| F1 | agent | BUILD `user-xray.sh` v1.2: the site's command becomes `~/xray/run.sh`. **On** (no flag file): it starts Xray. **Off** (`~/xray/OFF` exists): it starts a tiny responder that answers every request with 404, so alwaysdata still sees a working site and nothing proxies | the script, tested in Docker | on: traffic through it; off: 404 to everything, no Xray process | approval |
| F1b | agent builds, user deploys | A front page that is an ordinary site: a small Snake game, **entirely in the browser**: one HTML file with its script inside, no request of any kind after it has loaded (no fetch, XHR, WebSocket, outside fonts, images or analytics), the high score kept only in the browser (localStorage); served once by alwaysdata's own web server as a "Static files" site, so no program of ours runs for it at `<ACCOUNT>.alwaysdata.net/`; Xray's site moves to the address `<ACCOUNT>.alwaysdata.net/<secret path>` ("Exclude the path" unticked, so Xray sees its path). `user-xray.sh` prints the path-bound address to enter | the game file; two sites on the account instead of one | a test: the file has no network calls or outside references (a source check) and plays with the network off (headless browser, file://); | the front page shows the game, on or off; the link still works (smoke `GO`) | F1 |
| F2 | agent | BUILD `mac/alw-switch.sh on / off / status` (one command, like the MODE switch): over SSH it creates or removes the flag and stops a running Xray or responder, so the next request starts the right one; `status` reads the flag, the running process and the front page | a new script, tested with stubs | `off` then a client: no tunnel; `on` then a client: tunnel | F1 |
| F3 | agent, user | a WebSocket link next to the XHTTP one (`user-xray.sh --transport ws`, same path pattern), one smoke test from Russia (a few MB): does alwaysdata's front pass WebSocket? Podkop's engine has no XHTTP, so only a WebSocket link can serve the routers | on alwaysdata: a second config and link | smoke `GO` for the WS link, or not | F4 |
| F4 | user | deploy dormant: re-run the setup if it was cleaned (`alw-guide.sh`), the game site at the front, Xray's site at the secret path with command `run.sh`, idle time 1800 (never 0); then `alw-switch.sh off` | the alwaysdata sites | `status`: off, the front page shows the game, the secret path 404; `on`, then smoke `GO`; `off` again | F1, F1b, F2 |
| F5 | user | the XHTTP link as the **last** entry in v2rayN and v2rayNG (and the WS link on BERYL-150F if F3 passed: R6) | clients | in an emergency: `alw-switch.sh on`, pick the entry; afterwards `off` | F4 |
| F6 | agent | EMERGENCY-ALWAYSDATA.md: the dormant mode, the switch, when to use it; FACTS and STATUS with the results | docs | handbook rebuilt | F5 |

## Rules for both tracks

- Every check runs from committed scripts (convention 7), from the provider's line where it says so, never through a
  tunnel (convention 9). Every result goes into STATUS/FACTS, every problem into LESSONS.
- BERYL-7C95 is not touched (D-29). Work traffic never goes through our VPN (R5; gate 0.1, G4).
- alwaysdata: the link stays unused in daily life; switched on only when every other entry is down, kept under about
  1 GB a day (the user's own limit), switched off when the emergency ends.

## Decided by the agent (overrule if you disagree)

- The off state answers 404 instead of switching the site's type: no panel and no API token needed, and the switch is
  one SSH command. The cost: the off state is our responder, not alwaysdata's default page.
- The switch asks the alwaysdata password at each use (no key stored); a key can be added later.
- R4 uses two IP-echo sites as markers because only they show which way a request went.
- The game page is an ordinary site in front, for whoever probes the address (public reports name this as useful
  against Russian probing). It does not make running a proxy allowed under alwaysdata's rules; it is not meant to
  hide the proxy from alwaysdata.
