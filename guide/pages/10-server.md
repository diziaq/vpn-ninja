# The VPN server

For anyone who will rent and set up a VPN server alone: at the end you have a hardened server that runs Xray with two entry points, a checked camouflage site, and its two client links saved in your password manager.

The whole page takes about one hour per server. Do the procedures in order; each one says what must be true before the next.

**Where commands run.** Every command below runs in a terminal on [the computer](80-terms.md#t-computer), in the repository folder, unless its block says `On the VPN server (as root):` or `On the probe machine:`. Scripts that act on the server are started from the computer with `mac/run-on-server.sh`: it copies the script to the server, runs it there in an interactive session (so its questions reach you) and saves the whole session as one log on the computer.

<a id="root-shell"></a>
**A root shell on the server.** A block marked `On the VPN server (as root):` runs in an SSH session to the server. Open it from the computer (values as in [step 2](#computer)), run the block, and leave with `exit`:

On the computer:

```
ssh -i <SSH_KEY> -o UserKnownHostsFile=<KNOWN_HOSTS> root@<SERVER_IP>
```

Expected: a prompt that ends in `#`. If unexpected: `Permission denied (publickey)`: load the key with `ssh-add` ([step 2](#computer)); no answer at all: see [Troubleshooting: server](50-troubleshoot.md#server), or use the hoster's [emergency console](80-terms.md#t-emergency-console) with the console password.

**Not proven:** the computer-side scripts (`mac/*.sh`) on Linux or Windows; they were run only on macOS (they use the macOS `route` and `ssh-add` commands).

**Never** paste a password or a [VLESS link](80-terms.md#t-vless-link) into a chat, a ticket or a command line, or into a file anyone else can see. They live in your password manager. The one exception: a temporary file of links for a test script (`~/vpn-field/links.txt` on the computer, the probe package's `links.txt`), deleted right after the test.

Contents:

1. [Choose a hoster](#hoster)
2. [Prepare the computer](#computer)
3. [Buy the server and log in with an SSH key](#first-login)
4. [Prove both logins](#logins)
5. [Harden the server](#harden)
6. [Prove the address from inside the restrictive network](#prove-address)
7. [Set up Xray](#xray)
8. [Choose and verify the camouflage site](#camouflage)
9. [Save the links](#links)
10. [Check from the computer](#check)
11. [A second server at another hoster](#second-server)

<a id="hoster"></a>
## 1. Choose a hoster

A [hoster](80-terms.md#t-hoster) rents you the [VPN server](80-terms.md#t-vpn-server). The choice decides more than any setting: a whole address range of a hoster can be blocked from inside the [restrictive network](80-terms.md#t-restrictive-network), and nothing on the server fixes that.

**Prepare**

- A password manager, an email address you keep, and two-factor authentication for the hoster account.
- A normal internet connection without a VPN: hosters run fraud checks when you order and may refuse an order made through a VPN.

**Act**

By script: there is none; this is a choice. Weigh each candidate against these criteria:

| Criterion | Why |
|---|---|
| Not a big cloud provider | Big clouds are often throttled or fully blocked from inside restrictive networks. |
| Not owned in the restrictive country | Hosters there may be forbidden to host VPN servers. |
| A clean OS image: plain Ubuntu 24.04, 64-bit, no web server, no control panel | The scripts are proven on plain Ubuntu 24.04 only. A web server or panel holds port 443, which the VPN needs. |
| Monthly billing, ideally with a refund period | An address can be blocked later; you lose at most one month. A refund period covers the address test in [step 6](#prove-address). |
| A KVM virtual server (a full virtual machine, not a container) | `harden-server.sh` adds a swap file when memory is short; a container may not support swap. |
| Its address range (the /24, the 256 addresses that share the first three numbers) reachable from inside | Whole ranges of VPN-popular hosters are blocked. Prefer a hoster with positive reports from more than one kind of access network (home line and mobile), not one line only. |
| Terms that do not forbid a personal VPN | Otherwise the server can be closed without notice. |

**Check**

Read the hoster's order page for the OS images offered and the billing period, and its terms for "VPN".

**Expected**

One hoster that meets every row. For the [second server](#second-server), a second hoster on a different network and in a different country.

**If unexpected**

- No candidate meets every row: drop the refund period first, never the "not a big cloud" or "not owned in the restrictive country" rows.
- You cannot tell whether the range is reachable from inside: buy monthly and let [step 6](#prove-address) decide.

<a id="computer"></a>
## 2. Prepare the computer

**Prepare**

- This repository checked out on the computer; a terminal open in its folder.
- A folder for logs, `<LOG_DIR>`, for example `.private/logs` (the `.private/` folder is ignored by git).
- A path for the [SSH key](80-terms.md#t-ssh-key), `<SSH_KEY>`, for example `.private/vpn_servers`, and for the [known-hosts file](80-terms.md#t-known-hosts), `<KNOWN_HOSTS>`, for example `.private/work/known_hosts` (created on first contact).

**Act**

This step has no script; do the three parts in order.

**Part 1.** Create the SSH key once (skip this if you have one). Give it a passphrase and store the passphrase in the password manager:

On the computer:

```
mkdir -p .private
ssh-keygen -t ed25519 -f <SSH_KEY>
```

**Part 2.** Load the key once per login, so scripts do not ask for the passphrase again. On macOS:

On the computer:

```
ssh-add --apple-use-keychain <SSH_KEY>
```

**Part 3.** Every script takes its values as flags; a missing one is asked before anything runs, and each script prints one line with every value it uses. Environment variables named `VPN_<FLAG>` supply them too, so set them once per terminal window:

On the computer:

```
mkdir -p <LOG_DIR>
export VPN_KEY=<SSH_KEY> VPN_KNOWN_HOSTS=<KNOWN_HOSTS> VPN_LOG_DIR=<LOG_DIR>
export VPN_NAME=<SERVER_NAME> VPN_IP=<SERVER_IP>
```

To avoid typing the first `export` line in every window, copy `tools/templates/paths.env.example` to `.private/work/paths.env`, put your values in it, and run `source .private/work/paths.env` in each new window.

Every other page that starts a script assumes this step was done in the current terminal window.

**Check**

The `ssh-add` command answers.

**Expected**

`Identity added: <SSH_KEY> ...`

**If unexpected**

- `Bad passphrase`: copy the passphrase from the password manager again.
- `No such file`: the path in `<SSH_KEY>` is wrong, or the key does not exist yet: run `ssh-keygen` above.

<a id="first-login"></a>
## 3. Buy the server and log in with an SSH key

**Prepare**

- The hoster chosen in [step 1](#hoster); the computer prepared as in [step 2](#computer).

**Act**

In the hoster's panel: order the server, then install the OS: **Ubuntu 24.04 (64-bit)**, the plain image, no web server, no control panel. Leave any "init script" or "startup script" option off. Copy the root password the panel shows into the password manager and note the server's IPv4 address: that is `<SERVER_IP>`. Set `VPN_IP` to it (step 2).

By script: there is none for the first login; it needs the panel's password once.

By hand: copy the public half of your key to the server. It asks for the panel's root password once and records the server's fingerprint in the known-hosts file, so a later impostor is refused:

On the computer:

```
ssh-copy-id -i <SSH_KEY>.pub -o UserKnownHostsFile=<KNOWN_HOSTS> -o StrictHostKeyChecking=accept-new root@<SERVER_IP>
```

Then replace the panel's root password with a new long random one from the password manager (type it twice; nothing shows while typing). Save it as this server's console password: after [step 5](#harden) it works only in the hoster's emergency console, not over SSH.

On the computer:

```
ssh -t -i <SSH_KEY> -o UserKnownHostsFile=<KNOWN_HOSTS> root@<SERVER_IP> passwd
```

**Check**

Read the last line of each command.

**Expected**

- `ssh-copy-id`: `Number of key(s) added: 1`.
- `passwd`: `passwd: password updated successfully`.

**If unexpected**

- `REMOTE HOST IDENTIFICATION HAS CHANGED`: the OS was installed again, so the server has a new fingerprint. Remove the old one and repeat:

  On the computer:

  ```
  ssh-keygen -R <SERVER_IP> -f <KNOWN_HOSTS>
  ```

- `Permission denied`: wrong password; copy it again from the panel.

<a id="logins"></a>
## 4. Prove both logins

The key must log in, and the new root password must work, while SSH still accepts passwords. This is the last chance to prove the password before [hardening](#harden) turns password login over SSH off.

**Prepare**

- [Step 3](#first-login) done; the key loaded (`ssh-add`).

**Act**

By script:

On the computer:

```
bash mac/login-test.sh --password on
```

It logs in with the key without any question, then asks for the new root password once and logs in with it, with the key and every other way in removed (a test that could succeed another way proves nothing).

By hand: there is no safe by-hand version a novice can trust; an ordinary `ssh` may succeed with the key even when you meant to test the password.

Then take the "before" picture of the untouched server:

On the computer:

```
bash mac/check-server.sh
```

It tests ports 22, 443 and 8443 from your network and runs a read-only health report on the server.

**Check**

Read the lines starting with `PASS`, `FAIL` and `Status:`; each script prints the path of its log.

**Expected**

- `login-test.sh`: `PASS key login` and `PASS password login works`.
- `check-server.sh`: `Status: OK: ports open 1/3` (only SSH), with several server warnings: no baseline, password login on, no firewall, no fail2ban, journal without a cap. [Step 5](#harden) fixes all of them.

**If unexpected**

- `FAIL key login`: the key is not loaded or not on the server: repeat `ssh-add` ([step 2](#computer)) and `ssh-copy-id` ([step 3](#first-login)).
- `FAIL password login`: repeat the `passwd` command of [step 3](#first-login).
- `health check failed (exit 255)`: SSH failed; see the two lines above.
- A warning that the route goes through a tunnel: a VPN client on the computer is running; quit it, so the server sees your own network.

<a id="harden"></a>
## 5. Harden the server

The baseline makes the server look after itself: all updates, key-only SSH, a firewall, fail2ban, automatic security updates with a reboot at night when one is needed, a capped system journal, a swap file when memory is short, and traffic statistics.

**Prepare**

- [Step 4](#logins) passed (both logins proven).

**Act**

By script:

On the computer:

```
bash mac/run-on-server.sh --script server/harden-server.sh
```

It asks before each risky change: answer `y` each time (an unclear answer is asked again). Options for the server script go after `--`, for example `-- --reboot-time 03:30` (the default automatic reboot time is 04:00 server time).

Wait 2 minutes after it ends (it reboots 1 minute after the run when an update needs it), then prove that password login is off:

On the computer:

```
bash mac/login-test.sh --password off
```

It only asks the server which login methods it offers; nothing is typed.

By hand: there is no by-hand version a novice can do safely; a mistake in the SSH settings can lock you out of the server. The script refuses to switch passwords off unless your key is on the server, and checks the setting the SSH server really uses, not only the file it wrote.

**Check**

On the computer:

```
bash mac/check-server.sh
```

**Expected**

- `harden-server.sh`: `Status: COMPLETED (warnings: 0)`, then a reboot; SSH is back after about 2 minutes. A fresh image installs a few hundred updates in about 5 minutes; quiet periods are normal.
- `login-test.sh`: `PASS key login` and `PASS password login is off (server offers only: publickey)`.
- `check-server.sh`: `Status: OK: ports open 1/3, health snapshot taken, server warnings: 0`.

**If unexpected**

- `ERROR: ...` with the last lines of the package log: running the script again is safe; it changes only what differs from the wanted state.
- `password login is still offered`: do not continue; run `harden-server.sh` again and read its SSH section.
- SSH does not come back after 5 minutes: open the hoster's emergency console and log in as root with the console password from [step 3](#first-login).

**Not proven:** Debian 12, which the script's header names as supported; it ran only on Ubuntu 24.04.

<a id="prove-address"></a>
## 6. Prove the address from inside the restrictive network

Before you install the VPN, find out whether the server's address is usable from inside the restrictive network at all. A filter may block the address, or let a connection start and then freeze it after the first few kilobytes. A temporary test web server on the VPN server serves an 8 MB file; the [probe machine](80-terms.md#t-probe-machine) downloads it three ways.

Do this for every server whose address range has not passed this test before. Skip it only for a second server in the very same /24 as one that passed; a different /24, even at the same hoster, needs its own test.

**Prepare**

- [Step 5](#harden) done.
- A session on the probe machine: a Windows computer inside the restrictive network that you reach remotely, without admin rights. How to reach it and copy files there: [Clients: reach the probe machine](20-clients.md#probe-reach).
- The refund period of the hoster still running, if it has one.

**Act**

By script, first the test web server:

On the computer:

```
bash mac/run-on-server.sh --script server/test-web-start.sh
```

It starts two web servers as system services (port 80, and port 443 with a self-signed certificate), opens exactly those two ports in the firewall and records which rules it added.

Then build the probe package:

On the computer:

```
bash tools/build-ru-probe.sh phase2a-EXECUTED
```

It writes `dist/probe-phase2a-win-ru.zip` and adds a checksum-verified Xray (the address test itself does not use it). Copy the zip to the probe machine; right-click it → Properties → tick **Unblock** if shown → OK, then right-click → **Extract All**. In the extracted folder, open `servers.txt` and add one line with a label, the address and a note, for example `s1  <SERVER_IP>  new-server`. Ignore the README in the zip; this page replaces it.

On the probe machine: double-click `3-RUN-SERVER-CHECK.cmd`. It takes 3 to 5 minutes per server and opens the `evidence` folder at the end. Copy the newest `EVIDENCE-phase2a-ipcheck-....txt` back to the computer.

By hand, on the probe machine in a PowerShell window (`curl.exe`, not PowerShell's `curl`):

On the probe machine:

```
curl.exe -s -o NUL -m 25 -w "%{http_code} %{size_download}\n" http://<SERVER_IP>/test.bin
curl.exe -s -k -o NUL -m 25 -w "%{http_code} %{size_download}\n" https://<SERVER_IP>/test.bin
```

Run each line three times, 10 seconds apart.

When the result is in, stop the test web server (Xray needs port 443):

On the computer:

```
bash mac/run-on-server.sh --script server/test-web-stop.sh
```

**Check**

Read the `Verdict for server ...` line of the evidence file, or the numbers of the by-hand commands.

**Expected**

- `test-web-start.sh`: `TEST SERVER RUNNING`.
- The probe: `PASS: IP usable, continue with VPN setup`. By hand: `200 8000000` every time.
- `test-web-stop.sh`: `TEST SERVER STOPPED`; ports 80 and 443 free again, the firewall back as before.

**If unexpected**

| Verdict | Meaning | What to do |
|---|---|---|
| `FROZEN` (by hand: a few kilobytes, then a time-out) | The address is throttled. | Ask the hoster for an address in another range, or cancel within the refund period. |
| `BLOCKED` (by hand: no connection) | The address is unreachable from this line. | As for `FROZEN`. |
| `UNSTABLE` | Works sometimes. | Run the probe again later before you decide. |
| `NO TEST SERVER` | The test web server is not running. | Run `test-web-start.sh` again, then the probe. |

**Not proven:** a probe machine other than Windows; the package is PowerShell 5.1 and `curl.exe`. **Not proven:** this test web server (`test-web-start.sh` as it is now) together with this probe package: each was run on a real server, but never the two together.

<a id="xray"></a>
## 7. Set up Xray

`setup-server.sh` installs Xray with two entry points, both [VLESS](80-terms.md#t-vless) with [Reality](80-terms.md#t-reality): [Vision](80-terms.md#t-vision) on TCP port 443 (the main one) and [XHTTP](80-terms.md#t-xhttp) on TCP port 8443 (the backup). It picks a [camouflage site](80-terms.md#t-camouflage-site) among the server's neighbours, opens both ports, checks that Xray itself serves them, and writes the two client links to `/root/vpn-links.txt` on the server only. It never prints them. How the parts work together: [How it works: Reality](01-how-it-works.md#reality).

**Prepare**

- [Step 5](#harden) done (the script refuses to run without the baseline).
- Port 443 free: the test web server of [step 6](#prove-address) stopped.

**Act**

By script:

On the computer:

```
bash mac/run-on-server.sh --script server/setup-server.sh
```

It scans the server's own /24 for a site that answers TLS 1.3 with HTTP/2 and whose name points back to its own address (about 1 minute), and takes the first one that qualifies.

By hand: there is no by-hand version a novice can do safely; the configuration has keys, a client ID and Reality settings that must agree with the links.

**Check**

Read the end of the output; then the next step checks the camouflage site.

**Expected**

`Xray itself listens on 443 (Vision) and 8443 (XHTTP)` and `Client links written to /root/vpn-links.txt`.

**If unexpected**

- `port 443 is held by '...'`: another program holds the port. If it is the test web server, run `test-web-stop.sh` ([step 6](#prove-address)). Otherwise the image was not plain: install the plain image again.
- `no neighbour camouflage site found`: choose a site yourself as in [step 8](#camouflage), then give it:

  On the computer:

  ```
  bash mac/run-on-server.sh --script server/setup-server.sh -- --fallback-sni <CAMOUFLAGE_SITE>
  ```

- Running it a second time shows the existing setup and changes nothing. To get new keys later, use key rotation ([Operate: rotate keys](40-operate.md#rotate-keys)), never a fresh setup.

<a id="camouflage"></a>
## 8. Choose and verify the camouflage site

For every incoming connection, the server first opens a connection to the camouflage site. A visitor without your key is passed on to the real site and sees its real certificate. If the server cannot reach the site, every client handshake hangs while Xray still looks healthy. So the site must stay reachable from the server, and must tolerate one connection per client connection.

Prefer a **[self-steal-like](80-terms.md#t-self-steal-like)** neighbour: a small one-page site on its owner's own domain, with a trusted certificate, built for this kind of traffic. A busy real business site, or another customer's server under the hoster's default name, can ban or lose your server's traffic.

**Prepare**

- [Step 7](#xray) done.
- No VPN client on the computer connected through this server: the change below restarts Xray, which would cut your own SSH session.

**Act**

By script, first check what the server has now:

On the computer:

```
bash mac/run-on-server.sh --script server/reality-check.sh
```

It changes nothing. It checks the camouflage name lookup, the site from the server over IPv4 and IPv6, and that a plain TLS visit to each port is passed on to the site.

Then list the candidates, ranked (self-steal-like first, then a trusted certificate with time left, then the fastest). It reads one TLS answer per address of the server's /24 and no wider:

On the computer:

```
bash mac/run-on-server.sh --script server/find-camouflage.sh
```

If the current site is not the best self-steal-like candidate, move to that one. First a dry run, which only finds and checks the site:

On the computer:

```
bash mac/run-on-server.sh --script server/change-camouflage.sh -- --camouflage <CAMOUFLAGE_SITE> --dry-run
```

Then apply it; it asks before it changes anything:

On the computer:

```
bash mac/run-on-server.sh --script server/change-camouflage.sh -- --camouflage <CAMOUFLAGE_SITE>
```

It keeps the keys and client IDs, backs up the configuration, sets the new site, tests the configuration, restarts Xray and proves that each port passes a TLS visit on to the new site. On any failure it restores the backup. In the links only the `sni=` value changes.

By hand, to judge a site yourself before you give it to a script:

On the VPN server (as root):

```
echo | timeout 8 openssl s_client -connect <CAMOUFLAGE_SITE>:443 -servername <CAMOUFLAGE_SITE> -tls1_3 -alpn h2 2>/dev/null | grep -E 'TLSv1.3|ALPN protocol'
getent ahostsv4 <CAMOUFLAGE_SITE>
```

**Check**

Run `reality-check.sh` again after any change.

**Expected**

- `reality-check.sh`: `OK: every Reality port passes a TLS visit on to its camouflage site` and `Status: OK`.
- `find-camouflage.sh`: at least one candidate with `self-steal-like: yes`.
- `change-camouflage.sh`: exit 0 with the new site proven on both ports.
- By hand: `TLSv1.3` and `ALPN protocol: h2` both shown, and the name's address in the same /24 as `<SERVER_IP>`.

**If unexpected**

- `reality-check.sh` reports that the camouflage site cannot be reached from this server: move to another candidate with `change-camouflage.sh` as above.
- `find-camouflage.sh` finds no candidate (exit 1): there is no neighbour site; give a site with `--camouflage` that passes the by-hand check.
- The SSH session closed during `change-camouflage.sh`: the script finishes on the server anyway; run `reality-check.sh` to see the result, and run the same `change-camouflage.sh` command again if a port does not relay.

Never run load tests through a server's camouflage site: each test connection is also a connection to the site, and a small site may ban the server for it.

**Not proven:** self-steal on your own domain (your own certificate and a small web server on the VPN server itself as the camouflage site); this project kept to neighbour sites. Giving `--camouflage` to `setup-server.sh` on a fresh server was tested only in a container, not on a real server.

<a id="links"></a>
## 9. Save the links

**Prepare**

- [Step 8](#camouflage) done, so the links carry the final camouflage name.
- The password manager open, with an entry for this server.

**Act**

By script: there is none, on purpose. Scripts never print links, and `run-on-server.sh` saves its whole session to a log.

By hand: show the file in an SSH session that is not logged:

On the computer:

```
ssh -t -i <SSH_KEY> -o UserKnownHostsFile=<KNOWN_HOSTS> root@<SERVER_IP> cat /root/vpn-links.txt
```

Copy each of the two lines into the password manager under this server: the one ending in `-vision` (port 443) is the main link, the one ending in `-xhttp` (port 8443) the backup. Then clear the terminal window.

**Check**

Open the password manager entry and count the lines.

**Expected**

Two links, each starting with `vless://`, one with `:443?`, one with `:8443?`.

**If unexpected**

- `No such file`: [step 7](#xray) did not finish; run it again.
- A link was pasted somewhere else (a chat, a file, a machine you do not control): treat it as leaked and rotate the keys ([Operate: rotate keys](40-operate.md#rotate-keys)).

Share a link only with people you trust, and only to their own devices. A link placed on a machine you do not control counts as leaked once you are done with it: rotate the keys then ([Operate: rotate keys](40-operate.md#rotate-keys)). There is no per-person [client ID](80-terms.md#t-client-id) yet: no script creates one, so every device shares the same links and one leak means new links for everyone ([Operate: a tester's own client ID](40-operate.md#tester-id)).

How to put the links into client apps: [Clients: add a link](20-clients.md#v2rayn-add).

<a id="check"></a>
## 10. Check from the computer

**Prepare**

- [Step 9](#links) done.
- No VPN client running on the computer.

**Act**

By script:

On the computer:

```
bash mac/check-server.sh
```

By hand: test that the three ports answer (`-G 5`: give up connecting after 5 seconds, as `check-server.sh` does on macOS):

On the computer:

```
nc -z -G 5 <SERVER_IP> 22
nc -z -G 5 <SERVER_IP> 443
nc -z -G 5 <SERVER_IP> 8443
```

**Check**

The `Status:` line of the script, or `succeeded` from each `nc` line.

**Expected**

`Status: OK: ports open 3/3, health snapshot taken, server warnings: 0`.

On the next day, run `check-server.sh` again: the automatic updates show a run from that morning, `Pending (full upgrade): 0 packages`, warnings 0. A warning that a newer Xray exists is information, not a fault.

**If unexpected**

- Ports open fewer than 3/3: run `reality-check.sh` ([step 8](#camouflage)); it shows Xray's service state, its last log lines and each port.
- Server warnings above 0: read the warning lines at the top of the health report in the log; regular checks and fixes are on [Operate: health](40-operate.md#health).
- The link works from the computer but not from inside the restrictive network: test the tunnel from the probe machine ([Clients: running the probe](20-clients.md#probe-run)), and see [Troubleshooting: a download stops](50-troubleshoot.md#download-freeze).

<a id="second-server"></a>
## 11. A second server at another hoster

One server is one point of failure: its address can be blocked, or its camouflage site can go. Clients that hold links to two servers switch to the other one by themselves (the travel router's automatic choice, or a second profile in a client app).

**Prepare**

- The first server passed the tunnel test and the monitor from the probe machine ([Map: stage 3](00-map.md#stage-prove), [Clients: run the tests](20-clients.md#probe-run)).
- A second hoster that meets [step 1](#hoster), on a different network and in a different country from the first.
- A new `<SERVER_NAME>` and `<SERVER_IP>`: set `VPN_NAME` and `VPN_IP` to the second server's values ([step 2](#computer)).

**Act**

By script: repeat [steps 3 to 10](#first-login) for the second server, with the same SSH key. Do [step 6](#prove-address) in any case: a new hoster means a new address range.

By hand: as in each step.

**Check**

`bash mac/check-server.sh` for each server, with its own `VPN_NAME` and `VPN_IP`.

**Expected**

Both servers `Status: OK: ports open 3/3, health snapshot taken, server warnings: 0`; four links in the password manager, two per server.

**If unexpected**

As in the step that failed.

**Not proven:** a second server at a second hoster; this project set up two servers with these steps, but both at the same hoster.
