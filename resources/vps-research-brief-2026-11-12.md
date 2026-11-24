# VPS research brief (external, 2026-11-12): summary

Source: a research brief the user got from another assistant conversation (baseline dated 2026-11-11, recheck
2026-11-12). It is a list of leads, not verified data. Prices and labels below are that brief's claims and have
not been checked here unless a line says so. Numeric test IPs from the brief are left out: resolve the hostnames
again before any use.

## Scope of the brief

- VPS hosting for a self-hosted personal VPN used from Russia (not retail VPN subscriptions).
- Research only: no purchases, KYC, contact with providers or deployments.
- Expected output: three shortlists (test now / cheap but unknown / defer), a comparison table, a sheet of test
  endpoints, a log of corrections, and a minimal next step with its cost.

## Commercial fields worth recording per provider and location

- Smallest orderable Linux VPS and the cheapest practical one; vCPU/RAM/disk, architecture, virtualisation,
  CPU burst limits, TUN/TAP.
- Dedicated IPv4 included or extra. IPv6-only and NAT offers go in separate rows, never ranked as equal.
- Monthly rate without commitment; the real 12-month payment; forced 24/36-month terms; minimum upfront;
  renewal price.
- Setup, deposit, backup, disk, IP and payment fees; VAT basis; traffic allowance versus port speed and fair use.
  Does upload count towards the allowance?
- Promotions: expiry, eligibility, whether they recur. Expired 11.11 or Black Friday deals are not live.
- Contracting company country, kept separate from the datacentre country and city.
- Account and payment rules for a Russian resident. AUP: is a private VPN allowed? Permission for personal use
  does not cover reselling access.

## Russia-facing availability: keep these separate

The marketing site, the account panel, registration and payment, connectivity to the exact VPS IP or prefix,
HTTP/TCP transfer, and the VPN transport working end to end.
Record the brand, the infrastructure operator, the origin ASN, prefix, IP, datacentre, protocol, Russian ISP
(fixed or mobile), region and timestamp.
- One failed IP does not prove the whole company or ASN is blocked. One working IP does not prove every IP works.
- "Not orderable" (out of stock) is not "blocked in Russia".
- Evidence labels: recent repeated success / historical positive / unknown / mixed / reproducible impairment
  with a passing non-Russian control.

## Test method (stronger than common community scripts)

1. Use at least two Russian access networks (one fixed, one mobile) plus a non-Russian control.
2. Resolve IPv4 and IPv6 separately. Confirm the response comes from the intended network, not a CDN or proxy.
3. Record DNS, TCP connect, TLS handshake, HTTP status, Content-Type, Content-Length/Range, bytes and TTFB
   separately.
4. Request a bounded range (256 KiB to 1 MiB), with timeouts and a few repeats. If the server ignores Range,
   cap the transfer client-side and record that.
5. For HTTPS to a chosen IP, keep the hostname, Host and SNI (`curl --resolve`). A certificate error on
   `https://IP/` is not a block, and certificate checks must never be turned off silently.
6. Check that the 200/206 body is the expected object, not a small error or HTML page. HEAD, ping or a SYN/ACK
   proves nothing about sustained transfer.
7. Classify each failure: DNS fail / refused / TLS error / HTTP rejection / zero-byte timeout / partial /
   low throughput.
8. HTTP/TCP success does not prove a UDP tunnel works, and a working UDP tunnel does not prove TCP works.
   Without a real end-to-end test, the VPN result is "not tested".
9. No port or subnet scanning. Keep a small timestamped log.

## Test endpoints named (refresh before use)

- Time4VPS: https://lg.time4vps.com/ (`25MB.test`, `100MB.test`). https://ip.time4vps.com/ shows the
  visitor's own IP; it is not a test IP.
- HostHatch: official looking glass per location, e.g. http://lg.ams.hosthatch.com/. Find the locations from the
  looking glass itself; don't construct hostnames.
- LiteServer: https://lg-drn.liteserver.nl/testfiles/128MB.testfile; test-IP knowledge base:
  https://clients.liteserver.nl/index.php?rp=/knowledgebase/9/Which-IP-can-I-use-to-test-your-network.html
- RackNerd Amsterdam: https://lg-ams.racknerd.com/test_files/100MB.test. This says nothing about its US plans.
- Kuroit London: test IP published on its Windows RDP page; whether it matches the Linux plan is unconfirmed.
- Hetzner: https://fsn1-speed.hetzner.com/100MB.bin, https://hel1-speed.hetzner.com/100MB.bin
- OVH: https://proof.ovh.net/ (datacentre-specific endpoints).
- Vultr: https://fra-de-ping.vultr.com/vultr.com.100MB.bin, https://ams-nl-ping.vultr.com/vultr.com.100MB.bin
- Scaleway (legacy): http://ping.online.net/10Mo.dat. It does not represent the current cloud prefixes.
- Webdock: community host `2a83ae492625dc42fea29d2e0fb3f84c.ip.looking.house/100.mb`.
- netcup looking glass: for manual use only (its terms forbid automation); it is not a Russian vantage point.
- No public test endpoint: record "test IP not obtained". Never guess paths or treat a 404 as a block.

## Community evidence

- freeze-check (https://github.com/MarkSinD/freeze-check, Habr https://habr.com/ru/articles/1104904/):
  measurements on 2026-11-05/06. Verdicts: PASS = 256 KB or the whole file arrived; FREEZE = 1 B to 64 KB;
  NONE = zero bytes (not by itself proof of filtering). Weaknesses: TLS not verified (`-k`), HTTP status not part
  of the verdict, so a small error page can count as PASS. `targets.tsv` blob SHA
  e590db3ee2936ff62b65315f15808000696b8065 (a blob, not a commit).
- https://roskompozor.ru/hosting-rating/ is community monitoring, not the regulator, and its samples are not
  random. Aeza runs two separate networks (AS210644, AS216246); don't merge them. Contabo (AS51167) has only a
  small positive sample.
- Cloudflare blog, June 2025: historical context only.

## Corrections the brief made to its own baseline (2026-11-12)

1. Webdock: the raw table has a positive result for Denmark. Essential is EUR 25.80/year (1 vCPU / 2 GB /
   15 GB NVMe), which puts it ahead of Time4VPS on published price.
2. VDSina: the 80 RUB/day 4/8 plan is not its minimum; a configurable cloud exists, and its real minimum is not
   established.
3. Timeweb: 1,920 RUB Ultra is one family and location, not the company minimum.
4. Hetzner: CX23 and CAX11 are marked unavailable on the public page.
5. Vultr: the USD 3.50 figure is unverified. Ignore vultr2.com (ownership not established).
6. Time4VPS: Linux 2 shows EUR 2.30/month (one-year promo section) and EUR 6.38/month on renewal. EUR 27.60/year
   is arithmetic; the checkout total is unconfirmed.
7. RackNerd: the Amsterdam test point (AS36352) does not cover the cheap US offer.
8. Price pages still matched for RUVDS, netcup pico, Webdock, Aruba, FirstVDS (price list dated 9 Nov), HostHatch
   USD 4, Kuroit GBP 3, Shock USD 4.99, Linode, DigitalOcean USD 4, IONOS, Hostinger, Aeza WAWs-1 and RackNerd.
   Checkout and stock were not verified.
9. OVH "from EUR 3.81": term and basket unresolved. Scaleway: full disk + IPv4 quote needed. Contabo: base and
   24-month promo are mixed together; the 12-month price needs checking.
10. None of the 25 providers was shown to run the intended VPN end to end from Russia.

## Baseline table (claims dated 2026-11-11; not verified)

Specs are vCPU / RAM GB / disk GB. "12x" means monthly times 12. Old labels: P = positive community report,
W = weak positive, U = unconfirmed, I = impairment or mixed reports.

| Provider | Config | Location | Monthly | First year | Old label |
|---|---|---|---|---|---|
| Time4VPS Linux 2 | 1/2/25 | LT | EUR 2.30 (annual) | EUR 27.60; renewal EUR 76.56 | P |
| HostHatch | 1/2/10 NVMe | US, EU, APAC | from USD 4 | USD 48 (12x) | P |
| Kuroit | 1/1/15 | UK, US, NL+ | GBP 3 | GBP 36; stock unknown | P |
| Shock Hosting | 1/2/30 | US+ | USD 4.99 | ~USD 50.90 (15 % annual) | P |
| Contabo | 4/8/100 | DE | EUR 5.50; 4.40 on 24 mo | EUR 66 (12x) | W |
| LiteServer | 1/1/512 HDD | NL | EUR 6 (NVMe EUR 8) | EUR 72 | P |
| HostVDS | 1/1/10 NVMe | HK; FR | USD 0.99; FR EUR 1.49 | USD 11.88 | U |
| RUVDS | 1/0.5/10 HDD | RU | RUB 149 | RUB 1,788 | U |
| Webdock Essential | 1/2/15 NVMe | DK | EUR 2.15 | EUR 25.80 | U, corrected to P |
| netcup pico | 1/1/30 | Nuremberg DE | EUR 2.21 incl. VAT | EUR 26.52; one per customer | U |
| Aruba Cloud O1I1 | 1/1/20 | IT | EUR 2.49 ex VAT | EUR 29.88 | U |
| FirstVDS | 1/1/15 | Moscow | RUB 299 | RUB 3,588 | U |
| Akamai/Linode Nanode | 1/1/25 | many | USD 5 | USD 60 | U |
| IONOS | 1/2/60 NVMe | US, UK, DE, ES | USD 2 for 3 mo, then 6 | USD 60 | U |
| Hostinger | 1/4/50 NVMe | many | USD 6.49 on 24 mo | upfront USD 155.76 | U |
| Timeweb Ultra | 1/1/15 NVMe | Moscow | RUB 1,920 | RUB 23,040 | U |
| VDSina | 4/8/150 | Moscow/Amsterdam | RUB 80/day | RUB 29,200 | U |
| THE.Hosting Ferrum | 1/0.5/15 NVMe | unresolved | EUR 1 | max 6 mo, KYC | U |
| RackNerd Specials | 1/1/20 | US | ~USD 1.83 | USD 21.99/yr | I |
| Vultr | 1/0.5/10 | US | ~USD 3.50 UNVERIFIED | USD 42 | I |
| DigitalOcean | 1/0.5/10 | many | USD 4 | USD 48 | I |
| OVHcloud VPS-1 | 2/4/40 NVMe | EU/NA | from EUR 3.81 | from EUR 45.72 | I |
| Scaleway STARDUST1-S | 1/1/10 | NL/PL, stock-dependent | ~EUR 4.45 | ~EUR 53.40 | I |
| Aeza WAWs-1 | 1/2/30 NVMe | Warsaw | EUR 5.93 | ~EUR 62.62 | I |
| Hetzner CX23 | 2/4/40 NVMe | DE/FI | EUR 5.49 + 0.50 IPv4 | EUR 71.88; unavailable | I |

Other claims: Time4VPS Linux 1 (1/1/10) EUR 2.48/month annual, EUR 29.76/year. netcup pico IPv6-only
EUR 19.32/year. Vultr IPv6-only USD 2.50/month (UNVERIFIED). Scaleway IPv6-only ~EUR 0.80/month. Fornex was left
out because of conflicting EUR 5.50 / 7 figures (recheck it). Free tiers were not compared.

## Official sources

- Time4VPS: https://www.time4vps.com/linux-vps/ ; payment methods
  https://help.time4vps.com/en/articles/315972-what-payment-methods-do-you-accept
- HostHatch: https://hosthatch.com/
- Kuroit: https://www.kuroit.com/vps/
- Shock: https://shockhosting.com/virtual
- Contabo: https://contabo.com/en-us/vps/
- LiteServer: https://liteserver.nl/nvme-ssd-vps/
- HostVDS: https://hostvds.com/pricing
- RUVDS: https://ruvds.com/ru/vps_start/
- Webdock: https://webdock.io/pricing
- netcup: https://www.netcup.com/en/server/vps/vps-pico-g11.5s-iv-12m-nue
- Aruba: https://www.arubacloud.com/vps/
- FirstVDS: https://firstvds.ru/docs/tariffs.html
- Linode: https://www.akamai.com/cloud/pricing/cpu
- IONOS: https://www.ionos.com/servers/vps.html
- Hostinger: https://www.hostinger.com/vps-hosting
- Timeweb: https://timeweb.cloud/services/vds-vps
- VDSina: https://vdsina.ru/pricing
- THE.Hosting: https://the.hosting/en/1-dollar-vps-server
- RackNerd: https://www.racknerd.com/specials/
- Vultr: https://www.vultr.com/pricing/
- DigitalOcean: https://www.digitalocean.com/pricing/droplets
- OVH: https://www.ovhcloud.com/en-ie/vps/
- Scaleway: https://www.scaleway.com/en/pricing/virtual-instances/
- Aeza: https://aeza.net/virtual-servers
- Hetzner: https://www.hetzner.com/cloud/cost-optimized/
- Fornex: https://fornex.com/virtual-private-servers/
- FX reference: https://cbr.ru/currency_base/daily/. The brief's FX rates from 2026-11-11 are not current inputs.
