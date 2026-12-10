# Emergency entry on alwaysdata's free plan (VLESS over XHTTP behind their HTTPS)

For the user, when every own server is unreachable from Russia and something must work today. From scratch to a
tested link in about 30 minutes. Proven once, on 2026-12-10, from the home line in Russia: 1 MB at 8.1 Mbit/s
(FACTS, STATUS "Shared HTTPS front"). Terms: [glossary](GLOSSARY.md).

## WARNING: this breaks alwaysdata's rules

**Read this before you start. Running a VPN entry there is against alwaysdata's own rules, and the account can be
suspended without notice.** Use it only as a short emergency bridge, never as the daily path.

**What the rules say, word for word:**

- The SSH login message, shown on every login to an alwaysdata account (read 2026-12-10):
  > You must not:
  >   * use excessive CPU, RAM, I/O or bandwidth
  >   * run applications in the background (e.g. AI agents, bots, proxies)
  >   * run long-lived processes (e.g. for several days)
  >
  > Failure to comply with these rules may result in your account being suspended.
- Their terms of service (the "Terms of use" PDF linked from their legal notice), clause 7.3: "If Alwaysdata discovers
  that the Customer's use of the Service endangers or has a negative impact on the stability, security or quality of
  the Services, the Infrastructure, the programs, the networks the Bandwidth or the infrastructure of Alwaysdata,
  Alwaysdata's other Customers or third parties, Alwaysdata reserves the right to suspend or even cease the provision
  of the Service, including without prior notice."
- Their legal notice: alwaysdata "reserves the right to suspend or delete a free account without notice if the
  legitimacy of the account is disputed".

**Why this use breaks them:**

| Rule | This setup |
|---|---|
| "proxies" | **Broken by design.** Xray here is a proxy: it carries your traffic to the internet on your behalf. Being started as a website does not change that. |
| "excessive ... bandwidth" | Broken by heavy use: every byte you use passes their network twice (in and out). |
| "long-lived processes" | Broken if the site's idle time is set to 0 (the program then runs for days). With the default 1800 s it stops 30 minutes after the last request. |

**How much traffic gets an account blocked: unknown.** alwaysdata publishes no number. Its pricing page gives the free
plan "Disk SSD 1 GB", "RAM 256 Mo", "CPU ¼" and nothing about traffic; its limits page lists no bandwidth or transfer
limit at all (both read 2026-12-10). "Excessive" is not defined, so any amount can be judged excessive, and a proxy is
forbidden whatever its traffic. **Our own caution, not a known limit:** messages, mail and text pages only, well under
a few hundred MB a day, no video, no downloads, no updates through it, and switch it off (section 7) the same day the
emergency ends. The one test so far moved about 1 MB.

What a suspension costs: the account and everything on it (sites, mail), with no refund (it is free) and no
guarantee of notice. Do not keep anything else of value in this account.

## The guided way (recommended): one script does sections 2-6

After section 1 (the account), on the Mac in the repository folder:
```
bash mac/alw-guide.sh --account <ACCOUNT> --links-out .private/work/alw-links.txt --bin-dir .private/work/downloads/macos --known-hosts .private/work/known_hosts --log-dir .private/work/logs/alw
```
`mac/alw-guide.sh` shows each step (PREPARE, ACT, EXPECTED, IF UNEXPECTED), runs what it can itself and checks it:
**upload** (the setup script onto the account), **port** (you read the port in the panel and type it), **install**
(`user-xray.sh` over SSH), **site** (you save the site in the panel; it checks the 404), **link** (copied into
`--links-out`, mode 600, never shown), **test** (`smoke-links.sh`, refused through a tunnel). The alwaysdata password is
asked once. On a failed step: `r` try again, `s` skip, `q` quit; `--from STEP` resumes; `--list` prints the steps.
**When the emergency ends:** the same command with `--off` (the site back to PHP, the files removed there and here).
The sections below are the same steps by hand.

## 1. Account (browser, 5 minutes)

1. Sign up for the free plan at alwaysdata's website with true details (their terms require them). Note the account
   name: it becomes `<ACCOUNT>`; the public name is `<ACCOUNT>.alwaysdata.net`.
2. In the panel, **Remote access -> SSH**: the SSH user is the account name. Note the SSH host shown there
   (`ssh-<ACCOUNT>.alwaysdata.net`); the password is the account password unless you set one there.

## 2. The setup script onto the account (Mac, repository folder; any VPN state)

Once per Terminal window, so no host name is pasted into a command (L18):
```
ALW='<ACCOUNT>@<SSH host from the panel>'
```
Upload the script and its parameter library (asks the password):
```
scp -o UserKnownHostsFile=.private/work/known_hosts server/user-xray.sh lib/params.sh "$ALW":
```
Expected: `user-xray.sh 100%` and `params.sh 100%`.

## 3. Read the port alwaysdata assigns (browser)

**Web -> Sites**: alwaysdata already created a site for `<ACCOUNT>.alwaysdata.net`; edit it (do not add a second
one). On **Configuration**, set **Type** to **User program** (type `User` into the list's search box; it is the last
entry). Under the **Command** field a help text appears, for example: "This command must start an HTTP server that
listens in IPv6 on :: (or fd00::..., available in the IP environment variable) and on port 8100 (available in the PORT
environment variable)". Note the address (`::`) and the port. **Do not submit yet** (the Command field is required and
empty).

## 4. Install Xray as your own user (SSH session; any VPN state)

```
ssh -o UserKnownHostsFile=.private/work/known_hosts "$ALW"
```
On alwaysdata, with the port from section 3:
```
bash user-xray.sh --listen-ip :: --listen-port 8100
```
It asks for `--host`: type `<ACCOUNT>.alwaysdata.net`. What it does (`server/user-xray.sh` v1.1, no root): downloads
Xray 26.11.9 from GitHub and checks its SHA-256 against the pin; writes `~/xray/config.json` (VLESS over XHTTP on the
given address and port, a new client ID and secret path) and checks it with `xray run -test`; writes the link with
`mode=packet-up` to `~/vpn-links.txt` (mode 600; never printed); prints the website command. Expected end:
`Status: DONE` and the command `/home/<ACCOUNT>/xray/xray run -c /home/<ACCOUNT>/xray/config.json`.
If the download fails: add `--zip <file>` with the pinned `Xray-linux-64.zip` uploaded from the Mac
(`.private/work/downloads/probe-bin/`).

## 5. Start it (browser)

Back in the site's form: Type **User program**, **Command** = the command from section 4. **Advanced**: leave
**Idle time** at **1800** (never 0, see the warning). **Submit**.
Check: `https://<ACCOUNT>.alwaysdata.net/` in a browser answers **404 Not Found**. That is right: Xray answers only on
the link's secret path. alwaysdata's own default page there means the command was not saved.

## 6. Test from Russia (Mac, repository folder)

Copy the link into the private work folder (any VPN state):
```
scp -o UserKnownHostsFile=.private/work/known_hosts "$ALW":vpn-links.txt .private/work/alw-links.txt && chmod 600 .private/work/alw-links.txt
```
Then **every VPN off** (v2rayN and any other app quit, the router's VPN paused with its MODE switch), about 30 s:
```
bash mac/smoke-links.sh .private/work/alw-links.txt --bin-dir .private/work/downloads/macos --log-dir .private/work/logs/alw
```
Expected `SMOKE: GO` with `exit <an alwaysdata address>` and a speed. The first request starts Xray: on `STOP`, run it
once more. On a second `STOP`: is the site's type User program with the command saved (section 5)? A link made by
`user-xray.sh` v1.0 has `mode=auto`, which failed while the site was not saved and was never retried: change it with
`sed -i '' 's/mode=auto/mode=packet-up/' .private/work/alw-links.txt`.

**Use it:** put the line from `.private/work/alw-links.txt` into the [password manager](GLOSSARY.md#g-pm), import it into
v2rayN (computer) or v2rayNG (phone), then delete the file. On the routers (Podkop) an XHTTP-over-TLS link has not been
tried: UNVERIFIED.

## 7. Switch it off (when the emergency ends; the same day)

1. Browser: the site back to Type **PHP** (root directory `www/`), **Submit**. This stops Xray at once.
2. SSH session on alwaysdata:
   ```
   rm -rf ~/xray ~/vpn-links.txt ~/user-xray.sh ~/params.sh ~/EVIDENCE-user-xray-*.txt
   ```
3. Mac: `rm .private/work/alw-links.txt`, and delete the entry in the password manager and in the clients.

## Other free fronts (terms read 2026-12-10, none tested)

Most free hosts forbid this outright (Render, Railway, Koyeb, Zeabur, Hugging Face, Deno, Vercel, Netlify, Cloudflare,
Serv00): see FACTS for their exact words. Without such a clause, but with general wording that may still be read against
it: **Fly.io** (any Docker image behind `*.fly.dev`; a card for the monthly allowance), **Back4App Containers** (Docker,
no card), **Northflank** (card). `user-xray.sh` fits any of them only after their rules are read in full (L85).

## What was learnt here (2026-12-10)

- The proxy ban is only in the SSH login message; the terms PDF and help pages do not name it (L85). Read every place
  a host states its rules before building.
- A shared HTTPS front (many sites on one front) gets XHTTP past an address block like server C's: blocking the front
  would hit every site behind it. That is the lasting lesson; the lasting setup is an own server behind a CDN whose
  terms allow it (NEW-SERVER "Before you order").
- The first failed test was not the front: the site had not been saved, so Xray never ran (404 at the front page is
  the sign it runs). Our link tools first knew only Reality links: `lib-links.sh` v1.1 and `smoke-links.sh` v1.1 test
  TLS links too.
