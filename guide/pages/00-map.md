# Map: the parts and the journey

For anyone starting out: at the end you know every part of the system, the order in which to build it, and which stage you are in now.

<a id="parts"></a>
## The parts

| Part | What it does | Where it is | Page |
|---|---|---|---|
| [The computer](80-terms.md#t-computer) | Runs the repository's scripts and the SSH sessions to the servers. Has a terminal with bash; the `mac/` scripts are tested on macOS. | With you | [Clients](20-clients.md#v2rayn) |
| [The VPN server](80-terms.md#t-vpn-server) (two of them) | Runs [Xray](80-terms.md#t-xray) with [VLESS](80-terms.md#t-vless) + [Reality](80-terms.md#t-reality). Your traffic leaves to the internet from here. Two servers at two different hosters, in different countries and networks, so one blocked address or one failed hoster does not cut you off. | Rented, outside the [restrictive network](80-terms.md#t-restrictive-network) | [Server](10-server.md#hoster) |
| [The camouflage site](80-terms.md#t-camouflage-site) | A real website, owned by someone else, whose identity each VPN server borrows. The server contacts it for every connection. | Near the VPN server | [Server](10-server.md#camouflage), [How it works](01-how-it-works.md#camouflage) |
| Client apps | Carry one device's traffic through the VPN server: v2rayN on the computer; a VLESS app on the phone. | On each device you use away from the travel router | [Clients](20-clients.md#client-choice) |
| [The travel router](80-terms.md#t-travel-router) | A small router with [OpenWrt](80-terms.md#t-openwrt) and [Podkop](80-terms.md#t-podkop). Every device on its Wi-Fi goes through the VPN server without an app. Proven on: GL-MT3000. | Between your devices and the local internet | [Router](30-router.md#overview) |
| [The home router](80-terms.md#t-home-router) | The box on the provider's line. The travel router plugs into one of its LAN sockets. | At the place you stay | [Router](30-router.md#uplink) |
| [The probe machine](80-terms.md#t-probe-machine) | A computer inside the restrictive network, reached remotely, without admin rights. It tests addresses and tunnels from the inside before you rely on them. | Inside the restrictive network | [Clients](20-clients.md#probe) |
| [The password manager](80-terms.md#t-password-manager) | The only place for secrets: `vless://` links, root and console passwords, the SSH key passphrase, hoster logins. | Yours | [Server](10-server.md#logins) |

<a id="chain"></a>
## How the parts connect

Traffic from a device behind the travel router:

```
 phone, computer ──Wi-Fi──> travel router ──cable──> home router ──> provider + filter ──> internet links
                            (OpenWrt, Podkop)                        (restrictive network)        │
                                                                                                 v
                    websites <── VPN server (Xray: VLESS + Reality) <──────────── tunnel ────────┘
                                         │
                                         └──> camouflage site (contacted for every connection)

 probe machine (inside the restrictive network) ── tests ──> VPN server
```

A device away from the travel router runs a client app instead; the rest of the chain is the same. Each link and
what can break it: [How it works](01-how-it-works.md#chain).

<a id="gates"></a>
## The rule: prove each part before you rely on it

The journey is built in stages. Each stage ends with a [gate](80-terms.md#t-gate): a yes/no question with a pass
criterion. Two rules decide the order:

- The cheapest question that can stop the whole plan goes first. A "no" early saves the money and time of every
  later stage.
- Spend money and time on the next stage only after the current gate passes. A "no" sends you back to the fix
  listed for that gate, not forward.

Keep each gate's result: every script writes one log file. Keep those logs with the date you ran them.

<a id="journey"></a>
## The journey

| Stage | Question it answers | Done when | Page |
|---|---|---|---|
| 1. [Prepare](#stage-prepare) | Can you test from inside the restrictive network? | The probe machine passes its gate. | [Clients](20-clients.md#probe-gate) |
| 2. [Servers](#stage-servers) | Can the inside reach a server address, and is the server set up? | Address test passes from the probe machine; server set up and checked. | [Server](10-server.md#prove-address) |
| 3. [Prove from inside](#stage-prove) | Does the tunnel survive the filter, reliably? | Tunnel test and monitor pass from the probe machine. | [Clients](20-clients.md#probe-run) |
| 4. [Clients](#stage-clients) | Do your own devices work through the server? | Each device shows the server's address and loads blocked sites. | [Clients](20-clients.md#check-address) |
| 5. [Router](#stage-router) | Do devices behind the travel router work without an app? | Router checks pass; a spare unit is set up. | [Router](30-router.md#guided-setup) |
| 6. [Operate](#stage-operate) | Does it keep working? | Regular checks pass; renewals and keys are in order. | [Operate](40-operate.md#checks) |

The second VPN server follows stage 3 of the first: buy it only after the first one passed from inside, then run
stages 2 and 3 for it too ([Server: the second server](10-server.md#second-server)).

<a id="stage-prepare"></a>
### Stage 1: Prepare (outside the restrictive network)

Do this from an ordinary network, before you depend on the VPN.

**Gate: is the probe machine usable and representative?** Pass when all hold
([procedure](20-clients.md#probe-gate)):
- the test tools run on it without admin rights;
- the remote session to it stays up for two hours or more;
- its traffic leaves through an ordinary local provider of the restrictive network, not a data center or a foreign proxy;
- some [blocked sites](80-terms.md#t-blocked-site) fail on it without a tunnel, which proves the filter is applied on its line.

If it fails: other people's phones inside the restrictive network become the probes, used earlier and more often.

Where are you:
- [ ] The repository is on the computer and its scripts run there.
- [ ] A password manager is ready, and the [SSH key](80-terms.md#t-ssh-key)'s passphrase is in it ([how to make the key](10-server.md#computer)).
- [ ] You can reach the probe machine remotely ([Clients: the probe machine](20-clients.md#probe-reach)).
- [ ] The probe machine passed the gate above.

<a id="stage-servers"></a>
### Stage 2: Servers

Choose a hoster by its criteria ([Server: choose a hoster](10-server.md#hoster)), rent monthly, harden the
operating system, test the server's address from the probe machine **before** you install the VPN on it, then set
up Xray, check the camouflage site and copy the two links into the password manager. Steps:
[Server: harden](10-server.md#harden), [prove the address](10-server.md#prove-address), [Xray](10-server.md#xray).

**Gate: is the server's address usable from inside, and is the server set up?** Pass when:
- from the probe machine the server's ports open, and a large download completes without a freeze;
- the hardening and setup scripts finish without a failure in the `Status:` line of their logs;
- each port passes a visit on to its camouflage site.

If the address fails: a new address from another range, or another hoster that meets the criteria, then test again.

Where are you:
- [ ] A hoster chosen by the criteria; monthly billing.
- [ ] The address passed the test from the probe machine.
- [ ] Key-only SSH works; password login is off.
- [ ] Xray is set up; both links are in the password manager.
- [ ] The camouflage check passes on both ports.

<a id="stage-prove"></a>
### Stage 3: Prove the tunnel from inside

The main go/no-go. One "it connected" proves little: failures are often partial (the first page loads, a big file
freezes; it works at noon and not in the evening). The probe machine runs the client in local proxy mode only: a
full-tunnel VPN there would cut the remote session.

**Gate: does the tunnel survive the filter?** Pass when:
- websites see the server's address, not the probe machine's;
- repeated requests in a row pass, not only the first;
- a large download completes;
- at least one variant (a link with one browser [fingerprint](80-terms.md#t-fingerprint)) passes the tunnel test;
  prefer a [Vision](80-terms.md#t-vision) variant, the only one the travel router uses;
- the blocked sites you need are reached through the tunnel;
- a monitor of at least 3 hours, including at least 1 hour of the evening peak, shows at least 97 % success
  and no outage of 1 hour or more (cycles where the probe machine's own line was down are not counted).

If it fails, try in this order, up to three rounds: another fingerprint, the other variant
([XHTTP](80-terms.md#t-xhttp)), another camouflage site, a new address from another range, another hoster.

Where are you:
- [ ] Tunnel test from the probe machine passed for this server.
- [ ] Monitor passed, evening included.
- [ ] Links used on a machine you do not control were replaced afterwards (keys rotated).
- [ ] Same for the second server, at a second hoster.

<a id="stage-clients"></a>
### Stage 4: Clients

Install a client app on each device you will use away from the travel router, import a link, and check it.
Steps: [Clients: v2rayN](20-clients.md#v2rayn), [the phone](20-clients.md#phone).

**Gate: does each device go through the server?** Pass when, with the app on:
- websites see the server's address;
- blocked sites load;
- site name lookups do not go around the tunnel (no [DNS leak](80-terms.md#t-dns-leak));
- after the app is quit, nothing of it stays (no leftover proxy, route or process).

Where are you:
- [ ] The computer passes the check above.
- [ ] The phone passes it. **Not proven:** no phone client app was tested in this project.

<a id="stage-router"></a>
### Stage 5: Router

Buy two identical units (main and spare), install official OpenWrt and Podkop from the offline kit, set the
Wi-Fi, put in the server's Vision link, then check. Set up and check it on an ordinary network first, so it is proven
before you need it. Steps: [Router: guided setup](30-router.md#guided-setup).

**Gate: does the router stack pass?** Pass when:
- Podkop's own diagnostics show no red items;
- a device on the router's Wi-Fi, with no VPN app, shows the server's address;
- site name lookups go through the server, not the local provider;
- it works again by itself after a reboot (by command, never by pulling the power) and after the WAN cable is
  unplugged for a minute;
- a backup of its settings is stored.

If it fails: fix the settings (DNS, routing) and test again; a hardware fault: restore the stock firmware and
return the unit.

Where are you:
- [ ] Main unit set up and checked.
- [ ] Spare unit flashed and set up ([Router: backup and the spare unit](30-router.md#backup)).
- [ ] Settings backup stored. **Not proven:** restoring a backup onto the spare unit was not tested in this project.
- [ ] You know how to put the router on another Wi-Fi (a hotel, a cafe).

<a id="stage-operate"></a>
### Stage 6: Operate

Run the checks on a schedule and after any change, renew the servers before they expire, and replace links that
leaked. Steps: [Operate: checks](40-operate.md#checks), [maintenance](40-operate.md#maintenance); when something
breaks: [Troubleshooting](50-troubleshoot.md#how-to-use).

**Gate (repeated): does it still work?** Pass when the health check and the camouflage check pass on each server,
and the field check passes from the network you are on.

Where are you:
- [ ] Server renewal dates are noted; billing is paid ahead.
- [ ] Health and camouflage checks pass on every server.
- [ ] The field check passes from your current network.

<a id="next"></a>
## Where to go next

- How and why the chain works: [How it works](01-how-it-works.md).
- Something broke: [Troubleshooting](50-troubleshoot.md#how-to-use).
- A rule you should know before building: [Rules](60-rules.md).
- Every script in one list: [Scripts](70-scripts.md).
- Why the parts were chosen: [Decisions](90-decisions.md).
