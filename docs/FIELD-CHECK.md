# Field check: examine the VPN links on a computer on plain Wi-Fi (no travel router)

For the user, on a computer with v2rayN and sing-box installed, on any Wi-Fi (home, hotel, a Russian network), without
the GL-MT3000. Each step has **a. Prepare** (exactly what runs and what must not: VPN **ON** or **OFF**, which program),
**b. Run** (one command), the expected time, and what a hang means. Every script writes its log into one folder; at
the end you send that folder. Nothing here changes a setting except where a step says so (step 5).
Terms: [glossary](GLOSSARY.md). Why each setting matters: [MACOS-VPN-SETTINGS.md](MACOS-VPN-SETTINGS.md).

**No DNS setting is assumed anywhere.** Step 1 records the computer's DNS setting as it is; every check measures where
lookups actually go (the route to each resolver in use, and the resolver the outside world sees). Leave DNS as you
find it until step 5 tells you otherwise.

## 0. Once per Terminal window

**0a. Prepare** (VPN: either; nothing else needed)
- The repository folder on this computer (`git clone`, or a copy).
- v2rayN installed and its servers added ([V2RAYN-MACOS.md](V2RAYN-MACOS.md)); Tun mode available.
- For step 6 only: sing-box 1.14.5 or newer in Terminal (`sing-box version`); older versions cannot pass our
  servers (L50). A config file per link, made beforehand on the computer with Docker
  (`bash mac/vless-to-singbox.sh - > <file>`; keep it in the password manager), saved here as
  `~/vpn-field/singbox-C-443.json` (and so on).
- `~/vpn-field/links.txt`: the links to test, one per line, from the password manager. Delete it at the end.
- For step 3 only: this must be the computer with the servers' SSH key (`.private/secrets/vpn_servers`).

**0b. Run** in Terminal, in the repository folder. It sets the log folder and the program folder for every script in
this window (repeat it in every new Terminal window):

```
mkdir -p ~/vpn-field/logs && export VPN_LOG_DIR=~/vpn-field/logs VPN_BIN_DIR="$HOME/Library/Application Support/v2rayN/bin"
```

On the computer with the SSH key, load the key settings first, then the same line again (it overrides the log folder):
`source .private/paths.env`.

## 1. This network without any VPN (the baseline)

**1a. Prepare: VPN OFF.**
- v2rayN: **quit** it (menu bar icon → Quit, or Cmd+Q in its window); the icon must be gone. Closing the window is
  not enough.
- Terminal sing-box: none running (a window running it: Ctrl+C there).
- Wait 10 seconds after quitting: routes and DNS settle (a check right after quitting once found no internet at all).
- DNS: leave as it is; the script records it.
- Then confirm nothing stayed behind (about 20 seconds); it must say CLEAN, else follow what it prints:
  `bash mac/clean-state.sh`

**1b. Run:**
```
bash mac/field-baseline.sh
```
Time: about 1 minute, at most about 4. It refuses ("NOT A BASELINE") while any VPN program runs: quit it, run again.
Records your own address, the resolver websites see and the route to it, Instagram directly, DNS answers compared
with DNS over HTTPS (substituted answers show), the direct speed. Saves `baseline.env` for the later checks.

## 2. The links from this network, no VPN app

**2a. Prepare: VPN OFF** (as in 1a). The script runs its own copies of v2rayN's Xray and sing-box, one test at a time.
`~/vpn-field/links.txt` in place.

**2b. Run:**
```
bash mac/diagnose-links.sh ~/vpn-field/links.txt
```
Time: about 10 seconds per working test, about 1 minute per test that fails. A server that takes the connection but
never answers the handshake (as C on 2026-12-05) gets one try per client: about 2-3 minutes for that link. Four links
with the default three fingerprints: typically 3-6 minutes, at most about 25. To shorten: add `--fingerprints firefox`.
`PART ... download HTTP 429` means the tunnel works and the download source refused more requests from that server's
address (rate limit, L51): count it as working.
Per link: the port reachable (TCP), **a plain TLS visit passed on to the camouflage site** (if not: the server side
hangs, step 3), and a real tunnel per client and fingerprint with the exit address and speed.

## 3. The servers themselves (only on the computer with the SSH key)

**3a. Prepare: VPN either way** (SSH works through it or without it; the check is read-only). The server's address
from `.private/servers.md`. Do this for each server, and always when step 2 or 4 fails for one server only.

**3b. Run** (for server C; for A use `--name A` and A's address):
```
bash mac/run-on-server.sh --name C --ip <server C address> --script server/reality-check.sh
```
Time: about 20 seconds, at most about 2 minutes. Read-only. Says whether each port passes a TLS visit on to its
camouflage site and, if not, why: the camouflage name does not resolve on the server, the site cannot be reached
from the server (over IPv4, IPv6), the server's internet as a whole is broken. Then, for the general state:
```
bash mac/check-server.sh --name C --ip <server C address>
```
Time: about 1 minute (Xray state and restarts, memory, disk, traffic, logins, firewall, updates).

**3c. Only if reality-check says the camouflage target cannot be reached** (VPN: **not through this server**: quit
v2rayN or connect to the other server first; restarting Xray cuts a session that runs through it, L60) (server C, 2026-12-05; why this breaks the
VPN and how to guard against it: [CAMOUFLAGE.md](CAMOUFLAGE.md)): give the server a
new camouflage site. Keys and client IDs stay; only the `sni` of its links changes. First see what it would pick
(about 2 minutes, changes nothing): the ranked list of candidates, self-steal-like sites first (CAMOUFLAGE.md):
```
bash mac/run-on-server.sh --name C --ip <server C address> --script server/find-camouflage.sh
```
It stores the scan and the ranked list on the server (`/var/lib/vpn-ninja/`, reused for 7 days). Then apply the
chosen one (it prints the command for its first pick):
```
bash mac/run-on-server.sh --name C --ip <server C address> --script server/change-camouflage.sh -- --camouflage <name>
```
It asks before changing and rolls back by itself if a port does not relay afterwards.
**Fast swap** when the site fails again later: the same command without `-- --camouflage <name>` goes down the stored
ranked list (best first), skips the current site and any that does not answer 3 times in a row, and applies the first
healthy one: about 30 seconds, no scan. Then in an SSH session `cat /root/vpn-links.txt`, update the password manager and every client (v2rayN:
edit the server, SNI = the new name), and run 3b again: the verdict must be OK.

## 4. v2rayN, one server and port at a time

**4a. Prepare: VPN ON with v2rayN only.**
- Terminal sing-box: none running.
- v2rayN: started, **Tun on**, select the server and port to test (first C 443), wait 10 seconds.
- DNS: leave as it is.

**4b. Run** (the label names what is selected):
```
bash mac/field-client-check.sh --label v2rayN-C-443
```
Time: about 1 minute, at most about 4. Ends with one verdict: **VPN OK**, **NOT VPN** (websites see your own address,
with the cause), **NO INTERNET** (nothing gets through), **DNS LEAK** (traffic tunnelled, lookups outside it,
measured), **UNSURE** (step 1 missing in this log folder).

**4c. Repeat** 4a-4b for each of: `v2rayN-C-8443`, `v2rayN-A-443`, `v2rayN-A-8443` (select it in v2rayN, wait
10 seconds, run with that label).

**4d. Switching** (this caught "connected but not VPN" before): in v2rayN switch C 443 → A 443 → C 8443 → A 8443,
and after **each** switch wait 10 seconds and run the quick check (about 15 seconds):
```
bash mac/field-client-check.sh --quick --label switch-1
```
(`switch-2`, `switch-3`, `switch-4` for the next ones.)

## 5. Only if step 4 said DNS LEAK

**5a. Prepare: VPN ON with v2rayN, Tun on**, one working server selected (as in 4a). This step changes a setting:
```
networksetup -setdnsservers Wi-Fi 1.1.1.1
```
**5b. Run** the check again (about 1 minute):
```
bash mac/field-client-check.sh --label v2rayN-dns-fixed
```
The verdict must now be VPN OK. To undo later (e.g. for a hotel login page): `networksetup -setdnsservers Wi-Fi Empty`.

## 6. sing-box in Terminal (optional)

**6a. Prepare: VPN ON with Terminal sing-box only.**
- v2rayN: **quit** (as in 1a); wait 10 seconds; `bash mac/clean-state.sh` must say CLEAN (a Tun left by v2rayN
  blocks the Terminal sing-box's own connection to the server).
- Terminal window 1, in the folder `~/vpn-field`: `sudo sing-box run -c singbox-C-443.json` (password asked); it keeps
  printing lines while it runs. Leave it open.
- Terminal window 2: in the repository folder, step 0b again.

**6b. Run** in window 2 (about 1 minute):
```
bash mac/field-client-check.sh --label singbox-C-443
```
Then stop sing-box in window 1 with Ctrl+C. Repeat for other config files with their labels.

## 6b. A failure that comes and goes: watch while you use the VPN

**Prepare: VPN ON** with the client and link being watched (as in 4a or 6a). A second Terminal window, step 0b there.
**Run** and leave it open while you browse normally (30 minutes; Ctrl+C ends it earlier, the log stays):
```
bash mac/watch-vpn.sh --label v2rayN-C-443 --relay C=<server C address>:443:<C's camouflage name> --relay A=<server A address>:443:<A's camouflage name>
```
Every 10 seconds one line: what websites see, the client's local port, each server's relay tested outside the tunnel,
and the client's process ids; "<-- CHANGE" marks where a failure starts and ends. When the internet stops, note the
time. A `C FAIL` in the relay column means the server side (step 3); `route FAIL` with the relays ok means the client
or the path to the server.

## 7. Send the logs

**7a. Prepare:** VPN either way. Delete `~/vpn-field/links.txt` (it holds the links).
**7b. Run:**
```
cd ~/vpn-field && zip -r ~/Desktop/vpn-field-logs.zip logs
```
Send `vpn-field-logs.zip` to the agent session (it holds your public addresses and the servers' addresses; no links,
keys or passwords). Do not post it publicly.

## When a step hangs or looks stuck

Every script prints a line per check; every network call has its own time limit, so a script ends by itself within
its maximum time. Ctrl+C is safe at any point: the log keeps everything found so far.

| Step | Normal | Stuck if no new line for | Then |
|---|---|---|---|
| 1 baseline | about 1 min | 2 minutes | Ctrl+C; check Wi-Fi works in a browser; run again. |
| 2 diagnose-links | 10 s per test | 4 minutes | Ctrl+C (log written, marked INCOMPLETE); run again with `--fingerprints firefox`. |
| 3 server checks | 20 s / 1 min | 3 minutes | Ctrl+C; if SSH itself does not connect: the server or port 22 is unreachable from here (step 2 shows TCP). |
| 4, 5, 6 client check | 15 s / 1 min | 2 minutes | Ctrl+C; quit v2rayN (Cmd+Q), Wi-Fi off and on, start again from 4a. |
| switching clients | the new one works | everything times out after another client ran | Quit all clients, `bash mac/clean-state.sh`: it names leftovers and their fix. |
| the network itself | sites open without VPN | clean-state says NO DIRECT INTERNET with no VPN running | Its lines show the layer: nothing beyond the router (line down) or ping answers but new TCP connections fail (router or provider refuses new connections). Run `watch-vpn.sh` with every VPN quit to time the drops; restart the router. |
| v2rayN itself | connects in seconds | a selected server shows no traffic | Quit v2rayN, wait 10 s, start it again; still nothing: step 3 for that server. |
| Terminal sing-box | prints INFO lines | `context deadline exceeded` on every line | The server does not complete handshakes: step 3 (`reality-check.sh`) for that server. |

## v2rayN shows "connected" but the VPN does not work: what happens and how to prevent it

"Connected" in v2rayN means its local core started. It does not mean the server answers or that apps use it.
What we found (2026-12-05, L53-L55), and how each shows in `field-client-check.sh`:

| Cause | How it shows | Prevention |
|---|---|---|
| Tun off and no system proxy: apps go direct | NOT VPN, "Tun is off and no system proxy" | Keep **Tun on** always. |
| Two VPN programs at once (v2rayN and a Terminal sing-box) | NOT VPN or NO INTERNET, "cores of 2 different programs" | One client at a time; quit one before starting the other. |
| A core left over after quitting | NOT VPN, "left over ... sudo kill <pid>" | Quit v2rayN with Cmd+Q; check with step 4b if in doubt. |
| The server accepts connections but never completes the handshake (server C: it could not reach its camouflage site) | NO INTERNET for every port and client of that server; other servers work | Step 3 (`reality-check.sh`) names it; switch to the other server meanwhile. |
| DNS outside the tunnel | DNS LEAK (measured route to the resolver) | Step 5. |
| Right after switching or quitting, routes not yet settled | NO INTERNET for a few seconds | Wait 10 seconds after every switch before judging; then run the quick check. |

**Habit:** after every server switch in v2rayN, wait 10 seconds and run
`bash mac/field-client-check.sh --quick --label switch` (15 seconds). Only VPN OK means the VPN works.
