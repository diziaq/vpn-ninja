# Russian PC: server C, the whole test session in order

For the user, at the computer, with a Remote Desktop session to the [Russian PC](GLOSSARY.md#g-rupc) (Windows or Mac,
whichever is at hand). Every step: where it runs, what to do, what it must say, about how long. Terms:
[glossary](GLOSSARY.md). One session proves server C completely; tests from other places (friends, phones, the router
on a Russian line) come later.

**Checked before the session (2026-12-07, without the Russian PC):** both packages ran end to end in Docker against a
real Xray server (Windows: PowerShell 7 with the Linux builds of the same programs, 32 checks; macOS: the unpacked zip,
steps 0-3); the smoke test ends within 2 minutes when the server is down or silent; no evidence file holds a secret.
Not testable here, so proven by this session: Windows PowerShell 5.1, the double-click start, antivirus, the Windows
programs themselves, a real 3-hour evening run, an Intel Mac.

## 0. On the computer, before the session (5 minutes)

1. Build both zips (they are never committed; `dist/` is ignored). In the [repository folder](GLOSSARY.md#g-repo):
   ```
   bash tools/build-ru-probe.sh phase2b2c-c-READY-NOT-RUN
   bash tools/build-mac-probe.sh phase2b2c-c-READY-NOT-RUN --cache .private/work/downloads/macos
   ```
   Each prints its zip: `dist/probe-phase2b2c-c-win-ru.zip` (Windows, about 46 MB) and `dist/probe-phase2b2c-c-mac-ru.zip`
   (Mac, about 93 MB).
2. At hand: the password manager with server C's **current** two links (port 443 Vision and 8443 XHTTP, with the
   camouflage name set on 2026-12-05; older copies fail).

## 1. On the Russian PC: unpack and add the links (5 minutes)

Copy the zip that fits the machine over Remote Desktop, as for the earlier packages.

| | Windows | Mac |
|---|---|---|
| Unpack | right-click the zip > Properties > tick "Unblock" if shown > OK; right-click > Extract All: folder `ru-probe` | double-click the zip: folder `mac-probe`; move it to Desktop or Documents |
| Check | `ru-probe\bin\xray.exe` and `sing-box.exe` exist (antivirus may delete them: tell the agent) | - |
| Links | `links.txt` in Notepad: paste the two `vless://` lines at the end, save | `links.txt` in TextEdit (plain text): the same |
| Start a step | double-click the `.cmd` file | double-click the `.command` file; if refused: Terminal, type `bash ` and drag the file in, Enter |

## 2. The steps

| Step | File | Time | Must say | If not |
|---|---|---|---|---|
| 0 smoke | `0-SMOKE-TEST` | under 2 min | `SMOKE: GO` (or `PARTIAL`: go on) | `SMOKE: STOP`: send the evidence folder now, run nothing else |
| 1 tunnel (Xray, then sing-box on the Vision link) | `1-RUN-TUNNEL-TEST` | 15-30 min | `Finished`; the summary line for test 1 `PASS` | send the evidence folder; do not repeat it more than once |
| 2 monitor | `2-START-MONITOR` | at least 3 h including 19:00-23:00 | one line every 2.5 min: `+` OK, `~` partly, `x` failed | window closed or PC restarted: start it again (a new file, no harm) |
| 3 stop | `3-STOP-MONITOR` (or Ctrl+C in the monitor window) | seconds | the summary written | - |

During the monitor: leave Remote Desktop by closing its window, **never sign out**; a Mac laptop stays open and on
power (the monitor keeps it awake).

## 3. Collect and send

- The whole `evidence` folder: `EVIDENCE-smoke-*`, `EVIDENCE-phase2b-tunnel-*`, `EVIDENCE-phase2c-monitor-*`,
  `SUMMARY-*` (no keys inside). Copy it back over Remote Desktop and give the agent its path on the computer.
- Then delete the `vless://` lines from `links.txt` on the Russian PC.

## 4. Pass criteria (also printed in the summary)

- **Test 1:** at least one Vision variant passes: the exit address is C's, instagram.com opens in at least 5 of 6
  tries, the 20 MB download completes, at least 80 % of the blocked sites open. Control, foreign and Russian sites
  are reported, not judged.
- **Test 2:** sing-box (the router's engine: 1.14.7 here, podkop-engine 1.14.6 on the router; close, not identical)
  carries the Vision link the same way with at least one fingerprint.
- **Test 3:** at least 3 hours including the evening, at least 97 % OK cycles per link.

What the agent does with them: redacted copies into `evidence/`, the package folders renamed `-EXECUTED`, G2 for C
recorded in STATUS.
