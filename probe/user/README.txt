PROBE: VPN tests from this computer (nothing to install, no admin rights, no VPN switched on)
=============================================================================================

Every test uses its own local proxy on 127.0.0.1, so Remote Desktop is never cut. The client programs
(official Xray and sing-box releases) are in bin/ and are checked against their checksums before use.

{unpack}

2. Fill probe.ini (plain text). Replace every <FILL: ...> text; the comment above each line says what
   goes there, with an example. The two links come from the password manager (one line each). You can
   also paste the links later into the probe's window.

3. {start}
   It checks the computer and probe.ini first and says, per line, what to fix and how.

4. The menu: press Enter for the recommended step (shown with "<- recommended"), or type its number.
     0 smoke test (under 2 minutes): SMOKE: GO / PARTIAL -> go on; STOP -> pack and send (5).
     1 full tunnel test (about 20 minutes): leave the window open.
     2 the monitor: runs in this window, at least 3 hours including the evening 19:00-23:00. Leave
       the window open (closing it or signing out stops the monitor); leave Remote Desktop by closing
       its window, do NOT sign out. A laptop stays open and on power. Ctrl+C in the window stops it
       and writes the summary.
     3 monitor status (from a second window), 4 how to stop the monitor / write the summary,
     5 pack the evidence into one zip, 6 show the results so far.
   Ctrl+C stops the running step (its results are kept) and returns to the menu.
   Closed the window or restarted the computer? Start again: the menu knows where you were.

5. Send back the one zip that step 5 of the menu makes (probe-evidence-....zip; it holds no keys).
   Afterwards delete the links from probe.ini.
