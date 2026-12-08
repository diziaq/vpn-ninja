@echo off
rem START.cmd - the probe on Windows: double-click it. A thin wrapper: finds Python 3.9+, runs probe.py.
setlocal
cd /d "%~dp0"
if not exist "%~dp0probe.py" (
  echo Extract the zip first ^(right-click ^> Extract All^), then run START from the extracted folder.
  pause
  exit /b 1
)
title PROBE - leave this window open while a test runs
rem each candidate must really run Python 3.9+ (the Microsoft Store alias "python" does not)
set "PY="
py -3 -c "import sys; sys.exit(sys.version_info < (3, 9))" >nul 2>nul && set "PY=py -3"
if not defined PY python -c "import sys; sys.exit(sys.version_info < (3, 9))" >nul 2>nul && set "PY=python"
if not defined PY python3 -c "import sys; sys.exit(sys.version_info < (3, 9))" >nul 2>nul && set "PY=python3"
if not defined PY (
  echo Python 3.9 or newer was not found on this computer. Tell the agent.
  pause
  exit /b 1
)
%PY% "%~dp0probe.py" %*
echo.
pause
