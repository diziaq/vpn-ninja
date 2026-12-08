# Travel router

For anyone who wants one small box that sends every device on its Wi-Fi through the VPN server; at the end you have a [travel router](80-terms.md#t-travel-router) on OpenWrt with Podkop, checked, backed up, and the tools to move it to any network.

<a id="overview"></a>
## Overview

The travel router takes internet from whatever is there (a cable from the home router, or someone else's Wi-Fi),
serves its own Wi-Fi, and sends all traffic of its devices through the [VPN server](80-terms.md#t-vpn-server) with
[Podkop](80-terms.md#t-podkop). Devices behind it need no VPN app. How the parts connect: [the map](00-map.md#chain); why a
router at all: [how it works](01-how-it-works.md#why-router).

The order on this page:

1. [Choose the router](#choose)
2. [Arrival check](#arrival)
3. [The offline kit](#kit) (while internet still works)
4. [Before you start](#before)
5. [Flash OpenWrt](#flash)
6. [Guided setup](#guided-setup) (13 steps)
7. [Second runs must change nothing](#second-runs)
8. Optional: [Wi-Fi changes](#wifi), [Podkop by hand](#podkop), [Where the internet comes from](#uplink),
   [Repeater](#repeater), [MAC address tools](#mac-address), [MODE switch as a VPN pause](#mode-switch)
9. [Snapshot and cleanup](#cleanup)
10. [Backup and the spare unit](#backup)

Where a command runs:

- `On the computer:` a terminal in the repository folder. The computer-side scripts use macOS tools.
  **Not proven:** the computer-side router scripts on Linux or Windows; they were only run on macOS.
- `On the travel router:` after `ssh root@<ROUTER_LAN>` from the computer.
- In the browser: the router's web page (LuCI) at `http://<ROUTER_LAN>`.

`<ROUTER_LAN>` is the router's own address that you choose in the guided setup, for example `10.77.0.1`. Choose a
range that your home network and the networks you will travel to are unlikely to use.

> **Power rule.** Never unplug the router's power while it flashes, reboots or saves settings. A cut there can
> leave it unbootable, or throw away the settings you just made. Every "replug" on this page means the **network
> cable**, which is harmless at any moment. The only planned power action is entering recovery mode, when nothing
> is being written.

<a id="choose"></a>
## Choose the router

Proven on: GL.iNet GL-MT3000, with official OpenWrt 25.12.6. Every router script and the offline kit are
built for this model. Any other model is **not proven**.

- Buy **two identical units**: one in use, one spare. The same model means a settings backup restores one to one.
- Power: a USB-C charger of 5 V / 3 A (15 W) or more. A weaker phone charger makes it reboot under load, which looks
  like a fault.
- A computer with a network socket, or a USB-C network adapter that works **without installing a driver**. Adapters
  with a Realtek RTL8153 chip do on macOS. You need the cable for flashing and for recovery mode.
- GL.iNet sells region versions: a "Global" one and one for the mainland-market (it reports region `CN`). Both
  follow the same path, because official OpenWrt replaces GL.iNet's software and uses its own country setting. A
  region-`CN` unit flashed this way took the country you set and passed the Wi-Fi checks. Never "patch" the region:
  the known patch writes into the flash area that also holds the Wi-Fi calibration, and one wrong byte can leave the
  unit without Wi-Fi or unbootable.

Why this model and not another: [decisions](90-decisions.md#router-model).

<a id="arrival"></a>
## Arrival check

Do this before you accept or keep a unit. Flash only a unit you are keeping: a flashed unit is hard to return.

### At the counter (box still closed, 5 minutes)

**Prepare:** a charged phone for photos.

**Act:** photograph the parcel and the box from all sides, then check:

| Check | Genuine looks like | If not |
|---|---|---|
| Model on the box | exactly GL-MT3000 | refuse |
| Seal and packaging | factory seal intact, box not crushed or re-taped | refuse |
| The unit | new: no scratches, no dust in the ports | refuse |
| Label on the bottom | model GL-MT3000, serial number, MAC address, Wi-Fi name `GL-MT3000-...` and its password; not peeled or reprinted | refuse |
| Ports | two network sockets (one marked WAN, 2.5G), one USB-A, one USB-C (power), a reset hole, a small side switch | refuse |
| Contents | router, USB-C power cable, network cable, leaflet (a power adapter depends on the region) | photo, decide at home |

**Check:** a readable photo of the label (serial number, MAC address, Wi-Fi password).

**Expected:** every row as in "genuine looks like".

**If unexpected:** refuse at the counter; that is cheaper than a return later.

### At home, on the factory software (30 minutes per unit)

**Prepare:** the charger, a computer with Wi-Fi and a terminal, the label photo. Nothing in the WAN socket. One unit
at a time, so results do not get mixed up.

**Act:**

1. Power it. The light settles after 1-2 minutes.
2. Join the Wi-Fi named on the label (2.4 GHz and 5 GHz both appear) with the label's password.
3. Open `http://192.168.8.1`. Set an admin password (store it in the password manager). Skip any cloud account.
4. On the overview page read the model and the MAC address.
5. Hardware check:

On the computer:
```
ssh root@192.168.8.1
```

On the travel router (the admin password from step 3):
```
ubus call system board
free -m
cat /proc/device-tree/compatible; echo
cat /proc/gl-hw-info/country_code; echo
exit
```

6. Plug the computer into the **LAN** socket with the cable (computer's Wi-Fi off): `http://192.168.8.1` must open
   over the cable too. This also proves your network adapter.

**Check:** the outputs of step 5 and the page of step 6.

**Expected:**
- `"model": "GL.iNet GL-MT3000"`, a board name with `mt3000` in it (the factory software reported
  `glinet,mt3000-snand`), target `mediatek/mt7981`;
- `free -m`: the total is about 480 MB (this firmware may ignore `-m` and print kilobytes, about 491000);
- the compatible line names `mt3000` and `mediatek,mt7981`;
- the country code: note it (`CN` = the mainland-market version);
- the MAC address on the page matches the label (other interfaces may differ in the last one or two characters);
- the page opens over the cable.

**If unexpected:**
- The computer shows a "Self-assigned IP" (`169.254.x.x`) on the cable: the cable is in WAN (move it), or the router
  hands out no address; then set the computer's address by hand: `192.168.8.2`, mask `255.255.255.0`, router
  `192.168.8.1`, and open the page again. Set it back to automatic (DHCP) afterwards.
- The computer shows no new network entry for the adapter, or asks for a driver: take another adapter.
- A different board or memory: photograph the screen, return the unit within the seller's window. Before sending a
  unit back, hold reset for about 10 seconds so your password is not on it.

Keep the box and receipt until the return window has closed. Label the units "MAIN" and "SPARE" at once.

<a id="kit"></a>
## The offline kit (fetch outside the restrictive network)

The router can be set up with no internet at all, from a kit you build while internet works: the OpenWrt image, the
packages Podkop and its web page need, and the sing-box build Podkop runs. Build it **before** you enter the
[restrictive network](80-terms.md#t-restrictive-network): package servers may be unreachable there.

Why a special sing-box: OpenWrt 25.12.6 ships sing-box 1.13, which cannot connect to Xray 26.9.8 and later with
Reality ("reality verification failed"). The kit carries **podkop-engine** 1.14.6, the sing-box build Podkop's own
README recommends, in its place.

### By script

**Prepare:** Docker running on the computer; internet. Put three files into `.private/work/downloads/router-kit/` in your
checkout (git ignores `.private/`):

- `podkop-<version>.apk` and `luci-app-podkop-<version>.apk` from Podkop's release page (proven with 0.7.24);
- `podkop-engine/podkop-engine_<version>_aarch64_cortex-a53.apk` and, beside it, a `SHA256SUMS` file for it
  (proven with 1.14.6-r30).

`tools/fetch-router-kit.sh` does not download podkop-engine: it takes the newest
`podkop-engine_*_aarch64_cortex-a53.apk` from `.private/work/downloads/router-kit/podkop-engine/` and stops unless the file
matches the `SHA256SUMS` beside it. Without the file it builds a kit with OpenWrt's own sing-box, and its offline test
then fails (see "If unexpected" below). Take the package and its checksum from the release page that Podkop's README
points to. **Not proven:** that download address; the repository does not record it.

Then the OpenWrt image, with its checksum:

On the computer:
```
cd .private/work/downloads/router-kit
curl -fLO https://downloads.openwrt.org/releases/25.12.6/targets/mediatek/filogic/openwrt-25.12.6-mediatek-filogic-glinet_gl-mt3000-squashfs-sysupgrade.bin
curl -fLO https://downloads.openwrt.org/releases/25.12.6/targets/mediatek/filogic/sha256sums
shasum -a 256 openwrt-25.12.6-mediatek-filogic-glinet_gl-mt3000-squashfs-sysupgrade.bin
grep sysupgrade.bin sha256sums | grep gl-mt3000
cd -
```

**Act:**

On the computer:
```
bash tools/fetch-router-kit.sh --release 25.12.6
```

It builds the router's stock package list from OpenWrt's image profile, resolves what Podkop, its web page and LuCI
add, downloads exactly those, swaps in podkop-engine, then installs everything in a second container **with the
network switched off**, and writes the kit with its checksums.

**Check:** its last line, and the kit folder `.private/work/downloads/router-kit/apk-25.12.6/` (this is `<KIT_DIR>` on
the rest of this page).

**Expected:** `OK: <n> files, <size>; checksums in SHA256SUMS` (about 50 files); the two checksum lines printed
above are the same.

**If unexpected:**
- `podkop-*.apk and luci-app-podkop-*.apk must be in ...`: put Podkop's two files there.
- `Docker is not running`: start Docker.
- `does not match its SHA256SUMS`: download podkop-engine again.
- `sing-box older than 1.14` and `the offline install failed`: podkop-engine and its `SHA256SUMS` are not in
  `.private/work/downloads/router-kit/podkop-engine/`; put them there and run again.
- The image checksums differ: delete the image and download again. Never flash a file whose checksum differs.

### By hand

There is no safe by-hand way for a novice to resolve the package set; use the script. Without the kit you can
install Podkop from the internet on the router ([Podkop by hand](#podkop)), which needs working internet there.

Copy the whole `.private/work/downloads/router-kit/` folder to the computer you will set the router up with.

<a id="before"></a>
## Before you start

**Prepare:**

- The computer: quit every VPN app (a VPN tunnel swallows connections to the router). On macOS, either switch Wi-Fi
  off, or put Wi-Fi above the cable adapter (System Settings, Network, the "..." menu, Set Service Order) to keep the
  computer's own internet; if your home Wi-Fi uses the same address range as the router, Wi-Fi must be off.
- The password manager with two new entries: the router's root password, and the key for the router's Wi-Fi (8-63
  characters).
- The server's current [VLESS link](80-terms.md#t-vless-link) for port 443, `<VLESS_LINK>`, and the server's address
  `<SERVER_IP>` ([Server: save the links](10-server.md#links)). Never paste the link into a chat or a shared file.
- The network cable between the computer and the router's **LAN** socket (not the one marked WAN).
- A log folder, and a short name for the long router command:

On the computer:
```
mkdir -p <LOG_DIR>
r() { bash mac/run-on-router.sh --router <ROUTER_LAN> --log-dir <LOG_DIR> --script "$@"; }
```

`r router/state.sh` then copies that router script to the router's memory, runs it, and saves the whole session in
`<LOG_DIR>`. Arguments for the router script come after `--`. A secret (a Wi-Fi key) is asked hidden on the
computer with `--secret "<what to ask>"`, never on the router: the router's shell cannot hide typing.

<a id="flash"></a>
## Flash OpenWrt

The guided setup's step `flash` shows this as a card; here are the two ways in full.

**Not proven:** neither way below was walked on a unit with these exact steps. GL.iNet documents both pages for its own firmware files; that they take the official OpenWrt
image is reported by users. The image itself is built for this board and refuses others.

**Which way:** the unit shows GL.iNet's page at `192.168.8.1`: way A. It shows an OpenWrt page at `192.168.1.1`
(for example the seller installed OpenWrt): way B, always, so the system comes from your checked image.

<a id="flash-stock"></a>
### Way A: from the factory page

**Prepare:** the image from the kit, its checksum compared; the cable in LAN; the admin password from the arrival
check.

**Act:**
1. Browser: `http://192.168.8.1`, log in (or set the admin password if asked; it disappears with the factory
   software).
2. SYSTEM, Upgrade, tab Local Upgrade: choose the `...squashfs-sysupgrade.bin` file.
3. **Untick "Keep Settings".**
4. Confirm. **Do not touch the router's power for 5 minutes.**
5. Unplug the network cable at the computer, wait 5 seconds, plug it back.

**Check:** until the guided setup's step `lan` moves the router to `<ROUTER_LAN>`, it answers at `192.168.1.1`, so
define the short name `r` for that address first:

On the computer:
```
r() { bash mac/run-on-router.sh --router 192.168.1.1 --log-dir <LOG_DIR> --script "$@"; }
bash mac/router-reach.sh --router 192.168.1.1 --log-dir <LOG_DIR>
r router/state.sh
```

**Expected:** `REACHABLE`; the system line names OpenWrt 25.12.6 on GL.iNet GL-MT3000.

**If unexpected:** the page refuses the file: way B (nothing changed on the router). The other verdicts: the
[guided setup's](#guided-setup) step `flash` lists them.

<a id="recovery"></a>
### Way B: recovery mode

It cannot be broken by a bad image; you can always repeat it. Also the way back after a failed flash, and the way
back to GL.iNet's software.

**Prepare:** the router's power **off** (safe: nothing is being written). Cable from the computer into LAN,
nothing in WAN. The computer's VPN apps quit. Set the computer's cable adapter by hand: address `192.168.1.2`, mask
`255.255.255.0`, router `192.168.1.1`.

**Act:**
1. Hold the reset button with a pin; while holding it, plug in the power. The blue light flashes 6 times, then turns
   solid white: release. (Other production batches may show other colours; release when the pattern changes.)
2. Browser: `http://192.168.1.1` shows a plain upgrade page: choose the `...squashfs-sysupgrade.bin`, then "Update
   firmware".
3. Wait about 3 minutes. **Do not touch the router's power.**
4. Set the computer's adapter back to automatic (DHCP); unplug and replug the network cable at the computer.

**Check:** as in way A.

**Expected:** as in way A.

**If unexpected:** the page refuses the image: stop and ask someone who knows OpenWrt; do not try other files. Back to
GL.iNet's software later: GL.iNet's download page for the MT3000, the stable firmware in its "U-Boot" variant,
through this same page.

<a id="guided-setup"></a>
## Guided setup

`mac/router-guide.sh` walks you through the whole setup in 13 steps. Each step prints a card (prepare, act, check,
expected, if unexpected), waits for you, runs its check itself and reads the verdict. On a failed check you answer
`r` (check again), `h` (what to do), `s` (skip, noted) or `q` (quit). Progress is kept in
`<LOG_DIR>/router-guide.state`; `--from STEP` resumes. About 45 minutes for a fresh unit, most of it waiting.

**Not proven:** the guided setup as a whole on a real unit; it was tested with stand-ins. Every step it runs is the
procedure that was proven on a real unit by hand or by the single scripts, unless a step below says otherwise.

**Prepare:** everything in [Before you start](#before); the router flashed, or still on the factory software (step
`flash` tells you what to do).

**Act:**

On the computer:
```
bash mac/router-guide.sh --list --country <COUNTRY> --router <ROUTER_LAN>
bash mac/router-guide.sh --log-dir <LOG_DIR> --kit <KIT_DIR> --server-ip <SERVER_IP> --country <COUNTRY> --router <ROUTER_LAN>
```

The first prints every card and runs nothing (a printable checklist). `--country` is the two-letter code of the
country the router is in now: **always give it**, the built-in default may not be yours. The guided setup checks for
OpenWrt 25.12.6 and podkop-engine 1.14.6 exactly (the kit's versions).

**Check:** its last line, and the log `<LOG_DIR>/EVIDENCE-router-guide-<time>.txt` with one log per check beside it.

**Expected:** `ALL STEPS PASSED`, or `DONE WITH SKIPPED STEPS: backup` if you skip the backup to do it last (see
[backup](#backup)).

**If unexpected:** at the failed step press `h`; `q` and later `--from STEP` resumes there.

The steps, and what each must say:

| Step | You do | Must say | If not |
|---|---|---|---|
| `mac` | quit VPN apps; cable to LAN | `no VPN client` | quit the app it names |
| `flash` | [flash OpenWrt](#flash) (skip if already 25.12.6) | `REACHABLE`, OpenWrt 25.12.6 on GL-MT3000 | `NO ADDRESS`: cable in LAN, or set the adapter by hand to `192.168.1.2`; `NOT ANSWERING`: wait 1 minute; "host key changed": `ssh-keygen -R 192.168.1.1` |
| `ready` | nothing: wait | `Status: READY` (the settings storage is marked ready) | `NOT READY`: wait 2 minutes, check again; never the power |
| `password` | in a second terminal: `ssh root@192.168.1.1`, `passwd`, `exit` | `root password: set` | "Passwords do not match": `passwd` again |
| `lan` | type the root password, then `yes`; when told, replug the network cable at the computer | `REACHABLE` at `<ROUTER_LAN>` and `root password: set` there | no address: renew the address (macOS: Network, the adapter, Details, Renew DHCP Lease); back at `192.168.1.1` without a password: the settings were discarded, `--from ready` |
| `uplink` | a cable from a LAN socket of the home router into the router's **WAN** | `Status: ONLINE` | see [where the internet comes from](#uplink) |
| `wifi` | root password, then the new Wi-Fi key (hidden); then a phone joins | `APPLIED: 2 access points running`; region not `CN`; the phone holds 5 GHz two rooms away | fewer than 2: check again in a minute; old devices cannot join: WPA2 only, [Wi-Fi](#wifi) |
| `kit` | root password up to three times | `INSTALLED: sing-box version 1.14.6-pdk-r30, podkop, luci-app-podkop` | checksums `FAILED`: run the step again; sing-box 1.13: run again |
| `podkop` | the Podkop settings in the browser ([below](#podkop-settings)) | `ALL PASSED` (a failing FakeIP line is expected) | fix the settings it names, Save & Apply, `r` |
| `verify` | nothing; then a video on a phone on the router's Wi-Fi | `THROUGH THE SERVER` | `NOT THROUGH`: Fully Routed IPs must be the router's LAN range; `NO INTERNET`: [troubleshooting](50-troubleshoot.md#podkop-fails) |
| `resilience` | the guide reboots the router (never the power); you pull the **WAN cable** for a minute when told | `THROUGH THE SERVER` after each | wait a minute more, check again |
| `tools` | root password once | `INSTALLED`, then `SHOWN` with "Installed as /usr/bin/wan-mac: yes" | `REFUSED: the settings storage is not marked ready`: `--from ready` |
| `backup` | the [backup](#backup) archive into the password manager | you confirm | |

Notes on single steps:

- **ready:** after a flash, OpenWrt prepares its settings storage during its first start (about 2 minutes). Settings
  made before it is marked ready, or a start that ends uncleanly (a power cut), are thrown away at the next reboot:
  the password and the new address are gone, and ssh reports a new host key. `router/state.sh` reads the mark;
  `router/set-lan.sh`, `router/wifi.sh`, `router/join-wifi.sh`, `router/wan-mac.sh` and `router/mode-switch.sh`
  refuse to change anything until it is set.
- **lan:** fresh OpenWrt uses `192.168.1.x`, like many home routers. If the network it takes internet from uses the
  same range, it gets no internet with no visible reason. So the router moves to its own range **before** any
  internet cable. `router/set-lan.sh` checks the mark, changes the address, writes it to flash, and reboots after you
  type `yes`. By hand, on the travel router: `readlink /overlay/.fs_state` must print `2`, then
  `uci set network.lan.ipaddr='<ROUTER_LAN>/24'`, `uci commit network`, `sync`, `reboot`.
- **uplink:** decided by a real HTTPS connection by address, not by ping (providers often ignore ping).
- **wifi:** see [Wi-Fi](#wifi). The guided setup names the network `WORK`; rename it later with `--ssid`.
- **verify:** `mac/router-vpn-check.sh` checks, from the computer behind the router with no VPN app running, what
  websites see (two services on different networks) against `<SERVER_IP>`, which resolver answers the computer's
  lookups (it must not be the local provider's), and a download through the router.

<a id="second-runs"></a>
## Second runs must change nothing

Every changing router script can run again safely: what is already in place is left alone, and the network is not
reloaded. Proving that once on your unit shows the setup is in a known state.

**Not proven:** on a real unit; these second runs were tested in an OpenWrt container only.

**Prepare:** the guided setup passed; the `r` shortcut from [Before you start](#before) with `--router <ROUTER_LAN>`.

**Act and check,** one at a time:

On the computer:
```
r router/set-lan.sh -- --ip <ROUTER_LAN>
r router/wifi.sh --secret "Wi-Fi key" -- --apply --country <COUNTRY> --ssid <WIFI_NAME>
bash mac/router-kit-install.sh --router <ROUTER_LAN> --kit <KIT_DIR> --log-dir <LOG_DIR>
r router/wan-mac.sh -- --install
r router/podkop-check.sh
```
(For `wifi.sh` type the same key as before and give the network name in use: `WORK` unless you renamed it.)

**Expected:**

| Command | Must say |
|---|---|
| `set-lan.sh` | `ALREADY SET` (no reboot) |
| `wifi.sh --apply` | `Every value was already in place: nothing written, Wi-Fi not reloaded.`; a phone stays connected |
| `router-kit-install.sh` | `INSTALLED`; an open browser page stays logged in |
| `wan-mac.sh --install` | `INSTALLED` again (the installed copy is compared, not rewritten) |
| `podkop-check.sh` | `ALL PASSED` |

**If unexpected:** `REFUSED: unapplied changes`: a LuCI page was saved without "Save & Apply"; apply or revert it
there, then run again. Anything else: copy the `Status:` line and the log path, and do not improvise.

<a id="wifi"></a>
## Wi-Fi

The router's own Wi-Fi, on both radios: the country, fixed channels, one network name, WPA2/WPA3.

### By script

**Prepare:** the Wi-Fi key in the password manager (8-63 characters).

**Act:**

On the computer:
```
r router/wifi.sh -- --check
r router/wifi.sh --secret "Wi-Fi key" -- --apply --country <COUNTRY> --ssid <WIFI_NAME>
```

`--check` is read-only. `--apply` sets on every radio the country, 5 GHz channel 36 at 80 MHz, 2.4 GHz channel 1 at
20 MHz, and switches the radios on; on every access point the name (default `WORK`) and WPA2/WPA3 mixed security
with the key asked hidden; then reloads Wi-Fi (only if a value changed) and runs the check. Use the same command to
rename the network later; devices then join the new name once.

**Check:** its result; then a phone.

**Expected:** `APPLIED: 2 access points running`; the region in force is the country you gave; a phone sees
`<WIFI_NAME>`, joins, and holds 5 GHz two rooms away.

**If unexpected:**
- `APPLIED, BUT only 1 access point(s) running`: run `--check` again in a minute.
- The region stays `CN` after setting the country: keep this unit as the spare and do not rely on it.
- An old device sees the network but cannot join: it may not handle WPA3; set WPA2-PSK by hand (below).
- `REFUSED: storage not ready`: wait for READY ([guided setup](#guided-setup), step `ready`).

### By hand (browser)

**Prepare:** the Wi-Fi key in the password manager; the computer on the router's LAN cable.

**Act:** Network, Wireless; for each radio, Edit:
1. Advanced Settings, Country Code: `<COUNTRY>`.
2. 5 GHz: mode AX, channel 36, width 80 MHz. 2.4 GHz: mode AX, channel 1, 6 or 11, width 20 MHz.
3. Interface Configuration: ESSID `<WIFI_NAME>` (the same on both radios), network `lan`; Wireless Security
   WPA2-PSK/WPA3-SAE Mixed Mode, the key.
4. Save, Enable the radio, Save & Apply.

**Check:** on the travel router `iw reg get` and `iwinfo`.

**Expected:** `iw reg get` shows your country; `iwinfo` lists two access points with that name, each with a non-zero
transmit power.

**If unexpected:** as for the script above.

<a id="podkop"></a>
## Podkop

Podkop is the router add-on that sends traffic through the server. The guided setup's steps `kit` and `podkop` do
this; here are the parts by hand.

### Install by script (offline)

On the computer:
```
bash mac/router-kit-install.sh --router <ROUTER_LAN> --kit <KIT_DIR> --log-dir <LOG_DIR>
```

It copies the kit to the router's memory (`/tmp/kit`), checks every file's checksum and the free space, installs
without internet, and proves the sing-box version. Expected: `INSTALLED: sing-box version 1.14.6-pdk-r30, podkop,
luci-app-podkop`.

### Install by hand (offline)

**Prepare:** the kit `<KIT_DIR>`; the computer on the router's LAN cable.

**Act:** remove an earlier copy first (otherwise `scp -r` copies into a folder inside it), then copy and install:

On the computer:
```
ssh root@<ROUTER_LAN> rm -rf /tmp/kit
scp -O -r <KIT_DIR> root@<ROUTER_LAN>:/tmp/kit
```

On the travel router:
```
cd /tmp/kit && sha256sum -c SHA256SUMS | grep -v ': OK$'
apk add --allow-untrusted /tmp/kit/*.apk
sing-box version | head -n 1
```

**Check:** the output of the three lines on the router.

**Expected:** the checksum line prints nothing; about 50 packages install without downloading; `sing-box version
1.14.6-pdk-r30`. `--allow-untrusted` is needed because Podkop's own two files are not signed by OpenWrt. `/tmp` is
memory: the copy is gone at reboot, the installed packages stay.

**If unexpected:** `scp` "Connection closed": `bash mac/router-reach.sh --router <ROUTER_LAN> --log-dir <LOG_DIR>`;
`scp` complains about "sftp": type it with `-O`; a checksum `FAILED`: on the router `rm -rf /tmp/kit`, copy again;
`sing-box version` shows 1.13: OpenWrt's own sing-box got in, run `apk add --allow-untrusted
/tmp/kit/podkop-engine_*.apk`.

**Not proven:** installing from the internet with Podkop's install script; it also brings OpenWrt's sing-box 1.13,
which cannot connect, so podkop-engine has to be added from the kit anyway. Use the kit.

<a id="podkop-settings"></a>
### Podkop settings (browser)

**Prepare:** `<VLESS_LINK>`, the server's current link for port 443 (the "Vision" link), with `fp=` set as in
[Clients: fingerprint](20-clients.md#fingerprint) (`fp=firefox` for the router). Its `sni=` must be the server's
**current** [camouflage site](80-terms.md#t-camouflage-site); after a camouflage change, old links fail with
"certificate is valid for X, not Y" ([Operate: change the camouflage site](40-operate.md#camouflage)).

**Act:** `http://<ROUTER_LAN>` (reload the page), Services, Podkop:

| Setting | Value | Why |
|---|---|---|
| Connection Type | Proxy | a VLESS link is a proxy link |
| Configuration Type | Connection URL | one link |
| Link | `<VLESS_LINK>` | only the port-443 link; the XHTTP link needs another build |
| Fully Routed IPs | the router's LAN range, for example `10.77.0.0/24` | **all** traffic of every device on the router's Wi-Fi goes through the tunnel |
| Source Network Interface | `br-lan` (default) | the bridge the Wi-Fi belongs to |
| DNS Protocol Type, DNS Server, Bootstrap DNS Server | DoT, `1.1.1.1`, and as Bootstrap DNS Server a plain resolver that answers inside the restrictive network (for example the one your provider hands out) | the router's lookups encrypted, so the provider can neither read nor fake them |
| Community lists, domain lists | none | not needed when everything is routed |

**Not proven:** the provider's own resolver as the Bootstrap DNS Server; a public resolver that answers inside the
restrictive network was used.

Save & Apply.

**Check:**

On the computer:
```
r router/podkop-check.sh
bash mac/router-vpn-check.sh --server-ip <SERVER_IP> --label after-podkop --log-dir <LOG_DIR>
```

**Expected:** `ALL PASSED` (a failing FakeIP line is expected when everything is routed); `THROUGH THE SERVER`.

**If unexpected:**
- Sing-box lines failed: the link (copy the error, never the link) or the engine version.
- DNS lines failed: DNS Protocol Type UDP with the plain resolver.
- No Podkop under Services: reload the page; still missing: on the travel router `service rpcd restart`.
- Devices have no internet: Services, Podkop, Stop. Internet back means the link or the server is the problem:
  [troubleshooting](50-troubleshoot.md#podkop-fails). Then Start.

**Not proven:** "URLTest" with several links (automatic failover between servers) on podkop-engine.

<a id="uplink"></a>
## Where the internet comes from

**Proven: behind the home router.** A cable from a LAN socket of the [home router](80-terms.md#t-home-router) into
the travel router's **WAN** socket. Nothing to ask of the provider.

**The provider's line itself** may not work: many providers let through only the device registered on the line
(often by its MAC address). The travel router then gets an address and name lookups, but nothing connects. This is
[the provider's line tied to one device](80-terms.md#t-providers-line-tied-to-one-device). Choices:

1. Chain behind the home router (recommended; above). Compare both ways with [Speed](40-operate.md#speed) if in doubt.
2. Borrow the home router's WAN MAC address with [`wan-mac`](#mac-address): the provider's cable into the travel
   router's WAN, then `--set` the home router's WAN MAC address. Proven: online and at full speed. Only one device
   with that MAC address may be on the line: the home router stays unplugged from it meanwhile. `--restore` after.
3. Ask the provider to register the travel router's own WAN MAC address (`wan-mac --show` prints it).
   **Not proven:** not tried.

**Check, by script:**

On the computer:
```
r router/uplink.sh
```

**Expected:** `Status: ONLINE`.

**If unexpected:**

| Verdict | Meaning | Do |
|---|---|---|
| `NO WAN ADDRESS` | the WAN side got no address | cable in the socket marked WAN, lights at both ends; another socket of the home router; a line that needs a login (PPPoE): ask the provider |
| `NO INTERNET` | an address, but nothing beyond the gateway answers | check the home network itself with a phone; on the provider's line: tied to one device (above) |
| `NO NAMES` | addresses answer, names do not | wait a minute |

**By hand,** on the travel router: `ifstatus wan | grep '"address"'` shows an address;
`wget -q -O /dev/null --no-check-certificate https://8.8.8.8 && echo CONNECTS`. Ping failing alone means nothing.

<a id="repeater"></a>
## Repeater: internet from another Wi-Fi

In a hotel or a flat without a cable, the router takes its internet from that place's Wi-Fi and keeps serving its own
Wi-Fi through the server. One radio does both jobs: the router's Wi-Fi on that band moves to the other network's
channel (it drops for a few seconds while it switches).

### By script

**Prepare:** the computer on the router's Wi-Fi or its LAN cable; `<HOME_WIFI_NAME>`, the name of the Wi-Fi you take internet from (the
place's network), and its password. Keep the routers 1-2 m apart or more: a signal that is too strong (around -25 dBm)
breaks the link too.

**Act:**

On the computer:
```
r router/join-wifi.sh -- --scan
r router/join-wifi.sh --secret "Password of the network" -- --join --ssid "<HOME_WIFI_NAME>"
r router/join-wifi.sh -- --status
```

`--join` removes every earlier client entry first (also ones made in the web page), joins on the band where the
network is strongest (or `--band 2g|5g`), puts it in the firewall's wan zone, waits up to 40 seconds and checks the
internet. For an open network leave out `--secret`.

**Check:** `--status`, then `r router/uplink.sh`.

**Expected:** `JOINED AND ONLINE`; `--status`: one client entry, a link rate in the tens or hundreds of Mbit/s,
`ONLINE through the Wi-Fi uplink`; `uplink.sh`: `ONLINE`.

**If unexpected:**
- `NOT FOUND`: names are exact (capitals, spaces); `--scan` again; move closer.
- `JOINED, NOT ONLINE`: wrong password, a weak or too strong signal, or a login page.
- `... but 2 client entries` or `NOT ONLINE: 2 client entries`: `r router/join-wifi.sh -- --repair` keeps one. One
  radio can follow only one network's channel, so two client entries break both.
- A login page (hotel): Services, Podkop, Stop (or the [MODE switch](#mode-switch)); on a device on the router's
  Wi-Fi open any plain `http://` address; accept the page; then Podkop Start.
- `REFUSED: "<name>" uses WEP` or `REFUSED: "<name>" is an enterprise network`: not supported; use another network.

Back to the cable only: `r router/join-wifi.sh -- --forget` (`FORGOTTEN`; again: `UNCHANGED: no Wi-Fi uplink`).

### By hand (browser, any device on the router)

**Prepare and expected** as for the script above.

**Act:**
1. Network, Wireless. If a line in Client mode is already there, Remove it first (one client entry only).
2. On the radio of the band you want (2.4 GHz reaches further), Scan; next to the network, Join Network.
3. Leave "Replace wireless configuration" unticked; name `wwan`; the password; firewall zone `wan`; Submit, Save,
   Save & Apply.

**Check:** Network, Interfaces: WWAN shows an IPv4 address; a "what is my IP" page on a device on the router shows the
server's address.

**If unexpected:** as for the script above.

Back to the cable: Remove the `wwan` row in Network, Wireless; Delete WWAN in Network, Interfaces; Save & Apply.

<a id="mac-address"></a>
## MAC address tools (`wan-mac`)

Shows, sets or restores the MAC address the router shows on its WAN socket. Used to prove (and work around) a
[line tied to one device](#uplink). The guided setup's step `tools` installs it on the router as the command
`wan-mac`, kept through settings backups and firmware upgrades, so it works without the computer.

**Prepare:** the address to borrow (the home router's WAN MAC address, from its status page), for example
`02:00:00:00:00:01` in this page's examples.

**Act, by script:**

On the computer:
```
r router/wan-mac.sh -- --show
r router/wan-mac.sh -- --set 02:00:00:00:00:01
r router/wan-mac.sh -- --restore
```

**Act, by hand** (after the `tools` step), on the travel router:
```
wan-mac --show
wan-mac --set 02:00:00:00:00:01
wan-mac --restore
```

Before the first `--set` the setting in force is saved in `/etc/wan-mac.backup`; a further `--set` keeps that
backup, so `--restore` always goes back to the state before borrowing. `--set` and `--restore` reload the network:
a connection through the router may drop for a few seconds.

**Check:** wait 30 seconds, then `r router/uplink.sh`.

**Expected:** `SET: the WAN shows ...`, then `ONLINE`; `RESTORED`, and again `UNCHANGED`.

**If unexpected:** `REFUSED: the settings storage is not marked ready`: wait for READY. Two devices with one MAC address on the same line
clash: unplug the other one. **Not proven:** `wan-mac --set` typed on the router without an address (it asks until
valid).

<a id="mode-switch"></a>
## MODE switch as a VPN pause (optional)

The small switch on the side of the GL-MT3000 can pause the VPN: in one position Podkop runs (everything through the
server); in the other Podkop is stopped and does not start at boot (traffic goes direct). Useful for a hotel login
page, and for telling a VPN problem from a line problem.

**Not proven:** on a real unit. It was tested in an OpenWrt container only, and which physical side reports
"pressed" is not in OpenWrt's source: you learn it first.

**Prepare:** the guided setup passed.

**Act:**

On the computer:
```
r router/mode-switch.sh -- --install
```
Expected `INSTALLED (learning)`. Move the switch to the side you want for "VPN on", then:

On the computer:
```
r router/mode-switch.sh -- --show
```
It prints `Last position reported: pressed` (or `released`). Write down which side gave which word, then:

On the computer:
```
r router/mode-switch.sh -- --install --vpn-on pressed
```
(or `released`). Expected `INSTALLED: VPN on at position ...`. It takes effect at the next flip.

**Check:** flip to the other side, wait 10 seconds:

On the computer:
```
bash mac/router-vpn-check.sh --server-ip <SERVER_IP> --label pause --log-dir <LOG_DIR>
r router/podkop-check.sh
```
Flip back, wait 20 seconds, the same check with `--label resume`.

**Expected:** paused: `NOT THROUGH` (your own address) and the line `NOTE: the VPN is paused by the MODE switch`;
back: `THROUGH THE SERVER`. A reboot in the paused position (`ssh root@<ROUTER_LAN> reboot`, never the power) stays
paused.

**If unexpected:** the switch was moved while the router was off: flip it once. Not wanted: `r router/mode-switch.sh
-- --remove` (`REMOVED`; a pause is undone first).

**By hand:** Services, Podkop, Stop and Start do the same pause from the browser (it does not survive a reboot).

<a id="cleanup"></a>
## Snapshot and cleanup

After the setup, remove what it left: the kit copy and script copies in memory, the package cache, and shell
histories (they can hold passwords typed in the by-hand path).

**Not proven:** on a real unit; both scripts were tested in an OpenWrt container only.

**Prepare:** the guided setup passed.

**Act:**

On the computer:
```
r router/snapshot.sh
r router/cleanup.sh
r router/cleanup.sh -- --apply
r router/cleanup.sh
r router/snapshot.sh
```

`snapshot.sh` is read-only: storage, memory, packages, anomalies with their thresholds, what could be cleaned.
`cleanup.sh` lists by default and removes only with `--apply`. It never touches settings, installed packages or
`wan-mac`.

**Check:** the `Status:` lines.

**Expected:** `SNAPSHOT: no anomaly`; `LISTED: <n> item(s) would be removed`; `CLEANED: <n> item(s) removed`;
then `LISTED: 0`; the last snapshot shows what was freed.

**If unexpected:** an anomaly: read its line and threshold; nothing was changed. `router/perf.sh` (read-only) shows
what limits speed; measuring speed: [Operate: speed](40-operate.md#speed).

**By hand,** on the travel router: `rm -rf /tmp/kit`; a reboot (the command, never the power) clears `/tmp`.

<a id="backup"></a>
## Backup and the spare unit

The backup archive holds the VLESS link and the Wi-Fi key: store it **in the password manager only**, never in the
repository, a cloud folder or a chat. Make it last, so it holds everything (Wi-Fi, Podkop, `wan-mac`, the MODE
switch).

**Prepare:** the password manager open.

**Act:** browser `http://<ROUTER_LAN>`, System, Backup / Flash Firmware, Generate archive. Attach the file to the
router's entry in the password manager, then delete the downloaded copy.

**Check:** the entry holds the file. Leave a phone on the router's Wi-Fi overnight.

**Expected:** the archive stored; in the morning the phone still works.

**If unexpected:** the phone lost the connection overnight: run the checks of step `verify` again
(`bash mac/router-guide.sh --log-dir <LOG_DIR> --server-ip <SERVER_IP> --router <ROUTER_LAN> --country <COUNTRY> --from verify`).

The spare unit, later: [flash](#flash), then the guided setup's steps `ready` and `password` on it, then System,
Backup / Flash Firmware, Restore backup with this archive, then install Podkop ([`kit`](#podkop)) and run the
checks of step `verify`. Do this only once you are sure to keep the spare.

**Not proven:** restoring the archive on a spare unit; not tested.

There is no script for the backup; the browser is the only way.
