# v2rayN on macOS: install and connect to our server

For the user setting up a VPN client on a **personal** Mac (never on the employer-managed work Mac: D-16; the router
covers that). Terms: [glossary](GLOSSARY.md). Why v2rayN: it runs Xray, the same engine as our servers, so both
[link types](GLOSSARY.md#g-variants) (Vision on 443, XHTTP on 8443), every fingerprint and the key exchange Xray
26.9.8+ requires work (LESSONS L50, L52); it installs from GitHub, not from the Russian App Store, which has removed
many VPN clients. Tested release: **7.25.6** (2026-10-11, Xray 26.10.10 inside), installed and connected on
macOS 26 on 2026-12-05 (server C, Vision link: the browser showed the server's address). Where a menu name differs
on your screen, the agent corrects this page.

## 1. Get the installer (checked copy)

The repository keeps a checked copy (download and checksum verified on 2026-12-05). In Terminal, repository folder:

```
shasum -a 256 -c .private/downloads/macos/v2rayN-7.25.6/SHA256SUMS
```

- Success: `v2rayN-macos-arm64.dmg: OK` (Apple silicon; an Intel Mac needs `v2rayN-macos-64.dmg` from the
  [releases page](https://github.com/2dust/v2rayN/releases), checked the same way against the digest shown there).
- Requires macOS 13.6 or newer (Apple menu → About This Mac).

## 2. Install

```
open .private/downloads/macos/v2rayN-7.25.6/v2rayN-macos-arm64.dmg
```

Drag **v2rayN** into **Applications**, close the window, then (the app is not signed, so macOS would call it
"damaged"; this removes the download mark from our checked copy only):

```
xattr -cr /Applications/v2rayN.app
```

Start it from Applications. If macOS still blocks it: System Settings → Privacy & Security → "Open Anyway".

- Success: the v2rayN window opens (and an icon appears in the menu bar).

## 3. Add the server

1. In the [password manager](GLOSSARY.md#g-pm), copy the server's **Vision** link (port 443).
2. In v2rayN: menu **Servers → Import bulk URL from clipboard** (or press Cmd+V in the server list).
3. Do the same with the **XHTTP** link (port 8443): two entries now.

The links stay inside v2rayN's settings on this Mac; do not paste them anywhere else.

- Success: two servers in the list, addresses ending in the server's IPv4, ports 443 and 8443.

## 4. Check the core and the fingerprint

- **Core:** Settings → **Option settings**: the core choices are all **Xray** by default; nothing to change.
  (The Settings menu of 7.25.6 on macOS lists: Option settings, Routing settings, DNS settings, Full config template
  setting.)
- **Fingerprint:** double-click a server: **Fingerprint** shows `chrome` (from the link). If a network blocks it
  (reported on MTS), set `firefox` or `safari`: all three work with our servers (L52).

## 5. Connect

1. Select the Vision server and make it **active** (Enter, or right-click → Set as active server).
2. At the bottom of the window (or in the menu-bar icon): **System proxy → Set system proxy**.

- Success: in a browser, `https://api.ipify.org` shows the **server's** IPv4, not your own.
- The system proxy covers browsers and apps that use macOS proxy settings. Terminal tools do not: test them with
  `curl -x socks5h://127.0.0.1:10808 https://api.ipify.org` (10808 is v2rayN's default local port; Settings show it).

## 6. Compare the two links (optional)

Select a server, then **Test real delay** (right-click, or the toolbar): both should show a time in milliseconds.
Make the XHTTP server active and repeat the check from step 5. XHTTP is the backup if Vision is slow or blocked.

## 7. Everything through the VPN: TUN mode (optional)

**Enable Tun** (bottom of the window) routes all apps, including Terminal tools, through the VPN. It asks for
the administrator password, because it creates a network interface. Turn it off again the same way.

## 8. Disconnect

**System proxy → Clear system proxy** (and Tun off if used), then quit v2rayN from the menu-bar icon. Quitting
without clearing can leave the proxy set: then websites stop loading until you start v2rayN again and clear it.

## When something does not work

| Symptom | Likely cause and fix |
|---|---|
| "v2rayN is damaged and can't be opened" | Step 2: `xattr -cr /Applications/v2rayN.app`. |
| Delay test shows -1 or timeout | Server down, or the network blocks it: run `bash mac/diagnose-links.sh links.txt --bin-dir <programs folder> --log-dir <folder>` (`docs/BANDWIDTH-TESTS.md`) and send the log. |
| Delay OK, websites do not load | Try the other fingerprint (`firefox`), or set the VLESS core to sing-box in Core type settings (reported once on Windows; Vision links only). |
| After switching servers a few times the browser shows your own address; Wi-Fi off/on helps | Two clients changing routes, DNS and the system proxy at once (e.g. v2rayN plus a sing-box started in Terminal), or a server that stopped (A is unpaid: expected suspended about 2026-12-06, then remove its entries). Run **one**
client at a time (with a TUN up, the other client's own server traffic is pushed into that tunnel); switch servers only in v2rayN; check with `bash mac/proxy-state.sh --log-dir <folder>` (read-only: system proxy, running cores, TUN routes, the address websites see). Wi-Fi off/on rebuilds routes and DNS when they are stuck. |
| Websites stop loading after quitting | The system proxy is still set: start v2rayN, Clear system proxy; or System Settings → Network → your network → Details → Proxies: turn the proxies off. |
