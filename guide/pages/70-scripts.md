# Scripts

For anyone who wants to look up a script: at the end you know what each script does, where it runs, its main flags, and whether it changes anything.

All scripts are in the repository folder. Run them from that folder on [the computer](80-terms.md#t-the-computer). The pages that use them say when: [Server](10-server.md), [Clients](20-clients.md), [Travel router](30-router.md), [Operate](40-operate.md), [Troubleshoot](50-troubleshoot.md).

<a id="parameters"></a>
## How every script takes its parameters

Most scripts on the computer and the newer server scripts share one way of taking inputs (`lib/params.sh`):

- Every input is a flag, for example `--log-dir DIR`. Some are also accepted as plain arguments in a fixed order (for example `--name` and `--ip` of the SSH scripts).
- An environment variable `VPN_<FLAG>` also supplies a value: `VPN_LOG_DIR` for `--log-dir`, `VPN_KNOWN_HOSTS` for `--known-hosts`. Set the ones you use once per terminal window (`export VPN_LOG_DIR=...`). A template is in `tools/templates/paths.env.example`.
- A required value that is still missing is asked on the terminal, one question at a time, and asked again until it is valid. Without a terminal the script stops with exit code 2 and names what is missing.
- Before it does anything, the script prints one line `Parameters:` with every value as used and where it came from (`(env)`, `(asked)`, `(default)`). Secret values show as `****`.
- `--help` prints every flag with its meaning and default.
- Options meant for another script go after `--`, for example `bash mac/check-server.sh ... -- --no-network`.

The older server scripts (`harden-server.sh`, `setup-server.sh`, `health-check.sh`, `journal-report.sh`, `rotate-keys.sh`) and the scripts that run on the router read their own few flags and ask nothing at start. Their flags are listed below.

<a id="logs"></a>
## One log per run

Every script writes exactly one [evidence log](80-terms.md#t-evidence-log) per run, also when it fails or is stopped with Ctrl+C:

- Scripts on the computer: `<LOG_DIR>/EVIDENCE-<what>-<time>.txt` (the folder given with `--log-dir`).
- Scripts on the [VPN server](80-terms.md#t-vpn-server): `/root/EVIDENCE-<what>-<time>.txt`. When you start them with `mac/run-on-server.sh`, the whole session is also saved on the computer as `<LOG_DIR>/EVIDENCE-run-<SERVER_NAME>-<script>-<time>.txt`.
- Scripts on the [travel router](80-terms.md#t-travel-router): printed into the session, which `mac/run-on-router.sh` saves on the computer as `<LOG_DIR>/EVIDENCE-router-<script>-<time>.txt`.

A log starts with a header (script and version, time, parameters) and ends with a `Status:` line. No script prints secrets: client links stay on the server in `/root/vpn-links.txt`. Some logs contain addresses (logins, your own public address): keep logs private.

Scripts that change something are [idempotent](80-terms.md#t-idempotent): a second run finds the work done and changes nothing.

<a id="run-a-script"></a>
## Run a script

**Prepare:** a terminal in the repository folder; for server scripts the [SSH key](80-terms.md#t-ssh-key) loaded (`ssh-add <SSH_KEY>`, it asks the passphrase once); a folder for logs.

**Act:**

On the computer:

```
bash mac/run-on-server.sh --name <SERVER_NAME> --ip <SERVER_IP> --script server/health-check.sh --key <SSH_KEY> --known-hosts <KNOWN_HOSTS> --log-dir <LOG_DIR>
```

The same shape runs any `server/*.sh` script; options for the server script go after `--`. Router scripts run the same way through `mac/run-on-router.sh --router <ROUTER_LAN> --script router/<name>.sh --log-dir <LOG_DIR> -- <options>`.

**Check:** the last lines on the screen.

**Expected:** a `Status:` line and the path of the log.

**If unexpected:** exit code 2 means a wrong or missing flag: run the script with `--help`. Any other failure: read the log; the [Troubleshoot](50-troubleshoot.md) page is ordered by symptom.

By hand: copy the script to the server with `scp`, log in with `ssh`, and run `bash <script>` as root. Server scripts that use `lib/params.sh` need it next to them, named `params.sh`; `mac/run-on-server.sh` does that for you, so prefer it.

<a id="server-scripts"></a>
## Server scripts (`server/`)

They run on the VPN server as root (Ubuntu 24.04, the only version they were run on). Start them from the computer with `mac/run-on-server.sh`, which uploads them to `/root/vpn-ninja/` and keeps them there.

| Script | Purpose | Key flags | Changes state? |
|---|---|---|---|
| `server/test-web-start.sh` | A temporary test web server on ports 80 and 443 with a test file, so the [probe machine](80-terms.md#t-probe-machine) can test the server's address before any VPN is set up. | none | Yes: two temporary services, firewall rules it records |
| `server/test-web-stop.sh` | Stops that test web server and removes exactly what the start script added; checks 80 and 443 are free. Run it before `setup-server.sh`. | none | Yes: undoes the start script |
| `server/harden-server.sh` | The OS [baseline](80-terms.md#t-baseline): updates, key-only SSH, firewall, [fail2ban](80-terms.md#t-fail2ban), automatic security updates and reboots, journal cap, swap. Run first. | `--yes`, `--reboot-time HH:MM` (default 04:00), `--no-auto-reboot`, `--journal-max SIZE` (200M), `--journal-days N` (90), `--swap-mb N` (1024), `--skip-upgrade` | Yes; asks before each big step unless `--yes` |
| `server/setup-server.sh` | Installs [Xray](80-terms.md#t-xray) with two entry points ([Vision](80-terms.md#t-vision) on TCP 443, [XHTTP](80-terms.md#t-xhttp) on TCP 8443), picks a [camouflage site](80-terms.md#t-camouflage-site), writes the client links to `/root/vpn-links.txt`. Needs the baseline. | `--camouflage DOMAIN` (skip the scan), `--fallback-sni DOMAIN` (used when no neighbour site qualifies) | Yes |
| `server/health-check.sh` | Health, usage and security report: uptime, memory, Xray state and version, disk, traffic, logins, effective SSH and firewall settings, open ports. | `--expect-ports "22 443 8443"`, `--no-network` | No |
| `server/reality-check.sh` | Why handshakes may hang although Xray runs: can the server reach its camouflage site (IPv4, IPv6, name lookup), and does each port pass a plain TLS visit on to it. Ends with a verdict. | `--config FILE`, `--timeout SECONDS` (8) | No |
| `server/find-camouflage.sh` | Lists and ranks camouflage candidates in the server's own [/24](80-terms.md#t-slash-24) ([self-steal-like](80-terms.md#t-self-steal-like) first). One light TLS visit per address. | `--net A.B.C`, `--top N` (15), `--rescan`, `--max-age DAYS` (7), `--cache-dir DIR` | No (keeps its ranked list in `/var/lib/vpn-ninja`) |
| `server/change-camouflage.sh` | Gives the server a new camouflage site, keeping keys and client IDs: picks or takes a site, checks it 3 times, backs up, changes, tests, proves each port, restores the backup on any failure. Only `sni` in the links changes. | `--camouflage NAME`, `--dry-run`, `--yes`, `--net A.B.C`, `--max-age DAYS` | Yes (with `--dry-run`: no) |
| `server/rotate-keys.sh` | Replaces every client secret ([client ID](80-terms.md#t-client-id), [Reality key pair](80-terms.md#t-reality-key-pair), [short ID](80-terms.md#t-short-id), XHTTP path); keeps ports and camouflage site. Old links stop at once. | none | Yes; restores the old config if the new one fails |
| `server/journal-report.sh` | What fills the system journal, per day and per source, and what a cleanup would free; optional condensed timeline. | `--top N` (15), `--since DATE`, `--sieve WINDOW`, `--source NAME`, `--max-lines N` (500) | No |

<a id="computer-scripts"></a>
## Computer scripts (`mac/`)

They run on the computer. **Not proven:** on Linux; they were tested only on macOS (its built-in bash 3.2), and some use macOS tools such as `networksetup`.

Scripts marked Docker need Docker running on the computer.

### Servers

| Script | Purpose | Key flags | Changes state? |
|---|---|---|---|
| `mac/run-on-server.sh` | Runs any `server/*.sh` on a server in an interactive session (its questions reach you) and saves the session to one log. | `--name`, `--ip`, `--script` (also as the first three plain arguments), `--key`, `--known-hosts`, `--log-dir`, then `-- <options for the server script>` | Whatever the server script does |
| `mac/check-server.sh` | From the computer's network: the route to the server (warns when it goes into a tunnel), TCP to ports 22, 443 and 8443, then `server/health-check.sh` over SSH. | `--name`, `--ip`, `--key`, `--known-hosts`, `--log-dir`, `-- <health-check options>` | No |
| `mac/login-test.sh` | Proves how the server accepts SSH logins: the key works; password login is off (nothing to type) or on (you type the root password once). | the SSH flags above, `--password on` or `--password off` | No |
| `mac/load-test.sh` | Pushes a chosen amount of traffic through a server from a container that runs the router's system, as a device behind the router would; records speed, failures and server memory before and after. Docker. | the SSH flags, `--client xray` or `--client sing-box`, `--xray ZIP` or `--sing-box FILE`, `--bytes` (200M), `--streams N`, `--direct`, `--fingerprint` | No (it only reads the link from the server) |

### Client apps and the network

| Script | Purpose | Key flags | Changes state? |
|---|---|---|---|
| `mac/field-baseline.sh` | Step 1 of a field check, with no VPN running: own public address, the [DNS resolver](80-terms.md#t-dns-resolver) websites see, which sites open directly, direct speed. Writes `baseline.env` for the next script. | `--log-dir`, `--sites "a.example b.example"`, `--bytes` (10M) | No |
| `mac/field-client-check.sh` | Is a client that shows "connected" really carrying traffic and DNS? Verdict `VPN OK`, `NOT VPN`, `NO INTERNET`, `DNS LEAK`, or `UNSURE` (no baseline in the log folder). | `--log-dir` (the one the baseline used), `--label`, `--quick` | No |
| `mac/proxy-state.sh` | Snapshot of how the computer sends traffic: [system proxy](80-terms.md#t-system-proxy), running VPN cores and their ports, [TUN](80-terms.md#t-tun) interfaces, default route, DNS, the address websites see. | `--log-dir`, `--port` (10808, the local port of v2rayN) | No |
| `mac/clean-state.sh` | After quitting every VPN client: did a process, tunnel, route or proxy setting stay behind, and does the network reach the internet directly? Verdict `CLEAN`, `LEFTOVERS` or `NO DIRECT INTERNET`. | `--log-dir` | No |
| `mac/watch-vpn.sh` | Samples a running client every few seconds (exit address, local port, each server's relay tested outside the tunnel, client restarts) and marks every change, to catch failures that come and go. | `--log-dir`, `--label`, `--interval` (10), `--duration` (30m), `--relay NAME=ADDRESS:PORT:CAMOUFLAGE` (repeatable), `--port` | No |
| `mac/diagnose-links.sh` | Diagnoses every [VLESS link](80-terms.md#t-vless-link) of a file from the current network: TCP, the TLS relay to the camouflage site, the [freeze](80-terms.md#t-freeze), and a tunnel test per client and [fingerprint](80-terms.md#t-fingerprint). No Docker. | `--links FILE` (or first argument), `--bin-dir DIR` (client programs), `--log-dir`, `--fingerprints`, `--clients`, `--bytes` | No |
| `mac/vless-to-singbox.sh` | Turns links into a [sing-box](80-terms.md#t-sing-box) `config.json` on standard output. Default `--mode tun`: every connection and every DNS query through the server. Read links from standard input with `-` so they stay out of the shell history. Docker. | `--sing-box <ENGINE_APK>`, `--upstream <UPSTREAM_TGZ>` (needed for tun mode), `--mode tun` or `--mode proxy`, `--fingerprint`, `--listen` | No (writes only to standard output) |
| `mac/test-singbox-config.sh` | Tests every outbound of a sing-box config separately with the router's sing-box build: connection, exit address, a download. Docker. | `--config FILE` (or first argument), `--sing-box <ENGINE_APK>`, `--log-dir`, `--bytes` (2M) | No |

### Speed

| Script | Purpose | Key flags | Changes state? |
|---|---|---|---|
| `mac/speed-test.sh` | The same measurements in any network mode: route, Wi-Fi link, exit address, delay and loss to the gateway, connection setup, download and upload. Writes a CSV beside the log. | `--label` (the mode), `--log-dir`, `--runs` (3), `--bytes` (20M), `--upload` (5M), `--seconds` (10), `--url` (repeatable) | No |
| `mac/speed-compare.sh` | One table from the CSVs of `speed-test.sh`: the median per measurement and mode; also a summary CSV for charts. | `--log-dir`, `--from DIR`, `--all` | No |
| `mac/speed-series.sh` | A guided series of every mode of one home set-up in one sitting, with the router actions done for you. Its mode names belong to the set-up it was built for: run `--list` first. | `--list`, `--only "m1 m2"`, `--from MODE`, `--router`, `--runs`, `--log-dir` | Changes router settings during the series and puts them back |

### Travel router, from the computer

| Script | Purpose | Key flags | Changes state? |
|---|---|---|---|
| `mac/router-guide.sh` | The whole router setup, guided step by step, each step as Prepare, Act, Check, Expected, If unexpected; runs the checks itself; resumable. Steps: `mac flash ready password lan uplink wifi kit podkop verify resilience tools backup`. | `--list` (print every step, run nothing), `--from STEP`, `--server-ip`, `--kit DIR`, `--country <COUNTRY>` (always give it), `--router`, `--log-dir` | Through the router scripts it runs |
| `mac/run-on-router.sh` | Runs one `router/*.sh` on the router over the cable in an interactive session, saved to one log. A password or Wi-Fi key is asked hidden on the computer with `--secret`. | `--router` (default 192.168.1.1, the address after a fresh flash), `--script`, `--log-dir`, `--secret PROMPT`, `-- <options>` | Whatever the router script does |
| `mac/router-reach.sh` | Can the computer reach the router over the cable, and if not, why: VPN client running, no address in the router's range, route into a tunnel, router still booting. | `--router`, `--log-dir` | No |
| `mac/router-kit-install.sh` | Copies the [offline router kit](80-terms.md#t-offline-router-kit) to the router and installs it there with `router/kit-install.sh`. No internet needed. | `--router`, `--kit <KIT_DIR>`, `--log-dir` | Yes: installs packages on the router |
| `mac/router-vpn-check.sh` | From a computer behind the router with no VPN client running: does the router send its traffic and DNS through the server? Verdict `THROUGH THE SERVER`, `NOT THROUGH` or `NO INTERNET`. | `--server-ip <SERVER_IP>`, `--label`, `--bytes`, `--log-dir` | No |

<a id="router-scripts"></a>
## Router scripts (`router/`)

They run on the travel router (OpenWrt; POSIX sh, there is no bash). Start them from the computer with `mac/run-on-router.sh --router <ROUTER_LAN> --script router/<name>.sh -- <options>`. **Not proven:** on routers other than the one model they were proven on: GL-MT3000.

| Script | Purpose | Key flags | Changes state? |
|---|---|---|---|
| `router/state.sh` | Is it safe to change settings, and did they stick: settings storage on flash and [marked ready](80-terms.md#t-settings-storage-ready), unclean last shutdown, LAN address, address server, root password set. Verdict `READY` or `NOT READY`. | none | No |
| `router/set-lan.sh` | Moves the router's [LAN](80-terms.md#t-lan) to its own address, only when the change will survive, then reboots. | `--ip <ROUTER_LAN>`, `--yes` | Yes |
| `router/uplink.sh` | Does the router have internet on its [WAN](80-terms.md#t-wan) side, and which part is missing: WAN address, internet beyond the gateway, names, clock. | `--iface` | No |
| `router/wifi.sh` | The router's own Wi-Fi: `--check` shows it; `--apply` sets the country, channels, the network name and WPA2/WPA3 with a key asked hidden. | `--check`, or `--apply --country <COUNTRY> [--ssid <WIFI_NAME>]` (default name WORK); with `--apply` start it with `--secret` | `--check`: no. `--apply`: yes |
| `router/kit-install.sh` | Installs [Podkop](80-terms.md#t-podkop), [podkop-engine](80-terms.md#t-podkop-engine) and the web page from the kit: checksums first, then the install, then proof of the engine version. Started by `mac/router-kit-install.sh`. | `--kit DIR` (default `/tmp/kit`) | Yes |
| `router/podkop-check.sh` | Runs Podkop's own global check and summarises it. A failed [FakeIP](80-terms.md#t-fakeip) line is expected when every device is routed. | none | No |
| `router/join-wifi.sh` | Internet for the router from another Wi-Fi ([repeater](80-terms.md#t-repeater) use): scan, join with the password hidden, status of every client entry, repair to one entry, forget. | `--scan`, `--join --ssid NAME [--band 2g or 5g]`, `--status`, `--repair`, `--forget`; with `--join` start it with `--secret` | `--scan`, `--status`: no. Others: yes |
| `router/wan-mac.sh` | Shows, sets or restores the [MAC address](80-terms.md#t-mac-address) the router shows on its WAN socket, with a backup of the original. `--install` keeps it on the router as the command `wan-mac`. | `--show`, `--set 02:00:00:00:00:01`, `--restore`, `--install` | `--show`: no. Others: yes |
| `router/mode-switch.sh` | Optional: the router's side [MODE switch](80-terms.md#t-mode-switch) as a VPN pause. Learn which side is which first, then install the handler. | `--install`, `--install --vpn-on pressed` or `released`, `--show`, `--remove` | `--show`: no. Others: yes |
| `router/perf.sh` | What limits the router's speed now: processor (total and sing-box), memory, temperature, uplink, channel load per radio, each device's signal. Run once idle and once during a speed test. | `--sample SECONDS` | No |
| `router/snapshot.sh` | Storage and memory as they are now, anomalies with their thresholds, and what could be cleaned. | `--top N` | No |
| `router/cleanup.sh` | Removes what the setup left behind (kit copy, script copies and logs in `/tmp`, package cache, shell histories). Never touches settings or installed packages. Lists only, unless `--apply`. | `--dry-run` (default), `--apply` | With `--apply`: yes |

<a id="tools"></a>
## Tools (`tools/`)

| Script | Where it runs | Purpose | Changes state? |
|---|---|---|---|
| `tools/fetch-router-kit.sh` | The computer, with Docker and internet | Builds the offline router kit (the packages Podkop and its web page need on top of the stock OpenWrt image), with checksums, and proves in a container with networking off that it installs. Flag `--release` (default 25.12.6). | Writes the kit folder |
| `tools/check-router-links.sh` | The computer, or the router itself | Can this network reach every web address the router setup uses? For each one OK or FAIL, and on FAIL the copy in the offline kit. Flag `--release`. | No |

<a id="maintainers"></a>
## Maintainers

Not for daily use:

- `tools/test/*.sh`: the repository's tests (server scripts in a systemd container, router scripts in an OpenWrt container, computer scripts with stubs). Run them after changing a script.
- `lib/params.sh`, `mac/lib-ssh.sh`, `mac/lib-field.sh`: shared code the scripts source; not run by hand.
- `tools/privacy.py` and `tools/git-hooks/pre-commit`: `privacy.py scan --staged` blocks real addresses, UUIDs, VLESS links and private keys in a commit; `privacy.py redact SRC DST` makes a copy with private values replaced. Enable the hook with `git config core.hooksPath tools/git-hooks` before you commit anything.
- `server/xray-access-log-off.sh`: switches off Xray's access log on a server set up with an older `setup-server.sh`; current setups already have it off.
- `server/ssh-hardening-fix.sh`: a manual SSH fix that `harden-server.sh` now covers.
