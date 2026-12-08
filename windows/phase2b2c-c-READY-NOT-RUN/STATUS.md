# Phase 2b + 2c package for server C (version 4): READY, NOT RUN

Build: `tools/build-ru-probe.sh phase2b2c-c-READY-NOT-RUN` -> `dist/ru-probe-phase2b2c-c.zip` (the zip's sha256 changes
with every build, since file times go into it; record the sha256 of the zip actually delivered in EXECUTION-RECORD.md).
Files here are the exact zip contents (CRLF) except this file and `needs-sing-box` (tells the builder to bundle sing-box).
Instructions: `README-V4.txt` (English), `README-RU.txt` (Russian). Order: 0 smoke, 1 tunnel (Xray + sing-box), 2 monitor,
3 stop + summary. Send back the whole `evidence` folder (one `SUMMARY-<time>.txt` plus one evidence file per run).

| File | Version | Status | Tested how |
|---|---|---|---|
| `bin/xray.exe` | Xray 26.10.31 | bundled | official `Xray-windows-64.zip`, pinned SHA-256 (same as package 3.1); xray.exe sha256 d5b55819...2a7e. |
| `bin/sing-box.exe`, `bin/libcronet.dll` | sing-box 1.14.7 | bundled | official `sing-box-1.14.7-windows-amd64.zip`, SHA-256 61b1041b...9924 = the GitHub release asset digest (the release has no checksum file). sing-box.exe sha256 314ef85c...63a3. The router runs podkop-engine 1.14.6: close, not identical. |
| `phase0-smoke.ps1` | 1.0 | NOT RUN on RU-PC | Docker (below): GO in 12 s; server down: STOP in 1 s (refused port); silent server: STOP in 27 s; one dead link: PARTIAL naming it. |
| `phase2b-tunnel.ps1` | 1.1 | NOT RUN on RU-PC | Docker: Status PASS, Xray PASS (5 variants), sing-box PASS (3 Vision variants, no XHTTP); Ctrl+C (SIGINT): evidence INCOMPLETE. |
| `phase2c-monitor.ps1` | 1.2 | NOT RUN on RU-PC | Docker: large download on cycles 1 and 3 (every 2nd in the test), not 2; second start refused; client killed and restarted; `-Stop` graceful; kill -9 then restart (stale lock); server down (x marks). |
| `write-summary.ps1` | 1.0 | NOT RUN on RU-PC | Docker: one line per test, rewritten at the end of every script, one SUMMARY file kept. |
| `probe-lib.ps1` | 1.0 | NOT RUN on RU-PC | shared by smoke and tunnel test; covered by their tests. |

Test: `bash tools/test/test-ru-probe-windows.sh` (pwsh 7.4.6 linux-arm64 in Docker, Linux builds of the same Xray and
sing-box versions, a real Xray server with Vision :443 + XHTTP :8443; services and downloads over the real internet).

Not testable here (Windows only): PowerShell 5.1 itself (parsed and run with PowerShell 7 only), the .cmd launchers,
keep-awake, taskkill fallback, Windows file-share semantics of the lock, Ctrl+C in a Windows console, antivirus
reaction to xray.exe / sing-box.exe, whether sing-box.exe starts within the smoke test's 20 s version check on first
run (a Defender scan of an 82 MB file), libcronet.dll loading.

Pass criteria (also in README and SUMMARY): at least one Xray Vision variant PASS; at least one sing-box Vision variant
PASS; monitor >= 3 h including >= 1 h of 19:00-23:00 local, >= 97 % OK cycles per link, no outage >= 1 h.
