@echo off
rem goh.cmd - Windows launcher: `bin\goh <command>` from cmd or PowerShell.
rem Finds perl on PATH, or where Git for Windows / Strawberry Perl install it.
setlocal
set "PERL="
where perl >nul 2>&1 && set "PERL=perl"
if not defined PERL if exist "C:\Program Files\Git\usr\bin\perl.exe"        set "PERL=C:\Program Files\Git\usr\bin\perl.exe"
if not defined PERL if exist "C:\Program Files (x86)\Git\usr\bin\perl.exe"  set "PERL=C:\Program Files (x86)\Git\usr\bin\perl.exe"
if not defined PERL if exist "%LOCALAPPDATA%\Programs\Git\usr\bin\perl.exe" set "PERL=%LOCALAPPDATA%\Programs\Git\usr\bin\perl.exe"
if not defined PERL if exist "C:\Strawberry\perl\bin\perl.exe"              set "PERL=C:\Strawberry\perl\bin\perl.exe"
if not defined PERL (
  echo perl not found - install Git for Windows or Strawberry Perl, or add perl to PATH. 1>&2
  exit /b 127
)
"%PERL%" "%~dp0goh" %*
exit /b %ERRORLEVEL%
