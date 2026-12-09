# BERYL-150F: the whole run, in order

For the user at the desk with BERYL-150F, the computer, its network adapter and cable, and TPLINK-2195. Every step:
where it runs, the exact command, what it must say, about how long. About 90 minutes in all, mostly waiting for the
router. Terms: [glossary](GLOSSARY.md). BERYL-7C95 is not touched.

**Checked before the run (2026-12-07, without the router):** the OpenWrt image's checksum matches OpenWrt's list; all
50 packages of the offline kit are listed in its `SHA256SUMS` and match; every router script ran in the OpenWrt
container, twice where a second run must change nothing (`tools/test/test-router-scripts.sh`, 80 checks), and the
guided setup with stand-ins (`tools/test/test-router-guide.sh`). Not testable there, so proven here: the real radios,
the real Podkop, the MODE switch's sides, a real reboot.

## 0. Before you start (5 minutes)

- **The computer:** v2rayN and any other VPN app quit; **Wi-Fi off** while on the cable (a home Wi-Fi in the same range
  sends traffic the wrong way: `router-reach.sh` then says WRONG WAY). Terminal in the [repository folder](GLOSSARY.md#g-repo).
- **At hand:** the password manager with two new entries for this unit (its root password, its WORK Wi-Fi key);
  server C's current Vision link with `fp=firefox`; server C's address (`.private/sealed/servers.md`); BERYL-150F 1-2 m from
  TPLINK-2195, on a power socket it can stay on (moving it later means a restart).
- **Once, on the computer** (a log folder, and a short name for the long router command):
  ```
  mkdir -p .private/work/logs/beryl-150f
  ssh-keygen -R 192.168.1.1; ssh-keygen -R 10.77.0.1   # forget BERYL-7C95's keys at the same addresses (L76)
  r() { bash mac/run-on-router.sh --router 10.77.0.1 --log-dir .private/work/logs/beryl-150f --script "$@"; }
  ```
  Never unplug BERYL's power while a step runs; the network cable may be moved when a step says so.

## 1. The guided setup (about 45 minutes)

On the computer:
```
bash mac/router-guide.sh --log-dir .private/work/logs/beryl-150f --kit .private/work/downloads/router-kit/apk-25.12.6 --server-ip <SERVER_C_IP> --country RU
```
(`--country`: two letters of the country the router is in; BERYL-7C95 has RU.) It walks 16 steps, each with prepare,
act, check, expected, if unexpected; it runs the checks itself. Where you act: **flash** (the image, Router setup tab),
**password** (the new root password), **lan** (type `yes`, then replug the cable when told), **uplink** (BERYL's WAN
into a TPLINK-2195 LAN socket), **wifi** (the new WORK key, then a phone joins), **podkop** (paste server C's Vision
link when asked: hidden; `router/podkop-set.sh` sets Podkop and must end `APPLIED; global check ALL PASSED`),
**verify** (a phone video), **resilience** (pull the WAN cable for a minute when told), **tools** (installs `wan-mac`),
**mode** (optional, `y`: the MODE switch as a VPN pause, learnt and proven in timed rounds; or `n` and do section 3 by
hand; measured 2026-12-08: dot side paused, dot-less side through the server, 4-7 s each way),
**final** (optional: the everyday root password and Wi-Fi name and key; create them in the password manager first;
devices join again), **wifi160** (optional, Enter skips it: a measured 160 MHz trial, NEXT-STEPS 6a). At **backup** press `s`: the backup comes last, in step 6, so it holds everything below.
The root password is asked once per address for the whole run: at 192.168.1.1, once more at 10.77.0.1 after step
lan, after the reboot in step resilience, and the new one in step final. "The root password was refused: type the
current one" means exactly that; the check then runs again by itself.
A step that fails offers `h` (what to do), `r` (check again), `s`, `q`; `--from STEP` resumes later.

## 2. Second runs: each must change nothing (10 minutes)

On the computer, one at a time; each prints its log path:

| Command | Must say |
|---|---|
| `r router/set-lan.sh -- --ip 10.77.0.1` | `ALREADY SET` (no reboot) |
| `r router/wifi.sh --secret "Wi-Fi key for WORK" -- --apply --country RU` (the same key) | `Every value was already in place: nothing written, Wi-Fi not reloaded`; a phone stays connected |
| `bash mac/router-kit-install.sh --router 10.77.0.1 --kit .private/work/downloads/router-kit/apk-25.12.6 --log-dir .private/work/logs/beryl-150f` | `INSTALLED`; the open browser page stays logged in |
| `r router/wan-mac.sh -- --install` | `INSTALLED` again (it only copies the tool; no network reload) |
| `r router/podkop-set.sh --secret "Vision link (port 443)"` (the same link) | `ALREADY SET: nothing changed; global check ALL PASSED` (Podkop not restarted) |
| `r router/podkop-check.sh` | `ALL PASSED` |

## 3. The MODE switch as a VPN pause (10 minutes; optional)

Done by the guide's step **mode** (`y`): skip this section then. By hand:

1. Learn which side is which: `r router/mode-switch.sh -- --install` &rarr; `INSTALLED (learning)`.
2. Move the switch to the side you want for "VPN on" (the dot side, say), then `r router/mode-switch.sh -- --show`
   &rarr; `Last position reported: pressed` (or `released`). Write down which side gave which word, and tell the agent.
3. `r router/mode-switch.sh -- --install --vpn-on <that word>` &rarr; `INSTALLED: VPN on at position ...`.
4. Prove it, with the switch timed: `bash mac/router-vpn-check.sh --server-ip <SERVER_C_IP> --label MODE --repeat --bytes 0
   --log-dir .private/work/logs/beryl-150f`. Each round: flip the switch and press Enter at the same moment; it reports
   after how many seconds the address websites see changed, then the verdict: to the dot-less side `THROUGH THE SERVER`,
   to the other `NOT THROUGH` (your own address: paused). `q` ends it; one log holds every round. While paused,
   `r router/podkop-check.sh` shows `NOTE: the VPN is paused by the MODE switch`.
5. A restart in the paused position: `ssh root@10.77.0.1 reboot` (the command, never the power), wait 2 minutes, the
   check &rarr; still `NOT THROUGH`; switch back &rarr; `THROUGH THE SERVER`.
6. Not wanted after all: `r router/mode-switch.sh -- --remove` &rarr; `REMOVED`.

## 4. Repeater and MAC address tools (15 minutes)

Pull BERYL's **WAN cable** (the network cable, never the power): the Wi-Fi uplink is then the only way out.
1. `r router/join-wifi.sh -- --scan` &rarr; TPLINK-2195's Wi-Fi in the list.
2. `r router/join-wifi.sh --secret "Password of TPLINK-2195's Wi-Fi" -- --join --ssid "<TPLINK-2195's Wi-Fi name>"`
   &rarr; `JOINED AND ONLINE`.
3. `r router/join-wifi.sh -- --status` &rarr; one client entry, a link rate in the tens or hundreds of Mbit/s, `ONLINE`.
4. `r router/join-wifi.sh -- --repair` &rarr; `UNCHANGED: one client entry, ONLINE`.
5. `r router/uplink.sh` &rarr; `ONLINE` (through the Wi-Fi).
6. `r router/join-wifi.sh -- --forget` &rarr; `FORGOTTEN`; again &rarr; `UNCHANGED: no Wi-Fi uplink`. Plug the WAN cable back.
7. `r router/wan-mac.sh -- --show` &rarr; its own address (= the built-in address), no history, installed: yes.
8. `r router/wan-mac.sh -- --set 02:00:00:00:00:01` (a made-up address: behind TPLINK-2195 it only gets another
   address from it) &rarr; `SET`; wait 30 seconds, `r router/uplink.sh` &rarr; `ONLINE`.
9. `r router/wan-mac.sh -- --restore` &rarr; `RESTORED`; again &rarr; `UNCHANGED`.

## 5. Snapshot and cleanup (5 minutes)

`r router/snapshot.sh` &rarr; `no anomaly`; `r router/cleanup.sh` (lists) &rarr; then `r router/cleanup.sh -- --apply`
&rarr; `CLEANED`; `r router/cleanup.sh` again &rarr; `LISTED: 0`; `r router/snapshot.sh` once more (what it freed).

## 6. Backup, then send the logs

Browser `http://10.77.0.1` &rarr; System &rarr; Backup / Flash Firmware &rarr; **Generate archive**; store it in the password
manager (it holds the link and the Wi-Fi key: never in the project or a chat). Then on the computer:
`cd ~ && zip -r ~/Desktop/vpn-unit2.zip vpn-unit2` and send the agent the folder's path.

## If something does not go as written

Copy the `Status:` line and the log path; do not improvise a fix. The common ones: `REFUSED: storage not ready`
(wait 2 minutes, never the power); `WRONG WAY` (the computer's Wi-Fi off); `REFUSED: unapplied changes` (a LuCI page
was saved without Save &amp; Apply: apply or revert it there, then run the command again); a step of the guide fails: `h`.
