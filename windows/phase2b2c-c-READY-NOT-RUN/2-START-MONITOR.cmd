@echo off
cd /d "%~dp0"
title RU-PROBE MONITOR
echo.
echo  RU-PROBE step 2: monitor. Checks the VPN links every 2.5 minutes until you stop it;
echo  every 6th check also downloads 20 MB per link (that check takes longer, this is normal).
echo  Leave this window open. Leave Remote Desktop with the X button, do NOT sign out.
echo  To stop: double-click 3-STOP-MONITOR.cmd (or press Ctrl+C here).
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phase2c-monitor.ps1"
echo.
echo  The monitor has ended. Double-click 3-STOP-MONITOR.cmd once more: it writes the summary.
echo  You can start the monitor again at any time with 2-START-MONITOR.cmd (it writes a new file).
echo.
if exist "%~dp0evidence" start "" explorer "%~dp0evidence"
pause
