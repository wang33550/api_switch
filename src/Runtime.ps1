function Resolve-Pwsh7Candidates {
    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $candidates += (Join-Path $env:LOCALAPPDATA "Programs\PowerShell\7\pwsh.exe")
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $candidates += (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe")
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $candidates += (Join-Path ${env:ProgramFiles(x86)} "PowerShell\7\pwsh.exe")
    }
    $candidates
}


# ============================================================================
# Utilities
# ============================================================================

function Read-TextUtf8 {
    param([Parameter(Mandatory)][string]$Path)
    [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
}

function Write-TextUtf8NoBom {
    param([Parameter(Mandatory)][string]$Path, [AllowNull()][string]$Text)
    Write-BytesAtomic $Path ((New-Object Text.UTF8Encoding($false)).GetBytes([string]$Text))
}

function Enter-SwitchLock([int]$TimeoutSeconds = 30) {
    $gate = [Threading.Mutex]::new($false, 'Local\api_switch_state')
    $held = $false
    try {
        try { $held = $gate.WaitOne([TimeSpan]::FromSeconds([Math]::Max(1,$TimeoutSeconds))) }
        catch [Threading.AbandonedMutexException] { $held = $true }
        if (-not $held) { throw "另一个线路操作仍在运行，请稍后重试。" }
        return $gate
    } catch {
        if (-not $held) { $gate.Dispose() }
        throw
    }
}

function Exit-SwitchLock([Threading.Mutex]$Gate) {
    if ($null -eq $Gate) { return }
    try { $Gate.ReleaseMutex() } finally { $Gate.Dispose() }
}

function Write-BytesAtomic([string]$Path, [byte[]]$Bytes) {
    $dir = Split-Path -Parent $Path
    if ($dir) { Ensure-Dir $dir }
    $tmp = "$Path.tmp-$PID-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    try {
        $fs = [IO.File]::Open($tmp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $fs.Write($Bytes, 0, $Bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
        if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) }
        else { [IO.File]::Move($tmp, $Path) }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

function Add-TextUtf8NoBom {
    param([Parameter(Mandatory)][string]$Path, [AllowNull()][string]$Text)
    $dir = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($dir)) { Ensure-Dir $dir }
    for ($i = 0; $i -lt 5; $i++) {
        try {
            [IO.File]::AppendAllText($Path, [string]$Text, (New-Object Text.UTF8Encoding($false)))
            return
        } catch {
            if ($i -eq 4) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

function Ensure-Dir {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Get-PwshPath {
    foreach ($candidate in @(Resolve-Pwsh7Candidates)) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }
    "powershell.exe"
}

function Set-NoteProperty {
    param($Object, [Parameter(Mandatory)][string]$Name, $Value)
    if ($Object.PSObject.Properties.Name -contains $Name) {
        $Object.$Name = $Value
    } else {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    }
}

function Get-NoteProperty {
    param($Object, [Parameter(Mandatory)][string]$Name, $Default = $null)
    if ($null -ne $Object -and $Object.PSObject.Properties.Name -contains $Name) {
        return $Object.$Name
    }
    $Default
}

function Get-BoolProperty {
    param($Object, [Parameter(Mandatory)][string]$Name, [bool]$Default)
    $value = Get-NoteProperty $Object $Name $null
    if ($null -eq $value) { return $Default }
    if ($value -is [bool]) { return [bool]$value }
    switch -Regex (([string]$value).Trim().ToLowerInvariant()) {
        "^(true|1|yes|y)$" { return $true }
        "^(false|0|no|n)$" { return $false }
        default { return $Default }
    }
}

function Remove-NoteProperty {
    param($Object, [Parameter(Mandatory)][string]$Name)
    if ($null -ne $Object -and $Object.PSObject.Properties.Name -contains $Name) {
        $Object.PSObject.Properties.Remove($Name)
    }
}

function New-ProfileKey {
    "profile_" + ([guid]::NewGuid().ToString("N"))
}

function Get-SafeFolderName {
    param([string]$Value, [string]$Fallback = "item")
    $name = if ([string]::IsNullOrWhiteSpace($Value)) { $Fallback } else { $Value.Trim() }
    $name = [regex]::Replace($name, "[^A-Za-z0-9._-]+", "_").Trim("._-")
    if ([string]::IsNullOrWhiteSpace($name)) { $name = $Fallback }
    if ($name.Length -gt 96) { $name = $name.Substring(0, 96) }
    $name
}

function Get-MaskedSecretSummary {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return "missing" }
    "已配置"
}

function Normalize-AppType {
    param([string]$AppType)
    $value = ([string]$AppType).Trim().ToLowerInvariant()
    switch -Regex ($value) {
        "^(codex|openai)$" { return "codex" }
        "^(claude|claudecode|claude-code|claude code)$" { return "claudecode" }
        default {
            if ([string]::IsNullOrWhiteSpace($value)) { return "codex" }
            throw "目标应用只能是 Codex 或 Claude Code。"
        }
    }
}

function Get-AppDisplayName {
    param([string]$AppType)
    if ((Normalize-AppType $AppType) -eq "claudecode") { "Claude Code" } else { "Codex" }
}


function Notify-EnvironmentChanged {
    try {
        if (-not ("ApiSwitch.NativeMethods" -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

namespace ApiSwitch {
    public static class NativeMethods {
        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        public static extern IntPtr SendMessageTimeout(
            IntPtr hWnd,
            UInt32 Msg,
            UIntPtr wParam,
            string lParam,
            UInt32 fuFlags,
            UInt32 uTimeout,
            out UIntPtr lpdwResult);
    }
}
"@
        }
        # SMTO_ABORTIFHUNG | SMTO_NOTIMEOUTIFNOTHUNG is not used: a short per-window timeout keeps
        # one unresponsive window (e.g. WPS) from stalling the whole broadcast.
        $result = [UIntPtr]::Zero
        [void][ApiSwitch.NativeMethods]::SendMessageTimeout(
            [IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, "Environment", 0x0002, 500, [ref]$result)
    } catch {}
}

# [Environment]::SetEnvironmentVariable(..., "User") broadcasts WM_SETTINGCHANGE on every call with a
# 1s-per-window timeout; with a few non-responsive windows this takes 15s+ per call. Write the registry
# directly instead and broadcast once via Notify-EnvironmentChanged.
function Get-SwitchUserValue([string]$Name) {
    [Environment]::GetEnvironmentVariable($Name, "User")
}

function Set-UserEnvVarNoBroadcast {
    param([Parameter(Mandatory)][string]$Name, [AllowNull()][string]$Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
    try {
        if ([string]::IsNullOrEmpty($Value)) {
            $key.DeleteValue($Name, $false)
        } else {
            $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]::String)
        }
    } finally {
        $key.Close()
    }
}

function Remove-UserEnvVar {
    param([Parameter(Mandatory)][string]$Name)
    Set-UserEnvVarNoBroadcast -Name $Name -Value $null
    Remove-Item "Env:$Name" -ErrorAction SilentlyContinue
}

function Set-ProcessEnvFromUser {
    param([Parameter(Mandatory)][string]$Name)
    $value = Get-SwitchUserValue $Name
    if ([string]::IsNullOrWhiteSpace($value)) {
        [Environment]::SetEnvironmentVariable($Name, $null, "Process")
        Remove-Item "Env:$Name" -ErrorAction SilentlyContinue
    } else {
        [Environment]::SetEnvironmentVariable($Name, $value, "Process")
        Set-Item -Path "Env:$Name" -Value $value
    }
    $value
}

function Set-ProcessEnvValue {
    param([Parameter(Mandatory)][string]$Name, [AllowNull()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) {
        [Environment]::SetEnvironmentVariable($Name, $null, "Process")
        Remove-Item "Env:$Name" -ErrorAction SilentlyContinue
        return ""
    }
    [Environment]::SetEnvironmentVariable($Name, $Value, "Process")
    Set-Item -Path "Env:$Name" -Value $Value
    $Value
}
