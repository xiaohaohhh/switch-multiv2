@echo off
setlocal
set "PS7=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not exist "%PS7%" (
    echo PowerShell 7 is required to run this launcher.
    pause
    exit /b 1
)
"%PS7%" -NoLogo -NoProfile -File "%~dp0Install-Recovery.ps1"
if errorlevel 1 (
    pause
    exit /b 1
)
"%PS7%" -NoLogo -NoProfile -File "%LOCALAPPDATA%\CodexPlusPlus\opaque-recovery\Recovery.ps1" -Action Launch
if errorlevel 1 (
    pause
    exit /b 1
)
