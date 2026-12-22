@echo off
rem Performance recorder: start it before (or during) a game session; it stops by itself when the game closes.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0record.ps1" %*
pause
