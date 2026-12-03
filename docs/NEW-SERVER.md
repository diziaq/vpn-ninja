# New VPN server: from order to working VPN

For the user setting up a server alone. Each step: what to run, why, what success and failure look like.
Built from the run on server C (2026-12-02/03); improved after every finding. Takes about 1 hour.

**Where commands run:** Terminal on the Mac, in the [repository folder](#g-repo). Every script writes a log to
[`.private/evidence-raw/`](#g-evidence) and prints its path: send that path to [the agent](#g-agent) after each step; it reads the log,
records the result and commits.

**Never** paste passwords or [`vless://` links](#g-links) into a chat, a file or a command line.

## Glossary

| Term | What it is | Where it comes from |
|---|---|---|
| <a id="g-repo"></a>repository folder | This project on the Mac; every command runs from it. | `git clone`; set-up notes: `tools/templates/README.md`. |
| <a id="g-private"></a>`.private/` | Folder of real values, never in git (layout: [PRIVATE-FOLDER.md](PRIVATE-FOLDER.md)). | Restored from your backup, or built from `tools/templates/`. |
| <a id="g-key"></a>`.private/secrets/vpn_servers` / `.pub` | The SSH key pair for all our servers: the private key (has a passphrase) stays on the Mac, the `.pub` half goes onto each server. | Created once, on 2026-11-05: `ssh-keygen -t ed25519 -C vpn-servers -f .private/secrets/vpn_servers`. Back up both files and the passphrase in the password manager. Do **not** create a new one per server. |
| <a id="g-known"></a>`.private/known_hosts` | Fingerprints of our servers; a changed fingerprint makes SSH refuse (protects against an impostor). | Filled automatically at the first connection (step 3). |
| <a id="g-evidence"></a>`.private/evidence-raw/` | One log per script run, with real addresses. | Written by the Mac scripts; the agent puts redacted copies into `evidence/`. |
| <a id="g-pm"></a>password manager | Your own vault: root/console passwords, `vless://` links, the key passphrase, hoster logins. | Yours; the only place for secrets. |
| <a id="g-agent"></a>the agent | Claude Code opened in the repository folder. | Reads logs, records results, commits, builds Russian-PC packages. |
| <a id="g-panel"></a>hoster panel | The hoster's website (e.g. Time4VPS client area): OS install, root password, emergency console. | Your hoster account. |
| <a id="g-console"></a>console password | The server's root password, used only in the panel's emergency console when SSH is broken. | Set in step 4. |
| <a id="g-links"></a>`vless://` links, `/root/vpn-links.txt` | The two client links of a server (Vision on 443, XHTTP on 8443); whoever has them can use the VPN. | Written by `setup-server.sh` on the server (step 11); copied into the password manager (step 12). |
| <a id="g-camo"></a>camouflage site | A real website next to our server whose identity the VPN borrows, so traffic looks like a visit to it. | Picked by `setup-server.sh` (step 11). |
| <a id="g-rupc"></a>Russian PC | A computer in Russia reached over Remote Desktop, used to test from a Russian connection. | Packages for it: `windows/`. |
| <a id="g-scripts"></a>`mac/*.sh`, `server/*.sh` | Our scripts: `mac/` ones run on the Mac; `server/` ones are uploaded and run by `mac/run-on-server.sh`. | This repository; tested in Docker (`tools/test/`). |

## 0. Once per Terminal window

```
cd ~/FT/project/public/vpn-ninja    # the repository folder
N=B; IP=203.0.113.10
ssh-add --apple-use-keychain .private/secrets/vpn_servers
```

`N` is a short name for the server (A, B, C...), `IP` its IPv4 from the hoster panel; all later commands use them.
The last line loads the [SSH key](#g-key) once (asks for its passphrase only the first time; the Keychain keeps it).

- Success: `Identity added: .private/secrets/vpn_servers`.
- Failure: "Bad passphrase": take it from the [password manager](#g-pm).

## 1. Install the OS ([hoster panel](#g-panel))

Choose **Ubuntu 24.04 (64-bit)**, plain image: no web server, no control panel. Leave **"Run Init Script" unticked**.
Copy the **root password** the panel shows into the password manager, and note the IPv4 and hostname.

The scripts are tested on plain Ubuntu 24.04; a panel or web server would take port 443, which the VPN needs.

- Success: the panel says the install finished (about 3 minutes on Time4VPS).

## 2. Register the server (agent)

Tell the agent: "new server `<N>`, IP, hostname". It adds them to [`.private/`](#g-private)`servers.md` and
`.private/redact-map.tsv`, so logs about the server never reach git with the real address.

- Success: the agent confirms that a test line redacts to `<SERVER_<N>_IP>`.

## 3. Put the SSH key on the server

```
ssh-copy-id -i .private/secrets/vpn_servers.pub -o UserKnownHostsFile=.private/known_hosts -o StrictHostKeyChecking=accept-new root@$IP
```

Asks for the **root password** once (from step 1) and copies only the public key to the server. It also records the
server's fingerprint in [`.private/known_hosts`](#g-known), so a later impostor would be refused.

- Success: `Number of key(s) added: 1`.
- Failure: `REMOTE HOST IDENTIFICATION HAS CHANGED` (the OS was reinstalled): run
  `ssh-keygen -R $IP -f .private/known_hosts`, then repeat. `Permission denied`: wrong password, copy it again from the panel.

## 4. Replace the root password

```
ssh -t -i .private/secrets/vpn_servers -o UserKnownHostsFile=.private/known_hosts root@$IP passwd
```

Type a new long random password from the password manager twice (nothing shows while typing); save it as this
server's [**console password**](#g-console). The panel's password may sit in an email; the new one is only for the hoster's
emergency console, because step 7 turns password login over SSH off.

- Success: `passwd: password updated successfully`.

## 5. Prove both logins work

```
bash mac/login-test.sh $N $IP --password on
```

Checks that the key logs in without questions, then asks for the **new** root password once and logs in with it,
with the key and every other way in removed. It is the last chance to prove the password while SSH still accepts it.

- Success: `PASS key login` and `PASS password login works`.
- Failure: `FAIL key login`: repeat step 3. `FAIL password login`: repeat step 4.

## 6. First check (untouched system)

```
bash mac/check-server.sh $N $IP
```

Tests ports 22, 443 and 8443 from your network and takes a read-only health snapshot: the "before" picture.

- Success: `Status: OK: ports open 1/3` (only SSH), and several warnings: baseline not applied, password login on,
  no firewall, no fail2ban, journal without a cap. Step 7 fixes all of them.
- Failure: `health check failed (exit 255)`: SSH failed, see step 0 and step 3.

## 7. Baseline: updates and security

```
bash mac/run-on-server.sh $N $IP server/harden-server.sh
```

Installs all updates and sets up what keeps the server safe without attention: key-only SSH, firewall (SSH only
for now), fail2ban, automatic security updates with a nightly reboot when needed, journal size cap, swap,
traffic statistics. It asks before each risky change: **answer `y`** each time (an unclear answer is asked again).

- Success: `Status: COMPLETED (warnings: 0)`, then a reboot in 1 minute; SSH is back after about 2 minutes.
  A fresh image installs a few hundred updates (C: 342, about 5 minutes; quiet periods are normal).
- Failure: `ERROR: ...` with the last lines of the package log: send the log path. Running it again is safe.

## 8. Prove password login is off

Wait 2 minutes after step 7, then:

```
bash mac/login-test.sh $N $IP --password off
```

Asks the server which login methods it offers, without typing anything.

- Success: `PASS key login` and `PASS password login is off (server offers only: publickey)`.
- Failure: `password login is still offered`: send the log; do not continue.

## 9. Check after the reboot

```
bash mac/check-server.sh $N $IP
```

- Success: `Status: OK: ports open 1/3, health snapshot taken, server warnings: 0`; the new kernel is running.

## 10. Phase 2a (optional): is the address usable from Russia?

Do it for a server at a **new hoster** (it found throttled addresses before); skip it for a second server at a
hoster whose address already passed (C was skipped: A at the same hoster passed). It needs a [Russian-PC](#g-rupc) session.

```
bash mac/run-on-server.sh $N $IP server/test-web-start.sh
```

Starts a temporary web server with an 8 MB file and opens ports 80 and 443. Then the agent builds the Russian-PC
package (`windows/phase2a-...`); run it there and send back its evidence file. Afterwards:

```
bash mac/run-on-server.sh $N $IP server/test-web-stop.sh
```

- Success: start prints `TEST SERVER RUNNING`; the Russian PC reports `PASS`; stop prints `TEST SERVER STOPPED`
  and closes exactly the ports the start opened.
- Failure: the Russian PC reports `FROZEN` or `BLOCKED`: the address is unusable; ask the hoster for another
  address or a refund (within its refund period).

## 11. Install the VPN (Xray)

```
bash mac/run-on-server.sh $N $IP server/setup-server.sh
```

Installs Xray with two entry points (Vision on 443, XHTTP on 8443), picks a [camouflage site](#g-camo) among the server's
neighbours (about 1 minute), opens both ports and checks that Xray itself serves them. The links are written to
the server only, never printed.

- Success: `Xray itself listens on 443 (Vision) and 8443 (XHTTP)` and `Client links written to /root/vpn-links.txt`.
  New names (the camouflage site) appear: the agent adds them to the private map before committing.
- Failure: `port 443 is held by '...'`: run the stop command from step 10. No camouflage site found: the agent
  gives the command again with `--fallback-sni` and a chosen site.

## 12. Save the links

```
ssh -t -i .private/secrets/vpn_servers -o UserKnownHostsFile=.private/known_hosts root@$IP cat /root/vpn-links.txt
```

Shows the two `vless://` lines on screen only (this session is not logged). Copy each into the password manager
under this server: Vision (443) is the main one, XHTTP (8443) the backup.

## 13. Final check

```
bash mac/check-server.sh $N $IP
```

- Success: `Status: OK: ports open 3/3, health snapshot taken, server warnings: 0`.

## 14. Load test (being built)

Will push a chosen amount (e.g. 1 GB) through the server the way the router does (sing-box on Linux arm64 in Docker).

## 15. Next day

```
bash mac/check-server.sh $N $IP
```

- Success: `Last install run` shows a result from that morning, `Pending (full upgrade): 0 packages`, warnings 0.
  A warning `Xray ... installed, ... released` only means a newer Xray exists; the agent decides about updating.
