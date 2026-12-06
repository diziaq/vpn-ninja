# The camouflage site: how Reality depends on it, the server C incident, and how to guard against it

For the user. Terms: [glossary](GLOSSARY.md). Commands to check and fix: [FIELD-CHECK.md](FIELD-CHECK.md) step 3.

## How Reality uses the camouflage site

Each server's Xray config names a camouflage site (`dest`, also called target) and the names clients may use
(`serverNames`, the `sni` in the links). What the server does with it, read in Xray's REALITY source
(github.com/XTLS/REALITY, `tls.go`, fetched 2026-12-05):

- For **every incoming connection**, before it reads or checks the visitor's first message (the ClientHello), the
  server opens a connection to the camouflage site and copies the visitor's bytes to it.
- A visitor without our key (a censor's probe, a curious browser) is simply relayed: it talks to the real site and
  sees its real certificate.
- A client with our key: the server reads the shape of the site's answer (TLS 1.3, key-exchange group, record
  lengths) to imitate it, then completes its own handshake with the client.
- The code sets **no time limit** on this (a "TODO: probe some time-outs" comment). If the site cannot be dialled,
  the client connection is closed at once.

Consequences:
- Connections to the camouflage site = connections of all clients, plus every probe. A busy browser makes many.
- A camouflage site that **stays silent** (connection accepted or dropped without answer) makes **every handshake hang**:
  clients time out, Xray shows "active" and logs nothing, ports stay open.
- A site that refuses outright fails handshakes fast (clients get an error at once).

## The incident on server C (2026-12-05, UTC)

| Time | What was seen | Source |
|---|---|---|
| 12-02 to 12-05 | C served normally for about 2 days (setup 12-03 picked a neighbour site in C's own /24 as camouflage). | STATUS, EXECUTION-RECORD |
| ~14:19-14:37 | A Terminal sing-box session through C worked for several minutes, then from about 14:37 every new connection failed after 15.7 s: `context deadline exceeded`. | user's sing-box log |
| 14:54 | Health check of C clean: Xray active, 0 restarts, 0 error lines, 14 connections established on 443. | `check-server.sh` log |
| 15:08-15:29 | Every attempt over C failed (NO INTERNET): v2rayN (Xray) and Terminal sing-box, ports 443 and 8443, fingerprint firefox. Server A worked in the same minutes. | `field-client-check.sh` logs |
| ~15:35 | From the computer: a plain TLS visit through C to the camouflage name never answered (25 s); through A 0.16 s; the camouflage site itself answered the computer in 0.15 s. | manual `curl` |
| 16:12 | `diagnose-links.sh`: TCP to C 3/3, then "the server took the connection but never answered the TLS handshake". | diagnose log |
| 16:13 | `reality-check.sh` on C: C's internet fine over IPv4 and IPv6; the camouflage name resolves (IPv4 in C's /24, plus IPv6), but the site answers C over neither within 8 s; ping 100 % loss; ports 443 and 8443 do not relay. | reality-check log |
| 16:24 | `change-camouflage.sh --dry-run`: 11 neighbour candidates; its result line was lost over SSH (fixed: change-camouflage v1.1, reality-check v1.2 wait for their log copy). | run log |
| 16:30 | Moved to another neighbour (a VPS by its hoster default name). | change log |
| 18:25-18:36 | That site failed in windows: C's relay down, the tunnel down exactly then; A's relay never failed. | watch-vpn log |
| 18:56 | `find-camouflage.sh`: 12 candidates; the old site answered C again (a timed ban, HYPOTHESIS). | find log |
| 19:24-20:02 | Moved to the first self-steal-like candidate; the SSH session (through v2rayN's tunnel to C) was cut by the Xray restart mid-change (L60); the re-run verified both ports and set the links' sni. | change logs |

Cause, proven: C could no longer reach its camouflage site, so Xray stalled every handshake (mechanics above).
Why the site became unreachable from C: not proven (see the next section).

## The same incident from four sides

- **Technical:** the chain is client → C:443 → (C dials the camouflage site) → answer shape → own handshake. The middle
  step had no answer, so everything behind it waited. Nothing on C was broken in itself, which is why the health check
  stayed green.
- **The neighbour site's operator:** a small site sees bursts of TLS connections from one address (C) carrying other
  people's ClientHellos, at the rate of our browsing and load tests. That looks like scanning or abuse; a firewall,
  fail2ban or WAF rule bans the address silently (drop, no answer), which matches "several minutes of use, then a
  complete stop" and the 100 % ping loss. HYPOTHESIS 70 %, unconfirmed: only that operator or the hoster can tell.
- **The hoster (Time4VPS):** could filter or isolate traffic between tenants, or apply anti-DDoS rules to C's address.
  Question for support (to send):
  > "On 2026-12-05 from about 14:37 UTC, my VPS <SERVER_C_IP> can no longer reach <CAMOUFLAGE_C_IP> (same /24, TCP 443
  > and ping time out), while that address is reachable from outside. Is there any filtering, isolation or anti-DDoS
  > action between these two addresses, or on my IP, on your side?"
  A "yes" means any neighbour can fail the same way; a "no" points to the site's own ban.
- **The censor:** a neighbour site is chosen because its name points into the server's own network, so the visible
  name and the address agree. When the camouflage breaks, a probe sees an anomaly by itself: TCP accepted on 443, no
  TLS answer at all. A real web server never does that, so a dead camouflage is also a fingerprint until fixed.

## Mitigation: what can reduce the risk

| Option | What it does | Trade-off | State |
|---|---|---|---|
| a. Hygiene | No load tests through a production server's camouflage (each test connection is a connection to the site); prefer fewer, longer connections. XHTTP reuses connections over HTTP/2, which may mean fewer dials to the site. | Load tests still needed: run them on a spare server or after a camouflage change is planned. The XHTTP effect is UNVERIFIED (to test). | rule from now on |
| b. A robust camouflage site | Prefer a self-steal-like neighbour: a one-page site on its owner's own domain, built for this traffic (A's site is one and survived our 10 GB load tests; C's first site, a real business site, went silent after minutes; C's second, another customer's VPS by its default name, failed in windows the same evening). | We depend on a stranger's server; the relay check catches it when it goes. Load tolerance cannot be tested without risking a ban. | `server/find-camouflage.sh` ranks the candidates |
| c. Rotation on a schedule | Change the site regularly. | Useless alone: each change needs the new `sni` in every client. | not planned |
| d. Automatic replacement | The server switches `dest` by itself when the relay check fails, keeping the old name in `serverNames` so clients keep working. | Works only if the new site answers TLS 1.3 for the old name; a probe replaying the old name sees the new site's certificate (an inconsistency). An emergency bridge until clients get the new `sni`. NOT TESTED (to test in Docker). | idea |
| e. Self-steal | Own domain, own certificate, a small web server on the VPN server itself as `dest`. No third party to ban or vanish; name and address always agree. | A domain (about EUR 10/year) and setup work; planned "later" in D-10. Decision for the user. | open |
| f. Second server, second hoster | Clients hold links to two servers (B at Webdock, D-21) and switch automatically (URLTest on the router, a second profile in v2rayN). | One more server to pay and keep. | planned (B) |

## Detection and fix

- **Client side:** `diagnose-links.sh` prints "the server took the connection but never answered the TLS handshake";
  `field-client-check.sh` gives NO INTERNET for one server while another works.
- **Server side:** `server/reality-check.sh` (FIELD-CHECK step 3b) names it: "the camouflage target ... cannot be
  reached from this server", "port N does not pass a TLS visit on".
- **Fix:** `server/change-camouflage.sh` (FIELD-CHECK step 3c): dry run, then apply; keys and client IDs stay, only
  `sni` changes in the links; automatic rollback if a port does not relay afterwards. Then update the clients.
- **Proposed, not built:** a systemd timer on each server that runs the relay check every few minutes, writes one log
  line per failure and a status file that `health-check.sh` and `check-server.sh` show; later, option d once tested.
