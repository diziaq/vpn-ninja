# Terms

For anyone who meets an unknown word in this guide: at the end you know what it means in plain words.

Each term has an anchor other pages link to. Terms are grouped by topic; inside a group, the most basic come first.

<a id="places"></a>
## The parts and the places

| Term | What it is |
|---|---|
| <a id="t-restrictive-network"></a>restrictive network | A network that filters or blocks traffic: some sites do not open, some services do not answer, some kinds of connection are cut. This guide is about getting reliable internet from inside one. |
| <a id="t-blocked-site"></a>blocked site | A website the restrictive network does not let you open directly. |
| <a id="t-unreachable-service"></a>unreachable service | A service (a site, an app's server, a download source) that does not answer from where you are, whatever the reason: blocked, down, or slow at times. |
| <a id="t-the-computer"></a><a id="t-computer"></a>the computer | The machine you run the repository's scripts from: a terminal with bash, ssh, curl and Python 3, in the repository folder. Not the router and not a server. The scripts in `mac/` were tested on macOS only; steps that need macOS say so. |
| <a id="t-vpn-server"></a>VPN server | A small rented Linux server outside the restrictive network that runs Xray. Your devices send their traffic to it in disguise, and it passes the traffic on to the internet. |
| <a id="t-server-name"></a>server name | A short label you choose for each VPN server (for example `s1`), written `<SERVER_NAME>` in this guide. Scripts use it in log names. |
| <a id="t-hoster"></a>hoster | The company you rent a VPN server from. This guide names criteria, not companies: see [Server: choose a hoster](10-server.md#hoster). |
| <a id="t-hoster-panel"></a>hoster panel | The hoster's website for your server: install the operating system, set the root password, open the emergency console. |
| <a id="t-looking-glass"></a>looking-glass page | A hoster's public page with test files and test addresses for each data center. |
| <a id="t-emergency-console"></a>emergency console | A terminal to the server in the hoster panel that works without SSH and without the network; the way back in when SSH is broken. It needs the server's root password. |
| <a id="t-camouflage-site"></a>camouflage site | A real HTTPS website whose identity the VPN server borrows, so a connection to your server looks like a visit to that site. The server contacts it for every client connection: if the server cannot reach it, the VPN stops working. Written `<CAMOUFLAGE_SITE>`. |
| <a id="t-home-router"></a>home router | The box on the internet provider's line, which brings internet into a home. |
| <a id="t-travel-router"></a>travel router | A small router you carry and set up yourself. It sends the traffic of every device connected to it through the VPN server, so phones and computers need no VPN app. Proven on: GL-MT3000. |
| <a id="t-probe-machine"></a>probe machine | A computer inside the restrictive network that you reach remotely (for example over Remote Desktop) and on which you have no admin rights. It shows what that network lets through before you rely on it. |
| <a id="t-providers-line-tied-to-one-device"></a>provider's line tied to one device | An internet line that lets through only one registered device, recognised by its MAC address. Another router on the line gets an address but nothing connects. |
| <a id="t-network-that-blocks-a-cdn-at-times"></a><a id="t-cdn-blocking"></a>network that blocks a CDN at times | A network that, now and then, blocks a large content delivery network (a company that serves many sites from shared addresses) for minutes, while other sites work. One test site on such a network is no proof that "the internet" is down; the scripts ask services on different networks. |
| <a id="t-cdn"></a>CDN | Content delivery network: a company that serves many websites from shared servers around the world. |
| <a id="t-remote-desktop"></a>Remote Desktop | Seeing and using another computer's screen over the network. |

<a id="filtering"></a>
## How filtering works

| Term | What it is |
|---|---|
| <a id="t-dpi"></a>DPI | Deep packet inspection: a filter judges traffic by its contents and patterns, not only by the address it goes to, and can drop, slow or reset connections. |
| <a id="t-tls"></a>TLS, TLS 1.3 | The encryption under every HTTPS site. Its first message, the "hello", is partly readable by anyone on the path. |
| <a id="t-sni"></a>SNI | The site name written in plain text inside the TLS hello. Filters read it. In a VLESS link it is the `sni` value: the camouflage site's name. |
| <a id="t-fingerprint"></a>fingerprint | The exact byte pattern of a browser's TLS hello. VPN clients imitate a real browser (`chrome`, `firefox`, `safari`, ...), so the connection looks like that browser. The `fp` value of a link. |
| <a id="t-active-probing"></a>active probing | The filter itself connecting to a suspicious server to see what answers. A Reality server then answers exactly like its camouflage site. |
| <a id="t-freeze"></a>freeze | A connection that starts normally and then stalls after a small amount of data (often a few kilobytes; `mac/diagnose-links.sh` looks for about 16 KB) because a filter judged it. `mac/diagnose-links.sh` tests for it. |
| <a id="t-whitelist-mode"></a>whitelist mode | A state some networks (mobile data most often) are switched into at times: only addresses on an allow list work. No tunnel to a server abroad works then; only another network helps. |
| <a id="t-http2"></a>HTTP/2 (h2) | A newer form of the web protocol. A good camouflage site speaks TLS 1.3 and HTTP/2. |
| <a id="t-slash-24"></a>/24, neighbour | A block of 256 addresses that share their first three numbers (`203.0.113.0` to `203.0.113.255`). A neighbour site is a site whose address is in the same /24 as your server: its name and hosting then match your server's. |

<a id="vpn"></a>
## The VPN itself

| Term | What it is |
|---|---|
| <a id="t-xray"></a>Xray | The program that runs the tunnel, on the VPN server and in many client apps. |
| <a id="t-vless"></a>VLESS | Xray's tunnel protocol: a thin layer that carries your traffic inside TLS. |
| <a id="t-reality"></a>Reality | Xray's disguise. The server borrows the camouflage site's TLS identity: only clients with the right keys get the tunnel; everyone else, probes included, is passed on to the real site. |
| <a id="t-vision"></a>Vision | One way of shaping tunnel traffic. In this guide's setup it runs on TCP port 443 and is the main entry point; the travel router uses it. |
| <a id="t-xhttp"></a>XHTTP | Another way of shaping tunnel traffic, carried like ordinary web requests. Here it runs on TCP port 8443 as the backup entry point with a different traffic shape. |
| <a id="t-mtu"></a>MTU, MSS clamping | MTU is the largest packet a link carries. A tunnel inside a tunnel leaves less room per packet; clamping (MSS clamping) makes connections use smaller packets so large transfers do not stall. |
| <a id="t-port"></a>port | A numbered door on a server; one address can offer many services, each on its own port. HTTPS uses 443, SSH 22. |
| <a id="t-vless-link"></a>VLESS link | One line starting with `vless://` that holds everything a client needs to connect to one entry point of a server, secrets included. Whoever has it can use your server. Written `<VLESS_LINK>` here and never shown. The server keeps its links in `/root/vpn-links.txt`. |
| <a id="t-client-id"></a>client ID (UUID) | The secret identifier in a VLESS link that the server accepts. |
| <a id="t-reality-key-pair"></a>Reality key pair | The server's private key and the public key in the links; clients prove with them that they are allowed in. |
| <a id="t-short-id"></a>short ID | A short extra secret in the links that Reality checks. |
| <a id="t-dest"></a>dest, serverNames | In the server's Xray config: `dest` is the camouflage site's address and port the server contacts; `serverNames` lists the names clients may send as SNI. |
| <a id="t-self-steal"></a>self-steal | A camouflage set-up where the camouflage site is a small web server on the VPN server itself, with your own domain and certificate. No third party can ban or remove it. **Not proven:** this guide's scripts do not set it up. |
| <a id="t-self-steal-like"></a>self-steal-like | A neighbour site that looks built for this use: a small page with very few links, on its owner's own name, with a trusted certificate. `server/find-camouflage.sh` ranks these first. |
| <a id="t-tunnel-test"></a>tunnel test | A real connection through the VPN from inside the restrictive network, with a download. Only this proves that a server works from there. |
| <a id="t-exit-address"></a>exit address | The address websites see for you. Through the VPN it is the server's address. |
| <a id="t-rotate"></a>rotate keys | Replace every client secret of a server at once (client ID, Reality keys, short ID, XHTTP path). Old links stop working; new links must go to every client. |
| <a id="t-sing-box"></a>sing-box | Another tunnel program that speaks VLESS and Reality. Podkop on the router runs it; it also runs on the computer. |
| <a id="t-amneziawg"></a>WireGuard, OpenVPN, AmneziaWG | Other VPN protocols. Plain WireGuard and OpenVPN are easy for filters to recognise; AmneziaWG is a disguised WireGuard variant whose older versions are detectable. This guide does not use them. |

<a id="clients"></a>
## Client apps and the computer

| Term | What it is |
|---|---|
| <a id="t-core"></a>core | The tunnel program (Xray or sing-box) a client app starts in the background; it can keep running after the app quits. |
| <a id="t-client-app"></a>client app | The VPN app on a phone or computer that connects to the server with a VLESS link, for example v2rayN. |
| <a id="t-v2rayn"></a>v2rayN | A VPN client app with a window and a menu bar icon; it runs Xray (and a sing-box helper in TUN mode). |
| <a id="t-tun"></a>TUN (Tun mode) | A virtual network interface a client app creates so that every app's traffic enters the tunnel, not only apps that follow a proxy setting. Needs admin rights. |
| <a id="t-system-proxy"></a>system proxy | An operating system setting that tells apps to send web traffic to a local proxy (the client app). Apps that ignore it go direct. |
| <a id="t-socks-proxy"></a><a id="t-socks"></a>SOCKS proxy, local proxy port | A local entry point on the computer (for example `127.0.0.1:10808`) where a client app accepts traffic from programs that are pointed at it. Only those programs use the tunnel, so Remote Desktop and the rest keep working: the safe mode on a probe machine. |
| <a id="t-dns-resolver"></a><a id="t-resolver"></a>DNS resolver | The server a device asks for a site's address before it connects. A device takes it from the network (the router) unless it is set by hand. |
| <a id="t-dns-leak"></a>DNS leak | Site lookups that go around the tunnel to the local network or provider, who then see the names and can give false answers. |
| <a id="t-dns-over-tls"></a>DNS over TLS | Lookups sent encrypted to a resolver, so the path cannot read or change them. |
| <a id="t-leftovers"></a>leftovers | Processes, tunnel interfaces, routes or proxy settings a client app leaves behind after it quits; they can send traffic into a dead tunnel. `mac/clean-state.sh` finds them. |
| <a id="t-docker"></a>Docker, container | A tool that runs a small separate system (a container) on the computer. Some scripts use it to run the router's system or a client in isolation. |

<a id="router"></a>
## The travel router

| Term | What it is |
|---|---|
| <a id="t-openwrt"></a>OpenWrt | The open-source system for routers that replaces the maker's own firmware on the travel router. |
| <a id="t-flash"></a>flash | Replace a router's whole system with another one, from an image file. |
| <a id="t-recovery-mode"></a>recovery mode (U-Boot) | A small built-in page of the router, started by holding the reset button while plugging in power, that accepts a system image. A bad image cannot break it: you can always repeat it. |
| <a id="t-regional-edition"></a>regional edition | A router unit made for one market, with that market's stock firmware. After official OpenWrt is installed the stock firmware is gone; its Wi-Fi must still pass the checks. Never apply a "region patch" to it. |
| <a id="t-luci"></a>LuCI | OpenWrt's web page for settings, opened in a browser at the router's address. |
| <a id="t-uci"></a>uci | OpenWrt's command for reading and changing settings in a terminal on the router. Changes take effect after `uci commit` and a reload. |
| <a id="t-settings-storage-ready"></a>settings storage ready | After a fresh flash OpenWrt takes about two minutes to prepare the part of its memory that keeps settings. Settings written before it is marked ready are lost at the next reboot. `router/state.sh` shows it; the router scripts refuse changes until then. |
| <a id="t-podkop"></a>Podkop | An add-on for OpenWrt that sends the router's traffic through a VLESS server. Settings in LuCI under Services, Podkop. |
| <a id="t-podkop-engine"></a>podkop-engine | The sing-box build Podkop runs. Only versions recent enough pass Reality on current Xray servers; the offline kit holds a proven one. |
| <a id="t-offline-router-kit"></a>offline router kit | A folder with every package Podkop and its web page need, with checksums, built on the computer by `tools/fetch-router-kit.sh`, so the router can be set up without internet. Written `<KIT_DIR>`. |
| <a id="t-checksum"></a>checksum (SHA256SUMS) | A fingerprint of a file's content. A file whose checksum matches the published one is exactly the file that was checked. |
| <a id="t-fully-routed"></a>Fully Routed IPs | A Podkop setting that sends all traffic of the listed devices (here: the router's whole LAN range) through the tunnel. |
| <a id="t-fakeip"></a>FakeIP | A Podkop technique that hands out made-up addresses for chosen site names. Not used when every device is fully routed, so its check line fails as expected. |
| <a id="t-urltest"></a>URLTest | A Podkop mode with several links that picks a working one automatically (failover). |
| <a id="t-wan"></a>WAN | The router's side towards the internet: the WAN socket (or a Wi-Fi uplink) where the internet comes in. |
| <a id="t-lan"></a>LAN | The router's own local network: its other sockets and its own Wi-Fi, with its own address range (here `<ROUTER_LAN>`, for example 10.77.0.1). |
| <a id="t-gateway"></a>gateway | The next device on the way to the internet; for the travel router, usually the home router or the hotel's router. |
| <a id="t-dhcp"></a>DHCP, address server | The service that gives each device on a network its address automatically. |
| <a id="t-repeater"></a>repeater | The travel router takes its internet from another Wi-Fi (a hotel's, a friend's) instead of a cable, while it keeps its own Wi-Fi for your devices. |
| <a id="t-captive-portal"></a>login page (captive portal) | A page some Wi-Fi networks (hotels, cafes) show before they let traffic through. Accept it with the VPN paused, then resume. |
| <a id="t-mac-address"></a>MAC address | The hardware address of one network socket or Wi-Fi interface: six pairs of 0-9 and A-F, for example `02:00:00:00:00:01`. Two devices with the same one on one network clash. |
| <a id="t-mode-switch"></a>MODE switch | A small slider on the side of the GL-MT3000. With `router/mode-switch.sh` one position runs the VPN and the other pauses it. |
| <a id="t-band-channel"></a>band, channel | Wi-Fi works in two frequency bands, 2.4 GHz (further reach) and 5 GHz (faster); each band is split into channels. One radio can follow only one channel at a time. |
| <a id="t-country-code"></a>Wi-Fi country | The two-letter country code (`<COUNTRY>`) that sets which channels and power the radios may use there. |
| <a id="t-wpa"></a>WPA2/WPA3 | The security of a Wi-Fi network with a key; WPA3 is the newer form. |
| <a id="t-backup-archive"></a>settings backup | An archive of the router's settings (LuCI: System, Backup) that restores them on the same model. |

<a id="server"></a>
## The server

| Term | What it is |
|---|---|
| <a id="t-root"></a>root | The administrator account on a Linux server or the router. |
| <a id="t-ssh"></a>SSH | The encrypted way to log in to a server's terminal over the network. |
| <a id="t-ssh-key"></a>SSH key | A pair of files: the private key stays on the computer, protected by a passphrase (`<SSH_KEY>`); the public half goes onto each server. Key-only login means no password works over SSH. |
| <a id="t-known-hosts"></a>known hosts | A file of server fingerprints. If a server's fingerprint changes, SSH refuses to connect, which protects against an impostor. |
| <a id="t-baseline"></a>baseline | The server's basic operating system state set by `server/harden-server.sh`: updates, key-only SSH, firewall, fail2ban, automatic security updates and reboots, a journal size cap, swap. |
| <a id="t-firewall"></a>firewall (ufw) | The server's filter for incoming connections; ufw is the simple tool that manages it. Only SSH and the VPN ports are open. |
| <a id="t-fail2ban"></a>fail2ban | A service that bans addresses that keep failing to log in. |
| <a id="t-systemd"></a>systemd, journal | systemd starts and watches the server's services; the journal is its log store. |
| <a id="t-idempotent"></a>idempotent | A script that can run again safely: it compares the current state with the wanted one and changes only what differs. |
| <a id="t-dry-run"></a>dry run | A run that only shows what it would do and changes nothing. |
| <a id="t-rollback"></a>rollback | Putting the previous configuration back automatically when a change fails its test. |

<a id="working"></a>
## Working with the repository

| Term | What it is |
|---|---|
| <a id="t-repository-folder"></a>repository folder | This project on the computer; every command runs from it. |
| <a id="t-evidence-log"></a>evidence log | The one log file a script writes per run (`EVIDENCE-...txt`), also on failure, with a header, the parameters, the results and a `Status:` line. Secrets never appear in it. See [Scripts](70-scripts.md#logs). |
| <a id="t-log-dir"></a>log folder | The folder on the computer where the scripts write their logs, given with `--log-dir` (`<LOG_DIR>`). |
| <a id="t-parameter"></a>parameter, `VPN_<FLAG>` | An input of a script, given as a flag, as an environment variable `VPN_<FLAG>`, or typed when asked. See [Scripts](70-scripts.md#parameters). |
| <a id="t-placeholder"></a>placeholder | A name in angle brackets that stands for your own value, for example `<SERVER_IP>`. Replace it, brackets included, when you type a command. Example addresses come from 192.0.2.x, 198.51.100.x and 203.0.113.x. Every placeholder of this guide: [Placeholders](#placeholders). |
| <a id="t-password-manager"></a>password manager | Your own encrypted vault, and the only place for secrets: root and console passwords, VLESS links, the SSH key passphrase, Wi-Fi keys, hoster logins. |
| <a id="t-gate"></a>gate | A yes or no question that must pass before you spend money or effort on the next stage. |
| <a id="t-monitor-run"></a>monitor run | A test that repeats a small download through the VPN for hours, to find failures that come and go. |
| <a id="t-median"></a>median | The middle value of a series of measurements; one bad sample does not move it. |

<a id="placeholders"></a>
## Placeholders

Each stands for a value of your own, spelled the same on every page. Lower-case fillers such as `<name>`, `<n>`,
`<time>` or `<version>` stand for what a script prints or for a name you read off the screen.

| Placeholder | Your value |
|---|---|
| `<SERVER_IP>` | The VPN server's IPv4 address, from the hoster panel. |
| `<SERVER_NAME>` | Your short label for that server, for example `s1` ([server name](#t-server-name)). |
| `<CAMOUFLAGE_SITE>` | The server's [camouflage site](#t-camouflage-site), a host name. |
| `<VLESS_LINK>` | One of the server's [VLESS links](#t-vless-link); never shown, only named: it lives in the password manager. |
| `<SSH_KEY>` | Path of your private [SSH key](#t-ssh-key) on the computer, for example `.private/vpn_servers`. |
| `<KNOWN_HOSTS>` | Path of the [known-hosts file](#t-known-hosts), for example `.private/work/known_hosts`; created on first contact. |
| `<LOG_DIR>` | The [log folder](#t-log-dir), for example `.private/logs`. |
| `<LINKS_FILE>` | A private file of links, one per line, for a test script, for example `~/vpn-field/links.txt`; deleted after the test. |
| `<BIN_DIR>` | The folder with client programs for `mac/diagnose-links.sh`, for example v2rayN's own `bin` folder. |
| `<ROUTER_LAN>` | The travel router's own address, chosen in the guided setup, for example `10.77.0.1`. |
| `<COUNTRY>` | The two-letter [country code](#t-country-code) of the country the travel router is in now. |
| `<WIFI_NAME>` | The name of the travel router's own Wi-Fi. |
| `<HOME_WIFI_NAME>` | The name of another Wi-Fi the travel router takes its internet from ([repeater](#t-repeater)). |
| `<KIT_DIR>` | The [offline router kit](#t-offline-router-kit) folder, for example `.private/work/downloads/router-kit/apk-25.12.6`. |
| `<ENGINE_APK>` | The [podkop-engine](#t-podkop-engine) `.apk` from the kit. |
| `<UPSTREAM_TGZ>` | The upstream [sing-box](#t-sing-box) release archive for linux-arm64-musl. |
| `<FLAG>` | Part of a variable name `VPN_<FLAG>`: a script's flag in capitals ([parameter](#t-parameter)). |
