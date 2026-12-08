# How it works

For anyone who wants to know why the system is built this way: at the end you know each link of the chain, how a filter decides what to cut, how the tunnel hides, and which risks remain.

<a id="chain"></a>
## The chain: every hop your traffic makes

A web page requested from inside a [restrictive network](80-terms.md#t-restrictive-network) passes these points.
A failure at any one of them breaks everything after it. That is why each point is tested on its own, not only
"does the VPN work?".

| # | Point | What can break it |
|---|---|---|
| 1 | Your device and its apps | Some local apps (banks, state services) refuse to work while a VPN is active. A VPN app left half-stopped leaves a proxy or route behind. |
| 2 | [The travel router](80-terms.md#t-travel-router) | Wrong settings, lost settings after an unclean start, a line that accepts only one registered device. |
| 3 | The provider and its filter | Blocking that differs by provider, region and time of day. |
| 4 | Internet links and the hoster's network | Whole address ranges of a hoster blocked. |
| 5 | [The VPN server](80-terms.md#t-vpn-server) and its [camouflage site](80-terms.md#t-camouflage-site) | Server down, payment missed, the camouflage site unreachable from the server. |
| 6 | The destination | A site that refuses visitors from the server's country, or a corporate VPN with its own needs. |

The filter at point 3 sees only the outer connection: an encrypted connection to the VPN server's address that
looks like a visit to the camouflage site.

<a id="filter"></a>
## How the filter decides what to cut

The filter sits in the provider's network and reads traffic as it passes ([DPI](80-terms.md#t-dpi), deep packet
inspection). It can drop, slow or reset a connection. It does not need to break the encryption: the outside of a
connection already tells a lot. It asks roughly these questions.

| Test | What it looks at | How this system answers |
|---|---|---|
| Where is it going? | Lists of blocked addresses, up to whole address ranges of hosters popular for VPNs. | Hosters chosen by criteria and tested from inside **before** setup; a second server at another hoster. |
| What protocol is it? | Classic VPNs have recognisable handshakes. Plain WireGuard and OpenVPN are among those blocked this way. | VLESS over TLS 1.3: the same shape as a browser opening an HTTPS site. |
| Which site does it name? | The first message of an HTTPS connection carries the site name in plain text ([SNI](80-terms.md#t-sni)). Names of blocked sites are cut at once. | The tunnel names an ordinary, unblocked site: the camouflage site. |
| How does it behave? | A suspicious connection may be allowed to start, then silently stalled after the first few kilobytes ([freeze](80-terms.md#t-freeze)). | [Vision](80-terms.md#t-vision) hides the "tunnel inside TLS" rhythm; tests use large downloads and long runs, not one page. |
| What is the server really? | A filter may connect to a suspicious address itself to see what answers ([active probing](80-terms.md#t-active-probing)). | [Reality](80-terms.md#t-reality): a visitor without the key is passed to the real camouflage site and sees its real certificate. |

**Not proven:** that the filter actively probes servers; this project never observed it, it is the reason
Reality was chosen.

Beyond reach of any setup:
- **[Whitelist mode](80-terms.md#t-whitelist-mode).** Some networks, mobile data most often, are switched at times
  to "only allowlisted addresses". No tunnel to a foreign server works then. The only answer is another network:
  a home or hotel line through the travel router.
- **Throttling.** A connection that is slowed, not cut, still "works". Only a large download and a monitor over
  hours, evening included, show it.
- **A blocked CDN.** A network may block a large content network at times. Sites and test services hosted there
  then fail while the tunnel itself is fine; the repository's checks compare against a second service on another
  network for this reason.

<a id="reality"></a>
## How VLESS and Reality hide the tunnel

- [Xray](80-terms.md#t-xray) is the program on the VPN server and inside the client apps.
- [VLESS](80-terms.md#t-vless) is its tunnel protocol: a thin layer that carries your traffic inside TLS.
- [Reality](80-terms.md#t-reality) is the disguise. It makes the server look, to everyone except you, like an
  ordinary website that belongs to someone else.

One server, two answers:

```
 your client:  "hello, I am a browser visiting <CAMOUFLAGE_SITE>" + hidden tag made with the server's key
               -> server sees a valid tag -> the tunnel opens to the internet

 a probe:      the same hello, without a valid tag
               -> server relays it untouched to <CAMOUFLAGE_SITE> -> the probe sees a real site and its real certificate
```

To the filter both conversations look the same: TLS 1.3 to a real site's name. Only the holder of the key gets a
tunnel.

<a id="camouflage"></a>
## The camouflage site, and why it matters

Reality must name some real site. The setup picks a site next to the server: in the server's own address range, one
that answers TLS 1.3 and whose name points at that address. Big brand names are avoided, because a small server
naming a famous brand is a mismatch a filter can see.

The important mechanics: **for every incoming connection, the server first opens a connection to the camouflage
site.** It copies the visitor's first message there, and either relays the visitor (no key) or reads the shape of
the site's answer to imitate it (with the key). Consequences:

- Every client connection and every probe is also a connection to the camouflage site.
- If the server cannot reach the site and the site stays silent, **every handshake hangs**: clients time out,
  while Xray looks healthy, logs nothing and its ports stay open. If the site refuses outright, handshakes fail at
  once.
- A site owned by a stranger can change, move or vanish without warning.

So the camouflage site is part of the chain, and it is checked like the server: `server/reality-check.sh` tests
whether each port passes a visit on to it, and `server/change-camouflage.sh` replaces it, keeping keys and client
IDs (only the site name in the links changes, so every client needs the new link). Steps:
[Server: the camouflage site](10-server.md#camouflage), [Operate: change the camouflage site](40-operate.md#camouflage).

An own domain on the server itself as the camouflage ([self-steal](80-terms.md#t-self-steal)) removes the stranger:
the name and the address always agree, and nothing depends on a third party. It costs a domain and a small web
server to maintain. **Not proven:** self-steal was not set up or tested in this project.

<a id="vision-xhttp"></a>
## Vision and XHTTP: two entry points

Each server offers two links, one per entry point:

| | [Vision](80-terms.md#t-vision) | [XHTTP](80-terms.md#t-xhttp) |
|---|---|---|
| Port | TCP 443 | TCP 8443 |
| How it hides | Passes the inner encryption straight through, so there is no "encrypted inside encrypted" pattern. | Chops traffic into ordinary-looking HTTP requests. |
| Role | Main. The one the travel router uses. | Backup and test variant: a different traffic shape fails in different ways. |

Having both raises the chance that one passes when a filter targets a traffic shape. Port 443 is the main one
because Reality on another port draws more attention. The travel router takes only the Vision link: XHTTP needs a
special build of its engine.

<a id="fingerprint"></a>
### The browser fingerprint

Every browser builds its opening TLS message slightly differently. The client copies one of them exactly
(`chrome`, `firefox`, `safari`, ...; the [fingerprint](80-terms.md#t-fingerprint) is the `fp` setting of a link).
A filter may single out one fingerprint; when one fails, another may pass (**Not proven:** that a network blocks one
fingerprint in particular). The fingerprint is chosen by the client alone, so changing it needs no change on the
server. Some values fail the handshake with current servers. Which value to use:
[Clients: fingerprint](20-clients.md#fingerprint).

<a id="why-router"></a>
## Why a travel router

The [travel router](80-terms.md#t-travel-router) runs the tunnel once, for every device on its Wi-Fi:

- **Devices that cannot run a client app** (a TV, a game console, a guest's device, a managed work laptop) still go
  through the VPN server: they only join the router's Wi-Fi.
- **No app to keep running.** Phones and computers on the router's Wi-Fi need no VPN app, and nothing is left behind
  on them when it stops.
- **A corporate VPN behind it.** A corporate VPN client (for example one based on OpenVPN, which filters block)
  runs as usual on the work laptop, inside the router's tunnel; the filter sees only the outer VLESS + Reality
  connection. Nothing is installed on a company-managed machine. Use it only where the organisation that runs the
  corporate VPN allows working from that place; never to hide where you work from. **Not proven:** a corporate VPN through the travel router was not tested in
  this project.
- **Any network.** At a hotel or cafe the router joins that Wi-Fi as a client (repeater), and your devices keep
  their usual Wi-Fi name and settings.

A tunnel inside a tunnel leaves less room per packet ([MTU](80-terms.md#t-mtu)); large transfers of an inner VPN
can stall unless packet sizes are clamped. **Not proven:** the repository's router scripts do not set MSS clamping;
it was not needed by anything tested here.

Why one model, and two of it: two identical units (main and spare) mean a settings backup fits the spare one to one,
and the router scripts are proven on one model only (proven on: GL-MT3000).

<a id="risks"></a>
## The main risks and what covers each

| Risk | What covers it |
|---|---|
| The provider's filtering differs by provider, region and time of day; one line passing proves little. | Tests from a probe machine inside; a monitor of hours including the evening; tests on more than one provider where possible. |
| The server's address or the hoster's whole range gets blocked. | A second server at another hoster, in another country and network; monthly billing, so a dead address costs at most a month. |
| The camouflage site becomes unreachable from the server, and every connection hangs. | `server/reality-check.sh` after any doubt; `server/change-camouflage.sh` to move; no load tests through a production server's camouflage site. See [Troubleshooting: handshakes hang](50-troubleshoot.md#handshake-hangs). |
| One fingerprint gets singled out. | Another `fp` value in the link ([Clients: fingerprint](20-clients.md#fingerprint)). |
| A link leaks (it was placed on a machine you do not control). | Rotate the server's keys; links are kept only in the password manager. See [Operate: rotate keys](40-operate.md#rotate-keys). |
| A missed payment suspends the server. | Renewal dates noted, billing paid ahead. |
| The travel router loses its settings or fails. | Reboot by command, never by the power; the spare unit; a settings backup. See [Router: backup](30-router.md#backup). |
| Whitelist mode on a network. | Nothing technical: use another network. |
| A local app refuses to work while a VPN is active. | Use it on a network without the tunnel. **Not proven:** a separate direct Wi-Fi network on the router was planned, not built. |
| The test that "works" proves too little. | Each gate checks the address websites see, repeated requests, a large download and hours of monitoring, not one page. See [Map](00-map.md#gates). |

More rules learnt the hard way: [Rules](60-rules.md). Why each part was chosen: [Decisions](90-decisions.md).
