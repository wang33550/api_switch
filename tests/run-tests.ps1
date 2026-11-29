# Runs both test suites. Neither touches real configs: they use temp folders and a local mock relay.
#   pwsh -NoProfile -File .\tests\run-tests.ps1          # logic tests + UI smoke test
#   pwsh -NoProfile -File .\tests\run-tests.ps1 -NoUi    # logic tests only (no window pops up)
param([switch]$NoUi)
$ErrorActionPreference = "Stop"
$pwsh = (Get-Process -Id $PID).Path
$failed = 0

Write-Host "== logic tests ==" -ForegroundColor Cyan
& $pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "api_switch.Tests.ps1")
if ($LASTEXITCODE -ne 0) { $failed++ }

if (-not $NoUi) {
    # UI Automation needs an STA thread and works most reliably from Windows PowerShell.
    Write-Host "`n== UI smoke test (a window will open for ~30s; don't click it) ==" -ForegroundColor Cyan
    & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "ui-smoke.ps1")
    if ($LASTEXITCODE -ne 0) { $failed++ }
}

if ($failed) { Write-Host "`n$failed suite(s) failed." -ForegroundColor Red; exit 1 }
Write-Host "`nAll suites passed." -ForegroundColor Green
