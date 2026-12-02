# LESSONS: problems we hit, how we got past them, and what to do differently next time

Read before building or running anything. Each entry: what happened, the fix, the rule it left behind.
The Plan tab of `docs/index.html` shows the same items on the journey map.

## Server

| # | Problem | Fix | Rule |
|---|---|---|---|
| L1 | Time4VPS Ubuntu image: the main `sshd_config` says `PasswordAuthentication yes` before our drop-in; sshd takes the first value, so password login stayed on. | `setup-server.sh` neutralises conflicting lines in the main file and checks `sshd -T`. | Verify the **effective** state, never only the written config (D-09). |
| L2 | A "password disabled" test from the Mac still logged in with the key (agent/config). | `ssh -F /dev/null -o IdentityAgent=none -o PubkeyAuthentication=no -o PreferredAuthentications=password` | Negative tests must remove every other path to success. |
| L3 | Xray's official installer now runs the service as user `xray`; v1.1 gave the config to `nogroup` -> "permission denied", Xray down. | v1.2 reads the service user from systemd, sets `root:<group> 640`, then checks the user can read it. | Do not assume a third-party installer's defaults; check them at run time. |
| L4 | Sourcing `/etc/os-release` overwrote the script's `VERSION`; evidence said "v24.04.5". | Renamed to `SCRIPT_VERSION` (v1.3). | Never name script variables after common environment/OS variables. |
| L5 | Xray refused a temp config named `config.json.new-...`: it picks the format from the extension. | Temp file `config.new-<stamp>.json`. | Keep the real extension on temp files. |
| L6 | The camouflage auto-pick chose a different neighbour on the second setup run. | Key rotation (`rotate-keys.sh`) keeps the camouflage; never `FORCE=1` setup just to change keys. | Change one variable at a time once something passed. |
| L7 | Links were placed on a machine we do not control -> treated as leaked. | `rotate-keys.sh` replaced UUID, Reality keys, short ID, XHTTP path; old links refused. | Testers get their own client ID (`manage-clients.sh`, D-19). |
| L27 | Review before server B (2026-11-12): `setup-server.sh` v1.3 does not refuse when 443/8443 are already taken. Its final check only asks whether *something* listens, so a preinstalled Nginx would pass as Xray. Never hit on server A (nothing on 443). | Planned v1.4: fail before changes if another process holds 443 or 8443, and check that the listener is Xray. Order clean OS images only. | A post-check must identify *what* serves, not only that something does. |
| L32 | Server A "seemed to leak RAM and storage" (2026-12-01). The snapshot showed 244 MB "free" but 1,572 MB available: Linux keeps 1.5 GB of disk cache and hands it back on demand. The real slow growth was the journal (114 MB, no size cap), plus a kernel update waiting for a reboot. | `harden-server.sh` caps journald, removes old kernels and reboots automatically at a set time. | Judge memory by "available", not "free"; compare two snapshots days apart before calling it a leak. |
| L33 | The question "how much traffic per day" had no answer: interface counters only count since boot, and a reboot resets them; nothing kept a daily history. | vnstat installed by `harden-server.sh`; the health check shows per-day and per-month figures. | Install measurement before you need the numbers. |
| L34 | `sshd -T` printed nothing in the test container: "Missing privilege separation directory: /run/sshd". With socket activation (Ubuntu 24.04) the folder exists only while an sshd process runs, so a check could read empty settings. | Both scripts create `/run/sshd` before calling `sshd -t` or `sshd -T`. | A check that reads empty output must fail, not pass silently (the hardening step stopped on it). |
| L37 | First real `harden-server.sh` run on A: the answer `yy` to "Reboot now?" was read as no without a word, and needrestart's progress bars flooded the session log. A terminal test then showed apt can read the terminal and swallow answers typed ahead. | v1.1: ask again until the answer is y/yes/n/no; package commands get `< /dev/null` and write to `/root/vpn-ninja/apt-<time>.log`. | An unclear answer to a question gets the question again, never a silent default; tools run from an interactive script must not read its terminal. |
| L38 | The first check after the baseline said "server warnings: 2" while the server report said 1: the report prints each warning twice (summary and section), and `check-server.sh` counted lines. A fail2ban "0 failed" on A also looked like a broken jail; a container test showed the jail works (journal match `_COMM=sshd`), the count only restarts at boot. The first container test had also tried from 127.0.0.1, which fail2ban ignores. | `check-server.sh` v1.3 reads the count from the report's status line and says "unknown" when that line is missing. | Count from the producer's own total, not by scanning text it may repeat; test a ban from a non-loopback address. |
| L39 | Redacting the 2026-12-01 logs: a map rule for a network prefix replaced the prefix and left the last two octets behind the placeholder. The scanner passed it: the rest was not a full IPv4. Nothing like it is in committed files (checked with `git grep`). | `privacy.py` strips digits that follow a placeholder and blocks any placeholder followed by a digit; test added (red first). | Read a redacted file before committing it; a safety scan must also catch the shapes its own redaction can leave. |
| L40 | Cleaning up `.private/` (2026-12-01): a listing meant to skip secrets used `-path '.private/sec*'` and still showed the nested `archive/secrets/`; a zip in the archive held a second copy of the private SSH key; a full copy of `.private/` was placed in an ordinary, not git-ignored folder in the work tree. | Layout, owners and deletion conditions written down (`docs/PRIVATE-FOLDER.md`); 56 duplicates deleted only after a content check in the same command; files made read-only. | Exclude secrets by name at any depth (`-path '*/secrets' -prune`); delete only what a content check proves is kept elsewhere; back up private data outside the repository. |
| L41 | The 2026-12-02 check showed the automatic-updates log ending at "Initial whitelist" two days running, which looked like a broken run. A container test showed it is the download-only run that the package-list refresh starts; install runs come from another timer (06:00 + up to 60 min) and end with "All upgrades installed" or "No packages found". | `health-check.sh` v1.2 shows the last install run's result and the next install time. | Report a job by its result line, not by the last line of a log that several jobs share. |
| L42 | `journal-report.sh` v1.0 on A: four leftover journal files with no readable header printed garbled columns, because `read` with a TAB separator merges empty fields (TAB counts as whitespace). Its file sizes were nominal sizes and added up to 144 MB against 119.7 MB used on disk. | v1.1: fields separated by `\|`, "unknown" for an unreadable file, sizes from `du`; tested with a junk file in the container. | Use a non-whitespace separator when a field may be empty; report disk space as used blocks, the way the tool you compare with does. |
| L43 | The journal report on A (2026-12-02): 61 % of the journal was ufw logging dropped packets from internet scanners, and Xray wrote every connection (client address, destination site) to the journal: our config set only `loglevel`, and Xray sends the access log to standard output when `access` is unset (its documentation). | `harden-server.sh` v1.2 turns firewall drop logging off; `setup-server.sh` v1.5 sets `"access": "none"`; `xray-access-log-off.sh` fixes existing servers. | Look at what a log actually contains before sizing it; a privacy tool must not keep a record of where its user goes. |
| L44 | `xray-access-log-off.sh` failed its first container test: its port-holder parse left a trailing quote (`xray"`), the same mistake `setup-server.sh` had once. The rollback worked: old config restored, Xray running. | The parse copied from `setup-server.sh`. | Reuse a parse that is proven instead of writing it again; a rollback path is worth testing on purpose. |
| L45 | Pristine server C (2026-12-02): the health check said "Pending: 0 upgrades" on a 24.04.2 image with kernel 6.8.0-53, far behind A (6.8.0-151). The count came from the image's stale package lists, and `apt-get -s upgrade` also leaves out upgrades that need new packages, such as every new kernel. | `health-check.sh` v1.3 shows the age of the package lists, warns from 2 days, and counts with a full upgrade. | A count from a local cache is only as good as the cache: show its age next to it. |
| L35 | `setup-server.sh` and `rotate-keys.sh` printed the secret links at the end; once sessions are logged by `mac/run-on-server.sh`, the links would land in a log file. | v1.4 / v1.1 print where the links are, never the links. | Scripts never print secrets, so any session can be logged. |

## Russian PC and test scripts

| # | Problem | Fix | Rule |
|---|---|---|---|
| L8 | PowerShell variable names ignore case: loop variable `$e` overwrote the evidence list `$E`; a silent `catch {}` hid it, so no evidence file was written (monitor v1.0). | Renamed; save errors are shown on screen (v1.1). A scan for case-colliding variable names is part of the test. | Never swallow errors in the path that writes evidence. |
| L9 | facebook.com and web.whatsapp.com answer HTTP 400 to scripts through a working tunnel; counted as "blocked". | Any HTTP answer = reached; censorship shows as timeout/reset (monitor v1.1). | Classify by transport outcome, not by HTTP status. |
| L10 | sberbank.ru failed on every variant (curl exit 60). | Not a tunnel issue: Russian national CA not trusted by default. | Know your control sites; exclude ones with their own failure modes. |
| L11 | 1 MB per-cycle checks read 7-11 Mbit/s while the 20 MB test showed ~20 Mbit/s. | Use the 20 MB figure for capacity. | Monitor v1.2: add a periodic large download (NEXT-STEPS 2). |
| L12 | The first monitor start was closed after one cycle. | Restart-by-design worked: new file, stale lock taken over, leftover xray cleaned. | Long runs must be restartable by a non-expert without thinking. |
| L13 | Remote-desktop sessions to the Russian PC are short. | One package for several phases; links re-read every cycle; evidence rewritten every cycle. | Design packages around the session window, not around the phase list. |

## Work Mac and the agent's environment

| # | Problem | Fix | Rule |
|---|---|---|---|
| L14 | Traffic to the VPS went through the corporate GlobalProtect tunnel; the server saw the employer's address. | Disconnect GP from its menu before server work. | Check the route (`route -n get <ip>`) before any server step. |
| L15 | The work Mac is employer-managed (MDM); stopping the GP agent cut all network access (enforcement). | Never disable the extension or enforcement (D-16). Longer term: manage servers from an own device. | Do not defeat an employer control. |
| L16 | GitHub downloads failed (HTTP 503/504) while GP was connected. | Disconnect GP, or download elsewhere and pass `XRAY_ZIP=`; the checksum is verified either way. | Bundle binaries in packages; pin version and SHA-256. |
| L17 | The agent's guard forbids remote shells and (in the old workspace) writes outside it. | The user runs server commands; files are staged and copied with one `rsync`. This repo is inside the agent's workspace, so writes work here. | Plan for the user executing; give one command per step and say where it runs. |
| L18 | A pasted command block once included its trailing stop command; a domain inside a command became a link. | Minimal blocks; no bare domains in commands. | Give only what runs now. |

## Testing Windows scripts on a Mac (Docker)

| # | Problem | Fix |
|---|---|---|
| L19 | Docker Desktop could not see the agent's `/private/tmp` scratch folder (empty mounts). | `docker create` + `docker cp` instead of `-v`. |
| L20 | `mcr.microsoft.com/powershell:latest` pulled a non-arm64 image on Apple silicon (exec format error). | `ubuntu:22.04` + the official PowerShell `linux-arm64` tarball + `libicu70`. |
| L21 | A killed process stayed a zombie and looked "alive" to the lock check. | Run test containers with `--init` (Windows has no zombies; test artefact). |
| L22 | `pkill -f "client-1.json"` killed the test's own shell (its command line contained the pattern). | Read the PID from the lock file and `kill` it; never `pkill -f` with a pattern the caller's command line contains. |
| L36 | L22 again (2026-12-01): the server-script test stopped the container's web server with `pkill -f "http.server 443"` inside `bash -c "..."`, killed its own shell, and the whole test ended with exit 143 three times before the cause was found. Docker Desktop also stopped when idle, and one run ended at "Docker is not running". | Anchored pattern (`^python3 -m http.server`); the test checks Docker first and fails with a clear message. | Before any `pkill -f`, check that the pattern cannot match the calling command line; an exit code 143 means "something sent SIGTERM", so look for your own kill first. |

## Purchases and services

| # | Problem | Fix |
|---|---|---|
| L23 | Router prices on Russian marketplaces ranged 6,400-23,000 RUB for the same card with ~14-day delivery. | Spread = seller margin, card-only prices, bundled variants, bait listings. Buy ~7,500-11,000 RUB from established sellers, 2-3 sellers, order ~16 days before arrival. |
| L24 | Namecheap blocks automated reading; it also stopped serving Russia-based users in 2022 (not re-checked). | Prefer Cloudflare Registrar for the own domain; check registrar terms for users in Russia. |
| L25 | Idea: camouflage site on an own EC2 instance. | Does not fix the name/address mismatch (the site must run on the VPN server itself); adds a machine to maintain. |
| L26 | Phase 1 called HostHatch "inconclusive". The guessed URL `lg.<loc>.hosthatch.com/100MB.test` returns HTTP 206 with a 12 KB HTML page, not the file. For a week this looked like missing data on a provider that community data shows passing everywhere. | Take test endpoints from the provider's official looking glass, or from a dataset whose host resolves to the provider's own ASN; check Content-Type and size, not only the status. |
| L28 | A provider's site chatbot gave a VPN-policy answer citing a sitemap page, then "sources" including a misspelled domain (`webock.io`). | Open each cited link; trust only pages on the provider's real domain; a chatbot answer is a lead, not a commitment. |
| L29 | One community dataset (freeze-check) and our Phase 1 disagreed on BuyVM (FROZEN/NONE there, 2 MB OK on the RU-PC). | Results differ by access network (home, mobile, office ISP). Before choosing a hoster, want positive results on a home ISP and on mobile, not one line only. |
| L30 | No Global GL-MT3000 could be had in Georgia or Russia; orders quoted ~1 month, not guaranteed. The plan assumed a Global MAIN and a Georgian pilot. | Accept CN as MAIN with a Wi-Fi check (D-22); buy two new units from two sellers via protected marketplace delivery. Hardware plans need a fallback for the variant that is actually on sale. |
| L31 | Marketplace router listings (2026-11-24): "used" condition while the seller says "never unpacked"; sellers advertising the SSH region unlock; Latin letters mixed into Russian text; copied wrong specs (2x 2.5G ports); pickup-only offers. | Ask open questions that photos can check: label photo (model, MAC prefix 94:83:C4 = GL Technologies, default SSID suffix = last 3 hex digits of the MAC), the stock admin menu (an unpatched CN unit has no VPN item), a sealed box next to today's date. Buy only with marketplace delivery, inspection at pickup and, where offered, a guarantee. |

## If we started fresh: do these from day one

1. Bundle `xray.exe` (pinned, checksum-verified) in every Russian-PC package; never download on that PC.
2. One restartable package per session window: tunnel test + monitor + host check, links re-read live.
3. Monitor with a periodic large download and fingerprint rotation (NEXT-STEPS 2).
4. Per-client IDs from the first link that leaves our devices; no shared links, no rotation for everyone.
5. Test every script in Docker against a real Xray server before shipping, including crash/restart, a second
   start, a stop request and a server outage.
6. Keep the repo publish-safe from the first commit: private values in `.private/`, the pre-commit guard on.
7. Manage servers from a personal device, not the employer-managed laptop.
8. Order hardware ~16 days before arrival from 2-3 sellers, with the arrival check printed.
