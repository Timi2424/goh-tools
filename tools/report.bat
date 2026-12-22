@echo off
rem report.bat - double-click to write data\report.txt (tools\report.pl) without opening a terminal.
setlocal
cd /d "%~dp0.."

rem --- find perl: on PATH, or where Git for Windows / Strawberry Perl install it ---
set "PERL="
where perl >nul 2>&1 && set "PERL=perl"
if not defined PERL if exist "C:\Program Files\Git\usr\bin\perl.exe"        set "PERL=C:\Program Files\Git\usr\bin\perl.exe"
if not defined PERL if exist "C:\Program Files (x86)\Git\usr\bin\perl.exe"  set "PERL=C:\Program Files (x86)\Git\usr\bin\perl.exe"
if not defined PERL if exist "%LOCALAPPDATA%\Programs\Git\usr\bin\perl.exe" set "PERL=%LOCALAPPDATA%\Programs\Git\usr\bin\perl.exe"
if not defined PERL if exist "C:\Strawberry\perl\bin\perl.exe"              set "PERL=C:\Strawberry\perl\bin\perl.exe"

if not defined PERL (
  echo.
  echo   Perl not found.
  echo   It comes with Git for Windows, usually C:\Program Files\Git\usr\bin\perl.exe
  echo   Installed somewhere else? Add the path to tools\report.bat
  echo.
  pause
  exit /b 1
)

rem --- diff from Git must be visible too ---
for %%D in ("C:\Program Files\Git\usr\bin" "C:\Program Files (x86)\Git\usr\bin" "%LOCALAPPDATA%\Programs\Git\usr\bin") do (
  if exist "%%~D\diff.exe" set "PATH=%%~D;%PATH%"
)

"%PERL%" "tools/report.pl"

echo.
echo   ============================================================
echo    Report saved to  data\report.txt
echo   ============================================================
echo.
pause
