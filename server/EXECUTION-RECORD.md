# Server scripts: execution record

| Script | Status on server A (<SERVER_A_IP>) |
|---|---|
| `test-web-start.sh` | EXECUTED 2026-11-05 (pasted as a command block; equivalent content). Needed for Phase 2a. |
| `test-web-stop.sh` | EXECUTED 2026-11-08 (equivalent pkill command); ports 80/443/8443 confirmed free. |
| `ssh-hardening-fix.sh` | EXECUTED 2026-11-06, verified: `sshd -T` -> passwordauthentication no, kbdinteractiveauthentication no, permitrootlogin without-password; clean external test -> `Permission denied (publickey)`. |
| `setup-server.sh` | v1.1 run 2026-11-08: FAILED at Xray start (config.json permission denied; installer now uses user `xray`). v1.2 run 2026-11-08: COMPLETED, evidence `evidence/EVIDENCE-phase2b-server-20261107-215823.txt`. v1.3 (evidence header version fix only) not run on A; use it for server B. Do not rerun with FORCE on A. |
| `rotate-keys.sh` | v1.0 EXECUTED 2026-11-09 05:52 UTC: COMPLETED. Old client ID `...fe0c` removed, new `...4831`; camouflage kept; 443/8443 listening. Evidence `evidence/EVIDENCE-rotate-keys-20261109-055215.txt`. Tested before in Docker (new links HTTP 204, old links refused, failed-validation path leaves config untouched). |
| `health-check.sh` | v1.0 EXECUTED 2026-12-01 14:51 UTC (read-only, via `mac/check-server.sh` v1.1): no leak; Xray 35.7 MB after 22 days, 1.57 GB of 1.97 GB available, disk 15 %; journal 114 MB without a cap; reboot required (kernel 6.8.0-151 installed, -147 running); 26 upgradable. Raw log in `.private/evidence-raw/`. v1.1 EXECUTED 2026-12-01 17:32 UTC (via `mac/check-server.sh` v1.2), after the baseline reboot: kernel 6.8.0-151, no reboot required, 0 pending updates, journal 119.7 MB under the 200M cap, swap 1 GB unused, 1.64 GB available, Xray 35.7 MB, 0 failed services, ports 3/3 each; one warning (Xray 26.10.31, 26.11.9 released). |
| `harden-server.sh` | v1.0 EXECUTED on A 2026-12-01 16:00 UTC via `mac/run-on-server.sh`: COMPLETED, 0 warnings. 53 packages upgraded; SSH key-only + MaxAuthTries 3 + no X11 (verified `sshd -T`); firewall kept (22, 443, 8443); fail2ban jail; unattended upgrades with reboot at 04:00; journald cap 200M/90 days; time sync on; BBR; 1 GB swap; fwupd, ModemManager, release check off; vnstat on. Reboot answered "yy" and was taken as no. Second run 16:07 UTC: everything unchanged (idempotent), reboot scheduled and done. v1.1 (re-asks on unclear answers, apt output to a log) not run on A. |
| `setup-server.sh` v1.4, `rotate-keys.sh` v1.1 | Not run on A (A was set up with v1.2 and rotated with v1.0). Tested in the container. |

