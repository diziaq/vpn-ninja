# Prompt for the next session (paste the block below as the first message)

```
Cold start on vpn-ninja (/Users/sn/FT/project/public/felice/vpn-ninja, branch dev). Read, in this order: CLAUDE.md,
docs/NEXT-SESSION-PROMPT.md (the handoff below the prompt), docs/STATUS.md, docs/NEXT-STEPS.md (section "Now"),
docs/LESSONS.md L72-L79, then `git log --oneline -15`. Then give me the 5-line summary CLAUDE.md asks for and ask me
whether we start with "Now" 1 (server B) or 2 (server C's evening monitor). BERYL-7C95 is frozen: run nothing on it.
```

# Handoff (state on dev, 2026-12-09)

For the next agent. What the repository files already say is not repeated here: this is what a cold start would
otherwise miss.

## Where things stand

- **Branches:** `dev` (= `origin/dev`, a compacted history since `4eef140`) and `main` (behind dev; moving it is the
  user's release step). Work happens in `.worktrees/<task>` branches; `dev` stays linear (one commit per finished step,
  fast-forward or squash). Never push: the user pushes.
- **Servers:** C is the only one (A disposed, D-23; never connect to A's old address); C paid until 2027-01-02. B not
  bought yet (Webdock, D-21): the top item.
- **Routers:** BERYL-7C95 `10.77.1.1` frozen (D-29); BERYL-150F `10.77.0.1`, the test unit (every change there first).
  Both: Podkop with C's Vision link (fp=firefox), the MODE switch v1.1 (no dot = VPN on), 5 GHz at 80 MHz, backups in
  the password manager. BERYL-150F sits on the provider's line wearing TPLINK-2195's registered MAC.
- **Phone:** v2rayNG through C, proven on home Wi-Fi and Beeline 4G (Vision).
- **Server C from Russia:** smoke and tunnel test PASS (Mac kit, 2026-12-08); 9 h overnight Vision 100 % (Python probe,
  2026-12-08/09); the evening monitor (test 3) still to run.

## How the user wants to work (from these sessions)

- **The agent never writes in `.private/`** except where the user asks (they have allowed drafts and plans in
  `.private/work/`). `.private/sealed/` is locked; the user changes it with `tools/private-lock.sh`
  (`edit <file>` = writable until Enter). For the redaction map the agent drafts lines into `.private/work/`, the user
  installs them. Never print real values (addresses, MACs, names) in chat; compare them in scripts without printing.
- **Commit check:** every IPv4, IPv6 and MAC address is blocked unless in `tools/allowed-ips.txt` /
  `tools/allowed-macs.txt`; the map's catch-all words block the user's and employers' names as substrings. In a
  worktree without `.private`, scan with `VPN_NINJA_PRIVATE=<repo>/.private python3 tools/privacy.py scan --staged`
  (the hook alone runs without the map there).
- Router scripts: POSIX sh, idempotent (a second run says UNCHANGED/ALREADY SET, no reload), refuse while the storage is
  not ready or LuCI holds unapplied changes; a change touches only what it is for (L78); tested in the OpenWrt container
  first, a failing test before each fix. Read-only checks are separate scripts (`button-probe.sh`, `wan-mac --show`).
- Commands for the user: one Terminal window, `r() { bash mac/run-on-router.sh --router <address> --log-dir <folder>
  --script "$@"; }` and `export VPN_SSH_CONTROL_DIR=$(mktemp -d)` (the root password once). Logs go to
  `.private/work/logs/<topic>/`; the user sends the folder path.
- While the MODE switch pauses the VPN, the user's traffic leaves from the Russian address and the agent's service
  refuses it: the user finishes paused steps alone, then switches back.
- Answers: outcome first, plain, exact paths and commands; one question at most; the user writes in English.

## Facts verified (not to re-derive)

- GL-MT3000 MODE switch: device tree `mode`, code 256 (BTN_0), type switch; on both units the no-dot side reports
  `pressed`; a flip takes effect in 2-8 s; the handler acts only on reports, no polling; pausing frees no measurable
  memory (sing-box about 24 MB, 0 % of a core while running).
- The built-in WAN MAC is read from the device tree (`mac-address`, filled by the loader) on these units.
- `luci.apk-new` / `uhttpd.apk-new` on both units: package defaults with the same settings as the live configs.
- BusyBox on these routers has no `od` and no `diff` (use `hexdump`, `grep -Fxv -f`).
- Selectel and Google answer on the direct Russian line; OVH, Hetzner, Tele2 time out without the VPN.

## Environment traps

- **Docker** may be stopped: `open -a Docker`, then wait for `docker info` before container tests.
- Router test suite: `tools/test/test-router-scripts.sh` needs `.private` reachable from the worktree (a temporary
  link `.private -> ../../.private` for the run, removed after).
- `/stub/sleep` in the router test is a no-op: a test that must really wait runs without the `/stub` PATH.
- Background processes ignore SIGINT (L73): tests stop them with TERM.
