@echo off
setlocal
set "SELF_BAT=%~f0"
if "%~1"=="" (
    set "CALLER_HOME=%USERPROFILE%"
) else (
    set "CALLER_HOME=%~1"
)

net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:SELF_BAT -ArgumentList ('\"' + $env:CALLER_HOME + '\"') -Verb RunAs"
    exit /b
)

set "PS_SCRIPT=%~dp0setup_and_run.ps1"
powershell -Sta -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -UserHome "%CALLER_HOME%"
exit /b %errorlevel%
