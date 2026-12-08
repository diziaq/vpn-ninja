# Prompt for the next session (paste the block below as the first message)

```
Cold start on vpn-ninja (/Users/sn/FT/project/public/vpn-ninja, branch dev). Read, in this order: CLAUDE.md,
docs/NEXT-SESSION-PROMPT.md (the handoff below the prompt), docs/STATUS.md, docs/NEXT-STEPS.md (section "Now"),
docs/LESSONS.md L61-L68, then `git log --oneline -15`. Then give me the 5-line summary CLAUDE.md asks for and ask me
whether we do "Now" B (BERYL-150F) or C (server B) first (A is done). Do not touch BERYL-7C95.
```

# Handoff (state at commit 7233269 on dev, 2026-12-07)

For the next agent. What the repository files already say is not repeated here: this is what a cold start would
otherwise miss.

## Where things stand

- **Branches:** `dev` and `main` were rewritten by the user onto a compacted history; `dev` = `origin/dev`. Old
  branches are retired. The user pushes; never push.
- **BERYL-7C95** (unit 1): working, behind TPLINK-2195 by cable (D-25). **Frozen by the user:** run nothing on it,
  no cleanup, no `wan-mac` or `mode-switch` install. Only read-only `router/snapshot.sh` was run (no anomaly).
- **BERYL-150F** (unit 2): not set up. Everything that can be done without it is done: kit and image checksums
  verified, router scripts reviewed (L68) and tested in the OpenWrt container. The user runs
  `docs/BERYL-150F-RUN.md` (handbook tab "BERYL-150F run"); the agent reads the logs it produces (`~/vpn-unit2`).
- **Server C** is the only server (A not renewed, D-23); paid until 2027-01-02. Works from the Russian PC (user's statement, 2026-12-07; no evidence file).
- **Recommended order:** `docs/NEXT-STEPS.md`, section "Now" (A..F). The user had not chosen between A and B.

## Open items waiting for the user

- **MODE switch sides:** which physical side reports `pressed` is unknown until BERYL-150F step 3 (`mode-switch.sh
  -- --show`); record it in `router/mode-switch.sh`'s header and the cookbook once known.
- **`.private/sealed/redact-map.tsv` is locked** (all of `sealed/` is, `docs/PRIVATE-FOLDER.md`), and the agent never writes
  in `.private/`. Two MAC address rules (BERYL-7C95's own and TPLINK-2195's WAN) are still to be added: the agent
  drafts the two lines from `.private/sealed/evidence-raw/router-unit1-2026-12-06/home-network-values.md` (still there after the 2026-12-08 trim) without
  printing values (it tells the user which lines of that file they are), and the user adds them after
  `bash tools/private-lock.sh unlock --private .private sealed/redact-map.tsv`. Rules must be exact
  addresses: a generic MAC rule would make the pre-commit scan block every `AA:BB:CC:DD:EE:FF` example.
- **`.gitignore`:** the user removed `**/.passwords.txt`; the agent restored it (a clone without the user's global
  ignore would expose a `.passwords.txt`). The user may still want it gone: ask only if it comes up.

## How the user wants to work (from this session)

- Setup scripts must be **idempotent** (a second run changes nothing and says `UNCHANGED`/`ALREADY SET`, no reload)
  and **interactive where a value is missing** (asked until valid, e.g. a MAC address). Unapplied LuCI changes are
  refused, never committed (`uci changes <config>` empty = nothing staged).
- **Test in the OpenWrt container first, hardware later.** Every fix gets a test that fails on the old script
  (prove it in a throwaway `git worktree` of the previous commit).
- **Terminology:** "the computer" (not "Mac"; "macOS" only where a step needs it), "MAC address" (not "MAC").
  Records (LESSONS, DECISIONS, STATUS, FACTS) keep their wording.
- Commit each finished, tested step at once; explicit paths; short subject, body says why.
- Answers: outcome first, plain, exact paths and commands; one question at most.

## Facts verified this session (not to re-derive)

- `uci set` with the value already in force records no change (`uci changes` stays empty): checked in the OpenWrt
  25.12.6 image. `rc.common` there provides `enable`, `disable`, `enabled`.
- OpenWrt 25.12 source: the GL-MT3000 side switch is `mode`, `EV_SW`, `BTN_0`; `gpio-button-hotplug` reports
  `ACTION=pressed|released` on each change and the start-up position; procd runs `/etc/rc.button/BTN_0` (none by default).
- Speed series 2026-12-06: through the VPN 52-67 Mbit/s in every BERYL mode; the limit is the VPN path to C, not
  TPLINK-2195's 100 Mbit/s socket nor BERYL's processor (sing-box at most 9 % of one core). Upload through the VPN
  dropped to 3-6 Mbit/s in one round of three in three modes: cause unknown.
- `podkop global_check`'s exit code when only the expected FakeIP line fails is unknown: `podkop-check.sh` therefore
  decides by its passed/failed lines, not by the exit code.

## Environment traps

- **Docker** may be stopped: `open -a Docker`, then wait for `docker info` before the container tests.
- The **privacy hook** blocks IPv4s not in `tools/allowed-ips.txt`: use `192.0.2.x`, `198.51.100.x` in tests.
- Test switches: `GUIDE_NO_TTY=1` and `GUIDE_TICK=0` (router-guide.sh), `SPEED_SERIES_NAP=0` (speed-series.sh),
  `RUN_ON_ROUTER_NO_TTY` (run-on-router.sh).
- The agent writes nothing in `.private/` (user, 2026-12-08): scripts' logs go to `.private/work/logs/`, the user seals
  them into `sealed/evidence-raw/` with `tools/private-lock.sh seal` once redacted and committed.
- `tools/test/test-server-scripts.sh` and two older test files carry info-level shellcheck notes (SC2015/SC2016),
  older than this session; the files changed this session are clean.

## Known, accepted, not fixed

- `join-wifi.sh` reloads Wi-Fi twice in its apply (plausible cause of a slow join; it worked on BERYL-7C95).
- `router-guide.sh`'s own log could keep a secret if a router script ever printed one (L63 prevents that;
  `run-on-router.sh` warns).
- `wan-mac --set` typed on the router without a MAC address asks until valid: not testable in Docker (no terminal);
  proven on BERYL-150F or not at all.
