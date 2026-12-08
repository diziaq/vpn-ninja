@echo off
cd /d "%~dp0"
echo.
echo  RU-PROBE step 0: smoke test. Under 2 minutes. Do not close this window.
echo  The Xray and sing-box clients are included in the bin folder. Nothing is downloaded or installed.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phase0-smoke.ps1"
echo.
echo  Read the last line above (SMOKE: GO / PARTIAL / STOP). The evidence folder opens now.
echo.
if exist "%~dp0evidence" start "" explorer "%~dp0evidence"
pause
