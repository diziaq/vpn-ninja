# Decisions

For anyone who wonders why the system is built this way: at the end you know each design decision, its reason, and what would change it.

Each decision is kept until new evidence speaks against it. "What would change it" names that evidence.

<a id="gated-rollout"></a>
## Prove the cheapest decisive question first

**Decision:** Build in stages. Before each stage, answer the cheapest question that could stop the plan (for example: does a test web server on the rented address answer from inside the restrictive network?), and spend money or effort on the next stage only after that [gate](80-terms.md#t-gate) passes. Buy the second server only after the first one passed a [tunnel test](80-terms.md#t-tunnel-test).

**Why:** a failed stage then costs little, and nothing is bought for a plan that cannot work.

**What would change it:** nothing technical; it is a working rule.

<a id="protocol"></a>
## VLESS with Reality on your own server

**Decision:** The main way out is your own [VPN server](80-terms.md#t-vpn-server) running [Xray](80-terms.md#t-xray) with [VLESS](80-terms.md#t-vless) and [Reality](80-terms.md#t-reality). A commercial VPN service is a backup only. Routers use VLESS too.

**Why:** plain WireGuard and OpenVPN are easy for a filter to recognise and block; older AmneziaWG versions are detectable; the travel router cannot run newer AmneziaWG. Reality makes a connection look like a visit to a real site and answers probes like that site.

**What would change it:** a tunnel test from inside the restrictive network where VLESS with Reality fails on several servers while another protocol passes.

<a id="two-entry-points"></a>
## Vision on 443 as the main entry point, XHTTP on 8443 as backup

**Decision:** Each server offers two entry points: [Vision](80-terms.md#t-vision) on TCP 443 (main; the router uses it) and [XHTTP](80-terms.md#t-xhttp) on TCP 8443 (backup, a different traffic shape).

**Why:** port 443 is where real HTTPS sites answer; Xray itself warns that Reality on another port draws more attention. A second traffic shape helps if one shape gets filtered.

**What would change it:** XHTTP stays only while it clearly helps; tests from inside showing it adds nothing would remove it.

<a id="script-not-panel"></a>
## Configure the server by script, not with a web panel

**Decision:** `server/setup-server.sh` installs and configures Xray. No web admin panel is installed.

**Why:** fewer manual steps for someone without network knowledge, no admin page open to the internet, and every server is set up the same way.

**What would change it:** a need to manage many users' keys by hand; a panel could then be added, never open to the public.

<a id="hosting"></a>
## Two servers at two different hosters

**Decision:** Run two VPN servers at two different [hosters](80-terms.md#t-hoster), on different networks and in different countries, both outside the restrictive country. Criteria for a hoster: not a big cloud, not owned in the restrictive country, a clean operating system image, monthly billing, and addresses in a /24 that are reachable from inside. Both servers run the same system version (Ubuntu 24.04, the only one the scripts ran on).

**Why:** one blocked address range, one hoster's outage or one hoster's policy change then leaves the other server working. Filters may block whole address ranges of hosters popular with VPNs. Monthly billing limits the loss if an address gets blocked.

**What would change it:** the second hoster's address failing the test from inside (then the next candidate by the same criteria); a new system version only after the scripts are tested on it.

<a id="monthly-billing"></a>
## Pay monthly until the server is proven

**Decision:** Rent each server monthly at first; pay for a longer term only after it passed its tunnel test and a [monitor run](80-terms.md#t-monitor-run). Renew before the paid period ends.

**Why:** an address can get blocked later; a short term limits the loss, and a refund window covers the test period where a hoster offers one.

**What would change it:** months of stable use from inside, and a clearly lower long-term price.

<a id="register-honestly"></a>
## Register with the hoster under your real details, without a VPN

**Decision:** Open hoster accounts with real details, a personal email and two-factor login, from an ordinary internet connection with no VPN.

**Why:** hosters run fraud checks and often forbid a VPN while ordering; real details keep refunds and account recovery possible.

**What would change it:** nothing technical.

<a id="new-address-new-test"></a>
## A new address needs its own test from inside

**Decision:** Rely on a server only after a tunnel test from inside the restrictive network on its own address. A replacement server in another /24 is not covered by the old server's tests.

**Why:** filters block address ranges, so one address passing says nothing about another range.

**What would change it:** nothing; it follows from how blocking works.

<a id="monitor-acceptance"></a>
## Accept a server after a restartable monitor run

**Decision:** Instead of one long uninterrupted test, start a restartable monitor right after the first tunnel test. Accept the server after at least 3 hours, including at least 1 hour of the local evening peak, with at least 97 % of cycles successful (cycles when the inside line itself was down do not count) and no outage of 1 hour or more.

**Why:** time on the probe machine is short; an evening window catches most problems (late stalls, evening throttling). Not covered: policy changes between night and day, and an address getting flagged over several days; longer runs keep monitoring.

**What would change it:** failures that appear only after days of use.

<a id="camouflage"></a>
## Camouflage: a neighbour site from the server's own /24

**Decision:** `server/setup-server.sh` picks the [camouflage site](80-terms.md#t-camouflage-site) automatically: a TLS 1.3 + HTTP/2 site in the server's own [/24](80-terms.md#t-slash-24) whose name points back to its address; it takes the first site that qualifies. `server/find-camouflage.sh` ranks the candidates ([self-steal-like](80-terms.md#t-self-steal-like) first), and `server/change-camouflage.sh` moves to a better one. The scan stays small (one visit per address). When the site fails, `server/change-camouflage.sh` moves the server to another neighbour site (dry run first; keys and client IDs kept, only the [SNI](80-terms.md#t-sni) changes), and `server/reality-check.sh` confirms it. No load tests through a production server's camouflage site.

**Why:** a big brand's name on a small hosting address, or a name that does not match the hosting, is itself suspicious. Large scans from a server can get it flagged for abuse. Every client connection also contacts the camouflage site, so a small site may ban the server or disappear; a load test multiplies that.

**What would change it:** [self-steal](80-terms.md#t-self-steal) with your own domain (no third party left; **Not proven:** not set up or tested by this guide's scripts), or repeated failures of neighbour sites.

<a id="leaked-links"></a>
## Links on a machine you do not control count as leaked

**Decision:** Once a [VLESS link](80-terms.md#t-vless-link) was placed on a machine you do not control (a probe machine, a friend's device), treat it as leaked when the test is over and [rotate the keys](80-terms.md#t-rotate) with `server/rotate-keys.sh`. Never rerun the setup to change keys.

**Why:** whoever has a link can use the server. Rotation replaces every secret but keeps the tested camouflage site and ports; a new setup would scan for a new site.

**What would change it:** per-person client IDs, so one tester can be removed without changing everyone's link. **Not proven:** the repository has no script for that yet.

<a id="probe-machine"></a>
## Test on the probe machine without admin rights, in local proxy mode

**Decision:** On the [probe machine](80-terms.md#t-probe-machine), run a portable client in [SOCKS proxy](80-terms.md#t-socks-proxy) mode only; never a whole-machine VPN there.

**Why:** you have no admin rights on it, and a whole-machine VPN would cut the Remote Desktop session you reach it through.

**What would change it:** admin rights and another way in to the machine.

<a id="evidence"></a>
## Every script writes one evidence log

**Decision:** Every script writes exactly one [evidence log](80-terms.md#t-evidence-log) per run, also on failure, with secrets masked. Quick checks come first; deep checks later.

**Why:** a log you can send or compare later turns "it worked yesterday" into a fact, and a failure leaves a trace instead of nothing.

**What would change it:** nothing; it is a working rule.

<a id="verify-effective-state"></a>
## Verify the effective state, not the written file

**Decision:** Scripts check what is in force, not what they wrote: for SSH the settings the server actually uses (`sshd -T`), for Xray the running service, its listening ports and a `xray run -test` of the config, with a rollback on failure.

**Why:** a hoster's image can hold settings that override a written file, so a change can look done and not be.

**What would change it:** nothing; it is a working rule.

<a id="router-model"></a>
## One router model, two identical units, official OpenWrt with Podkop

**Decision:** The [travel router](80-terms.md#t-travel-router) is the GL.iNet GL-MT3000 only, two identical units (one in use, one spare), [flashed](80-terms.md#t-flash) with official [OpenWrt](80-terms.md#t-openwrt) and [Podkop](80-terms.md#t-podkop). Its newer Wi-Fi 7 sibling is not used.

**Why:** the same model lets a [settings backup](80-terms.md#t-backup-archive) restore one-to-one on the spare. The newer model had OpenWrt support only recently and a Wi-Fi driver still maturing.

**What would change it:** mature OpenWrt support for another model, proven with the same router checks. Until then any other model is not proven.

<a id="regional-units"></a>
## Regional editions are fine; always reflash your own checked image

**Decision:** A [regional edition](80-terms.md#t-regional-edition) of the GL-MT3000 is accepted, also as the unit in use, if its Wi-Fi passes the checks after official OpenWrt is installed. Never apply a region patch. Even if a seller preinstalled OpenWrt, install your own checksum-verified image through [recovery mode](80-terms.md#t-recovery-mode).

**Why:** regional units are easier to get and cheaper, and their stock firmware is replaced anyway. A region patch writes next to the Wi-Fi calibration data. Recovery mode does not run the seller's software, so the system comes only from the checked image.

**What would change it:** a regional unit failing the Wi-Fi checks under OpenWrt.

<a id="offline-kit"></a>
## Prepare the router kit offline, before you need it

**Decision:** Build the [offline router kit](80-terms.md#t-offline-router-kit) on the computer while the internet works (`tools/fetch-router-kit.sh`), and prove it installs with no network. Test the router's VPN settings on the computer with the router's own sing-box build (`mac/test-singbox-config.sh`) before the router is in place.

**Why:** inside the restrictive network the package servers may be unreachable, and the router has no internet until Podkop works.

**What would change it:** nothing; the kit costs little.

<a id="behind-home-router"></a>
## At home, the travel router sits behind the home router

**Decision:** At home, the travel router's WAN socket goes into a LAN socket of the [home router](80-terms.md#t-home-router), with the travel router's own [MAC address](80-terms.md#t-mac-address); nothing is asked of the provider. The home router stays on the line and keeps its own Wi-Fi as a fallback. A borrowed MAC address is used only for a test, on the one device on the line, and restored afterwards.

**Why:** a [provider's line tied to one device](80-terms.md#t-providers-line-tied-to-one-device) accepts only the home router, and two devices with the same MAC address on one network clash. Where it was measured, the home router's socket did not limit the VPN speed; check yours with [Speed](40-operate.md#speed).

**What would change it:** a faster VPN path that makes the home router's socket the limit.

<a id="managed-computers"></a>
## Manage servers from a device you own

**Decision:** Manage the servers from a computer you own. On a computer managed by an organisation, never switch off or bypass its security software; disconnect its own VPN from its menu if it blocks the way to your server.

**Why:** bypassing an organisation's controls breaks its rules and can cut the computer off its network.

**What would change it:** nothing.
