# Client apps and the probe machine

For anyone who has a working [VPN server](10-server.md#links) and its links: at the end your computer sends its traffic and
its name lookups through the server, you know how to prove that, and a probe machine inside the
[restrictive network](80-terms.md#t-restrictive-network) tests the server from there.

Each client needs the server's two [VLESS links](80-terms.md#t-vless-link) (`<VLESS_LINK>`): the
[Vision](80-terms.md#t-vision) link on port 443 and the [XHTTP](80-terms.md#t-xhttp) link on port 8443
([Server: links](10-server.md#links)). A link is a key to your server: keep it in a password manager, paste it only
into a client, never into a chat, a document or a file you share.

A client "connected" means only that its local program started. It does not mean the server answers, nor that your
apps use it. Every procedure below ends with a check of what websites actually see.

<a id="client-choice"></a>
## Which client

| Client | Runs on | Links it can use | Status |
|---|---|---|---|
| v2rayN (Xray inside) | the computer, macOS | Vision and XHTTP | proven with v2rayN 7.25.6 on macOS |
| sing-box in a terminal | the computer, macOS | Vision only (upstream sing-box has no XHTTP) | config proven in a container; **Not proven:** the whole-computer config was not run on a real computer |
| the test packages (portable Xray as a local proxy) | the probe machine, Windows | Vision and XHTTP | proven |
| phone apps | phones | depends on the app | **Not proven:** no phone app was tested |

Two facts decide whether a client can reach the server at all:

- The server runs a current Xray, which refuses a connection greeting without the newer key exchange. sing-box
  before 1.14.5 cannot pass it; Xray clients and sing-box 1.14.5 or newer can. A client that worked before can stop
  after a server update without any error on the server: test the exact client against the exact server.
- XHTTP links need an Xray-based client. Upstream sing-box has no XHTTP.

<a id="v2rayn"></a>
## Client on the computer: v2rayN

v2rayN runs Xray, the same engine as the server, so both links and every [fingerprint](80-terms.md#t-fingerprint)
work. It installs from its GitHub releases page, not from an app store.

<a id="v2rayn-install"></a>
### Install v2rayN

**Prepare**
- macOS 13.6 or newer. The computer you own: never install a VPN client on a computer managed by an organisation (see
  [Corporate VPN clients](#corporate)).
- From the releases page `https://github.com/2dust/v2rayN/releases`, download `v2rayN-macos-arm64.dmg` (Apple
  silicon) or `v2rayN-macos-64.dmg` (Intel), and note the SHA-256 digest shown next to the file.

**Act**

By script: there is none; install by hand.

By hand:

On the computer:
```
shasum -a 256 ~/Downloads/v2rayN-macos-arm64.dmg
```

Compare the printed digest with the one on the releases page. If they match, open the `.dmg`, drag **v2rayN** into
**Applications** and close the window. The app is not signed, so macOS would call it "damaged"; remove the download
mark from this checked copy only:

On the computer:
```
xattr -cr /Applications/v2rayN.app
```

Start v2rayN from Applications. If macOS still blocks it: System Settings → Privacy & Security → **Open Anyway**.

**Check** The v2rayN window is open and its icon is in the menu bar.

**Expected** The digest matched before you opened the file; the window opens without a warning.

**If unexpected**
- Digest differs: delete the file and download it again. Never open a file whose digest does not match.
- "v2rayN is damaged and can't be opened": run the `xattr` command above again.

<a id="v2rayn-add"></a>
### Add the server and connect

**Prepare**
- v2rayN installed ([above](#v2rayn-install)).
- No other VPN client running: two clients on one computer fight over routes, DNS and the system proxy
  (see [Clean up after a client](#cleanup)).
- The Vision link in the clipboard, copied from the password manager.

**Act**

By script: there is none; v2rayN is set up by hand.

By hand:
1. Menu **Servers → Import bulk URL from clipboard** (or Cmd+V in the server list). Then copy the XHTTP link and import
   it the same way. Two entries now, ports 443 and 8443.
2. Settings → **Option settings**: every [core](80-terms.md#t-core) choice is **Xray** by default. Leave it.
3. Double-click the Vision entry: **Fingerprint** shows what the link says (`chrome` from
   `server/setup-server.sh`). Leave it for now ([Fingerprint](#fingerprint)).
4. Select the Vision entry and make it active (Enter, or right-click → Set as active server).
5. Turn on **Enable Tun** at the bottom of the window. It asks for the administrator password, because it creates a
   network interface. Why Tun and not only the system proxy: [TUN or system proxy](#tun-vs-proxy).
6. Routing menu next to it: **V4-Global** (everything through the server).
7. Set the computer's DNS as in [DNS](#dns).
8. Wait 10 seconds: the core restarts after every switch.

**Check** [What websites see](#check-address).

**Expected** Websites see `<SERVER_IP>`, and the resolver they see is not your provider's.

**If unexpected**
- Websites see your own address: Tun is off and no system proxy is set. Turn Tun on, wait 10 seconds, check again.
- Nothing loads: right-click the entry → **Test real delay**. A time in milliseconds means the server answers; `-1` or
  a timeout means the server or the path to it fails: run the [link diagnosis](#diagnose-links).
- The delay test answers but websites do not load: try another [fingerprint](#fingerprint).
- One server fails on every port while another works: the server may not reach its camouflage site
  ([Troubleshooting: every client fails on one server](50-troubleshoot.md#one-server-fails)).

The XHTTP entry is the backup when Vision is slow or blocked: make it active and repeat the check.

**Not proven:** the routing presets other than V4-Global; they route by lists that were not made for your network.

<a id="tun-vs-proxy"></a>
## TUN or system proxy

A client can take traffic in two ways:

- **[System proxy](80-terms.md#t-system-proxy)**: the client opens a local proxy (v2rayN: `127.0.0.1:10808`) and sets it
  in the operating system. Browsers and apps that honour the proxy setting use it; terminal tools and apps that
  ignore it go direct. No administrator password needed.
- **[TUN](80-terms.md#t-tun)**: the client creates a network interface and routes all traffic into it. Every app goes
  through the server. It needs the administrator password.

Use **Tun on**. With Tun off and no system proxy set, the client still works (its local proxy reaches the server) but
nothing sends the browser to it, so websites see your own address. If you choose the system proxy instead, set it
after every server switch: **System proxy → Set system proxy** (not "Do not change", which keeps whatever the system
had, often no proxy).

To test a terminal tool through the local proxy while Tun is off:

On the computer:
```
curl -x socks5h://127.0.0.1:10808 https://api.ipify.org; echo
```

The probe machine is the one place where TUN is never used: [Probe machine](#probe).

<a id="dns"></a>
## DNS: keep the name lookups inside the tunnel

Before a browser opens a site it asks a [resolver](80-terms.md#t-resolver) for the site's address. A VPN can carry every
connection and still leave these questions outside the tunnel: a [DNS leak](80-terms.md#t-dns-leak). Then the local
network and the provider see every name you look up, and they can answer a blocked name with a false address, so the
site fails while the VPN is up. "The website sees the server's address" proves nothing about DNS: check it separately.

Why it leaks with TUN on macOS: with the DNS setting **Empty**, the computer uses the resolver the network hands out,
usually the home router. The router is on the local network, and macOS always reaches local addresses straight over
Wi-Fi, never through a TUN. A resolver outside the local network makes the lookups enter the TUN, and the client
answers them through the server.

<a id="dns-set"></a>
### Set a resolver outside the local network

**Prepare** Tun on and a server active in v2rayN ([above](#v2rayn-add)).

**Act**

By script: there is none; the field check measures it ([Check what websites see](#check-address)).

By hand:

On the computer:
```
networksetup -setdnsservers Wi-Fi 1.1.1.1
```

On a cable adapter the setting is per network service: `networksetup -listallnetworkservices` shows its name, then
`networksetup -setdnsservers "<name>" 1.1.1.1`.

**Check**

On the computer:
```
dig +short TXT o-o.myaddr.l.google.com
```

It prints the resolver that the outside world sees. Run it once with the VPN off (that is your provider's) and once
with the VPN on.

**Expected** With the VPN on, a different resolver than with the VPN off.

**If unexpected** Still the provider's resolver: check that the setting took (`networksetup -getdnsservers Wi-Fi`),
that Tun is on, and run the [field check](40-operate.md#field-check), which measures the route to each resolver in use.

Set it back to the network's own resolver for a while:

On the computer:
```
networksetup -setdnsservers Wi-Fi Empty
```

Do that for a login page (hotel, café, airport Wi-Fi often needs the network's own DNS), then set `1.1.1.1` again.
Local names (a router page by name, `.lan` names) need the local router; typing the address works with either
setting. With the VPN off, `1.1.1.1` still works but unencrypted, and answers on the way can be falsified: keep the VPN
on in the restrictive network. Keeping **Empty** all the time brings the leak back whenever a client runs.

On the [travel router](30-router.md#overview)'s Wi-Fi the computer needs no client of its own: quit v2rayN there.
**Not proven:** that the computer's lookups to `1.1.1.1` leave through the router's tunnel; the router page's DNS
check answers it.

**Not proven:** v2rayN's own DNS settings (Settings → DNS settings). Suggested: Remote DNS `https://1.1.1.1/dns-query`
(an address needs no lookup first); Domestic DNS and Bootstrap DNS `1.1.1.1` (the 7.25.6 default is a resolver meant
for another region). Leave Block SVCB and HTTPS on and FakeIP off. None of these changes the leak above; only the
system setting does.

<a id="fingerprint"></a>
## Fingerprint

The fingerprint makes the client's first message look like a given browser's. The server accepts `chrome`, `firefox`
and `safari` from Xray clients, and `chrome`, `firefox`, `safari`, `random` and `randomized` from sing-box 1.14.6
(podkop-engine, proven in containers). Measured from one network only: `firefox` and `randomized` worked, while
`360`, `qq` and `random` failed with "TLS handshake failed".

**The rule, for every client and the travel router:** keep the value the link carries (`chrome`, as
`server/setup-server.sh` writes it) on a client app; the travel router setup on this guide uses `firefox`, the value it
was proven with. When a link fails on one network and works on another, change the fingerprint to `firefox`
(double-click the entry in v2rayN), then `safari`. **Not proven:** that a network blocks one fingerprint in
particular; it is a report, not a measurement here.
Change one setting at a time, and check the server side at the same moment
([Troubleshooting: handshakes hang](50-troubleshoot.md#handshake-hangs)): a server that cannot reach its camouflage
site makes every client setting look broken.

<a id="check-address"></a>
## Check what websites see

With the client connected (Tun on, 10 seconds after the last switch), run the client check of
[Operate: field check, steps 3 to 5](40-operate.md#field-clients): once per network the baseline with every VPN
client quit, then `bash mac/field-client-check.sh --label <SERVER_NAME>-443` (`--quick` after a server switch, about
15 seconds). Only `VPN OK` means the VPN carries the traffic; each other verdict and its fix are listed there. By
hand: `curl -s https://api.ipify.org; echo` must print `<SERVER_IP>`, and the [DNS check](#dns-set) must show a
resolver that is not your provider's.

<a id="diagnose-links"></a>
## Diagnose every link from this network (no VPN app)

With every VPN client quit ([Clean up](#cleanup)), `mac/diagnose-links.sh` tests each link from a private file of
links (`<LINKS_FILE>`, for example `~/vpn-field/links.txt`, deleted after the test) with its own copies of the client
programs: whether the port is reachable, whether a plain TLS visit is passed on to the camouflage site, and a tunnel
per client and fingerprint. The procedure and how to read it:
[Operate: field check, step 2](40-operate.md#field-links). By hand: in v2rayN, **Test real delay** on each entry; it
tells only whether the server answers, not why not.

<a id="singbox"></a>
## Client on the computer: sing-box in a terminal (optional)

`mac/vless-to-singbox.sh` turns links into a sing-box config. Its default (`--mode tun`) is the whole-computer
config: a TUN for IPv4 and IPv6, every DNS question caught and sent over DNS over TLS through the tunnel, local
addresses direct, and a local proxy on `127.0.0.1` only. `--mode proxy` makes a local proxy only (no TUN, no
administrator password); apps that ignore the proxy go direct.

**Prepare**
- Docker running (the script converts links in a container).
- `<ENGINE_APK>`: the podkop-engine `.apk` from the [router kit](30-router.md#kit) (in `<KIT_DIR>`).
- `<UPSTREAM_TGZ>`, for the TUN config only: the upstream sing-box release archive for linux-arm64-musl
  (`sing-box-<version>-linux-arm64-musl.tar.gz`) from the sing-box GitHub releases page; the script checks the config
  with it. **Not proven:** a checksum for this archive; the repository records none.
- sing-box 1.14.5 or newer on the computer (`sing-box version`).
- The links in a private file `<LINKS_FILE>`, one per line, deleted after use.

**Act**

By script:

On the computer:
```
bash mac/vless-to-singbox.sh --sing-box <ENGINE_APK> --upstream <UPSTREAM_TGZ> - < <LINKS_FILE> > ~/vpn-field/singbox.json
chmod 600 ~/vpn-field/singbox.json
```

The config holds the server's keys: keep it private, never in git or a chat. In tun mode XHTTP links are left out
with a note. To test every link of the config separately (in a container):

On the computer:
```
bash mac/test-singbox-config.sh ~/vpn-field/singbox.json --sing-box <ENGINE_APK> --log-dir <LOG_DIR>
```

Then quit v2rayN, run [Clean up](#cleanup) until it says `CLEAN`, set the DNS as in [DNS](#dns-set), and start:

On the computer:
```
sudo sing-box run -c ~/vpn-field/singbox.json
```

It keeps printing lines while it runs; Ctrl+C stops it.

By hand: there is no safe by-hand way to write this config; use the script.

**Check** In a second terminal: [Check what websites see](#check-address) with `--label singbox-<SERVER_NAME>-443`.

**Expected** `VPN OK`.

**If unexpected**
- `context deadline exceeded` on every line: the server does not complete handshakes; check the server side
  ([Troubleshooting: every client fails on one server](50-troubleshoot.md#one-server-fails)).
- Everything times out right after v2rayN ran: a TUN left by v2rayN blocks sing-box's own connection; quit all
  clients and run [Clean up](#cleanup).

**Not proven:** the TUN config from `--mode tun` on a real computer; it is proven in a container (a lookup to a
resolver that does not exist is answered, and the server sees the DNS-over-TLS connection).

<a id="phone"></a>
## Phone apps

**Not proven:** no phone app was tested with these servers.

What is known applies to any client: it must import `vless://` links with Reality; for Vision it must run Xray or
sing-box 1.14.5 or newer; for XHTTP it must run Xray. Check a phone the same way as a computer: with the app connected,
open `https://api.ipify.org` in the phone's browser; it must show `<SERVER_IP>`. Each phone uses the same links as
your other devices; there is no per-person client ID yet
([Operate: a tester's own client ID](40-operate.md#tester-id)). A link given to someone else's phone counts as leaked
once you are done: [rotate the keys](40-operate.md#rotate-keys).

<a id="corporate"></a>
## Corporate VPN clients alongside

A work computer often runs its organisation's VPN client and is managed by that organisation.

- Get the approval of the organisation that runs the corporate VPN before you work from inside the restrictive network. Never set anything up to hide
  where you work from.
- Change nothing on a managed computer: install no personal VPN client there, and never disable the
  corporate client, its network extension or its enforcement. Stopping such a client can cut all network access.
  Disconnect it only from its own menu.
- While a corporate VPN is connected, traffic to your server can go through the corporate tunnel, so your server
  sees the organisation's address. Before any server work from that computer, check the route:

  On the computer:
  ```
  route -n get <SERVER_IP>
  ```

  The `interface:` line must be the Wi-Fi or cable adapter (for example `en0`), not a tunnel (`utun...`). The
  repository's `mac/check-server.sh` checks this route too ([Operate: server health](40-operate.md#health)).
- Downloads from GitHub can fail while a corporate VPN is connected; download with it disconnected, or on another
  computer, and verify the checksum.
- Better: manage your servers from a computer you own.

**Not proven:** that a corporate VPN works through the [travel router](30-router.md#overview) or inside the restrictive network;
corporate VPN protocols may be blocked there. Test it with the organisation's approval before you depend on it.

<a id="probe"></a>
## The probe machine inside the restrictive network

The [probe machine](80-terms.md#t-probe-machine) is a Windows computer inside the restrictive network that you reach
by Remote Desktop, without administrator rights. It answers the one question no test from outside can: does the
server get through from there, over hours, including the evening?

Rules for it:
- **Never a full-tunnel VPN** on it (no TUN, no system-wide VPN): it would carry the Remote Desktop session into the
  tunnel and cut it. Only a local [SOCKS proxy](80-terms.md#t-socks) on `127.0.0.1`, used by the test scripts alone.
- Nothing to install, nothing to download there: the package carries a pinned, checksum-verified Xray.
- Sessions are short: the package is built so that any window can be closed and started again without harm.
- Leave Remote Desktop with the window's X button. Never sign out: signing out ends the monitor.

<a id="probe-reach"></a>
### Reach the probe machine and copy files to it

- **Prepare:** a Remote Desktop app on the computer (on macOS: Windows App), and the address and account the
  machine's owner gives you.
- **Act:** connect with that address and account. To copy a zip there, first try: copy it on the computer, then paste
  it onto the Windows desktop inside the Remote Desktop window. If pasting files does not work: edit the connection in
  the Remote Desktop app, add a folder of the computer that holds the zip under **Folders**, reconnect, and copy the
  zip from File Explorer → This PC → the redirected folder to the desktop. Copy evidence files back the same way.
- **Check:** the zip is on the Windows desktop.
- **Expected:** it opens with **Extract All** after the Unblock step of [Run the tests](#probe-run).
- **If unexpected:** neither way works: send it by email or a cloud folder to yourself and download it there.

**Not proven:** which of these ways works on your probe machine; it depends on what its owner allows.

<a id="probe-gate"></a>
### Check the probe machine (the gate of the first stage)

The gate ([Map: stage 1](00-map.md#stage-prepare)) asks four things: the tools run without admin rights, the
session stays up for hours, the line is an ordinary local provider, and the filter is visible on it.

- **Prepare:** a session as [above](#probe-reach). On the computer, build the quick-check package:

  On the computer:
  ```
  bash tools/build-ru-probe.sh phase0-EXECUTED
  ```
  It writes a zip into `dist/`; copy it to the probe machine. Ignore the README in the zip; this section replaces it.
- **Act:** unblock and extract the zip as in [Run the tests](#probe-run), steps 1 and 2, then double-click
  `1-RUN-QUICK-CHECK.cmd` (2 to 4 minutes, read-only; the `evidence` folder opens at the end). Then keep the session
  open for 2 hours, leaving Remote Desktop with the X button, and reconnect.
- **Check:** the `Quick verdict` section and the `Network:` line of the newest `EVIDENCE-phase0-quick-....txt`.
- **Expected:** `Tools can run here: YES`; the `Network:` line names an ordinary provider, without
  `looks like a data center or cloud`; the filtering line counts at least 2 of 4 blocked sites failing and at least
  1 control working; after 2 hours the session and its windows are still there.
- **If unexpected:** `CHECK section 1`: the tools are blocked on this machine; the section says which. A data center
  network or no failing blocked site: this machine does not show the filter; find another probe
  ([Map: stage 1](00-map.md#stage-prepare)).

**Not proven:** this package on a network other than the one it was written for: its blocked sites, its egress line
and its cloud checks are fixed in the script; read the lines named above and ignore the others. Edit a copy as in
[Build a test package](#probe-package) for your network. The 2-hour session was not tested with a script.

<a id="probe-package"></a>
### Build a test package

A package is a folder under `windows/` with the scripts that run on the probe machine. The tunnel test and the monitor
are in `windows/phase2b2c-EXECUTED/`:

| File | What it does |
|---|---|
| `1-RUN-TUNNEL-TEST.cmd` → `phase2b-tunnel.ps1` | For each link and several fingerprints: Xray as a local proxy on `127.0.0.1`; the exit address; a series of 6 requests to a blocked site, 10 seconds apart (catches delayed blocking); a 20 MB download (catches a transfer that freezes after the first few kilobytes, and measures speed); the sites in `services.txt`. About 15 minutes. |
| `2-START-MONITOR.cmd` → `phase2c-monitor.ps1` | Every 2.5 minutes, per link: a small test page, one blocked site and a 1 MB download through the tunnel, and one site without the tunnel as a control for the line itself. One short line per cycle; keeps the computer awake; rewrites its evidence file after every cycle; re-reads `links.txt` every cycle. |
| `3-STOP-MONITOR.cmd` | Stops the monitor (or Ctrl+C in its window). Only one monitor runs at a time. |
| `services.txt` | Sites to test, `GROUP URL` per line: `X` controls, `A` blocked on this network (must open through the tunnel), `C` foreign services that refuse local addresses, `B` local services (information only). |
| `links.txt` | Where the links are pasted on the probe machine. |

**Prepare**
- The package's site lists fit a different network than yours. Copy the folder to a new one and edit the copy; keep
  the original as it is:

  On the computer:
  ```
  cp -R windows/phase2b2c-EXECUTED windows/probe-READY-NOT-RUN
  ```

  In the copy, delete `RESULTS/`, `STATUS.md` and `EXECUTION-RECORD.md`, edit `services.txt` for your network, and
  change two addresses written in the scripts: the blocked site of the series in `phase2b-tunnel.ps1` (the line with
  `Invoke-ViaProxy $port 'https://...' 20`) and the control site `$DirectUrl` in `phase2c-monitor.ps1`. Pick as
  control a site of your own network that is always up, and leave out sites with failures of their own (for example a
  certificate authority that Windows does not trust). Raise `$ScriptVersion` in each script you change.
- PowerShell on the computer to check the edited scripts parse (`pwsh`).

**Act**

By script:

On the computer:
```
bash tools/build-ru-probe.sh probe-READY-NOT-RUN
```

It copies the run files (not `STATUS.md`, `EXECUTION-RECORD.md`, `RESULTS/`), adds `bin/xray.exe` from the pinned
Xray release after checking its SHA-256, and writes a zip into `dist/`. The Xray zip comes from `XRAY_ZIP=<path>` if
given, else from a local cache, else from GitHub (then cached).

By hand: there is none that a novice can do safely; the script pins and verifies the Xray binary.

**Check** The script ends without an error and names the zip in `dist/`.

**Expected** One zip with a folder holding the `.cmd` files, the scripts, `services.txt`, `links.txt` and
`bin/xray.exe`. Zips and binaries never go into git.

**If unexpected**
- Checksum mismatch: delete the downloaded Xray zip and build again; never change the pinned digest to make it pass.
- GitHub unreachable: download `Xray-windows-64.zip` elsewhere and pass it with `XRAY_ZIP=<path>`.

**Not proven:** a copy with edited site lists; the original package is proven. Parse the edited scripts with `pwsh`
before you send the zip.

<a id="probe-run"></a>
### Run the tests on the probe machine

**Prepare**
- The zip copied to the probe machine over Remote Desktop.
- The links in your password manager.

**Act**

By script (on the probe machine, no administrator rights):
1. Right-click the zip → Properties → tick **Unblock** if shown → OK. Then right-click → **Extract All**.
2. Check that `bin\xray.exe` exists in the extracted folder: antivirus sometimes deletes it.
3. Open `links.txt` in Notepad, paste the `vless://` lines at the end, save.
4. Double-click `1-RUN-TUNNEL-TEST.cmd`. Wait for "Finished" (about 15 minutes). The evidence folder opens.
5. Late in the afternoon, double-click `2-START-MONITOR.cmd`. Keep it running at least 3 hours, including the evening.
   Leave Remote Desktop with the X button.
6. Stop it with `3-STOP-MONITOR.cmd`. If the window was closed or the computer restarted, start
   `2-START-MONITOR.cmd` again: a new evidence file, no harm.
7. Copy every file of the `evidence` folder back (no keys inside: secrets are masked). Then delete the `vless://`
   lines from `links.txt`.

On the probe machine (the same as step 4, from a normal PowerShell window in the extracted folder):
```
powershell -NoProfile -ExecutionPolicy Bypass -File .\phase2b-tunnel.ps1
```

By hand: there is no safe by-hand way on a computer without administrator rights; the package is the way.

**Check** The last lines of the tunnel test's evidence file, and the `VERDICT` line per link in the monitor's.

**Expected (acceptance criteria)**
- Tunnel test, per link and fingerprint (a "variant"): `PASS` when the exit address is the server's, at least 5 of
  the 6 series requests succeed, the 20 MB download completes, and at least 80 % of the group `A` sites open.
  `PARTIAL` when the exit address is right and at least one series request succeeds. The server passes the protocol
  check when at least one variant passes.
- Monitor, per link: a cycle is OK when the test page, the blocked site and the 1 MB download all pass. `PASS` needs
  at least 3 hours of cycles in which the line itself was up, including at least 1 hour of evening (19:00-23:00
  local), with at least 97 % of those cycles OK and no outage of 1 hour or longer. Before that it says `NOT YET`;
  under 50 % after 8 cycles it says `FAILING`.

**If unexpected**
- `bin\xray.exe` missing: antivirus removed it; report it to whoever manages the probe machine, then extract again.
- A site that answers with an HTTP error through the tunnel counts as reached: blocking shows as a timeout or a
  reset, not as an HTTP status.
- The control site fails in many cycles: the line itself was down; those cycles are left out of the line-adjusted
  figure.
- Gaps in the cycles: the computer slept or the session ended; start the monitor again.
- For capacity, use the 20 MB figure of the tunnel test: the monitor's 1 MB downloads read lower.

<a id="cleanup"></a>
## Clean up after a client

Do this before you start another client, before the [field check](40-operate.md#field-check), and when you stop
using the VPN.

**Prepare** Quit every client: v2rayN first **System proxy → Clear system proxy** and Tun off, then menu-bar icon →
Quit (or Cmd+Q; closing the window is not enough); a terminal sing-box with Ctrl+C. Wait 10 seconds: routes and DNS
settle.

**Act**

By script (read-only):

On the computer:
```
bash mac/clean-state.sh --log-dir <LOG_DIR>
```

About 20 seconds. It checks for client processes still running, tunnel interfaces, routes into a tunnel, the system
proxy, the DNS setting, and the direct path to the internet.

By hand:
- System Settings → Network → your network → Details → Proxies: every proxy off.
- `networksetup -getdnsservers Wi-Fi` shows the DNS setting; `networksetup -setdnsservers Wi-Fi Empty` if you want the
  network's own resolver back.
- Wi-Fi off and on rebuilds routes and DNS when they are stuck.

**Check** The verdict line.

**Expected** `CLEAN`: nothing left, the direct path works.

**If unexpected**
- `LEFTOVERS`: a process, tunnel or route stayed; run the command it prints for each (for a leftover core
  `sudo kill <pid>`), or restart the computer.
- `NO DIRECT INTERNET`: nothing is left, but the network itself does not reach the internet; its lines show the layer
  (nothing beyond the router, or new connections refused). Not a VPN problem: see
  [Troubleshooting: after quitting a client, nothing works](50-troubleshoot.md#leftovers).
- Websites stop loading after quitting v2rayN: the system proxy is still set; start v2rayN and clear it, or turn the
  proxies off by hand as above.
