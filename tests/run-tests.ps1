# Runs test suites. Neither touches real configs: they use temp folders and a local mock relay.
#   pwsh -NoProfile -File .\tests\run-tests.ps1                # logic tests + UI smoke test
#   pwsh -NoProfile -File .\tests\run-tests.ps1 -NoUi          # logic tests only (no window pops up)
#   pwsh -NoProfile -File .\tests\run-tests.ps1 -UiOnly        # UI smoke test only
#   pwsh -NoProfile -File .\tests\run-tests.ps1 -BothShells    # logic tests on both PS 7 & PS 5.1 (+ UI unless -NoUi)
param(
    [switch]$NoUi,
    [switch]$UiOnly,
    [switch]$BothShells
)
$ErrorActionPreference = "Stop"
$pwsh = (Get-Process -Id $PID).Path
$failed = 0
$totalSw = [Diagnostics.Stopwatch]::StartNew()

function Invoke-Suite([string]$Label, [string]$Exe, [string[]]$Arguments) {
    Write-Host "`n== $Label ==" -ForegroundColor Cyan
    $sw = [Diagnostics.Stopwatch]::StartNew()
    & $Exe @Arguments
    $code = $LASTEXITCODE
    $sw.Stop()
    Write-Host ("-- {0}: {1} ({2:F2}s)" -f $Label, $(if ($code -eq 0) { "PASS" } else { "FAIL" }), $sw.Elapsed.TotalSeconds) -ForegroundColor $(if ($code -eq 0) { "DarkGray" } else { "Red" })
    if ($code -ne 0) { $script:failed++ }
}

$logicScript = Join-Path $PSScriptRoot "api_switch.Tests.ps1"
$uiScript = Join-Path $PSScriptRoot "ui-smoke.ps1"

if (-not $UiOnly) {
    Invoke-Suite "logic tests ($(Split-Path -Leaf $pwsh))" $pwsh @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $logicScript)
    if ($BothShells -and (Split-Path -Leaf $pwsh) -ine "powershell.exe") {
        Invoke-Suite "logic tests (Windows PowerShell 5.1)" "powershell.exe" @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $logicScript)
    }
}

if (-not $NoUi) {
    # UI Automation needs an STA thread and works most reliably from Windows PowerShell.
    Invoke-Suite "UI smoke test (window opens briefly; don't click it)" "powershell.exe" @("-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", $uiScript)
}

$totalSw.Stop()
if ($failed) { Write-Host ("`n{0} suite(s) failed ({1:F2}s)." -f $failed, $totalSw.Elapsed.TotalSeconds) -ForegroundColor Red; exit 1 }
Write-Host ("`nAll suites passed ({0:F2}s)." -f $totalSw.Elapsed.TotalSeconds) -ForegroundColor Green
