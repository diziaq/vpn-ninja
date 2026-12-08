# Bandwidth tests (optional)

For the user checking how much traffic a server carries and how fast. Optional: the server works without these.
Terms: [glossary](GLOSSARY.md). Every run writes a log to [`.private/work/logs/`](GLOSSARY.md#g-evidence);
send its path to [the agent](GLOSSARY.md#g-agent).

**Before:** Docker Desktop running (`open -a Docker`), Terminal in the repository folder, and once per window:

```
source .private/work/paths.env
export VPN_NAME=C VPN_IP=<server IPv4>
ssh-add --apple-use-keychain "$VPN_KEY"
```

**The script:** `bash mac/load-test.sh [options]` (`--help` lists them; every value it uses is printed on its first line). A container with the router's system (OpenWrt) runs the
VPN client with the server's Vision link; your computer downloads through it. The link goes from the server straight into
the container, never onto the screen or disk. Traffic counts against your home internet and the server's monthly
traffic: 1G through the VPN plus `--direct` is about 2 GB.

## Options

| Option | Meaning | Default |
|---|---|---|
| `--bytes SIZE` | Total to download: `500M`, `1G`, `5G` (1000-based). | `200M` |
| `--url URL` | What to download; repeat for several, used in turn. `{bytes}` in a URL is replaced by the request size (Cloudflare: `https://speed.cloudflare.com/__down?bytes={bytes}`, at most `99M`); any other URL is a file of which each request takes `--chunk` bytes. | two test files in turn: `https://proof.ovh.net/files/1Gb.dat`, `https://mirror.nforce.com/pub/speedtests/1000mb.bin` |
| `--chunk SIZE` | Bytes per request. | `50M` |
| `--max-failures N` | Stop after N failed requests in a row, with the reason. | `5` |
| `--streams N` | Downloads at the same time (1-16): 1 measures one connection; 3-4 is like a household. | `1` |
| `--direct` | The same downloads again without the VPN, to compare. | off |
| `--client` | `xray` (works with all our servers) or `sing-box` (the router's engine, see below). | `xray` |
| `--sing-box FILE` | Another sing-box build: an OpenWrt `.apk` or an upstream `linux-arm64-musl.tar.gz`. | the router kit's |
| `--fingerprint F` | The browser the client imitates (`chrome`, `firefox`, `safari`, `ios`, `edge`, `randomized`). | the link's (`chrome`) |

## Examples

**1 GB through the VPN, compared with no VPN** (the main capacity test):

```
bash mac/load-test.sh --bytes 1G --direct
```

**Like a household: 4 downloads at once:**

```
bash mac/load-test.sh --bytes 1G --streams 4
```

**Other sources** (a file is read in `--chunk` pieces; Cloudflare with `{bytes}`):

```
bash mac/load-test.sh --bytes 2G --url https://proof.ovh.net/files/10Gb.dat
bash mac/load-test.sh --bytes 300M --url 'https://speed.cloudflare.com/__down?bytes={bytes}'
```

Cloudflare rate-limits an address after a few GB (`FAILED (HTTP 429)`); the test then stops by itself after
`--max-failures` failures in a row and names the reason.

**Many small requests** (web browsing, not capacity): small chunks, several streams:

```
bash mac/load-test.sh --bytes 50M --chunk 1M --streams 8
```

**The router's engine (sing-box):**

```
bash mac/load-test.sh --bytes 200M --client sing-box
bash mac/load-test.sh --bytes 200M --client sing-box --sing-box .private/work/downloads/sing-box-1.14.7/sing-box-1.14.7-linux-arm64-musl.tar.gz
```

The first uses OpenWrt 25.12.6's own sing-box (1.13.21): it **fails** against our servers ("reality verification
failed": Xray 26.9.8+ requires a newer key exchange that this sing-box omits). The second, upstream sing-box 1.14.7,
passes in Docker tests.

## A sing-box config from links, and a test of each port

```
bash mac/vless-to-singbox.sh - < links.txt > .private/work/clients/C-sing-box.json   # --sing-box, --upstream from paths.env
sudo sing-box run -c .private/work/clients/C-sing-box.json                            # the whole computer through the server
bash mac/vless-to-singbox.sh --mode proxy - < links.txt > .private/work/clients/C-proxy.json
bash mac/test-singbox-config.sh .private/work/clients/C-proxy.json
```

`links.txt` holds the server's links, one per line (from the password manager; delete it afterwards).

The default (`--mode tun`) is the safe whole-machine config for upstream sing-box on the computer: every connection and
every DNS lookup goes through the server (DNS over TLS to 1.1.1.1 inside the tunnel; IPv6 caught too), only
local-network addresses go direct. Upstream sing-box has no XHTTP, so XHTTP links are left out with a note. Not for
the employer's laptop next to GlobalProtect, and not for the Russian PC (a full tunnel cuts Remote Desktop).

`--mode proxy` prints a local-proxy-only config (127.0.0.1:1080, both outbounds `vision` on 443 and `xhttp` on 8443,
with an automatic choice); the test runs each port separately. XHTTP works only with podkop-engine (the router
kit's sing-box build).

Check that DNS no longer leaks (computer `~]`, with the tunnel up): `dig +short TXT o-o.myaddr.l.google.com`. The address
it prints is the resolver Google sees: with the safe config it must no longer be the local provider's resolver (the
one it shows without the tunnel).

## Diagnose links from the network you are on (e.g. in Russia)

```
bash mac/diagnose-links.sh links.txt          # --bin-dir and --log-dir from paths.env
bash mac/diagnose-links.sh links.txt --fingerprints "chrome firefox safari random" --bytes 5M
```

For each non-empty line of `links.txt`: the link's settings with secrets masked, TCP reachability, whether a plain
TLS visit through the address reaches the camouflage site (and stalls near 16 KB, the "freeze"), then a tunnel test
for each client (Xray; sing-box for Vision links) and fingerprint, ending with a summary. Runs on any computer with the
built-in bash, curl, nc and openssl: no Docker, no Homebrew. The client programs come from
`.private/work/downloads/macos/` (checksum-verified; fill it before travelling, GitHub may be blocked); on another computer
copy the repository's `mac/` folder and that folder, then use `--bin-dir`. `links.txt` holds secrets: keep it
private and delete it afterwards; the log holds none of them.

## What the result means

- `Status: PASS: ...`: every request succeeded and the amount arrived. `FAIL`: missing data or failed requests.
- `average ... Mbit/s overall`: what the whole test achieved; compare with the `--direct` line. A big gap means
  the server or its route is the bottleneck; similar numbers mean your own internet is.
- `per request min / median / max`: a very low minimum while the median is fine points to stalls (worth repeating
  at another time of day).
- `exit address`: must be the server's address, proving traffic left through it.
- `request k/n  OK ...` lines (one per finished request, with time): the speed of each request and the running
  average while the test runs. Many `FAILED` lines in a row mean the download site stopped serving (try `--url`).
- `server at start` / `server at end` and `Change on the server`: memory available, Xray's own memory and restarts,
  disk used and free on the server. Memory and disk should stay about the same and restarts at 0; Xray memory that
  grows after a large test and does not come back later would be a leak.
- These tests run from where your computer is. Whether Russian filtering slows the server is shown only by tests from a
  Russian connection (Russian PC, or the router there).
