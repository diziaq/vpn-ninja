# Speed: measure every mode the same way, find what limits it, tune, clean up

For the user, with the computer, BERYL-7C95 (set up), TPLINK-2195 (TP-Link TL-WR940N, the home router on the provider's
line). Terms: [glossary](GLOSSARY.md). Goal: numbers that can be repeated, per mode, and a decision on how BERYL is
best connected (behind TPLINK-2195, on the provider's line itself, or by Wi-Fi).

Results of the series of 2026-12-06, as charts with conclusions: [Speed results](speed-results.html).

## The easy way: all modes in one sitting

`bash mac/speed-series.sh --log-dir <new folder>` walks every mode below in the order with the fewest cable changes.
Before each mode it **stops and shows what to plug where** (and which Wi-Fi, which app), waits for Enter (`s` skips the
mode, `q` quits), then measures. BERYL's root password is asked once and kept in memory for the run only; when a
network reload on BERYL cuts the connection, the series reconnects by itself without asking. It does the router actions
itself (Podkop stop and start; the Wi-Fi uplink: status, repair, or a join with the networks listed and the password
asked hidden; borrowing and restoring the WAN MAC address) and ends with the comparison table and a summary CSV for charts
(`EVIDENCE-speed-summary-*.csv`: mode, order, measurement, median, min, max, count). `--list` prints all mode cards; `--only "tplink-wifi tplink-lan"` or `--from beryl-lan` pick some.
About 30-45 minutes. Then zip the folder and send it.

## How to measure (the same every time)

- One place (the desk the computer and routers sit on), the same time of day for a comparison, nothing else downloading.
- **v2rayN quit** in every mode except M8 (a VPN app on the computer would test itself, not the routers).
- Every mode: `bash mac/speed-test.sh --label <mode>` in the repository folder (3 rounds, about 1-2 minutes): delay
  to the gateway, connection setup, downloads from five sources (Google's download CDN, Selectel, OVH, Hetzner, Tele2; not Cloudflare; others with `--url`), each probed first: a source that does not answer 1 KB within 3 seconds is skipped and recorded as unreachable for that round (which sources a network blocks is itself a result); each download and the upload stop after 10 seconds (`--seconds`), and a slow line is measured on the part that arrived (from 256 KB on, marked "time cap"), an upload, the address websites
  see, the computer's Wi-Fi link. Small on purpose (D-24).
- BERYL modes, in a second Terminal window **while** the test runs:
  `bash mac/run-on-router.sh --router 10.77.0.1 --script router/perf.sh -- --sample 10` (processor, the engine's
  share, channel load, the device's link rate, the WAN link speed).
- At the end: `bash mac/speed-compare.sh` puts every mode side by side (medians, in the order measured; the latest run
  of each mode, so a rerun replaces a broken one; `--all` merges every run) and writes the summary CSV for charts.
- Expected limits, to be confirmed by the numbers: the TL-WR940N has, as far as recalled (UNVERIFIED), 2.4 GHz Wi-Fi
  only and 100 Mbit/s sockets, so anything behind it stays under about 94 Mbit/s; `perf.sh` shows BERYL's WAN link
  speed (100 = that limit). Through the VPN, server C's own link and distance set the ceiling (about 47 Mbit/s
  measured on 2026-12-06).

## The modes, in order

Each: **Prepare** (cables and Wi-Fi), **Run**, **Expected**, **If unexpected**.

### M1 `tplink-wifi`: the computer on TPLINK-2195's Wi-Fi (no VPN; the baseline)
- **Prepare:** the computer's LAN adapter unplugged; the computer's Wi-Fi joined to TPLINK-2195's network (not WORK);
  BERYL may stay as it is.
- **Run:** `bash mac/speed-test.sh --label tplink-wifi`
- **Expected:** websites see your own address; the Wi-Fi line shows 802.11n on a 2.4 GHz channel (1-13).
- **If unexpected:** the computer joined WORK by itself: System Settings &rarr; Wi-Fi &rarr; pick TPLINK-2195's network.

### M2 `tplink-lan`: the computer on TPLINK-2195 by cable (no VPN)
- **Prepare (cables):** a network cable from the **The computer's adapter** into one of **TPLINK-2195's LAN sockets** (the
  yellow ones, numbered; not the blue WAN/Internet socket, which stays on the provider's line). The computer's Wi-Fi
  **off** (so the test uses the cable). BERYL's WAN cable may stay in another TPLINK LAN socket.
- **Run:** `bash mac/speed-test.sh --label tplink-lan`
- **Expected:** "not on Wi-Fi"; your own address; downloads at most about 94 Mbit/s if the sockets are 100 Mbit/s.

### M3 `beryl-lan`: the computer on BERYL by cable, BERYL behind TPLINK-2195 (VPN)
- **Prepare (cables):** the computer's adapter &rarr; **BERYL's LAN** socket; **BERYL's WAN** socket &rarr; a **TPLINK-2195 LAN**
  socket. The computer's Wi-Fi off. Podkop running (normal state).
- **Run:** the speed test with `--label beryl-lan`, and `router/perf.sh` in a second window during it.
- **Expected:** websites see server C; `perf.sh`: WAN link 100 (TPLINK's sockets) or 1000.
- **If unexpected:** not server C: `bash mac/router-vpn-check.sh --server-ip <C>`.

### M4 `beryl-work`: the computer on WORK by Wi-Fi (VPN)
- **Prepare:** cables as M3 but the computer's adapter unplugged; the computer's Wi-Fi on, joined to **WORK**.
- **Run:** `--label beryl-work`, plus `perf.sh` during it.
- **Expected:** the Wi-Fi line shows a 5 GHz channel (36) with a high rate, `perf.sh` the device's link rate; the speed
  about like M3 if Wi-Fi is not the limit.
- **If unexpected:** the computer shows channel 1 (2.4 GHz): WORK uses one name on both bands; for a clean 5 GHz-only test,
  give the bands different names for a while (cookbook "Different names for 2.4 GHz and 5 GHz").

### M5 `beryl-nopodkop`: as M3 with Podkop stopped (the router's own cost, no VPN)
- **Prepare:** as M3; browser `http://10.77.0.1` &rarr; Services &rarr; Podkop &rarr; **Stop**.
- **Run:** `--label beryl-nopodkop`. **Then Podkop &rarr; Start** again.
- **Expected:** your own address; the speed close to M2: the difference to M3 is the VPN's cost.

### M6 `repeater`: BERYL on TPLINK-2195's Wi-Fi, no cables (VPN)
- **Prepare:** BERYL's WAN cable unplugged (the network cable, never the power); BERYL 1-2 m from TPLINK-2195 (closer,
  the signal is too strong); the computer on WORK by Wi-Fi; BERYL joined to TPLINK-2195's Wi-Fi with exactly one client
  entry (the series checks and repairs it; by hand: `bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh -- --status`,
  then `-- --repair`, or
  `bash mac/run-on-router.sh --router 10.77.0.1 --script router/join-wifi.sh --secret "Password of the network" -- --join --ssid "<TPLINK-2195's name>"`).
- **Run:** `--label repeater`, plus `perf.sh` during it.
- **Expected:** server C; slower than M3/M4: the 2.4 GHz radio both receives from TPLINK-2195 and serves WORK on that band.

### M7 `beryl-provider`: BERYL on the provider's line itself (no TPLINK-2195), VPN
See the next section first; measure only once `router/uplink.sh` says ONLINE there. In the series: the computer on BERYL's
LAN socket by cable (on WORK it may switch to another Wi-Fi while BERYL has no internet); the series removes BERYL's
Wi-Fi uplink, borrows the MAC address, checks the cable, measures and restores the MAC address (also on quit or Ctrl+C), each step
shown on the screen.
- **Run:** `--label beryl-provider`, plus `perf.sh`.
- **Expected:** server C; no 100 Mbit/s socket in the way.

### M8 `v2rayn-tplink`: v2rayN on the computer, on TPLINK-2195's Wi-Fi (the client VPN, for comparison)
- **Prepare:** as M1; v2rayN started, server C on port 443, fingerprint firefox, Tun on.
- **Run:** `--label v2rayn-tplink`. Quit v2rayN afterwards.

### Compare
`bash mac/speed-compare.sh` &rarr; one table, a column per mode. Send its LOG path; the decision (how to connect BERYL,
which settings to change) is made from it and recorded in STATUS and DECISIONS.

## BERYL on the provider's line (without TPLINK-2195)

On 2026-12-06 BERYL on the provider's line got a provider address and name lookups, but no traffic, while TPLINK-2195
works on that line (L62). Most likely the provider lets through only a registered hardware address (MAC address). Steps:

1. **TPLINK-2195's WAN MAC address** (the computer on TPLINK-2195's Wi-Fi or a yellow LAN socket): browser **`http://192.168.0.1`**
   (TPLINK-2195's address, measured on 2026-12-06; if it does not open: System Settings &rarr; Network &rarr; Wi-Fi &rarr;
   Details &rarr; TCP/IP &rarr; Router shows it) &rarr; log in with its admin password (if never changed: the sticker or
   `admin` / `admin`) &rarr; the **Status** page &rarr; section **WAN** &rarr; **MAC Address** (the newer TP-Link interface:
   Advanced &rarr; Status &rarr; Internet). Menu names from memory (UNVERIFIED): tell the agent what the page shows. Write the
   MAC address down (not a secret, but keep it out of chats).
   &rarr; the WAN/Internet section &rarr; MAC Address. Write it down (not a secret, but keep it out of chats).
2. **Swap the line:** the provider's cable out of TPLINK-2195's blue WAN socket into **BERYL's WAN** socket. TPLINK-2195 is
   then offline (only one device with that MAC address on the line at a time).
3. **Borrow the MAC address** (the computer on BERYL by cable or WORK):
   `bash mac/run-on-router.sh --router 10.77.0.1 --script router/wan-mac.sh -- --set <TPLINK's WAN MAC address>`
4. **Check after 30 seconds:** `bash mac/run-on-router.sh --router 10.77.0.1 --script router/uplink.sh` &rarr; ONLINE
   proves the cause; then run M7.
5. **Back:** `... router/wan-mac.sh -- --restore`, the provider's cable back into TPLINK-2195's WAN socket.

**Follow-up, decided from the result:**
- ONLINE with the borrowed MAC address: the line is tied to TPLINK-2195's MAC address. Choose: keep BERYL behind TPLINK-2195 (no change;
  M3's speed), or ask the provider to register BERYL's own WAN MAC address (lasting; BERYL can then replace TPLINK-2195 on the
  line), or keep the borrowed MAC address on BERYL (works, but only one of the two devices on the line).
- Still not online: the provider wants something else (a login, PPPoE, a registration page): ask the provider.
- **Message to the provider** (fill in):
  > "Hello, my contract <number>. I want to use my own router on the line. Please register its WAN MAC address
  > <BERYL's WAN MAC address from `router/wan-mac.sh -- --show`> (in addition to / instead of <TPLINK-2195's WAN MAC address>).
  > Does the line need anything else (PPPoE login, VLAN)?"

## Tuning (only what a measurement shows)

| What the numbers show | Change | Undo |
|---|---|---|
| `perf.sh`: sing-box near 100 % of one core while the speed stays flat | BERYL's processor limits the VPN: compare the XHTTP link (port 8443) in Podkop, keep the faster | the Vision link back |
| `perf.sh`: the channel busy over 50 % | another channel: 2.4 GHz the least used of 1/6/11 (from `join-wifi.sh -- --scan`), 5 GHz 36/40/44/48 | channel back (cookbook) |
| M4 well below M3, the device's link rate low | the computer closer, or 5 GHz only (separate names) | names back |
| M2 or M3 at about 94 Mbit/s and `perf.sh` WAN link 100 | TPLINK-2195's sockets are the limit: BERYL on the provider's line (above) | the cable back |
| M8 above M3 | the computer's own VPN is faster than the router's: the router's processor or the TPLINK path; see the rows above | |

TPLINK-2195 itself (no shell; its web page `http://192.168.0.1`): keep its firmware current, its Wi-Fi channel the least used (its own
scan), width 20 MHz on a crowded 2.4 GHz band; nothing there affects BERYL behind its LAN socket except the 100 Mbit/s
sockets (as far as recalled for this model).

## Clean up afterwards

- BERYL: `bash mac/run-on-router.sh --router 10.77.0.1 --script router/snapshot.sh` (read-only: storage, memory,
  anomalies, what could go), then `... router/cleanup.sh` (lists), then `... -- --apply`
  (removes the setup leftovers: the kit copy, script copies, logs, shell history; never settings). Back to the cable
  only if the repeater stays unused: `... router/join-wifi.sh -- --forget`.
- The computer: the speed CSVs and logs stay in the log folder (they hold addresses: keep them out of git and chats).
- TPLINK-2195: nothing to clean; a reboot from its web page (`http://192.168.0.1` &rarr; System Tools &rarr; Reboot; menu name from memory) if it was slow.
