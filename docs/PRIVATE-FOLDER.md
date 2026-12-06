# The `.private/` folder: what it holds, who uses it, when a file may go

Terms: [glossary](GLOSSARY.md).

For whoever maintains this repository (the user and the agent). `.private/` is git-ignored: git cannot restore
it, so a file deleted here is gone unless a backup has it. This page names files and their shape, never their
values. Templates for the two hand-edited files: `tools/templates/`.

## Rules for the whole folder

- **Back it up** together with the password manager export, outside this repository (an encrypted disk). Never
  copy it to another folder inside the repository: that copy is not git-ignored (a full copy sat in the work
  tree on 2026-12-01 and was deleted).
- **Files are read-only** since 2026-12-01 (`chmod a-w`, folders stay writable so new logs can be added);
  `known_hosts` stays writable because SSH appends to it. To change a file: `chmod u+w <file>`.
- **Secrets**: `secrets/` and `archive/secrets/` are never read, listed, hashed, copied or printed by the agent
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
| `README.md` | Short local index of this folder. | the user, the agent | people | Orientation when the repository is not at hand. | Never; this page is the full version. |
| `servers.md` | For each placeholder in git (`<SERVER_A_IP>`, `srvA`, `<CAMOUFLAGE_A>`, employer hosts, the probe PC's town, ...) its real value. No keys or links. Template: `tools/templates/servers.md.example`. | the user, the agent (new server, domain or person) | the agent, to write a command with the real value; people | The only map from placeholders back to real values. | Never while any server or record is in use. A server's line goes when that server is destroyed **and** no evidence about it will be redacted again. |
| `redact-map.tsv` | One rule per line: regular expression, TAB, placeholder. Every real value from `servers.md` has a rule. Template: `tools/templates/redact-map.tsv.example`. | the user, the agent, **before** committing anything about a new value | `tools/privacy.py` (`redact`, `scan`), so the pre-commit hook too | Without it the commit guard only checks generic shapes (IPs, UUIDs, links, keys) and redaction refuses to run. | Never. Rules for old values stay: old evidence still contains them. |
| `known_hosts` | SSH host keys of our servers. | `ssh` (first contact, `accept-new`) via `mac/lib-ssh.sh` | `ssh` via `mac/lib-ssh.sh` | Detects a changed server key. | A server's line when that server is destroyed (`ssh-keygen -R <ip> -f .private/known_hosts`). |
| `secrets/` | The SSH key pair for the servers (private key with passphrase, `.pub`). | the user | `ssh` only (`mac/lib-ssh.sh`, `ssh-add`); never the agent | Needed to reach every server. | Never while a server uses the key. Its passphrase lives in the password manager and the macOS Keychain. |
| `evidence-raw/` | Raw evidence files, unredacted: `EVIDENCE-<phase>-...txt` from the Russian PC, `EVIDENCE-check-...` and `EVIDENCE-run-...` from `mac/check-server.sh` and `mac/run-on-server.sh`. | scripts on the computer (`VPN_LOG_DIR` in `mac/lib-ssh.sh`); the user saves files returned from the Russian PC | `tools/privacy.py redact` (source of `evidence/`), the agent | The redacted copy in `evidence/` loses values for good (`<ip>`, `<id>`). The raw file is the source for any redo after a redaction bug (L39 happened on 2026-12-01). | Not planned. At the earliest after the project ends, once every redacted copy is committed and was read by a person. |
| `billing/<hoster>/` | Invoices and pro-formas (PDF) with the user's name and address. | the user | the user, the agent (amounts and dates go to `docs/FACTS.md`) | Proof of payment; reference in a billing dispute. | By the user's own record-keeping (tax, disputes); git has the facts only. |
| `downloads/` | Verified third-party files: `xray-v<version>/` (official zips with `.dgst` digests: Windows for the probe packages, linux-arm64 for Docker tests), `pwsh/` (PowerShell linux-arm64 tarball for Docker tests), `router-kit/` (OpenWrt image and checksums, Podkop packages, and `apk-<release>/`: the offline package kit
built by `tools/fetch-router-kit.sh`, 50 files with `SHA256SUMS` and `PACKAGES.txt`). | the agent or the user, after checking the digest | `tools/build-ru-probe.sh` (Windows Xray zip first, then GitHub), the Docker tests, the router setup guide | Builds and tests work while GitHub is unreachable (L16). Files are binaries: never in git. | When no package, test or router setup uses that version any more. Re-downloadable, but only verified ones belong here. |
| `archive/vpn-russia-materials/` | What is left of the original working folder (as of 2026-11-09), after the 2026-12-01 cleanup: early versions of the notes (`CLAUDE.md`, `DECISIONS.md`, `NEXT-STEPS.md`, `STATUS.md`, `README.md`, `START-PROMPT.md`, `mac/commands.md`, `server/EXECUTION-RECORD.md`, `docs/STATE-2026-11-08.md`, `docs/vpn-explained.html`); package files with real values (`servers.txt`, `services.txt`), records and READMEs that differ from git; raw run folders (`runs/`: tunnel CSV, console log, Xray logs); the four `ru-probe-*.zip` packages exactly as shipped. | nobody (frozen; edits denied in `.claude/settings.json`) | the agent, as source for a redacted history snapshot | Unredacted originals; the zips are the exact packages that ran on the Russian PC (they contain links that were rotated away on 2026-11-09). | A note: once a redacted copy is in `docs/history/` and the original adds nothing else. The zips and run logs: when the project's history no longer needs exact originals (the user's call). |
| `archive/secrets/` | A credentials file from the original folder (`vps-creds.txt`). | the user | the user only | Not yet moved to the password manager (NEXT-STEPS 8). | As soon as its content is in the password manager. |
| `archive/vpn-russia-handoff.zip`, `archive/vpn-russia-materials-backup-1.zip` | Two earlier snapshots of the original folder. Most entries are duplicates; unique: earlier note versions, an early `setup-server.sh`, the pre-run Phase 2b package. **The backup zip also contains a `secrets/` folder** (an SSH key pair, credentials, pre-rotation links, a setup log). | nobody | nobody yet | Earlier note versions exist only here. | After the non-secret unique entries were copied out (or judged not needed) and the credentials are in the password manager. Deleting the backup zip removes a loose copy of a private key. |

## Cleanup log

- 2026-12-01: 56 exact duplicates deleted from `archive/` (40 identical to a git blob: scripts, package files,
  two HTML pages, empty error logs; 14 evidence files identical to `evidence-raw/`; `xray.exe` and its licence,
  identical to the cached official zip). Checked by content in the same command as the delete.
