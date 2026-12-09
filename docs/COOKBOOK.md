# Cookbook: small maintenance tasks, one recipe each

For the user. Each recipe: **By script** (in this repository's folder on the computer; load the paths once per Terminal
window with `source .private/work/paths.env`) and **By hand** (any computer with a terminal and a browser, nothing else
needed), then **Check**. Some tasks have only the manual way.

Before any router task: the computer on the router (cable in a LAN socket, or the WORK Wi-Fi), VPN apps quit.
Addresses: router `10.77.0.1`; a server `<server>` (from the password manager or `.private/sealed/servers.md`).
Always: **never unplug the router's power** while it writes (the network cable is always safe); passwords, keys and
links only in the password manager. Words: **ssh** = commands on the router or server from your terminal; **LuCI** =
the router's web page `http://10.77.0.1`.

---

## Router

### Change the router's root password
- **By hand (terminal):** `ssh root@10.77.0.1` (current password) &rarr; `passwd` &rarr; type the new one twice (nothing is shown) &rarr; `exit`.
- **By hand (browser):** LuCI &rarr; System &rarr; Administration &rarr; Router Password &rarr; twice &rarr; Save.
- **Check:** `ssh root@10.77.0.1` accepts only the new one.

### Change the Wi-Fi key of WORK
- **By script:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/wifi.sh --secret "Wi-Fi key for WORK" -- --apply --country RU` (the key is asked hidden).
- **By hand (browser):** LuCI &rarr; Network &rarr; Wireless &rarr; **Edit** on the first WORK line &rarr; Wireless Security &rarr; Key &rarr; Save; the same on the second WORK line &rarr; **Save &amp; Apply**.
- **Check:** a phone forgets WORK, joins again with the new key. Every device needs the new key once.

### Change the Wi-Fi country (GE in Georgia, RU in Russia)
- **By script:** the Wi-Fi key recipe with `--country GE` (type the same key).
- **By hand (terminal):** `ssh root@10.77.0.1`, then:
  ```
  uci set wireless.radio0.country='GE'
  uci set wireless.radio1.country='GE'
  uci commit wireless
  wifi reload
  ```
- **Check:** on the router `iw reg get`: the first `country` line shows GE.

### Put a new server link into the router (new link, new SNI, another server)
- **By hand (browser):** take the server's current Vision link (port 443) from the password manager; in it change `fp=chrome` to `fp=firefox` &rarr; LuCI &rarr; Services &rarr; Podkop &rarr; Link: replace &rarr; **Save &amp; Apply**.
- **Check by script:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/podkop-check.sh` (ALL PASSED), then `bash mac/router-vpn-check.sh --server-ip <server>` (THROUGH THE SERVER).
- **Check by hand:** on the router `/usr/bin/podkop global_check`: no ❌ except FakeIP; on the computer `curl -s https://checkip.amazonaws.com` prints the server's address.

### Pause or resume the VPN on the router
- **By hand (browser):** LuCI &rarr; Services &rarr; Podkop &rarr; **Stop** (resume: **Start**).
- **By hand (terminal):** `ssh root@10.77.0.1 /etc/init.d/podkop stop` (resume: `... start`).
- **Check:** `curl -s https://checkip.amazonaws.com` shows your own address while paused, the server's after Start.

### Reboot the router
- **By hand:** `ssh root@10.77.0.1 reboot` (the command, never the power); wait 2 minutes.
- **Check by script:** `bash mac/router-reach.sh` (REACHABLE). **By hand:** `ping -c 3 10.77.0.1` answers; LuCI opens.

### Use the router on someone else's Wi-Fi (hotel, cafe; no cable)
- **By script:** list, join (the password is asked hidden), check:
  `bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --scan`, then `bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh --secret "Password of the network" -- --join --ssid "<name>"`, then `bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh` (ONLINE). Back to the cable only: `... -- --forget`. Not online, or joined once in the browser and once by script: `... -- --status` lists every client entry; `... -- --repair` keeps one (more than one breaks the link, [L64](LESSONS.md)).
- **By hand (browser):** first delete any earlier client entry (Network &rarr; Wireless: a line in "Client" mode &rarr; Remove), so only one remains; then LuCI &rarr; Network &rarr; Wireless &rarr; **Scan** on a radio &rarr; **Join Network** next to it &rarr; leave "Replace wireless configuration" unticked &rarr; Name `wwan`, its password, Firewall zone `wan` &rarr; Submit &rarr; Save &amp; Apply.
- **From any computer or phone, no scripts, step by step with every failure:** the Router setup tab, section "Travel: the router on any Wi-Fi".
- **A login page (hotel):** Services &rarr; Podkop &rarr; Stop; on a device on WORK open any `http://` address, accept the page; then Podkop &rarr; Start.
- **Check:** `bash mac/router-vpn-check.sh --server-ip <server>` (THROUGH THE SERVER); by hand `curl -s https://checkip.amazonaws.com` prints the server's address.

### Is the router healthy (keeps its settings)?
- **By script:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/state.sh` &rarr; `Status: READY`.
- **By hand:** `ssh root@10.77.0.1`, then `readlink /overlay/.fs_state` (must print `2`) and `mount | grep overlay` (must show `ubifs`, not `tmpfs`).

### The MODE switch as a VPN pause (optional)
For a hotel login page or to tell a VPN problem from a line problem, without a computer. Not installed by default.
- **By script:** learn the sides first: `bash mac/run-on-router.sh --router 10.77.0.1 --script router/mode-switch.sh -- --install`,
  move the switch to the side for "VPN on", `... -- --show` (prints `pressed` or `released`), then
  `... -- --install --vpn-on <that word>`. The other side stops Podkop and keeps it off across a restart; back resumes.
  `... -- --show` tells the state; `... -- --remove` undoes it (and a pause).
- **By hand:** `ssh root@10.77.0.1`, then `/etc/init.d/podkop stop; /etc/init.d/podkop disable` (pause) or
  `/etc/init.d/podkop enable; /etc/init.d/podkop start` (resume); the switch itself needs the script.
- **Check:** `bash mac/router-vpn-check.sh --server-ip <server>` (THROUGH THE SERVER when on, NOT THROUGH when paused).
- **Out of step** (flipped quickly back and forth, the VPN state does not match the side): flip to the other side, wait
  10 seconds, flip back, wait 10 seconds: each report brings Podkop in line with the side (mode-switch.sh v1.1). Or restart
  the router by command (`ssh root@10.77.0.1 reboot`, never the power): the switch reports its position at start-up.
  Nothing polls or queues; the next report is the repair.
- **The switch is never seen** (`--show`: `none since start-up` after flipping): `... --script router/button-probe.sh`
  (read-only): the switch in the device tree, the pin and the events during a 20-second window, with a verdict.

### Clean up setup leftovers
`bash mac/run-on-router.sh --router <address> --script router/cleanup.sh` lists what it would remove: copies of our
scripts in /tmp, the offline kit, the package cache, shell histories, and package defaults left beside your configs
(`/etc/config/<name>.apk-new`: an install found your config changed and kept it, putting the package's default beside it;
compared by their settings: formatting-only differences are called "the same settings"). `-- --apply` removes the leftovers; `-- --apply --configs` also the package defaults
(your configs stay in force either way). Settings, installed packages and `wan-mac` are never touched.

### Storage and memory: a snapshot (anything unusual, what could go)
- **By script (read-only, safe on a working router):** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/snapshot.sh`
  (`-- --top 25` for longer lists) &rarr; `Status: SNAPSHOT: no anomaly`, or the anomalies with their thresholds
  (settings layer over 80 %, `/tmp` over 50 %, memory available under 20 %, a process over 100 MB, zombie processes,
  serious log lines). Its last section lists what could be removed: setup leftovers (`router/cleanup.sh` removes them),
  what a reboot clears, and files to check by hand first.
- **By hand:** `ssh root@10.77.0.1`, then `df -h`, `free`, `du -sh /overlay/upper/* | sort -h`, `du -sh /tmp/*`.

### Does the router have internet?
- **By script:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh` &rarr; `Status: ONLINE`.
- **By hand:** `ssh root@10.77.0.1`, then:
  ```
  ifstatus wan | grep '"address"'
  wget -q -O /dev/null --no-check-certificate https://8.8.8.8 && echo CONNECTS
  ```
  The first shows the WAN address (none: check the WAN cable); the second must print `CONNECTS` (a failed `ping` alone means nothing).

### Show another device's MAC address on the WAN socket (and back)
For a provider's line tied to one device (L62). Only one device with a given MAC address on one line at a time; afterwards
always back (two devices with one MAC address clash: [Speed](SPEED.md)).
- **By script, on the router** (installed by the guided setup's step tools; else install it first:
  `bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --install`): `ssh root@10.77.0.1`, then
  `wan-mac --show` (in use, the setting, the built-in address, the history), `wan-mac --set <MAC address>` (any form:
  `AA:BB:..`, `aa-bb-..`, `aabb.ccdd.eeff`; asked if left out), `wan-mac --factory` (back to the built-in address) and
  `wan-mac --restore [N]` (back to the newest earlier address, or line N of `--show`). Every change first records the
  address in use in `/etc/wan-mac.backup` (at most 10 lines; also in settings backups). Running any of them again changes nothing. From the computer: `... --script router/wan-mac.sh -- --set <MAC address>`.
- **By hand, plain ssh only** (no script, no browser; the WAN device of a GL-MT3000 is `eth0`): `ssh root@10.77.0.1`, then
  ```
  readlink /overlay/.fs_state            # must print 2 (settings storage ready), else stop
  cat /sys/class/net/eth0/address        # the address in use now: write it down
  s=$(uci show network | sed -n "s/^network\.\([^.=]*\)\.name='eth0'$/\1/p" | head -n 1); echo "section: ${s:-none}"
  uci -q get network.$s.macaddr          # a MAC address set earlier, if any: write it down too
  ```
  Set it (if `section: none`, first `s=wan_dev; uci set network.$s=device; uci set network.$s.name=eth0`):
  ```
  uci set network.$s.macaddr=AA:BB:CC:DD:EE:FF
  uci commit network && /etc/init.d/network reload
  cat /sys/class/net/eth0/address        # after a few seconds: the new MAC address
  ```
  Back (the same `s=...` line first if it is a new ssh session): `uci delete network.$s.macaddr` (or
  `uci set network.$s.macaddr=<the MAC address written down>` if one was set before), then
  `uci commit network && /etc/init.d/network reload`. A connection through the router drops for a few seconds.
- **By hand (browser):** Network &rarr; Interfaces &rarr; tab Devices &rarr; the WAN device (`eth0`) &rarr; Configure &rarr;
  MAC address: the other device's &rarr; Save &rarr; Save &amp; Apply; back: empty the field, Save &amp; Apply. Note the
  value that was there first: the browser keeps no backup.
- **Check:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh` after 30 seconds (ONLINE).

### The root password once for many router commands
In the Terminal window, before the first command: `export VPN_SSH_CONTROL_DIR=$(mktemp -d)`. Every
`mac/run-on-router.sh` (and `mac/router-kit-install.sh`) in that window then reuses one SSH connection per router
address: the password is asked at the first command only, again only after the connection ended (a network reload or
reboot, or an hour unused). Nothing is written down: the open connection is the cache (`mac/lib-router-ssh.sh`; the
guided setup does the same by itself). Close it: `ssh -O exit -o ControlPath="$VPN_SSH_CONTROL_DIR/<address>" root@<address>`.

### The computer cannot reach the router
- **By script:** `bash mac/router-reach.sh` (works offline) &rarr; follow its verdict.
- **By hand:** 1) quit VPN apps; 2) the cable in the router's socket NOT marked WAN; 3) the computer's network settings: the cable adapter's address must start with `10.77.0.` (else: unplug and plug back the cable at the computer; on a computer Network &rarr; the adapter &rarr; Details &rarr; Renew DHCP Lease); 4) `ping -c 3 10.77.0.1`.

### ssh says "REMOTE HOST IDENTIFICATION HAS CHANGED"
- **By hand:** only after you re-flashed the router: `ssh-keygen -R 10.77.0.1` (or `192.168.1.1`), connect again, answer `yes`. If you did NOT re-flash: stop and ask.

### Back up the router's settings
- **By hand (browser):** LuCI &rarr; System &rarr; Backup / Flash Firmware &rarr; **Generate archive**.
- **By hand (terminal):** `ssh root@10.77.0.1 sysupgrade -b /tmp/backup.tar.gz`, then on the computer `scp -O root@10.77.0.1:/tmp/backup.tar.gz .`
- **Then:** store the file in the password manager (it holds the link and the Wi-Fi key), delete the local copy.

### Set up a router from scratch
- **By script:** `bash mac/router-guide.sh` (every step guided; `--list` prints the checklist).
- **By hand:** the Router setup tab of `docs/index.html` (works offline).

---

## Router cosmetics (nothing here affects the VPN)

Any browser change: LuCI, log in as root, change, **Save &amp; Apply**. Wi-Fi changes drop the Wi-Fi devices for a few seconds.

### Wi-Fi name (instead of WORK)
- **By script:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/wifi.sh --secret "Wi-Fi key for WORK" -- --apply --country RU --ssid <new name>` (type the same key).
- **By hand (terminal):** `ssh root@10.77.0.1`, then:
  ```
  uci set wireless.default_radio0.ssid='NEWNAME'
  uci set wireless.default_radio1.ssid='NEWNAME'
  uci commit wireless
  wifi reload
  ```
- **Check:** devices see the new name and join it once (with the same key).

### Different names for 2.4 GHz and 5 GHz
- **By hand:** the Wi-Fi name recipe with a different name on each of the two lines (`default_radio0` is 2.4 GHz, `default_radio1` is 5 GHz), or LuCI &rarr; Network &rarr; Wireless &rarr; Edit &rarr; ESSID.

### Smaller Wi-Fi reach (a flat, less visible)
- **By hand (browser):** LuCI &rarr; Network &rarr; Wireless &rarr; Edit &rarr; Device Configuration &rarr; Advanced Settings &rarr; Maximum transmit power: e.g. 14 dBm.
- **By hand (terminal):** `uci set wireless.radio1.txpower='14'`, the same for `radio0`, `uci commit wireless`, `wifi reload`.

### Router name (shown in device lists)
- **By hand:** LuCI &rarr; System &rarr; System &rarr; General &rarr; Hostname. Or on the router: `uci set system.@system[0].hostname='travel'`, `uci commit system`, `/etc/init.d/system reload`.

### Time zone
- **By hand:** LuCI &rarr; System &rarr; System &rarr; General &rarr; Timezone.

### Web page language (Russian)
- **By hand:** LuCI &rarr; System &rarr; System &rarr; Language and Style. Podkop's own page in Russian: on the computer `scp -O .private/work/downloads/router-kit/luci-i18n-podkop-ru-0.7.24.apk root@10.77.0.1:/tmp/`, then on the router `apk add --allow-untrusted /tmp/luci-i18n-podkop-ru-0.7.24.apk`.

### The lights
- **By hand:** LuCI &rarr; System &rarr; LED Configuration (e.g. a light off at night).

### A fixed address for one device
- **By hand:** LuCI &rarr; Network &rarr; DHCP and DNS &rarr; Static Leases &rarr; Add: the device's MAC address, an address in `10.77.0.x`.

### Hide the Wi-Fi name
- Not recommended: devices then search for it actively wherever they are, which is more visible, not less.

---

## Server

`ssh` to a server needs the project's key: `ssh -i .private/sealed/secrets/vpn_servers -o UserKnownHostsFile=.private/work/known_hosts root@<server>` (written below as **ssh-server**).

### Show the server's current links
- **By hand:** `ssh-server cat /root/vpn-links.txt` (on your screen only) &rarr; copy both lines into the password manager.

### New keys and new links (a link may have leaked)
- **By script:** `bash mac/run-on-server.sh --name C --ip <server> --script server/rotate-keys.sh` (new client ID, Reality keys, short ID, XHTTP path; the old links stop at once).
- **By hand:** copy the script and run it: `scp -i .private/sealed/secrets/vpn_servers -o UserKnownHostsFile=.private/work/known_hosts server/rotate-keys.sh root@<server>:/root/`, then `ssh-server bash /root/rotate-keys.sh`.
- **Then:** show the links (above); update the password manager, v2rayN, the router (new link recipe), sing-box configs.
- **Check:** a client with the new link works; the old one does not.

### Every client times out although the server looks healthy
- **By script:** `bash mac/run-on-server.sh --name C --ip <server> --script server/reality-check.sh` &rarr; it names the cause.
- **By hand:** `ssh-server`, then:
  ```
  d=$(grep -o '"dest": *"[^"]*"' /usr/local/etc/xray/config.json | head -n 1 | cut -d'"' -f4); h=${d%:*}
  curl -s -o /dev/null --max-time 10 -w '%{http_code}\n' "https://$h/"
  curl -s -o /dev/null --max-time 10 -w '%{http_code}\n' --resolve "$h:443:127.0.0.1" "https://$h/"
  ```
  Both must print a number like `200`. `000` on the first: the server cannot reach its camouflage site (swap it, below).

### Swap to a healthy camouflage site
- **VPN on the computer not through this server meanwhile** (restarting Xray cuts such a session).
- **By script:** `bash mac/run-on-server.sh --name C --ip <server> --script server/change-camouflage.sh` (the stored ranked list, about 30 seconds, asks `yes`; `-- --camouflage <name>` for a chosen one).
- **By hand:** `ssh-server`; pick a new site from `cat /var/lib/vpn-ninja/camouflage-ranked-*.tsv` (first column); then, with OLD and NEW the old and new names:
  ```
  cp /usr/local/etc/xray/config.json /root/config.bak; cp /root/vpn-links.txt /root/links.bak
  sed -i 's/OLD/NEW/g' /usr/local/etc/xray/config.json /root/vpn-links.txt
  xray run -test -c /usr/local/etc/xray/config.json && systemctl restart xray
  ```
  Undo if anything fails: `cp /root/config.bak /usr/local/etc/xray/config.json; cp /root/links.bak /root/vpn-links.txt; systemctl restart xray`.
- **Then:** every client needs the new `sni` (show the links, above).
- **Check:** the second `curl` of the recipe above prints `200`.

### Refresh the camouflage candidates
- **By script:** `bash mac/run-on-server.sh --name C --ip <server> --script server/find-camouflage.sh` (`-- --rescan` for a fresh scan).
- **By hand:** not practical (a scan of 254 addresses); use the stored list above.

### General health
- **By script:** `bash mac/check-server.sh --name C --ip <server>` &rarr; `server warnings: 0`.
- **By hand:** `ssh-server`, then `systemctl is-active xray` (active), `ss -ltn | grep -E ':443|:8443'` (both listed), `journalctl -u xray -n 20 --no-pager`, `df -h /`, `free -m`.

### A tester's own client ID (D-19)
- Not built yet (`server/manage-clients.sh` is planned). Ask.

---

## The computer

### Is v2rayN really carrying the traffic?
- **By script:** `bash mac/field-client-check.sh --quick --label now` &rarr; `VPN OK`.
- **By hand:** `curl -s https://checkip.amazonaws.com` must print the server's address, not yours.

### Something stayed after quitting a VPN app
- **By script:** `bash mac/clean-state.sh` &rarr; `CLEAN`, else it prints the fix.
- **By hand:** `ps -axo pid,user,comm | grep -iE 'xray|sing-box|v2rayn'` (nothing should be listed; a leftover: `sudo kill <pid>`), then `netstat -rn -f inet | grep utun` (nothing with a number like `1` or `128.0/1`); still there: Wi-Fi off and on.

### DNS through the tunnel (a computer without the router)
- **By hand:** `networksetup -setdnsservers Wi-Fi 1.1.1.1`; back to normal (hotel login pages): `networksetup -setdnsservers Wi-Fi Empty`.
- **Check:** `dig +short TXT o-o.myaddr.l.google.com` no longer prints your provider's resolver (compare once with the VPN off).

### A sing-box config from a link
- **By script:** `bash mac/vless-to-singbox.sh --fingerprint firefox - > .private/sealed/secrets/<name>.json` &rarr; paste the link, Enter, Ctrl+D (Docker running). Run with v2rayN quit: `sudo sing-box run -c .private/sealed/secrets/<name>.json`.
- **By hand:** not practical; use v2rayN instead (add the link, Tun on).

### Failures that come and go
- **By script:** `bash mac/watch-vpn.sh --label <what> --relay C=<server>:443:<camouflage name>` while you use the VPN.
- **By hand:** `while true; do date; curl -s --max-time 8 https://checkip.amazonaws.com; echo; sleep 10; done` (Ctrl+C stops); note when the address disappears.

### Test every link from this network
- **By script:** `bash mac/diagnose-links.sh ~/vpn-field/links.txt --fingerprints firefox` (VPN off).
- **By hand:** in v2rayN, select all servers &rarr; right-click &rarr; Test real delay; `-1` = not working from here.
