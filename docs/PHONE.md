# VPN on an Android phone: v2rayNG with server C's links

For the user, with the phone in hand and the computer nearby. About 20 minutes. Terms: [glossary](GLOSSARY.md).

**What you get:** the phone's traffic goes through [server C](STATUS.md) on any network that lets it reach C: home
Wi-Fi, a cafe, a hotel, mobile data. At home on BERYL's WORK Wi-Fi the router already tunnels everything; the app is
not needed there (it works, but the traffic is wrapped twice and is slower).

**Proven so far** (the user's Android, v2rayNG 2.3.15): both links through C on home Wi-Fi (2026-12-08), and on a
Russian mobile network (2026-12-09, Beeline 4G, Vision 443: exit C, blocked sites open, 10 min of video, reconnect in seconds).

## Decisions (and why)

- **App: v2rayNG** (Android, open source). It runs Xray inside, the same core that passed every test from Russia on
  2026-12-08 (L72): both [links](GLOSSARY.md#g-links) work, Vision (443) and XHTTP (8443). Apps that run sing-box
  inside (Hiddify and others) have no XHTTP, and on Vision sing-box passed only with the firefox fingerprint.
- **Where from:** only the official GitHub release page, `github.com/2dust/v2rayNG/releases` (checked 2026-12-08:
  version 2.3.15, which bundles Xray-core 26.10.31; no Google Play listing was found). A copy from another site can
  be altered.
- **The links as they are:** the phone uses the same two links as your other devices, from the
  [password manager](GLOSSARY.md#g-pm). A phone of its own client ID needs a script that does not exist yet
  (`guide/pages/40-operate.md#tester-id`); until then, **a lost phone means new keys for everyone**
  ([COOKBOOK](COOKBOOK.md): rotate the keys), so keep the phone locked with a PIN.
- **The link never travels through a chat, a mail or a note:** only password manager to clipboard to the app.

## 1. Install the app (5 minutes)

1. On the phone, open `github.com/2dust/v2rayNG/releases` in the browser. Take the release marked **Latest**, not the
   ones marked **Pre-release** above it (test builds; 2.4.x on 2026-12-08, while 2.3.15 was the stable one).
2. Under **Assets** ("Show all assets" if only a few are listed), tap `v2rayNG_<version>_arm64-v8a.apk` (fits almost every phone of the last years). If the phone
   later says the app is not compatible, take `v2rayNG_<version>_universal.apk` instead. Not the `-fdroid` ones,
   not `x86`.
3. Open the downloaded file. Android asks to allow installing from this source (the browser): allow it for this one
   install, install, then switch that permission off again (Settings, Apps, the browser, Install unknown apps).
4. Open v2rayNG once. It asks for notification permission: allow (the VPN shows its state there).

## 2. Import the two links (5 minutes)

For each link, first the Vision link (port 443), then the XHTTP link (port 8443):

1. In the password manager app on the phone, copy the link (the whole `vless://...` line).
2. In v2rayNG: the **+** at the top, **Import config from clipboard** (the wording may differ slightly between
   versions). A new entry appears in the list.
3. Clear the clipboard: copy any harmless word, or use the password manager's own clear (Android 13 and newer also
   clear it after a while).

Then check each entry before using it: tap the pencil (edit) next to it and look, without changing anything:
- **address** and **port** are C's (443 for the first, 8443 for the second);
- **security** `reality`, **fingerprint** `firefox` (L72: keep firefox; never `chrome` or `safari` here);
- there is no "allowInsecure" option for a Reality entry (the app checks the server by the public key in the link, not
  by a certificate); leave everything as imported and go back without saving.

## 3. Switch it on (2 minutes)

1. Tap the Vision entry (port 443) so it is selected, then the round button at the bottom.
2. Android asks to allow a VPN connection for v2rayNG: **OK**. A key symbol appears in the status bar.
3. Optional, recommended once it works: Android **Settings, Network (or Connections), VPN, the gear next to
   v2rayNG, Always-on VPN**: the phone then reconnects by itself after a restart or a network change. Do not switch
   on "Block connections without VPN" yet: if C is down, the phone would have no internet at all.

## 4. The check: what each step must show (10 minutes)

Do it on home Wi-Fi first (not BERYL's WORK network, so the app is the only tunnel), then on mobile data (Wi-Fi off).
Note the results in the table below and send the filled table to [the agent](GLOSSARY.md#g-agent) (no addresses: write
"C" or "not C").

| # | Do | Must show | If not |
|---|---|---|---|
| 1 | VPN on (Vision), open `api.ipify.org` in the browser | C's address (compare with your password manager entry) | not C: the VPN is off or another VPN app runs; switch off other VPN apps |
| 2 | Open `instagram.com`, then `youtube.com` | both open | page hangs: switch to the XHTTP entry (step 3 with the 8443 entry) and try again |
| 3 | Play a YouTube video for 10 minutes | plays without stopping for more than a few seconds | note when it stopped; try the other entry |
| 4 | v2rayNG: tap the round button off, then on again | reconnects within a few seconds | note it |
| 5 | Same 1-2 with the XHTTP entry (8443) | C's address, both sites open | note it: XHTTP is the fallback when Vision is blocked |
| 6 | Wi-Fi off (mobile data), VPN on: 1-3 again | the same | note the network and what failed |

Result template (copy, fill, send):

```
Phone check, <date>, v2rayNG <version>
Wi-Fi:       1 C/not C   2 ok/fail   3 ok/stopped at <min>   4 ok/fail   5 C/not C, ok/fail
Mobile data: operator <name>   1 C/not C   2 ok/fail   3 ok/stopped at <min>
Notes:
```

## Daily use

- Leave Always-on VPN on; use Vision (443). If sites stop opening, switch to XHTTP (8443); if neither works, tell the
  agent (the next fallback is server B, once it exists).
- At home on BERYL's WORK Wi-Fi the app may stay on (slower) or be switched off; both are safe.
- Never share the links or the app's configs (v2rayNG can export them: that export holds the keys).
- The phone is lost: rotate C's keys ([COOKBOOK](COOKBOOK.md)) and re-import the new links on the other devices.
