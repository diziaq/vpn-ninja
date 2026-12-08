# Troubleshooting

For anyone whose VPN, server or travel router does not behave as expected: find what you see, run the check it names, and at the end you know the cause and the fix.

<a id="how-to-use"></a>
## How to use this page

Find the place where the symptom shows: [the computer](#computer), [the VPN server](#server),
[the travel router](#router) or [the probe machine](#probe). Each entry gives:

- **Symptom:** what you see, with the exact message where one is known.
- **Likely causes:** the most likely first.
- **Check:** the script that tells the causes apart (by script), and the plain commands where a safe one exists (by hand).
- **Fix:** what to do for each cause.
- **See:** the page with the full procedure.

Every check script is read-only unless its entry says otherwise. Each writes one log; send that log when you ask
someone for help. How scripts take their values: [Scripts](70-scripts.md#parameters).

Set the shared values once per terminal window, in the repository folder, as in
[Server: prepare the computer](10-server.md#computer), so the commands below stay short.

Symptom index:

- [On the computer](#computer):
  - [The client says "connected", but websites see your own address](#connected-not-vpn)
  - [After quitting a client, nothing works, or the next client fails](#leftovers)
  - [Traffic goes through the tunnel, but name lookups do not](#dns-leak)
  - [Every client fails on one server; the other server works](#one-server-fails)
  - [The VPN works, then stops for minutes, then works again](#intermittent)
  - [One fingerprint fails on this network, another works](#fingerprint-fails)
  - [sing-box says "reality verification failed"; the Xray client works with the same link](#singbox-reality-failed)
  - [sing-box says "tun inbound is not included in this build", or XHTTP links are missing](#singbox-no-tun)
  - [A check says "no internet", but other sites open](#cdn-blocked)
  - [A download stops after about 16 KB](#download-freeze)
  - [Server work goes through a corporate VPN](#corporate-vpn-route)
- [On the VPN server](#server):
  - [Every client times out, but the server looks healthy](#handshake-hangs)
  - [The SSH session closes in the middle of a server change](#session-cut)
  - [A server script ends without its result line](#result-missing)
  - [Password login still works after hardening](#password-login-on)
  - [Setup refuses: "port 443 is held by ..."](#ports-taken)
  - [Xray is down after setup with "permission denied"](#xray-permission)
  - [The server seems to leak memory or fill its disk](#memory-disk)
  - [The health check says "Pending: 0 upgrades" on a fresh server](#stale-upgrades)
  - [A load test fails with HTTP 429](#load-test-429)
- [On the travel router](#router):
  - [The computer cannot reach the router](#router-unreachable)
  - [Router settings are gone after a reboot](#settings-lost)
  - [ssh says "REMOTE HOST IDENTIFICATION HAS CHANGED"](#host-key-changed)
  - [The router has a WAN address, but nothing gets out](#wan-no-internet)
  - [The router gets no WAN address](#no-wan-address)
  - [The Wi-Fi uplink is joined, but slow or nothing gets out](#repeater-broken)
  - [A password typed for a router script appears in clear](#secret-echoed)
  - [Podkop's check fails, or devices behind the router do not go through the VPN](#podkop-fails)
  - [Installing Podkop needs internet, or packages are "not found"](#kit-offline)
  - [Certificate errors on the router right after start](#router-clock)
  - [After an interrupted test the router still shows another device's MAC address](#mac-left-borrowed)
  - [The SSH session to the router drops with "Broken pipe", and the password is asked again and again](#ssh-drops-reload)
- [On the probe machine](#probe):
  - [Remote Desktop drops as soon as the VPN starts](#probe-rdp-drops)
  - [A site counts as "blocked" although the tunnel works](#probe-http-400)
  - [A control site fails on every variant, with or without the tunnel](#probe-control-site)
  - [Speed figures from short checks are much lower than from a large download](#probe-speed-low)
  - [The Remote Desktop session closed in the middle of a run](#probe-session-closed)
  - [A download on the probe machine fails](#probe-download-fails)
  - [A hoster's test file "downloads" but the result makes no sense](#probe-test-file-wrong)
  - [The probe and a public dataset disagree about a hoster](#probe-results-differ)

Two habits before any check:
- Wait 10 seconds after starting, quitting or switching a VPN client. Routes and DNS need that long to settle; a
  check right after a switch can report no internet that is not there.
- Change one thing at a time, and run the check again after each change.

---

<a id="computer"></a>
## On the computer (client apps)

<a id="connected-not-vpn"></a>
### The client says "connected", but websites see your own address

- **Symptom:** v2rayN (or another client) shows connected; an address check shows your own address, not
  `<SERVER_IP>`. The field check says `NOT VPN`.
- **Likely causes:**
  1. [TUN](80-terms.md#t-tun) is off and no [system proxy](80-terms.md#t-system-proxy) is set: the client works,
     but browsers go direct.
  2. Two VPN programs run at once (for example v2rayN and a sing-box started in a terminal). Each claims routes, DNS
     and the system proxy.
  3. A VPN [core](80-terms.md#t-core) left over after its app was quit.
- **Check (by script):**

  On the computer:
  ```
  bash mac/proxy-state.sh
  ```
  It prints `WARNING: the VPN works (exit ...) but browsers go direct (your own address): no system proxy and no TUN.`
  for cause 1, `VPN cores from N different programs are running` for cause 2, and `has no parent app any more: left
  over after quitting; stop it (sudo kill <pid>)` for cause 3. For one verdict instead:
  `bash mac/field-client-check.sh --quick --label now` (`VPN OK` is the only good answer).
- **Check (by hand):** `curl -s https://api.ipify.org; echo` must print `<SERVER_IP>`, not your own address.
- **Fix:**
  1. Turn TUN on in the client and keep it on. Without TUN, set the system proxy again after every server switch.
  2. Quit every client but one.
  3. Quit the client fully (menu bar icon, Quit; closing the window is not enough), then
     `bash mac/clean-state.sh`; it prints the command that stops each leftover. Still there: Wi-Fi off and on, or
     restart the computer.
- **See:** [Clients: TUN or system proxy](20-clients.md#tun-vs-proxy), [Clients: check the address](20-clients.md#check-address).

<a id="leftovers"></a>
### After quitting a client, nothing works, or the next client fails

- **Symptom:** with every VPN app quit, sites do not open; or a new client times out on everything right after
  another one ran.
- **Likely causes:**
  1. A process, a tunnel interface or its routes stayed behind (a tunnel left by one client also blocks the next
     client's own connection to the server).
  2. The network itself has no internet right now (not a VPN problem).
  3. Only one provider's endpoints are blocked, and a check judged "the internet" by them (see
     [a CDN blocked at times](#cdn-blocked)).
- **Check (by script):** with every client quit, wait 10 seconds, then

  On the computer:
  ```
  bash mac/clean-state.sh
  ```
  `CLEAN`: nothing left, the direct path works. `LEFTOVERS`: it names each process, tunnel or route and its fix.
  `NO DIRECT INTERNET`: nothing is left over, but the Wi-Fi does not reach the internet; its lines show the layer
  (nothing beyond the home router, or the router answers but new connections fail).
- **Check (by hand):** `ps -axo pid,user,comm | grep -iE 'xray|sing-box|v2rayn'` lists nothing;
  `netstat -rn -f inet | grep utun` shows no split routes (lines such as `1` or `128.0/1`).
- **Fix:** 1. `sudo kill <pid>` for each leftover, or Wi-Fi off and on, or a restart. 2. Restart the home router;
  to time drops, leave `bash mac/watch-vpn.sh --label direct` running with every client quit. 3. Judge by a second
  service.
- **See:** [Clients: clean up after a client](20-clients.md#cleanup).

<a id="dns-leak"></a>
### Traffic goes through the tunnel, but name lookups do not

- **Symptom:** websites see `<SERVER_IP>`, but the field check says `DNS LEAK`; a resolver check shows your local
  provider's resolver.
- **Likely causes:**
  1. The system's resolver is the home router on the local network. Its on-link route is more specific than any
     route the TUN sets, so lookups go out over Wi-Fi, never into the tunnel. No client DNS setting beats that route.
  2. The client's TUN does not catch DNS at all (a configuration without DNS capture).
- **Check (by script):** with the client connected and TUN on:

  On the computer:
  ```
  bash mac/field-client-check.sh --label dns-check
  ```
  Verdict `DNS LEAK` with the measured route to each resolver in use.
- **Check (by hand):** `dig +short TXT o-o.myaddr.l.google.com` prints the resolver the outside world sees; compare
  it once with the VPN off. "The website sees the VPN address" proves nothing about DNS.
- **Fix (macOS, while a TUN client is used):** give the system a resolver off the local network, so its lookups
  enter the TUN:

  On the computer:
  ```
  networksetup -setdnsservers Wi-Fi 1.1.1.1
  ```
  Run the check again: the verdict must be `VPN OK`. Undo (for example for a hotel login page):
  `networksetup -setdnsservers Wi-Fi Empty`. For a terminal sing-box, use a configuration that catches DNS and sends
  it through the tunnel (`bash mac/vless-to-singbox.sh`, its default TUN shape).
- **See:** [Clients: DNS](20-clients.md#dns), [Clients: set DNS](20-clients.md#dns-set).

<a id="one-server-fails"></a>
### Every client fails on one server; the other server works

- **Symptom:** `NO INTERNET` for every port and every client of one server; the field check, a terminal sing-box
  (`context deadline exceeded` on every line, after about 15 seconds) or v2rayN (a selected server shows no traffic)
  all agree. The other server works in the same minutes.
- **Likely causes:**
  1. The server takes the connection but never answers the handshake, because it cannot reach its
     [camouflage site](80-terms.md#t-camouflage-site) (see [every client times out](#handshake-hangs)).
  2. The path from this network to that server's address is blocked.
  3. The server or Xray is down.
- **Check (by script):** with the VPN off (or through the other server):

  On the computer:
  ```
  bash mac/diagnose-links.sh <LINKS_FILE> --bin-dir <BIN_DIR> --fingerprints firefox
  ```
  `<LINKS_FILE>` holds the [VLESS links](80-terms.md#t-vless-link) to test, one per line (keep it private, delete
  it afterwards); `<BIN_DIR>` is the folder with the client programs (v2rayN's own `bin` folder works). Per link:
  TCP to the port (cause 2 when it fails), then `TLS via the address`. The line `the server took the connection but
  never answered the TLS handshake` means cause 1: go to the server check. Cause 3: `bash mac/check-server.sh --name
  <SERVER_NAME> --ip <SERVER_IP>`.
- **Fix:** 1. [Swap the camouflage site](#handshake-hangs). 2. Use the other server; see
  [the address is blocked or freezes](#download-freeze). 3. Restart Xray on the server and read its log, in a
  [root shell on the server](10-server.md#root-shell): `systemctl restart xray`, then
  `journalctl -u xray -n 20 --no-pager`.
- **See:** [Operate: field check, step 2](40-operate.md#field-links), [Operate: server health](40-operate.md#health).

<a id="intermittent"></a>
### The VPN works, then stops for minutes, then works again

- **Symptom:** sites stop loading for a few minutes at a time; switching fingerprints or ports seems to help at
  random.
- **Likely causes:**
  1. The camouflage site fails in windows: the server's relay is down exactly while the tunnel is.
  2. The path from your network drops (the server is fine).
  3. The client restarts its core.
- **Check (by script):** leave this running in a second terminal window while you use the VPN (30 minutes by
  default; Ctrl+C ends it early, the log stays):

  On the computer:
  ```
  bash mac/watch-vpn.sh --label now --relay <SERVER_NAME>=<SERVER_IP>:443:<CAMOUFLAGE_SITE>
  ```
  One line every 10 seconds; `<-- CHANGE` marks where a failure starts and ends. A `FAIL` in that server's relay
  column means the server side (cause 1); route failures with the relays fine mean the client or the path (cause 2);
  changed process ids mean the client restarted (cause 3). Add a second `--relay` for your other server to compare.
- **Check (by hand):** `while true; do date; curl -s --max-time 8 https://api.ipify.org; echo; sleep 10; done`
  and note when the address disappears.
- **Fix:** 1. Move to a sturdier camouflage site ([swap it](#handshake-hangs)); a one-page
  [self-steal-like](80-terms.md#t-self-steal-like) site ranks first. 2. Use the other server meanwhile. 3. Quit and
  start the client again.
- **See:** [Operate: a failure that comes and goes](40-operate.md#watch).

<a id="fingerprint-fails"></a>
### One fingerprint fails on this network, another works

- **Symptom:** with the same link, `fp=chrome` (or another [fingerprint](80-terms.md#t-fingerprint)) times out or
  ends in `TLS handshake failed`, while another fingerprint works.
- **Likely causes:**
  1. The network filters that one client greeting.
  2. The fingerprint lacks the key share recent Xray servers require (X25519MLKEM768), so the server refuses it.
- **Check (by script):** `bash mac/diagnose-links.sh <LINKS_FILE> --bin-dir <BIN_DIR> --fingerprints "chrome firefox safari"`
  from the network that fails. A fingerprint that passes against the server in a clean test but fails here points
  to cause 1.
- **Fix:** change the fingerprint as in [Clients: fingerprint](20-clients.md#fingerprint) (`firefox`, then
  `safari`). Both pass Reality against current Xray servers set up with `server/setup-server.sh`.
- **Not proven:** which greeting a given network filters; it can only be measured from inside that network.
- **See:** [Clients: fingerprint](20-clients.md#fingerprint), [How it works: fingerprint](01-how-it-works.md#fingerprint).

<a id="singbox-reality-failed"></a>
### sing-box says "reality verification failed"; the Xray client works with the same link

- **Symptom:** a sing-box client (terminal, or the router's engine) fails with `reality verification failed`; the
  Xray client passes with the same link. The server logs no error.
- **Likely cause:** sing-box older than 1.14.5 strips the X25519MLKEM768 key share from its greeting; Xray servers
  since 26.9.8 refuse a greeting without it. A server update can break a client this way without any error.
- **Check:** `sing-box version` on the computer. On the router: the installed engine package (see
  [Router: Podkop](30-router.md#podkop)).
- **Fix:** sing-box 1.14.5 or newer. On the router, install the engine from the
  [offline router kit](80-terms.md#t-offline-router-kit) (podkop-engine 1.14.6-r30 or newer), not the older sing-box
  the OpenWrt package server ships.
- **See:** [Clients: sing-box](20-clients.md#singbox), [Router: the offline kit](30-router.md#kit).

<a id="singbox-no-tun"></a>
### sing-box says "tun inbound is not included in this build", or XHTTP links are missing

- **Symptom:** a terminal sing-box refuses the configuration with `tun inbound is not included in this build`; or
  the configuration made from your links has no XHTTP entries.
- **Likely causes:** 1. The binary is podkop-engine, a slim build without TUN. 2. Upstream sing-box has no XHTTP
  transport, so XHTTP links are left out on purpose.
- **Fix:** 1. Use upstream sing-box 1.14.5 or newer on the computer. 2. Use the Vision link (port 443) with
  sing-box; use XHTTP links with an Xray-based client (v2rayN).
- **See:** [Clients: sing-box](20-clients.md#singbox).

<a id="cdn-blocked"></a>
### A check says "no internet", but other sites open

- **Symptom:** an address service or a probe by address fails for minutes at a time, while direct connections to
  your servers and most sites work.
- **Likely cause:** the network blocks one CDN at times; a check that used only that CDN's endpoints reads it as an
  outage.
- **Check (by script):** `bash mac/clean-state.sh` (with every client quit) and `bash mac/proxy-state.sh` probe
  two services on different networks and name which one failed.
- **Fix:** none needed for the VPN. Judge "the internet" by at least two networks.
- **See:** [Rules: probe two networks](60-rules.md#rule-two-networks).

<a id="download-freeze"></a>
### A download stops after about 16 KB

- **Symptom:** `diagnose-links.sh` prints `WARNING: transfer stopped at N bytes: looks like the ~16 KB freeze`;
  pages start to load, then hang.
- **Likely cause:** the [restrictive network](80-terms.md#t-restrictive-network) cuts connections to that address
  after the first bytes (the [freeze](80-terms.md#t-freeze)).
- **Check:** `bash mac/diagnose-links.sh <LINKS_FILE> --bin-dir <BIN_DIR>` from that network.
- **Fix:** use the other server. A server whose addresses freeze from inside needs an address that passes:
  [Server: prove the address](10-server.md#prove-address), [Server: choose a hoster](10-server.md#hoster).
- **Not proven:** whether another port or transport on the same address avoids the freeze; it was not measured.

<a id="corporate-vpn-route"></a>
### Server work goes through a corporate VPN

- **Symptom:** `bash mac/check-server.sh --name <SERVER_NAME> --ip <SERVER_IP>` warns that the route to the server is a
  tunnel (`utun...`); the server's logs show a foreign source address; downloads fail while the corporate client is
  connected.
- **Likely cause:** a corporate VPN client on a managed computer carries the traffic.
- **Fix:** disconnect the corporate VPN from its own menu before server work, or manage the servers from a personal
  computer. Never disable a managed computer's security extension or its enforcement.
- **See:** [Clients: corporate VPN](20-clients.md#corporate).

---

<a id="server"></a>
## On the VPN server

<a id="handshake-hangs"></a>
### Every client times out, but the server looks healthy

- **Symptom:** every client on every port of one server times out (`context deadline exceeded`); the health check is
  clean: Xray `active`, 0 restarts, no error lines, ports open, connections established.
- **Likely causes:**
  1. The server cannot reach its camouflage site. Reality contacts that site for every incoming connection, before
     it checks the client, with no time limit; a site that stays silent makes every handshake hang, and Xray logs
     nothing.
  2. The server's outgoing traffic is broken as a whole.
  3. The camouflage name no longer resolves on the server.
- **Check (by script):**

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/reality-check.sh
  ```
  About 20 seconds, at most about 2 minutes. It names the cause: `the camouflage target ... cannot be reached from
  this server, although the internet can` (cause 1), `this server reaches neither the camouflage target nor the
  internet` (cause 2), and per port `port N does not pass a TLS visit on to ...`. `Status:` ends the report.
- **Check (by hand):**

  On the VPN server (as root):
  ```
  d=$(grep -o '"dest": *"[^"]*"' /usr/local/etc/xray/config.json | head -n 1 | cut -d'"' -f4); h=${d%:*}
  curl -s -o /dev/null --max-time 10 -w '%{http_code}\n' "https://$h/"
  curl -s -o /dev/null --max-time 10 -w '%{http_code}\n' --resolve "$h:443:127.0.0.1" "https://$h/"
  ```
  Both must print a number such as `200`. `000` on the first: the server cannot reach its camouflage site.
- **Fix (cause 1):** give the server a new camouflage site. Keys and [client IDs](80-terms.md#t-client-id) stay; only
  the [SNI](80-terms.md#t-sni) in the links changes. First make sure your own connection does not run through this
  server (quit the client, or connect through the other server): restarting Xray cuts such a session.

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/find-camouflage.sh
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/change-camouflage.sh -- --camouflage <CAMOUFLAGE_SITE>
  ```
  The first ranks candidates in the server's [/24](80-terms.md#t-slash-24), self-steal-like first (read-only). The
  second asks `yes`, proves every port relays to the new site, and rolls back by itself if one does not. Without
  `-- --camouflage <CAMOUFLAGE_SITE>` it takes the first healthy site of the stored ranked list (about 30 seconds).
  Then read the new links on the server (`cat /root/vpn-links.txt`), update the password manager and every client,
  and run `reality-check.sh` again: it must end with `Status: OK`.
- **Fix (cause 2 or 3):** ask the hoster's support; meanwhile use the other server.
- **See:** [Operate: change the camouflage site](40-operate.md#camouflage), [Server: choose a camouflage site](10-server.md#camouflage),
  [How it works: camouflage](01-how-it-works.md#camouflage).

<a id="session-cut"></a>
### The SSH session closes in the middle of a server change

- **Symptom:** during a camouflage change or a restart of Xray, the session closes right after a line such as
  `xray run -test: OK`.
- **Likely cause:** your computer's traffic to that server, SSH included, ran through a VPN tunnel to the same server;
  restarting Xray cut it.
- **Check:** read the script's evidence file on the server (`ls -t /root/EVIDENCE-*`, newest first); it is written to
  the end even when the session closes.
- **Fix:** run the same command again with your VPN off or through the other server. `change-camouflage.sh` run again
  with the site already set verifies the relays and brings the links in line.
- **See:** [Rules: never cut the branch you sit on](60-rules.md#rule-own-connection).

<a id="result-missing"></a>
### A server script ends without its result line

- **Symptom:** a script run through `mac/run-on-server.sh` ends with exit 0, but the local log stops before the
  `Status:` line.
- **Likely cause:** the SSH session closed before the script's log copy finished writing.
- **Check:** the evidence file on the server (`/root/EVIDENCE-<script>-<time>.txt`) holds the full result.
- **Fix:** read it there. Current versions of the server scripts wait for their log copy before exiting.

<a id="password-login-on"></a>
### Password login still works after hardening

- **Symptom:** a check, or a test login, shows that the server still accepts a password.
- **Likely causes:**
  1. The main `sshd_config` of the image sets `PasswordAuthentication yes` before the hardening drop-in; sshd takes
     the first value.
  2. The "password disabled" test still logged in with the key (an SSH agent or config offered it), so it proved
     nothing.
- **Check (by script):** `bash mac/login-test.sh --name <SERVER_NAME> --ip <SERVER_IP> --password off`. It removes
  every other way in; the server must offer nothing to type.
- **Check (by hand):**

  On the VPN server (as root):
  ```
  sshd -T | grep -i passwordauthentication
  ```
  must print `passwordauthentication no` (the effective value, not the file).
- **Fix:** run the hardening again (it neutralises conflicting lines and checks `sshd -T`):
  `bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/harden-server.sh`.
- **See:** [Server: harden](10-server.md#harden).

<a id="ports-taken"></a>
### Setup refuses: "port 443 is held by ..."

- **Symptom:** `server/setup-server.sh` stops with `port 443 is held by '<program>': remove it first`.
- **Likely cause:** the OS image came with a web server (or another program) on 443 or 8443.
- **Fix:** remove that program, or reinstall the server from a clean OS image, then run setup again.
- **See:** [Server: set up Xray](10-server.md#xray).

<a id="xray-permission"></a>
### Xray is down after setup with "permission denied"

- **Symptom:** `systemctl status xray` shows the service failed; its log says `permission denied` on the config.
- **Likely cause:** the official installer runs Xray as its own service user, which cannot read a config owned by
  another group.
- **Check (by hand):** `journalctl -u xray -n 20 --no-pager`; `systemctl show -p User xray`.
- **Fix:** run the repository's `server/setup-server.sh` (it reads the service user from systemd, sets the config
  to `root:<group>` mode 640 and checks that this service user can read it).

<a id="memory-disk"></a>
### The server seems to leak memory or fill its disk

- **Symptom:** "free" memory is low; the disk use grows slowly.
- **Likely causes:**
  1. Nothing: Linux keeps disk cache and hands it back on demand; "free" is not the measure, "available" is.
  2. The system journal without a size cap: firewall drop logging of internet scanners, or Xray's access log, which
     goes to the journal when the config does not set `"access": "none"`.
  3. Old kernels, or a kernel update waiting for a reboot.
- **Check (by script):** `bash mac/check-server.sh --name <SERVER_NAME> --ip <SERVER_IP>` (memory available, disk,
  `Reboot required`), and for the journal:

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/journal-report.sh
  ```
- **Check (by hand):** `free -m` (the `available` column), `df -h /`, `journalctl --disk-usage`. Compare two
  snapshots days apart before calling it a leak.
- **Fix:** 2. The hardening caps the journal and turns firewall drop logging off:
  `bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/harden-server.sh`; for a server set
  up before the access log was off, the same with `--script server/xray-access-log-off.sh`. 3. The hardening removes
  old kernels and reboots automatically at a set time.
- **See:** [Operate: journal size](40-operate.md#journal).

<a id="stale-upgrades"></a>
### The health check says "Pending: 0 upgrades" on a fresh server

- **Symptom:** a new server reports no pending upgrades, although its image is old.
- **Likely cause:** the count came from the image's stale package lists; a plain upgrade also leaves out upgrades
  that need new packages, such as every new kernel.
- **Check:** the health check shows the date of the package lists next to the count and warns from 2 days.
- **Fix:** run the hardening (it counts and runs a full upgrade, after asking):
  `bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/harden-server.sh`; or by hand, in
  a [root shell on the server](10-server.md#root-shell), `apt-get update && apt-get full-upgrade`.

<a id="load-test-429"></a>
### A load test fails with HTTP 429

- **Symptom:** every request of `mac/load-test.sh` shows `FAILED (HTTP 429)`; or `diagnose-links.sh` prints
  `PART ... download HTTP 429`.
- **Likely cause:** the download source rate-limits the server's address after earlier large tests. The tunnel itself
  works.
- **Fix:** count it as working; use the script's default sources (large test files read in ranges), or another
  `--url`. The load test stops after `--max-failures` failures in a row and names the reason.
- **See:** [Operate: capacity test](40-operate.md#load-test), [Rules: no load through the camouflage](60-rules.md#rule-no-load-through-camouflage).

---

<a id="router"></a>
## On the travel router

Router scripts run from the computer, over the cable, through `mac/run-on-router.sh`:

On the computer:
```
bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/<name>.sh [-- options]
```

<a id="router-unreachable"></a>
### The computer cannot reach the router

- **Symptom:** `ssh root@<ROUTER_LAN>` times out or closes at once; the router's web page does not open; the computer
  shows a self-assigned address (169.254.x).
- **Likely causes:**
  1. A cable is loose or in the wrong socket (the computer must be in a socket not marked WAN).
  2. A VPN client on the computer sends the router's address into its tunnel.
  3. The router hands out no address (still booting, or the cable is in WAN).
  4. The computer's Wi-Fi is on a home network with the same address range, and the route uses it.
- **Check (by script)** (works offline, about 10 seconds):

  On the computer:
  ```
  bash mac/router-reach.sh --router <ROUTER_LAN>
  ```
  Verdicts: `REACHABLE` (ssh works), `VIA A TUNNEL` (cause 2), `NO ADDRESS` (cause 1 or 3), `NOT ANSWERING` (still
  booting, or the wrong socket), `WRONG WAY` (cause 4).
- **Check (by hand):** quit VPN apps; check the cable is in a LAN socket; the cable adapter's address must be in the
  router's range; `ping -c 3 <ROUTER_LAN>`.
- **Fix:** follow the verdict: replug the cable at the computer (never the router's power), renew the DHCP lease,
  quit the VPN client, turn the computer's Wi-Fi off, or wait 1 minute while the router boots.
- **See:** [Router: before you start](30-router.md#before).

<a id="settings-lost"></a>
### Router settings are gone after a reboot

- **Symptom:** after a change and a reboot the router is back at its default address (`192.168.1.1`), has no root
  password, and SSH warns of a new host key. Its log says `UBIFS recovery needed` or `overlay filesystem has not been
  fully initialized yet`.
- **Likely cause:** the change was written right after a flash, before OpenWrt marked its settings storage ready,
  and the start before ended uncleanly (power cut). Such settings are discarded.
- **Check (by script):** `bash mac/run-on-router.sh --router 192.168.1.1 --script router/state.sh`: `READY` means
  changes made now survive a reboot; `NOT READY` means wait (a fresh flash needs about 2 minutes) and run it again.
- **Check (by hand):** on the router `readlink /overlay/.fs_state` must print `2`, and `mount | grep overlay` must
  show `ubifs`, not `tmpfs`.
- **Fix:** wait for `READY`, then make the change again. For the LAN address use `router/set-lan.sh` (it refuses
  until storage is ready, syncs, then reboots). Prove a change survived a reboot (the root password prompt comes back).
  Never pull the router's power while it writes.
- **See:** [Router: guided setup](30-router.md#guided-setup), [term: settings storage ready](80-terms.md#t-settings-storage-ready).

<a id="host-key-changed"></a>
### ssh says "REMOTE HOST IDENTIFICATION HAS CHANGED"

- **Likely causes:** 1. You re-flashed the router (a new system has a new host key). 2. Its settings were lost
  ([above](#settings-lost)). 3. Something else answers at that address.
- **Fix:** only if you re-flashed or confirmed cause 2: `ssh-keygen -R <ROUTER_LAN>` (or `ssh-keygen -R 192.168.1.1`),
  connect again, answer `yes`. Otherwise stop and find out what answers.

<a id="wan-no-internet"></a>
### The router has a WAN address, but nothing gets out

- **Symptom:** the router gets an address on its WAN socket and name lookups work, but no connection leaves; the home
  router works on the same cable.
- **Likely causes:**
  1. [The provider's line is tied to one device](80-terms.md#t-providers-line-tied-to-one-device) (its
     [MAC address](80-terms.md#t-mac-address)): only the registered device gets through.
  2. On a Wi-Fi uplink: a hotel or cafe network waiting for its login page.
  3. The home network itself has no internet.
- **Check (by script):**

  On the computer:
  ```
  bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/uplink.sh
  ```
  It decides by a real HTTPS connection by address, not by ping (providers often ignore ping). Verdicts: `ONLINE`,
  `NO NAMES`, `NO INTERNET (line tied to another device)` (cause 1), `NO INTERNET (login page)` (cause 2),
  `NO INTERNET`, `NO WAN ADDRESS`. Add `-- --iface wan` to test the cable only.
- **Check (by hand):** on the router `wget -q -O /dev/null --no-check-certificate https://8.8.8.8 && echo CONNECTS`
  must print `CONNECTS`. A failed `ping` alone means nothing.
- **Fix:**
  1. Keep the home router on the provider's line and connect one of its LAN sockets to the travel router's WAN
     socket. Or show the registered device's MAC address on the WAN socket with `router/wan-mac.sh -- --set
     02:00:00:00:00:01` (use the real device's address) and `-- --restore` afterwards; only one device with a given
     MAC address on a line at a time.
  2. Stop Podkop (LuCI: Services, Podkop, Stop), open any `http://` address on a device on the router's Wi-Fi,
     accept the page, then Start.
  3. Check the home network with a phone; restart the home router.
- **See:** [Router: where the internet comes from](30-router.md#uplink).

<a id="no-wan-address"></a>
### The router gets no WAN address

- **Symptom:** `uplink.sh` says `NO WAN ADDRESS`.
- **Likely causes:** the cable is not in the socket marked WAN, or its other end is not in a LAN socket of the home
  router; the home router needs a login (PPPoE) or gives no addresses on that socket; on a Wi-Fi uplink a wrong
  password or a weak signal.
- **Fix:** replug both ends (lights on at both). PPPoE: not covered by this guide's scripts. On Wi-Fi: see
  [the Wi-Fi uplink](#repeater-broken).

<a id="repeater-broken"></a>
### The Wi-Fi uplink is joined, but slow or nothing gets out

- **Symptom:** the router took an address from another Wi-Fi, but the gateway answers only some pings, nothing
  gets out, or the link rate is very low (around 1 Mbit/s); `join-wifi.sh --status` says `ONLINE ..., but 2 client
  entries`.
- **Likely causes:**
  1. More than one client entry on one radio (for example one made in the web page, one by the script). One radio can
     follow only one network's channel; two entries break both.
  2. The two routers are too close (a signal around -25 dBm is too strong) or too far.
  3. A login page network (see [above](#wan-no-internet)).
- **Check (by script):**

  On the computer:
  ```
  bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/join-wifi.sh -- --status
  ```
  It lists every client entry with its live channel, signal and link rate, and the internet by HTTPS.
- **Fix:** 1. `... --script router/join-wifi.sh -- --repair` keeps one entry with its saved password; act on the whole
  verdict, not only on its first word. By hand (LuCI, Network, Wireless): remove every line in "Client" mode but
  one. 2. Keep the routers 1-2 m apart. 3. As above.
- **See:** [Router: repeater](30-router.md#repeater).

<a id="secret-echoed"></a>
### A password typed for a router script appears in clear

- **Symptom:** the Wi-Fi password typed into a router script shows on screen or in its log.
- **Likely cause:** the router's shell cannot hide typing (its BusyBox has no `stty`), and the script was run without
  the computer asking the secret.
- **Fix:** always pass the secret through the computer: `bash mac/run-on-router.sh --router <ROUTER_LAN> --script
  router/join-wifi.sh --secret "Password of the network" -- --join --ssid "<HOME_WIFI_NAME>"`. The current router scripts
  refuse to read a secret on a terminal that cannot hide it. If a password was shown or logged: change it, and delete
  the log.
- **See:** [Router: before you start](30-router.md#before).

<a id="podkop-fails"></a>
### Podkop's check fails, or devices behind the router do not go through the VPN

- **Symptom:** `podkop-check.sh` ends with `FAILURES`; or a computer behind the router (no client running) sees its
  own address, or nothing opens.
- **Likely causes:**
  1. The link in Podkop is wrong or stale (new keys, new SNI), or uses a fingerprint the network filters.
  2. The engine is too old for the server ([reality verification failed](#singbox-reality-failed)).
  3. The VPN server's relay is down ([every client times out](#handshake-hangs)).
  4. DNS settings in Podkop; or the firewall rules were not applied.
  5. The VPN is paused (Podkop stopped, or the MODE switch).
- **Check (by script):**

  On the computer:
  ```
  bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/podkop-check.sh
  bash mac/router-vpn-check.sh --server-ip <SERVER_IP>
  ```
  The first summarises Podkop's own global check: `ALL PASSED: N checks`, or the failed lines with what each usually
  means. A failed FakeIP line is expected when everything is routed and is not counted; no passed line at all means
  the check itself did not run. It also says when the MODE switch paused the VPN. The second runs on a computer behind
  the router with no VPN client: `THROUGH THE SERVER`, `NOT THROUGH` or `NO INTERNET`.
- **Check (by hand):** on the router `/usr/bin/podkop global_check` (no failed line except FakeIP); on a computer
  behind the router `curl -s https://api.ipify.org; echo` prints `<SERVER_IP>`.
- **Fix:** sing-box lines: replace the link in LuCI (Services, Podkop) with the server's current Vision link, with
  `fp=` as in [Clients: fingerprint](20-clients.md#fingerprint), then Save & Apply. DNS lines: change Podkop's DNS settings. Firewall (NFT) lines: Save & Apply in
  Podkop again, then reboot by command (`reboot`, never the power). Paused: Start in Podkop, or flip the switch back.
- **See:** [Router: Podkop settings](30-router.md#podkop-settings).

<a id="kit-offline"></a>
### Installing Podkop needs internet, or packages are "not found"

- **Symptom:** the router has no working internet yet and the install stops; or `apk` reports `no such package` or a
  conflict with `firewall4`.
- **Likely cause:** packages from the internet, or resolved against a system other than the router's own.
- **Fix:** install from the [offline router kit](80-terms.md#t-offline-router-kit) built for the router's exact
  OpenWrt release (`tools/fetch-router-kit.sh` on the computer, then `mac/router-kit-install.sh`). Proven on:
  GL-MT3000 with OpenWrt 25.12.6.
- **See:** [Router: the offline kit](30-router.md#kit).

<a id="router-clock"></a>
### Certificate errors on the router right after start

- **Symptom:** `uplink.sh` prints `router clock year: ... (far off: certificate checks would fail; it syncs once online)`.
- **Likely cause:** the router has no battery-backed clock; it syncs only once online.
- **Fix:** get the router online first (cable or Wi-Fi), wait a minute, run `uplink.sh` again.

<a id="mac-left-borrowed"></a>
### After an interrupted test the router still shows another device's MAC address

- **Symptom:** the home router or another device on the same line drops; two devices clash.
- **Likely cause:** a run that borrowed a MAC address was stopped before it gave it back.
- **Check:** `bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/wan-mac.sh -- --show`.
- **Fix:** `... --script router/wan-mac.sh -- --restore` (it restores the setting saved before the first `--set`).

<a id="ssh-drops-reload"></a>
### The SSH session to the router drops with "Broken pipe", and the password is asked again and again

- **Likely cause:** a change that reloads the router's network (removing a Wi-Fi uplink, a MAC address change) cuts
  the SSH connection it was sent over.
- **Fix:** connect again; check with `router/state.sh` or `router/join-wifi.sh -- --status` that the change applied.

---

<a id="probe"></a>
## On the probe machine

The [probe machine](80-terms.md#t-probe-machine) is reached by Remote Desktop and runs the probe package. Its
evidence file says what happened.

<a id="probe-rdp-drops"></a>
### Remote Desktop drops as soon as the VPN starts

- **Symptom:** the Remote Desktop window freezes or disconnects a few seconds after a VPN starts on the probe machine.
- **Likely cause:** a full-tunnel VPN (TUN, system-wide) on the probe machine carries the Remote Desktop session into
  the tunnel.
- **Check:** none needed; the timing tells it.
- **Fix:** never run a full-tunnel VPN there; only a local SOCKS proxy on `127.0.0.1`, used by the test scripts.
- **See:** [Clients: the probe machine](20-clients.md#probe).

<a id="probe-http-400"></a>
### A site counts as "blocked" although the tunnel works

- **Symptom:** some large sites answer HTTP 400 (or another error code) to a script through a working tunnel.
- **Likely cause:** the site refuses scripted requests; that is an answer, not a block.
- **Fix:** classify by the transport outcome: any HTTP answer means the site was reached; filtering shows as a
  timeout or a reset.

<a id="probe-control-site"></a>
### A control site fails on every variant, with or without the tunnel

- **Symptom:** one site fails everywhere with a certificate error (curl exit 60).
- **Likely cause:** that site uses a certificate authority that is not trusted by default.
- **Fix:** drop it from the control sites; pick control sites without failure modes of their own.

<a id="probe-speed-low"></a>
### Speed figures from short checks are much lower than from a large download

- **Symptom:** the monitor's 1 MB downloads read far lower than the tunnel test's 20 MB figure.
- **Likely cause:** a 1 MB download is dominated by connection set-up.
- **Fix:** use a large download (20 MB or more) for capacity; the small checks only show that traffic flows.

<a id="probe-session-closed"></a>
### The Remote Desktop session closed in the middle of a run

- **Symptom:** after reconnecting, the test or monitor window is gone, or its evidence file stops mid-run.
- **Check:** the newest file in the package's `evidence` folder: its last lines show where it stopped.
- **Fix:** start the package again. It is built to restart: a new evidence file, a stale lock taken over, a leftover
  Xray cleaned up.
- **See:** [Clients: run the probe](20-clients.md#probe-run).

<a id="probe-download-fails"></a>
### A download on the probe machine fails

- **Symptom:** a download of a client program or a tool on the probe machine fails or is blocked.
- **Check:** none needed.
- **Fix:** download nothing there. The probe package carries a pinned, checksum-verified Xray; build it on the
  computer.
- **See:** [Clients: the probe package](20-clients.md#probe-package).

<a id="probe-test-file-wrong"></a>
### A hoster's test file "downloads" but the result makes no sense

- **Symptom:** a guessed test-file address answers HTTP 200 or 206 with a few KB of HTML, not the file.
- **Fix:** take test addresses from the hoster's official [looking-glass page](80-terms.md#t-looking-glass); check the content type and size, not
  only the status code.
- **See:** [Server: choose a hoster](10-server.md#hoster).

<a id="probe-results-differ"></a>
### The probe and a public dataset disagree about a hoster

- **Symptom:** the probe machine reaches a hoster's addresses, while a public dataset of reachability reports them
  blocked, or the other way round.
- **Check:** none beyond the probe's own evidence file.
- **Likely cause:** results differ by access network (home line, mobile, office).
- **Fix:** before choosing a hoster, want positive results on a home line and on mobile,
  not from one line only.
- **See:** [Server: choose a hoster](10-server.md#hoster).
