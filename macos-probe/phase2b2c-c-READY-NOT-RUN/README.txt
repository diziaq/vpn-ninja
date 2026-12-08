MAC PROBE: VPN TESTS FOR SERVER C (everything included, nothing to install, no admin rights)
=============================================================================================

Included in bin/: Xray (official release v26.11.9) and sing-box 1.14.7 (official release), for Apple
silicon and Intel Macs, with their SHA256SUMS; the scripts pick the right one and check the checksums.
sing-box 1.14.7 stands in for the router's engine (podkop-engine 1.14.6-pdk, which exists only for the
router): close, not identical.
Nothing is installed or changed on this Mac. No VPN is switched on: every test uses its own local
proxy on 127.0.0.1, so Remote Desktop is never cut.

PREPARE
  1. Double-click the zip. You get a folder mac-probe. Move it to the Desktop or Documents.
  2. Open mac-probe/links.txt with TextEdit, paste the two vless:// links at the end (one per line),
     save (keep it plain text).

HOW TO START A STEP
  Double-click the .command file. A Terminal window opens and runs it.
  If macOS refuses to open it ("cannot be opened", "unidentified developer"): open Terminal
  (Applications > Utilities), type   bash   and a space, drag the .command file into the Terminal
  window, press Enter. The first step also removes the download mark from the whole folder, so the
  next ones open normally.

STEP 0 (under 2 minutes): 0-SMOKE-TEST.command
  The last line says one of:
    SMOKE: GO       - run step 1.
    SMOKE: PARTIAL  - run step 1, it tells why the failed part failed.
    SMOKE: STOP     - send back the folder 'evidence' now; do not run the other steps.

STEP 1 (15-20 minutes): 1-RUN-TUNNEL-TEST.command   (tests 1 and 2)
  Every link through Xray, and the Vision link through sing-box, with the fingerprints chrome,
  firefox and safari: exit address, instagram.com 6 times, a 20 MB download, the 16 KB "freeze"
  check, and the services in services.txt (X controls, A blocked in Russia, C foreign services that
  refuse Russian addresses, B Russian services; only A counts for the verdict). Wait for "Finished".

STEP 2 (best started late afternoon): 2-START-MONITOR.command   (test 3)
  One short line every 2.5 minutes:  + OK   ~ partly   x failed   network = this Mac's own internet.
  Every 6th line also a 20 MB download per link ([big ok 85.2] = Mbit/s).
  Keep it running at least 3 hours including the evening (19:00-23:00).
  Leave the Terminal window open. Leave Remote Desktop by closing its window; do NOT log out.
  The Mac is kept awake while the monitor runs (a laptop must stay open and on power).
  It never runs twice: if one is running, it says so and how to stop it.

STOP: 3-STOP-MONITOR.command  (or Ctrl+C in the monitor window)
  It stops the monitor, completes its evidence file and writes evidence/SUMMARY-<time>.txt.
  Window closed or Mac restarted? Start 2-START-MONITOR.command again: a new file, no harm.

SEND BACK the whole folder mac-probe/evidence (it holds no keys).
  After testing, delete the vless:// lines from links.txt.

PASS CRITERIA (also written in the summary)
  Test 1: at least one Xray Vision variant PASS: exit address = the server, instagram.com opens in
          at least 5 of 6 tries, the 20 MB download completes, at least 80 % of the blocked sites
          (group A) open through the tunnel. (The same rule as the Windows package.)
  Test 2: at least one sing-box Vision variant PASS (same checks), any fingerprint.
  Test 3: at least 3 hours including the evening, at least 97 % OK cycles per link.
  Test 0 only decides whether the full test is worth running.
