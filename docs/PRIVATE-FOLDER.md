# The `.private/` folder: what it holds, who uses it, when a file may go

Terms: [glossary](GLOSSARY.md).

For whoever maintains this repository (the user and the agent). `.private/` is git-ignored: git cannot restore
it, so a file deleted here is gone unless a backup has it. This page names files and their shape, never their
values. Templates for the hand-edited files: `tools/templates/`. Paths below are relative to `.private/`.

## Rules for the whole folder

- **Back it up** together with the password manager export, outside this repository (an encrypted disk). Never
  copy it to another folder inside the repository: that copy is not git-ignored (a full copy sat in the work
  tree on 2026-12-01 and was deleted).
- **Two folders** (user, 2026-12-08): **`sealed/`** holds what must not change by accident and is locked, every file
  and folder in it (read-only and macOS's lock flag `uchg`, "Locked" in Finder); **`work/`** holds what changes in
  normal work and stays writable. The top level holds only these two and `README.md` (locked). Only the user changes
  `.private/`; the agent reads and recommends and writes nothing here. The tool is `tools/private-lock.sh` (tested by
  `tools/test/test-private-lock.sh`), run from the repository folder; it works on this repository's `.private` (another
  folder: `--private DIR`). A path may be absolute, relative to where you are (`.private/sealed/servers.md`) or relative
  to the private folder (`sealed/servers.md`); a path outside it is refused. Options may come before or after the paths:
  - `status`: every path that differs from the layout (exit 1), or OK; inside `secrets/` only a count, no names;
  - `unlock [--recursive] <path>...`: open sealed files or folders (a folder: new entries; `--recursive`: its contents
    too); it prints the matching `lock` command. `lock [--recursive] <path>...`: the reverse;
  - `edit <file>`: one sealed file writable (with its folder, for editors that save by renaming) until you press
    Enter in that Terminal; then both are locked again, also on Ctrl+C;
  - `seal <path>...`: move a raw log from `work/logs/` into `sealed/evidence-raw/` and lock it, once the agent has
    committed its redacted copy;
  - `lock-all`: the layout's locks again; `unlock-all`: everything writable (a backup, a reorganisation);
  - `migrate [--apply]`: the one-time move from the old flat layout (dry run without `--apply`).

  When to unlock: `sealed/redact-map.tsv` and `sealed/servers.md` before adding a rule or a value (`edit` is the
  simplest: `bash tools/private-lock.sh edit sealed/redact-map.tsv`); nothing else in
  normal work (`work/known_hosts` takes a new server's key, `work/logs/` takes every script's log).
- **Secrets**: `sealed/secrets/` and `sealed/archive/secrets/` are never read, listed, hashed, copied or printed by the agent
  (denied in `.claude/settings.json` and by its guard). Only `ssh` uses the key, by path.
- **Delete only proven duplicates**: a file may go when its exact bytes are kept elsewhere, checked by content,
  not by name. Two checks used on 2026-12-01:
  - kept in git: `git hash-object <file>` is one of `git rev-list --all --objects`;
  - kept in `.private/`: `cmp -s <file> <other copy>` (for a file inside a zip: `unzip -p <zip> <entry> | cmp -s - <file>`).

  Run the check in the same command as the `rm`, so nothing that differs is deleted. A redacted copy in git is
  **not** a duplicate of its raw original.

## Contents

| Path | Expected content | Written by | Read by | Why it stays | When it may be deleted |
|---|---|---|---|---|---|
| `README.md` | Short local index of this folder. | the user | people | Orientation when the repository is not at hand. | Never; this page is the full version. |
| `sealed/servers.md` | For each placeholder in git (`<SERVER_A_IP>`, `srvA`, `<CAMOUFLAGE_A>`, employer hosts, the probe PC's town, ...) its real value. No keys or links. Template: `tools/templates/servers.md.example`. | the user (new server, domain or person; the agent drafts the line) | the agent, to write a command with the real value; people | The only map from placeholders back to real values. | Never while any server or record is in use. A server's line goes when that server is destroyed **and** no evidence about it will be redacted again. |
| `sealed/redact-map.tsv` | One rule per line: regular expression, TAB, placeholder. Every real value from `servers.md` has a rule. Template: `tools/templates/redact-map.tsv.example`. | the user, **before** committing anything about a new value (the agent drafts the rule) | `tools/privacy.py` (`redact`, `scan`), so the pre-commit hook too | Without it the commit guard only checks generic shapes (IPs, UUIDs, links, keys) and redaction refuses to run. | Never. Rules for old values stay: old evidence still contains them. |
| `work/known_hosts` | SSH host keys of our servers. | `ssh` (first contact, `accept-new`) via `mac/lib-ssh.sh` | `ssh` via `mac/lib-ssh.sh` | Detects a changed server key. | A server's line when that server is destroyed (`ssh-keygen -R <ip> -f .private/work/known_hosts`). |
| `sealed/secrets/` | The SSH key pair for the servers (private key with passphrase, `.pub`). | the user | `ssh` only (`mac/lib-ssh.sh`, `ssh-add`); never the agent | Needed to reach every server. | Never while a server uses the key. Its passphrase lives in the password manager and the macOS Keychain. |
| `work/logs/` | Every script's log as it is written (`--log-dir`, `VPN_LOG_DIR`), and files returned from the Russian PC. | scripts on the computer; the user | `tools/privacy.py redact`, the agent | Raw logs until their redacted copy is committed. | Not deleted: sealed into `sealed/evidence-raw/`. |
| `sealed/evidence-raw/` | Raw evidence files, unredacted: `EVIDENCE-<phase>-...txt` from the Russian PC, `EVIDENCE-check-...` and `EVIDENCE-run-...` from `mac/check-server.sh` and `mac/run-on-server.sh`. | `tools/private-lock.sh seal`, from `work/logs/` after the redacted copy is committed | `tools/privacy.py redact` (source of `evidence/`), the agent | The redacted copy in `evidence/` loses values for good (`<ip>`, `<id>`). The raw file is the source for any redo after a redaction bug (L39 happened on 2026-12-01). | Not planned. At the earliest after the project ends, once every redacted copy is committed and was read by a person. |
| `sealed/billing/<hoster>/` | Invoices and pro-formas (PDF) with the user's name and address. | the user | the user, the agent (amounts and dates go to `docs/FACTS.md`) | Proof of payment; reference in a billing dispute. | By the user's own record-keeping (tax, disputes); git has the facts only. |
| `work/downloads/` | Verified third-party files: `xray-v<version>/` (official zips with `.dgst` digests: Windows for the probe packages, linux-arm64 for Docker tests), `pwsh/` (PowerShell linux-arm64 tarball for Docker tests), `router-kit/` (OpenWrt image and checksums, Podkop packages, and `apk-<release>/`: the offline package kit
built by `tools/fetch-router-kit.sh`, 50 files with `SHA256SUMS` and `PACKAGES.txt`). | the user or the builders (`tools/build-probe.py`), after checking the digest | `tools/build-ru-probe.sh` (Windows Xray zip first, then GitHub), the Docker tests, the router setup guide | Builds and tests work while GitHub is unreachable (L16). Files are binaries: never in git. | When no package, test or router setup uses that version any more. Re-downloadable, but only verified ones belong here. |
| `sealed/archive/secrets/` | A credentials file from the original folder (`vps-creds.txt`). | the user | the user only | Not yet moved to the password manager (NEXT-STEPS 8). | As soon as its content is in the password manager. |
| `sealed/archive/vpn-russia-handoff.zip`, `sealed/archive/vpn-russia-materials-backup-1.zip` | Two earlier snapshots of the original folder. Most entries are duplicates; unique: earlier note versions, an early `setup-server.sh`, the pre-run Phase 2b package. **The backup zip also contains a `secrets/` folder** (an SSH key pair, credentials, pre-rotation links, a setup log). | nobody | nobody yet | Earlier note versions exist only here. | After the non-secret unique entries were copied out (or judged not needed) and the credentials are in the password manager. Deleting the backup zip removes a loose copy of a private key. |
| `work/paths.env` | This computer's paths for the scripts (`tools/templates/paths.env.example`). | the user | `source`, by the user | Saves typing the same parameters. | Any time; it is rebuilt from the template. |
| `sealed/archive/vps_vpn_research_agent_prompt_en.txt` | An early research prompt, by its name (12 Nov; not opened by the agent). Not in git. | the user | the user | The user's call. | When the user decides it is not needed. |

## Cleanup log

- 2026-12-01: 56 exact duplicates deleted from `archive/` (40 identical to a git blob: scripts, package files,
  two HTML pages, empty error logs; 14 evidence files identical to `evidence-raw/`; `xray.exe` and its licence,
  identical to the cached official zip). Checked by content in the same command as the delete.
- 2026-12-08: `archive/vpn-russia-materials/` (32 files, 13 MB) deleted by the user after a check by content: every text file and
  every file inside its four `ru-probe-*.zip` packages, redacted, is a blob in git; the bundled `xray.exe` is identical to the
  official 26.10.31 zip in `downloads/`; the tunnel CSV holds the same results as the committed evidence file and the Xray
  logs only start-up lines; the seven pre-repository notes (7-9 Nov) are superseded, their findings are in `LESSONS.md`
  and their state in `docs/history/STATE-2026-11-08.md`. Lost: only the unredacted values, mostly of the disposed server A.
- 2026-12-08: the flat layout split into `sealed/` and `work/` by the user (`tools/private-lock.sh migrate --apply`), after a
  backup; every path in the repository moved with it.
- 2026-12-08: `sealed/evidence-raw/` trimmed from 178 files to 103 and arranged in eight folders, one level deep
  (`rupc-server-a-2026-11`, `rupc-server-c-2026-12-08`, `server-a`, `server-c`, `load-tests`, `field-check-2026-12-05`,
  `mac-client-state-2026-12-05`, `router-unit1-2026-12-06`). Removed: 20 files whose exact bytes are in git, and 54
  that added nothing (same-state repeats minutes apart, interrupted or empty runs, runs replaced by a later run of the
  same check, repeats of one failure, a test-container run). Kept: every raw source of a committed redacted copy,
  the only source of each recorded fact, the decisive run of each experiment, `home-network-values.md`.
