@echo off
cd /d "%~dp0"
echo.
echo  RU-PROBE step 1: VPN tunnel test (Xray, then sing-box). Takes 20-30 minutes. Do not close this window.
echo  The Xray and sing-box clients are included in the bin folder. Nothing is downloaded or installed.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phase2b-tunnel.ps1"
echo.
echo  Finished. The evidence folder opens now.
echo  Send back the newest file named EVIDENCE-phase2b-tunnel-....txt (or the whole evidence folder at the end)
echo.
if exist "%~dp0evidence" start "" explorer "%~dp0evidence"
pause
