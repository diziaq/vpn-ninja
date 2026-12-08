@echo off
cd /d "%~dp0"
echo.
echo  Stopping the RU-PROBE monitor (it finishes its evidence file first; up to 90 seconds) ...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phase2c-monitor.ps1" -Stop
echo.
echo  Writing the summary of all tests (evidence\SUMMARY-....txt) ...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0write-summary.ps1"
echo.
echo  Send back the WHOLE evidence folder (no keys inside). It opens now.
if exist "%~dp0evidence" start "" explorer "%~dp0evidence"
echo.
pause
