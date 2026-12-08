# Operate: checks, speed, maintenance

For anyone whose [VPN server](80-terms.md#t-vpn-server), client apps and travel router already work: at the end you
know how to check them, measure their speed, keep them healthy, and get ready before you travel into the
[restrictive network](80-terms.md#t-restrictive-network).

Every script below runs from the repository folder on the computer and writes one
[evidence log](80-terms.md#t-evidence-log) with a `Status:` line. Scripts that only check are read-only and safe to run
at any time. The scripts in `mac/` need macOS (they use its built-in tools).

<a id="once-per-window"></a>
## Once per terminal window

Scripts that reach a server need the SSH key, the known-hosts file and a log folder. Set the values once per terminal
window as in [Server: prepare the computer](10-server.md#computer); any value left out is asked before anything runs.
Each script prints one `Parameters:` line with every value it used.

<a id="checks"></a>
## Routine checks

<a id="health"></a>
### Server health (weekly, and after any change on the server)

- **Prepare:** the computer on any network. The check is read-only, with or without a VPN running.
- **Act, by script:**

  On the computer:
  ```
  bash mac/check-server.sh --name <SERVER_NAME> --ip <SERVER_IP>
  ```
  It records the route to the server (and warns if it goes through a tunnel), tests TCP ports 22, 443 and 8443 from
  your network three times each, then runs `server/health-check.sh` on the server over SSH. Options for the health
  check go after `--`, for example `-- --no-network` (skip the lookup of the latest Xray release) or
  `-- --expect-ports "22 443 8443"` (the ports that may listen publicly).
- **Act, by hand:**

  On the VPN server (as root):
  ```
  systemctl is-active xray
  ss -ltn | grep -E ':443|:8443'
  journalctl -u xray -n 20 --no-pager
  df -h /
  free -m
  ```
- **Check:** the last lines of the log.
- **Expected:** `server warnings: 0`. By hand: `active`, both ports listed, no errors in the last lines, disk and
  memory not near full.
- **If unexpected:** each warning names its section (memory, Xray, storage, traffic, logins, security, updates). An
  Xray update is [below](#update-xray); a full journal is [below](#journal); a pending reboot after security updates
  is done by the automatic reboot that [hardening](10-server.md#harden) sets up. Everything else:
  [Troubleshooting: on the VPN server](50-troubleshoot.md#server).

The report covers memory, Xray (state, memory against uptime, restarts, errors, version against the latest release),
storage, traffic per day, logins and failed attempts, and security settings (SSH, firewall, open ports, fail2ban,
automatic updates, time sync). Compare two runs some days apart: Xray memory, journal size or log sizes that only
grow point to a slow leak. The log holds login source addresses: keep it private.

"Xray is active, no errors" does not prove the server serves. The next check does.

<a id="reality-check"></a>
### Does the server pass a visit on to its camouflage site?

Reality contacts the [camouflage site](80-terms.md#t-camouflage-site) for every incoming connection. When the server
cannot reach that site, every client handshake hangs, while the ports stay open and Xray logs nothing.

- **Prepare:** any network, VPN on or off. Read-only.
- **Act, by script:**

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/reality-check.sh
  ```
  About 20 seconds; at most about 2 minutes when every probe times out.
- **Act, by hand:**

  On the VPN server (as root):
  ```
  d=$(grep -o '"dest": *"[^"]*"' /usr/local/etc/xray/config.json | head -n 1 | cut -d'"' -f4); h=${d%:*}
  curl -s -o /dev/null --max-time 10 -w '%{http_code}\n' "https://$h/"
  curl -s -o /dev/null --max-time 10 -w '%{http_code}\n' --resolve "$h:443:127.0.0.1" "https://$h/"
  ```
- **Check:** the verdict at the end of the log.
- **Expected:** every relay works (exit code 0). By hand: both lines print a number like `200`.
- **If unexpected:** the log names the cause: the camouflage name does not resolve on the server, the site cannot be
  reached from the server over IPv4 or IPv6, or the server's internet as a whole is broken. If the site cannot be
  reached (by hand: `000` on the first line), [change the camouflage site](#camouflage).

<a id="after-change"></a>
### After any change

| What changed | Run |
|---|---|
| Anything on the server (hardening, setup, keys, camouflage, updates) | [Server health](#health), then [the relay check](#reality-check) |
| A client switched to another server or port | the quick client check below, 10 seconds after the switch |
| The travel router's link, Wi-Fi or uplink | [Router: Podkop check](30-router.md#podkop) |
| New keys or a new camouflage site | the [field check](#field-check), step 2, from the network you use |

Quick client check (about 15 seconds; the client running, Tun on):

On the computer:
```
bash mac/field-client-check.sh --quick --label switch-1
```

Only `VPN OK` means the VPN carries the traffic. "Connected" in a client app means only that its local core
started.

<a id="field-check"></a>
## The field check: every link from a plain network

Use it on any new network (a hotel, a café, the first day inside the restrictive network), with the computer on
plain Wi-Fi and no travel router. Every step writes its log into one folder; send or keep that folder. Nothing
changes a setting except step 5.

Once per terminal window:

On the computer:
```
mkdir -p ~/vpn-field/logs && export VPN_LOG_DIR=~/vpn-field/logs VPN_BIN_DIR="$HOME/Library/Application Support/v2rayN/bin"
```

`~/vpn-field/links.txt`: the links to test, one per line, copied from the password manager. It holds secrets:
delete it at the end.

<a id="field-baseline"></a>
### Step 1: this network without any VPN

- **Prepare:** quit every VPN app (v2rayN: menu bar icon, Quit; closing its window is not enough). Wait 10 seconds.
  Leave DNS settings as they are.
- **Act, by script:**

  On the computer:
  ```
  bash mac/clean-state.sh
  bash mac/field-baseline.sh
  ```
- **Act, by hand:** open a site in the browser; on the computer `curl -s https://api.ipify.org; echo` prints your
  own address. Write it down. If it prints nothing, the address service itself may be blocked on
  [a network that blocks a CDN at times](80-terms.md#t-cdn-blocking): use the script, which asks a second service.
- **Check:** `clean-state.sh` says `CLEAN`; `field-baseline.sh` ends with a baseline written (about 1 minute, at
  most about 4).
- **Expected:** your own address, the resolver websites see, which sites open directly, whether DNS answers look
  substituted (system resolver against DNS over HTTPS), the direct speed. It saves `baseline.env` for the later
  steps.
- **If unexpected:** `LEFTOVERS`: follow the fix it prints, or restart the computer. `NO DIRECT INTERNET`: the
  network itself, not a VPN. `NOT A BASELINE`: a VPN program still runs; quit it and run again.

<a id="field-links"></a>
### Step 2: every link from this network, no VPN app

- **Prepare:** VPN off as in step 1; `links.txt` in place. The script runs its own copies of the client programs,
  one test at a time.
- **Act, by script:**

  On the computer:
  ```
  bash mac/diagnose-links.sh ~/vpn-field/links.txt
  ```
  Add `--fingerprints firefox` to make it shorter.
- **Act, by hand:** in v2rayN select all servers, right-click, **Test real delay**.
- **Check:** the summary at the end, per link.
- **Expected:** per link: the port reachable (TCP); a plain TLS visit passed on to the camouflage site; a working
  tunnel per client and [fingerprint](80-terms.md#t-fingerprint), with the exit address and speed. By hand: a delay
  in milliseconds; `-1` means not working from here.
- **If unexpected:** the TLS visit is not passed on: the server side ([relay check](#reality-check)). TCP fails: the
  address is unreachable from this network. One fingerprint fails, others pass: use one that passes.
  `download HTTP 429` means the tunnel works and the download source refused more requests (a rate limit): count it
  as working.

<a id="field-clients"></a>
### Steps 3 to 5: each client app, one server and port at a time

- **Prepare:** v2rayN started, **Tun on**, one server and port selected, wait 10 seconds. No other VPN program.
- **Act, by script:**

  On the computer:
  ```
  bash mac/field-client-check.sh --label <SERVER_NAME>-443
  ```
  Repeat for each server and port, with a label that names what is selected.
  For the full picture of how the computer sends traffic (system proxy, running clients and their local ports, TUN
  routes, DNS, the address seen with and without the local proxy): `bash mac/proxy-state.sh`.
- **Act, by hand:** `curl -s https://api.ipify.org; echo` prints the server's address, not yours; then the DNS check
  of [Clients: DNS](20-clients.md#dns-set).
- **Check:** the one verdict at the end (about 1 minute).
- **Expected:** `VPN OK`.
- **If unexpected:** `UNSURE`: no baseline in the log folder; run [step 1](#field-baseline) first. `NOT VPN`
  (websites see your own address; the cause is printed: Tun off, two VPN programs at once, or a
  [core](80-terms.md#t-core) left over). `NO INTERNET` for every port of one server while another server works: the
  [relay check](#reality-check) for that server. `DNS LEAK`: lookups leave outside the tunnel; on macOS set a DNS
  server for Wi-Fi and run the check again with another label:

  On the computer:
  ```
  networksetup -setdnsservers Wi-Fi 1.1.1.1
  ```
  Undo it (for example for a hotel login page): `networksetup -setdnsservers Wi-Fi Empty`. Why, and the details:
  [Clients: DNS](20-clients.md#dns).

<a id="watch"></a>
### A failure that comes and goes

- **Prepare:** the VPN on with the client and link you want to watch; a second terminal window, with the folder line
  above.
- **Act, by script:**

  On the computer:
  ```
  bash mac/watch-vpn.sh --label <SERVER_NAME>-443 --relay <SERVER_NAME>=<SERVER_IP>:443:<CAMOUFLAGE_SITE>
  ```
  Leave it running while you use the VPN normally (30 minutes by default; `--duration 2h` for longer; Ctrl+C ends it
  earlier and keeps the log). Add one `--relay` per server.
- **Act, by hand:**

  On the computer:
  ```
  while true; do date; curl -s --max-time 8 https://api.ipify.org; echo; sleep 10; done
  ```
  Ctrl+C stops it. Note when the address disappears.
- **Check:** lines marked `<-- CHANGE`: where a failure starts and ends.
- **Expected:** every sample shows the server's address.
- **If unexpected:** a server's relay column fails at the same time: the server side (its camouflage site comes and
  goes; [change it](#camouflage)). The tunnel fails while every relay works: the client or the path to the server.

<a id="speed"></a>
## Speed: measure every mode the same way

There is no speed target here: your line, the server's own link and the distance to it set the numbers. What matters
is comparing modes measured the same way, so the difference shows what limits you.

<a id="speed-how"></a>
### How to measure

- One place, the same time of day for a comparison, nothing else downloading.
- **Every VPN app quit** in every mode except the one that measures a client app itself (an app on the computer
  would measure itself, not the router).
- One label per mode, for example `home-wifi` (no VPN, the baseline), `home-lan`, `travel-lan` (the computer on the
  travel router by cable), `travel-wifi`, `travel-novpn` (the travel router with Podkop stopped: the router's own
  cost), `client-app` (v2rayN on the computer, Tun on).
- The tests are small on purpose: every test through the VPN is also a connection to the server's camouflage site.
  Do not run large load tests through a server you rely on.

<a id="speed-run"></a>
### Run one mode

- **Prepare:** cables and Wi-Fi as the mode says; the computer's Wi-Fi off for a cable mode, so the test uses the
  cable.
- **Act, by script:**

  On the computer:
  ```
  bash mac/speed-test.sh --label travel-lan
  ```
  Three rounds, about 1 to 2 minutes. On a travel-router mode, in a second terminal window while the test runs:

  On the computer:
  ```
  bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/perf.sh -- --sample 10
  ```
- **Act, by hand:** open a large file download in the browser and read its speed; there is no by-hand way to get the
  same repeatable numbers.
- **Check:** the medians at the end of the log, and the CSV next to it.
- **Expected:** the address websites see is the server's in VPN modes and your own otherwise; at least one download
  source answered.
- **If unexpected:** a source that does not answer within 3 seconds is skipped and recorded as unreachable for that
  round (which sources a network blocks is itself a result). No source at all: the network or the VPN is down
  ([field check](#field-check)). A slow line is measured on the part that arrived within 10 seconds (`--seconds`),
  marked "time cap".

Other sources: `--url URL` (repeat for several). `mac/speed-series.sh --list` shows a guided series that walks a
fixed set of modes in one sitting.

<a id="speed-compare"></a>
### Compare and read the result

On the computer:
```
bash mac/speed-compare.sh
```

One table, a column per mode in the order measured (the latest run of each mode, so a rerun replaces a broken one;
`--all` merges every run), and a summary CSV for charts.

| What the numbers show | What limits the speed | What to try |
|---|---|---|
| The VPN modes close to the baseline without VPN | your own line | nothing to tune |
| `travel-novpn` close to the baseline, `travel-lan` well below | the VPN path: the server's link, its distance, or the router's processor | read `perf.sh` (next rows); try another server |
| `perf.sh`: sing-box near 100 % of one core while the speed stays flat | the travel router's processor | nothing on this router: it runs only the Vision link ([Router: Podkop settings](30-router.md#podkop-settings)); compare with `client-app` to confirm the router is the limit |
| `perf.sh`: the channel busy over 50 % | Wi-Fi channel load | another channel: 2.4 GHz the least used of 1, 6, 11; 5 GHz 36 to 48 ([Router: Wi-Fi](30-router.md#wifi)) |
| `travel-wifi` well below `travel-lan`, the device's link rate low | the Wi-Fi link to the device | the device closer, or 5 GHz only (separate names per band) |
| A cable mode stuck near 94 Mbit/s and `perf.sh` WAN link 100 | a 100 Mbit/s socket on the home router | try the travel router on the provider's line, if the line allows it ([Router: the uplink](30-router.md#uplink)); keep whichever is simpler when the VPN speed is the same |
| `client-app` above `travel-lan` | the router's processor or its path | the rows above |

<a id="load-test"></a>
### Capacity test (optional)

- **Prepare:** Docker running; the client program as a parameter (`--xray` or `--sing-box`); a test server, not one
  you rely on. Traffic counts against your line and the server's monthly traffic (1 GB through the VPN with
  `--direct` is about 2 GB).
- **Act, by script:** `bash mac/load-test.sh --bytes 1G --direct` pushes a chosen amount through a server from a
  container that runs the router's system, then the same downloads without the VPN; `--help` lists every option.
- **Act, by hand:** none that gives comparable numbers.
- **Check:** the `Status:` line and the two summary lines (VPN and direct).
- **Expected:** `Status: PASS: ... all requests succeeded`.
- **If unexpected:** `FAILED (HTTP 429)`: the download source limited requests
  ([Troubleshooting](50-troubleshoot.md#load-test-429)); `FAILED: no connection through the server`: check the server
  as in [Server health](#health).

Reading it: a big gap between the VPN line and the `--direct` line means the server or its route is the limit;
similar numbers mean your own internet is. A very low minimum per request while the median is fine points to stalls:
repeat at another time of day. Xray memory that grows after a large test and does not come back later would be a
leak. The test runs from where the computer is: whether the restrictive network slows the server shows only in tests
from inside it (the [probe machine](20-clients.md#probe) or the travel router there).

<a id="maintenance"></a>
## Maintenance recipes

Before any change that restarts Xray: the VPN on the computer must **not** run through that server (quit the client,
or connect through another server). Restarting Xray cuts a session that runs through it.

<a id="rotate-keys"></a>
### New keys and new links (a link may have leaked)

A link placed on any machine you do not control (a tester's, a friend's, the probe machine) counts as leaked once
that use is over.

- **Prepare:** the VPN on the computer not through this server. Know every place the old links are used (client
  apps, the travel router, config files).
- **Act, by script:**

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/rotate-keys.sh
  ```
  It replaces the [client ID](80-terms.md#t-client-id), the Reality key pair, the short ID and the XHTTP path; ports,
  camouflage site, firewall and SSH stay. It backs up the config, validates the new one with `xray run -test`, and
  puts the old one back if Xray rejects it or does not come up. The links are not printed.
- **Act, by hand:** copy the script and run it there.

  On the computer:
  ```
  scp -i <SSH_KEY> -o UserKnownHostsFile=<KNOWN_HOSTS> server/rotate-keys.sh root@<SERVER_IP>:/root/
  ```
  On the VPN server (as root):
  ```
  bash /root/rotate-keys.sh
  ```
- **Check:** read the new links in an SSH session and copy them into the password manager:

  On the VPN server (as root):
  ```
  cat /root/vpn-links.txt
  ```
  Then update every client app, the travel router's link ([Router: Podkop settings](30-router.md#podkop-settings)) and any config file.
- **Expected:** a client with a new link works; a client with an old link does not.
- **If unexpected:** the log says whether it rolled back; with a rollback the old links still work.
  [Server health](#health) and [the relay check](#reality-check).

Never re-run the server setup to change keys: it would also pick a new camouflage site.

<a id="tester-id"></a>
### A tester's own client ID, revoked after the test

The goal: each tester gets a client ID of their own, so one can be revoked without changing everyone's links.

**Not proven:** there is no script for this yet, and adding a second client ID by hand has not been tested here.
Until there is, give a tester a link only for the test, then [rotate the keys](#rotate-keys) when the test is over.

<a id="camouflage"></a>
### Change the camouflage site

Use it when [the relay check](#reality-check) says the server cannot reach its camouflage site. Keys and client IDs
stay; only the `sni` of the links changes.

- **Prepare:** the VPN on the computer not through this server.
- **Act, by script:** first see what it would pick (about 2 minutes; Xray is not touched; it stores its ranked list in
  `/var/lib/vpn-ninja`, which the next command uses): a ranked list of candidates
  from the server's own /24, sites that look like self-steal first.

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/find-camouflage.sh
  ```
  Then apply one (it asks `yes` first):

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/change-camouflage.sh -- --camouflage <CAMOUFLAGE_SITE>
  ```
  Without `-- --camouflage <CAMOUFLAGE_SITE>` it goes down the stored ranked list, skips the current site and any
  that does not answer three times in a row, and applies the first healthy one: about 30 seconds. `-- --dry-run`
  only finds and checks a site. It sets the new site in every Reality inbound, runs `xray run -test`, restarts Xray,
  proves that each port passes a visit on to the new site, and restores the backup if any step fails. It finishes
  even if the SSH session drops during the restart.
- **Act, by hand:** pick a new site from the stored list's first column
  (`cat /var/lib/vpn-ninja/camouflage-ranked-*.tsv`), then, with OLD and NEW the old and new names:

  On the VPN server (as root):
  ```
  cp /usr/local/etc/xray/config.json /root/config.bak; cp /root/vpn-links.txt /root/links.bak
  sed -i 's/OLD/NEW/g' /usr/local/etc/xray/config.json /root/vpn-links.txt
  xray run -test -c /usr/local/etc/xray/config.json && systemctl restart xray
  ```
  Undo if anything fails:
  ```
  cp /root/config.bak /usr/local/etc/xray/config.json; cp /root/links.bak /root/vpn-links.txt; systemctl restart xray
  ```
- **Check:** [the relay check](#reality-check) again; then `cat /root/vpn-links.txt` on the server, update the
  password manager and every client (in v2rayN: edit the server, SNI = the new name).
- **Expected:** every relay works; clients with the new `sni` connect.
- **If unexpected:** no healthy candidate: `-- --rescan` on `find-camouflage.sh` for a fresh scan. Why the
  camouflage site matters and how to choose one: [Server: the camouflage site](10-server.md#camouflage).

<a id="update-xray"></a>
### Update Xray

[Server health](#health) warns when a newer Xray release exists.

- **Prepare:** the VPN on the computer not through this server. A newer server can reject an older client without
  any error on the server: know which client versions you use (the travel router needs sing-box 1.14.5 or newer for
  current Xray servers).
- **Act, by script:** no script yet.
- **Act, by hand:** the official installer, as the server setup runs it.

  On the VPN server (as root):
  ```
  bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
  xray version
  xray run -test -c /usr/local/etc/xray/config.json && systemctl restart xray
  ```
- **Check:** [Server health](#health) and [the relay check](#reality-check); then from a client the
  [field check](#field-check), step 2 or 3.
- **Expected:** the new version, no warning, every client type still connects.
- **If unexpected:** a client that stopped working after the update: update that client first, or test it against
  the new version before updating the other servers.

**Not proven:** an in-place Xray update on a running server has not been done or tested with these scripts.

<a id="journal"></a>
### Journal size

[Hardening](10-server.md#harden) caps the system journal (200 MB and 90 days by default; `--journal-max` and
`--journal-days` change it).

- **Prepare:** nothing; the report is read-only.
- **Act, by script:**

  On the computer:
  ```
  bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/journal-report.sh
  ```
  It shows disk use and the caps, each journal file with the time span it covers (exactly what a cleanup by age can
  free), entries per day, and the top sources. Options after `--`: `--top N`, `--since YYYY-MM-DD`, and
  `--sieve 1h` (with `--source sshd` for one source) for a folded timeline.
- **Act, by hand:**

  On the VPN server (as root):
  ```
  journalctl --disk-usage
  journalctl --vacuum-time=14d
  ```
  The second line deletes archived journal files older than 14 days.
- **Check:** `journalctl --disk-usage` again.
- **Expected:** under the cap; no single source dominating.
- **If unexpected:** one source fills most of it: the report names it (for example firewall drop logging, which
  hardening switches off). No cap at all: run [hardening](10-server.md#harden) again (it changes only what differs).

<a id="renew"></a>
### Renew the server monthly

Advice, not a procedure.

- Pay monthly, by hand, before the period ends; set a reminder some days before.
- **Why monthly:** an address can be blocked at any time. With monthly billing the loss is at most one month, and you
  can move to a new server without a long contract. Change to a longer period only after about a month of real use
  from inside the restrictive network shows the address holds.
- **Check:** the hoster's billing page shows the next due date; [Server health](#health) still clean after it.
- A server you let lapse is suspended and then deleted by the hoster: its links die with it. Move every client and
  router to another server's links first.

<a id="hoster-logins"></a>
### Hoster logins into the password manager

Advice, not a procedure. Move every hoster login out of the browser's saved passwords into the password manager: the account email, the
password, the second-factor secret or recovery codes, and the root password for the hoster's emergency console.
Browser storage alone is lost with the browser profile or the computer. Links, keys and router passwords live there
too, never in chats or shared files (a test file of links is deleted after the test).

<a id="router-cleanup"></a>
### Travel router: storage and setup leftovers

- **Prepare:** the computer on the travel router's network.
- **Act, by script:**

  On the computer:
  ```
  bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/snapshot.sh
  bash mac/run-on-router.sh --router <ROUTER_LAN> --script router/cleanup.sh
  ```
  The first is read-only: storage, memory and anomalies with their thresholds. The second lists the setup leftovers;
  `-- --apply` removes them (never settings).
- **Act, by hand:** none; the scripts know which files the setup left.
- **Check:** the `Status:` line of each.
- **Expected:** `SNAPSHOT: no anomaly`; `LISTED: ... item(s) would be removed`, then with `-- --apply` `CLEANED`.
- **If unexpected:** an anomaly is listed with its threshold; details: [Router: cleanup](30-router.md#cleanup).

<a id="before-travel"></a>
## Before you travel into the restrictive network

Do these from a normal network, while every site and download still works:

1. **Two servers at two hosters**, both set up and checked ([Server: choose a hoster](10-server.md#hoster),
   [the second server](10-server.md#second-server)).
2. **Each address tested from inside** the restrictive network with the [probe machine](20-clients.md#probe-run) before you
   rely on it.
3. **Client apps** on the phone and the computer with every link imported, and the
   [field check](#field-check) passed once on your current network. Keep `~/vpn-field/logs` from it as the
   comparison.
4. **Offline copies:** the client programs for `diagnose-links.sh` (`--bin-dir`), the travel router's offline kit
   ([Router: kit](30-router.md#kit)), and this repository. Downloads from GitHub may be blocked inside.
5. **The travel router** set up, its settings backed up, and checked through the VPN ([Router: backup](30-router.md#backup)).
6. **The password manager** holds every link, the SSH key and its passphrase, the router passwords, the router
   backup, and every hoster login ([above](#hoster-logins)).
7. **Renewals** paid ahead of the travel dates, with a reminder for the next one ([above](#renew)).
8. **Known-good state recorded:** one [Server health](#health) log and one speed run per mode
   ([Speed](#speed)), so later numbers have something to compare with.

When a step fails after arrival: [Troubleshooting](50-troubleshoot.md#how-to-use).
