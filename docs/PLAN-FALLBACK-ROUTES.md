# Plan: split routing on the router, the alwaysdata fallback with an on/off switch, and more free fronts (2026-12-11)

For the user, to approve before anything starts. Three tracks run in parallel; each step names who acts, what it
changes, how it is checked, and what it waits for. Nothing in this plan starts without the user's explicit approval.
Background: server C's address is blocked from Russia (STATUS); split routing is D-30; the fallback is
[EMERGENCY-ALWAYSDATA.md](EMERGENCY-ALWAYSDATA.md) (breaks alwaysdata's rules: the user accepts that risk, 2026-12-10/11);
the tools are in [ROUTES.md](ROUTES.md). Terms: [glossary](GLOSSARY.md).
State on approval: the alwaysdata site is back to PHP and no Xray runs there (user, checked 2026-12-11); the files stay.

## Track R: split routing on BERYL-150F, a simple list first

| Step | Who | What | Changes | Check, expected | Waits for |
|---|---|---|---|---|---|
| R1 | user | `mac/routes.sh --check` of `mac/routes-seed.txt` (YouTube, AWS console and command-line names, two Russian controls) from the home line, router VPN paused | nothing (state file in `.private/work/`) | log: a verdict per site; the Russian controls `ok` | approval |
| R2 | agent, user | read the verdicts together; set `want` where a check cannot see it (YouTube video is throttled while its front page loads: `vpn`); add two markers: an IP-echo site as `vpn`, a Russian IP-echo site as `direct` | the state file only | the agreed list | R1 |
| R3 | agent builds, user runs | BUILD `mac/route-check.sh` (read-only): behind the router with its VPN on, (a) which resolver answers the computer's lookups (it must be the router, or Podkop cannot see the names), (b) the Russian marker shows the provider's address (direct), (c) the listed marker goes into the VPN | a new script, tested with stubs | see R4 | R2 |
| R4 | user (**passed 2026-12-11**) | `mac/routes.sh --push` with **the two markers only** (the rest of the list stays in the state as `want vpn` but unpushed), then R3's check | BERYL-150F: Podkop from "everything" to split; Podkop restarts once | push `APPLIED`, `--compare` `IN STEP`; check: resolver = router, Russian marker direct, listed marker into the VPN (it fails while no server works: that is the expected sign) | R3 |
| R5 | agent builds, user decides | BUILD the work laptop's exclusion: the whole device direct (Podkop `routing_excluded_ips`, its fixed address by a DHCP reservation on BERYL), so work traffic (GlobalProtect, AWS Client VPN, work AWS) never goes through our VPN. **Before any AWS name is pushed** | BERYL-150F: one reservation, one Podkop setting | from the work laptop: both markers direct | the laptop's address; R4 |
| R6 | agent builds | BUILD `router/podkop-set.sh` v1.1: accept a VLESS link over WebSocket with TLS (today it accepts only a Vision link) | the script, tested in the OpenWrt container | a WS+TLS link applied and shown by Podkop's check | approval |
| R7 | user | give BERYL-150F a working server link (the fallback's XHTTP link via `podkop-set.sh` v1.1: the engine takes it, proven locally; later server B), then push the full list (YouTube, AWS names) | Podkop's link and list | R3's check: the listed marker shows the server's address; YouTube and the AWS console work from a personal device | F4 or server B; R5; R6 |

## Track F: the alwaysdata fallback, dormant, with a switch

| Step | Who | What | Changes | Check, expected | Waits for |
|---|---|---|---|---|---|
| F1 | agent | BUILD `user-xray.sh` v1.2: the site's command becomes `~/xray/run.sh`. **On** (no flag file): it starts Xray. **Off** (`~/xray/OFF` exists): a tiny Python responder that answers every request with 404 and proxies nothing; without Python on the host, `run.sh` exits instead (the site then answers 502) | the script, tested in Docker (both cases) | on: traffic through it; off: 404 (or 502), no Xray process | approval |
| F1b | agent | BUILD a front page that is an ordinary site: a small Snake game, **entirely in the browser** (one HTML file with its script inside; no request of any kind after load: no fetch, XHR, WebSocket, outside fonts, images or analytics; the high score only in localStorage). Served once by alwaysdata's own web server as a "Static files" site at `<ACCOUNT>.alwaysdata.net/`, so no program of ours runs for it; Xray's site at `<ACCOUNT>.alwaysdata.net/<secret path>` ("Exclude the path" unticked) | the game file | a source check (no network calls, no outside references) and an offline browser run (file://, network off) | approval |
| F2 | agent | BUILD `mac/alw-switch.sh on / off / status` (one command, like the MODE switch): over SSH it creates or removes the flag and stops a running Xray or responder, so the next request starts the right one; `status` reads the flag, the running process and the secret path's answer | a new script, tested with stubs | in F4 | F1 |
| F3 | agent, user | (optional since 2026-12-11: the routers' engine takes the XHTTP link itself, test-engine-front.sh) a WebSocket link next to the XHTTP one (`user-xray.sh --transport ws`), one smoke test from Russia (a few MB): does alwaysdata's front pass WebSocket? Podkop's engine has no XHTTP, so only a WS link can serve the routers | on alwaysdata: a second config and link | smoke `GO` for the WS link, or not (then the routers get no fallback from here) | F4 |
| F4 | user (**deployed 2026-12-11**: smoke GO; BERYL-150F ROUTED through it) | deploy dormant: the setup again if cleaned (`alw-guide.sh`); first a **path test** (does a path-bound site get the full path?), then the game site at the front and Xray's site at the secret path with command `run.sh`, idle time 1800 (never 0); `alw-switch.sh off` | the alwaysdata sites | `status`: off, the front page shows the game, the secret path 404/502; `on`, smoke `GO`; `off` again. If the path test fails: Xray's site stays at the front, no game | F1, F1b, F2 |
| F5 | user | the XHTTP link as the **last** entry in v2rayN and v2rayNG; the WS link for BERYL if F3 passed (R7) | clients | in an emergency: `alw-switch.sh on`, pick the entry; afterwards `off` | F4 |
| F6 | agent | EMERGENCY-ALWAYSDATA.md: the dormant mode, the switch, when to use it; FACTS and STATUS with every result | docs | handbook rebuilt | F5 |

## Track S: more free fronts like alwaysdata, to prove the approach is robust

Goal: the same entry (VLESS over XHTTP or WebSocket behind a host's shared HTTPS name) on more than one free host, so one
host closing it or one front being blocked does not end the fallback, and the engineering (transport, front behaviour,
stability) is proven on several fronts. **Where to deploy is the user's decision** (user, 2026-12-11: engineering tests,
the account risk is the user's). Most free hosts forbid running a proxy at all, not only permanent use (FACTS
2026-12-10: Render, Railway, Koyeb, Zeabur, Hugging Face, Deno, Vercel, Netlify, Cloudflare, Serv00, Leapcell); each
host's rule text is recorded once in FACTS. Engineering limit: a host that closes the account for a rule breach gives
no measurement and can never be a lasting fallback, so the ranking puts hosts whose rules allow it or are silent first.

| Step | Who | What | Changes | Check, expected | Waits for |
|---|---|---|---|---|---|
| S1 | agent | research: free hosts with a shared HTTPS front that run a binary or container, beyond the first survey; for each: free tier, card needed, technical fit (XHTTP `packet-up` or WebSocket), and **every place it states rules** (terms, acceptable use, the panel, the login message: L85), quoted with the address | a research note in FACTS | a ranked list: rules allow or are silent first (today: Fly.io, Back4App Containers, Northflank), then the others, each with its rule text | approval |
| S2 | user | reachability of each candidate's front from Russia, without deploying anything: `mac/routes.sh --check` of their own front domains (for example a public page under `*.fly.dev`), home line and mobile | nothing (state file) | which fronts answer from Russia, `ok` or `slow` | S1 |
| S3 | agent | BUILD a portable entry: a small container (Xray, a launcher that writes the config from environment variables at start, as the spec of 2026-12-11 asks) for hosts that run containers; `user-xray.sh` stays for shell hosts like alwaysdata | a Dockerfile and launcher, tested locally (Docker) like `test-user-xray.sh` | traffic through it locally | S1 |
| S4 | user | deploy on the hosts the user picks from the ranked list that pass S2; one smoke test each from Russia (a few MB) | an account and an app per host | smoke `GO` per host; the result per host into FACTS | S2, S3 |
| S5 | agent, user | stability within the user's limits: `mac/link-monitor.sh` on the passing entries for a few hours on one day (small requests every 2.5 minutes, not load) | nothing | the share of successful checks per host; the best becomes the clients' second-to-last entry | S4 |

## Way back for every change

| Change | Way back |
|---|---|
| R4/R7: BERYL-150F on split routing | the MODE switch pauses it at once; full rollback: `router/podkop-set.sh` (everything through one link again) |
| R5: the laptop's exclusion | remove the address from `routing_excluded_ips` (the same script with `--remove`) |
| R6: podkop-set.sh v1.1 | the Vision link path is unchanged; v1.0 stays in git |
| F: anything on alwaysdata | the site to Type PHP (stops everything at once, as on 2026-12-11), then `alw-guide.sh --off` removes the files |
| S4: an app on another host | delete the app (each host's panel); delete the account if no longer wanted |

## Rules for both tracks

- Every check runs from committed scripts (convention 7), from the provider's line where it says so, never through a
  tunnel (convention 9). Every result goes into STATUS/FACTS, every problem into LESSONS.
- BERYL-7C95 is not touched (D-29). Work traffic never goes through our VPN (R5 before any AWS name; gate 0.1, G4).
- alwaysdata: the link stays unused in daily life; switched on only when every other entry is down, kept under about
  1 GB a day (the user's own limit), switched off when the emergency ends.
- Not in this plan: server B (the lasting fix, NEXT-STEPS item 1), the clients' own split rules (item 0a).

## Decided by the agent (overrule if you disagree)

- The first push carries only the two markers: it proves the routing without sending YouTube and AWS into a dead
  tunnel while no server works.
- The off state answers 404 from our responder instead of switching the site's type: no panel and no API token needed,
  one SSH command. The cost: the off state is our responder, not alwaysdata's default page.
- The switch asks the alwaysdata password at each use (no key stored); a key can be added later.
- R3 uses two IP-echo sites as markers because only they show which way a request went.
- The game page is an ordinary site in front, for whoever probes the address (public reports name this as useful
  against Russian probing). It does not make running a proxy allowed under alwaysdata's rules; it is not meant to
  hide the proxy from alwaysdata.

## Approval

Approve as a whole, or name steps to change or drop. After approval the first actions are R1 (one read-only command
for the user) and, in parallel, F1, F1b, R6 and S1 (agent builds and researches, each tested before anything is deployed).
