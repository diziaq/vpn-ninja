# macOS network settings for the VPN: DNS and what else to set

For the user, on the **personal** macOS computer. The employer's work laptop: change nothing on it (D-16); the router covers
it. Terms: [glossary](GLOSSARY.md). Every line says whether it was measured or still has to be checked.

## Why DNS matters (the problem this page solves)

Before a browser opens a site it asks a [DNS resolver](GLOSSARY.md#g-dns) for the site's address. A VPN can carry
every connection to the site and still leave these questions outside the tunnel: a
[DNS leak](GLOSSARY.md#g-dnsleak). Then:

- the local network and the provider see every site name you look up, although the traffic itself is hidden;
- in Russia the provider can answer a blocked name with a fake address: the site fails while the VPN is up.

"The website shows the server's address" does not prove the opposite: check DNS separately (section 3).

**Why it leaked on this computer (measured 2026-12-05, LESSONS L54).** With the Wi-Fi DNS setting **Empty**, macOS uses
the resolver the network hands out, normally the router itself (e.g. the home router's local address). The router
is on the local network, and macOS always reaches local addresses straight over Wi-Fi, never through a
[TUN](GLOSSARY.md#g-tun). So v2rayN's Tun caught lookups sent to public resolvers but never saw the lookups to the
router: Google reported the provider's resolver. After `networksetup -setdnsservers Wi-Fi 1.1.1.1` the lookups go to
an address outside the local network, enter the Tun, and v2rayN answers them through the server: Google reported a
resolver reached through the tunnel instead.

## 1. The computer with v2rayN or sing-box (no travel router)

At home, in a hotel, on a phone hotspot: the VPN client on the computer does the work.

| What | Set to | Why | Status |
|---|---|---|---|
| VPN clients | **one at a time**: v2rayN *or* a Terminal sing-box, never both | Each owns routes and DNS; two fight (L53). Check: `bash mac/proxy-state.sh --log-dir <folder>`. | measured |
| v2rayN mode | **Tun on** | Every app goes through the server, not only those that honour a proxy setting. With Tun off and no system proxy, browsers go direct (L53). | measured |
| sing-box (Terminal) | the config from `bash mac/vless-to-singbox.sh` (default mode), run with `sudo sing-box run -c <config>` | TUN for the whole computer, every DNS question caught and sent over DNS over TLS through the tunnel, IPv6 caught, local network direct (L54). Vision links only. | Docker-tested; on this computer not yet |
| Wi-Fi DNS | **`1.1.1.1`**: `networksetup -setdnsservers Wi-Fi 1.1.1.1` | Takes the lookups off the local network, so they enter the Tun (see above). | measured with v2rayN |
| Cable (adapter) DNS | the same for that service: `networksetup -listallnetworkservices` shows its name, then `networksetup -setdnsservers "<name>" 1.1.1.1` | The setting is per network service. | same mechanism, not measured |
| v2rayN → Settings → DNS settings → Remote DNS | `https://1.1.1.1/dns-query` | An address needs no extra lookup first (a name like `cloudflare-dns.com` is first resolved by the Bootstrap DNS). | recommended, not measured |
| v2rayN → Domestic DNS, Bootstrap DNS | `77.88.8.8` in Russia (Yandex); `1.1.1.1` elsewhere | The 7.25.6 default 119.29.29.29 is a resolver in China. Domestic DNS answers only for sites routed past the VPN. | recommended, not measured |
| v2rayN → other DNS switches | leave as they are (Block SVCB and HTTPS on, FakeIP off) | Nothing to gain. | - |
| Link | no change; on a network where it fails, the other fingerprint (`firefox` instead of `chrome`) | `chrome` fails on some Russian networks (L52). | user report |

**With the VPN off**, `1.1.1.1` still works, plain and unencrypted: no less private than the provider's resolver, but
in Russia answers on the way can be faked. Keep the VPN on there.

## 2. The computer on the travel router's Wi-Fi (GL-MT3000 with Podkop)

The router sends every device on its WORK network through the server ([Router setup](src/pages/router-setup.html),
step 5: Fully Routed IPs). The computer needs no VPN client of its own there.

**On the computer**

| What | Set to | Why | Status |
|---|---|---|---|
| v2rayN / sing-box | **off** (quit v2rayN: Cmd+Q) | The router already tunnels; a second tunnel inside it only adds delay and a second place to fail. | reasoning |
| Wi-Fi DNS | keep **`1.1.1.1`** (the same setting everywhere, nothing to switch) | With every device fully routed, the computer's lookups to 1.1.1.1 leave the router through the tunnel like any other traffic. | to check on the real router (V7) |
| Wi-Fi network | WORK, with "Auto-Join" on and other saved networks lower in the list | So the computer does not wander onto a hotel Wi-Fi without the router. | - |

**On the router** (Services → Podkop; settings in the main section)

| What | Set to | Why | Status |
|---|---|---|---|
| Connection, Fully Routed IPs | as in Router setup step 5 | Every device on WORK through the server. | documented by Podkop |
| DNS Protocol Type | **DoT** | Lookups the router itself makes are encrypted: the provider can neither read nor fake them, even if they leave without the tunnel. | Podkop option (podkop.net); path not tested |
| DNS Server | **`1.1.1.1`** | Same resolver as the computer. Podkop's own guide recommends the provider's plain DNS or `77.88.8.8` for proxy mode and calls foreign DoT/DoH "unstable recently": if sites stop resolving in Russia, try `77.88.8.8` with UDP, then rerun V7. | Podkop docs, 2026-12-05 |
| Bootstrap DNS Server | `77.88.8.8` | Needed only when the DNS Server is given by name; harmless otherwise. | Podkop docs |
| Don't Touch My DHCP | off (default) | Podkop then makes sing-box the router's resolver (the computer → dnsmasq → sing-box → DNS Server). | Podkop docs |

**V7, the DNS check on WORK** (Router setup step 6): on the computer, with v2rayN off, run section 3's check. Pass: not the
local provider's resolver. Not yet known: whether Podkop's own DNS questions leave through the tunnel or straight
from the router, and whether it catches lookups a device sends to its own resolver; V7 answers what matters.

## 3. The checks

The full step-by-step check of every link, with all logs in one folder: [FIELD-CHECK.md](FIELD-CHECK.md).


On the computer, Terminal (`~]`):

```
dig +short TXT o-o.myaddr.l.google.com
```

It prints the address of the resolver Google sees. Compare once with the VPN off (that is the local provider's) and
then with the VPN on: it must be a different one. A second opinion: `dig +short whoami.akamai.net`.

What websites see: `curl -s https://api.ipify.org; echo` must print the server's address. Full picture (proxy,
running clients, TUN routes, DNS): `bash mac/proxy-state.sh --log-dir <folder>`.

## 4. When to set DNS back to Empty for a while

```
networksetup -setdnsservers Wi-Fi Empty       # back to the network's own resolver
networksetup -getdnsservers Wi-Fi             # shows what is set now
```

- **A login page** (hotel, café, airport Wi-Fi): it often needs the network's own DNS. Log in, then set `1.1.1.1`
  again.
- **A network that blocks outside DNS** (some offices, hotels): with the VPN off nothing resolves. With the VPN on it
  does not matter, the lookups go through the tunnel.
- **Local names** (a router page or printer by name, `.lan` names) are served by the local router. Typing the address
  (e.g. `192.168.8.1`) works with either setting.

Keeping `Empty` all the time brings the leak back whenever a VPN client runs on the computer.
