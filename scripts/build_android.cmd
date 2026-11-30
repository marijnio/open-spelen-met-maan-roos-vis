@echo off
setlocal

set "BASH_EXE="
if exist "C:\Program Files\Git\bin\bash.exe" set "BASH_EXE=C:\Program Files\Git\bin\bash.exe"
if not defined BASH_EXE if exist "C:\Program Files (x86)\Git\bin\bash.exe" set "BASH_EXE=C:\Program Files (x86)\Git\bin\bash.exe"
if not defined BASH_EXE (
  for /f "delims=" %%I in ('where bash 2^>nul') do (
    if not defined BASH_EXE set "BASH_EXE=%%I"
  )
)

if not defined BASH_EXE (
  echo Error: Git Bash ^(bash.exe^) not found. Install Git for Windows or run scripts/build_android.sh from bash. >&2
  exit /b 1
)

set "CHERE_INVOKING=1"
set "SCRIPT_PATH=%~dp0build_android.sh"
set "SCRIPT_PATH=%SCRIPT_PATH:\=/%"
"%BASH_EXE%" -l "%SCRIPT_PATH%" %*
exit /b %ERRORLEVEL%
