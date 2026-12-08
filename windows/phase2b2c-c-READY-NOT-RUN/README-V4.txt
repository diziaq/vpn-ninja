RU-PROBE v4: SMOKE TEST + TUNNEL TEST (Xray and sing-box) + MONITOR (everything included, nothing to install)
=========================================================================================================

Included in the bin folder: Xray (official release v26.10.31, bin\xray.exe) and sing-box (official release
1.14.7, bin\sing-box.exe). The router runs podkop-engine 1.14.6, a sing-box build that does not exist for
Windows; 1.14.7 is the nearest: close, not identical.
Nothing is installed, no admin rights needed, nothing is downloaded.

PREPARE
  1. Right-click the zip > Properties > tick "Unblock" if shown > OK.
     Then right-click > Extract All. You get a folder ru-probe.
  2. Check that ru-probe\bin\xray.exe and ru-probe\bin\sing-box.exe exist
     (antivirus sometimes deletes them; if so, tell us).
  3. Open ru-probe\links.txt in Notepad, paste server C's two vless:// lines (443 and 8443) at the end, save.

STEP 0 (under 2 minutes): double-click 0-SMOKE-TEST.cmd. Read its last line:
  SMOKE: GO       - go on with step 1.
  SMOKE: PARTIAL  - go on with step 1 (it tells why one part failed).
  SMOKE: STOP     - do NOT go on: send the evidence folder now.

STEP 1 (20-30 min): double-click 1-RUN-TUNNEL-TEST.cmd. Wait for "Finished".
  Part A: Xray, every link, fingerprints chrome/firefox/safari.
  Part B: sing-box, the Vision link (443) only, fingerprints chrome/firefox/safari.

STEP 2 (best late afternoon): double-click 2-START-MONITOR.cmd
  One short line every 2.5 minutes:  + OK   ~ partly   x failed   line = office internet
  Every 6th line also shows a 20 MB download per link (that check takes longer).
  Keep it running at least 3 hours including the evening (19:00-23:00).
  Leave Remote Desktop with the X button. Do NOT sign out.

STEP 3: double-click 3-STOP-MONITOR.cmd (also if the monitor window is already closed).
  It stops the monitor and writes evidence\SUMMARY-....txt (one line per test).
  Window closed or PC restarted during step 2? Start 2-START-MONITOR.cmd again: new file, no harm.
  It never runs twice; if one is running it says so and how to stop it.

SEND BACK the whole folder ru-probe\evidence (no keys inside).
  After testing, delete the vless:// lines from links.txt.

PASS CRITERIA (the summary applies them)
  Tunnel test (Xray):  at least one Vision variant PASS: exit IP = the server, blocked-site series >= 5 of 6,
                       20 MB download complete, >= 80% of the blocked sites (group A) open through the tunnel.
  sing-box test:       at least one sing-box Vision variant PASS (same checks), any fingerprint.
  Monitor:             >= 3 h including >= 1 h of 19:00-23:00 local, >= 97% OK checks per link, no outage >= 1 h.
  Smoke test:          only says whether the full test is worth running; not a pass criterion.
