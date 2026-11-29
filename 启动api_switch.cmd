@echo off
set "PWSH=%LOCALAPPDATA%\Programs\PowerShell\7\pwsh.exe"
if not exist "%PWSH%" set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not exist "%PWSH%" set "PWSH=pwsh.exe"
where "%PWSH%" >nul 2>nul || set "PWSH=powershell.exe"
"%PWSH%" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0api_provider_switcher.ps1" -Ui
