param(
    [string]$CodexHome = (Join-Path $env:USERPROFILE ".codex"),
    [string]$ClaudeHome = (Join-Path $env:USERPROFILE ".claude"),
    [string]$App = "codex",
    [switch]$Ui,
    [switch]$Tray,
    [switch]$List,
    [switch]$Add,
    [string]$Relay,
    [string]$Group = "默认",
    [string]$BaseUrl,
    [string]$ApiKey,
    [string]$Model,
    [string]$Use,
    [string]$Remove,
    [string]$Test,
    [switch]$TestAll,
    [switch]$SelfCheck,
    [switch]$Restart,
    [switch]$BackgroundRestart,
    [switch]$HappyResurrect,
    [switch]$LibraryOnly,
    [switch]$Version,
    [switch]$Help,
    [string]$ExpectedApp = "codex",
    [string]$ExpectedProfileKey = "",
    [string]$LogPath = "",
    [int]$DelaySeconds = 7
)

$ErrorActionPreference = "Stop"

try {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [Console]::InputEncoding = $utf8
    [Console]::OutputEncoding = $utf8
    $global:OutputEncoding = $utf8
} catch {}

$script:ScriptPath = if (-not [string]::IsNullOrWhiteSpace($PSCommandPath)) {
    $PSCommandPath
} elseif (-not [string]::IsNullOrWhiteSpace($MyInvocation.MyCommand.Path)) {
    $MyInvocation.MyCommand.Path
} else {
    Join-Path (Get-Location) "api_provider_switcher.ps1"
}
$script:ToolDir = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    $PSScriptRoot
} else {
    Split-Path -Parent $script:ScriptPath
}
$script:AppVersion = "1.1.2"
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
    # Write to a temp file, flush it to disk, then swap it in. A crash or power loss mid-write
    # leaves either the old file or the new one, never a zero-filled file.
    $tmp = "$Path.tmp-$PID-$([guid]::NewGuid().ToString('N').Substring(0, 6))"
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes([string]$Text)
    $fs = [IO.File]::Open($tmp, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Flush($true)
    } finally {
        $fs.Dispose()
    }
    try {
        if (Test-Path -LiteralPath $Path) {
            [IO.File]::Replace($tmp, $Path, $null)
        } else {
            [IO.File]::Move($tmp, $Path)
        }
    } catch {
        # Replace can fail on some filesystems or while another process holds the file; fall back.
        [IO.File]::WriteAllBytes($Path, $bytes)
    } finally {
        if (Test-Path -LiteralPath $tmp) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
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
    $prefix = if ($Value.Length -ge 6) { $Value.Substring(0, 6) } else { $Value }
    $suffix = if ($Value.Length -ge 4) { $Value.Substring($Value.Length - 4) } else { $Value }
    "$prefix...$suffix (len=$($Value.Length))"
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
    $value = [Environment]::GetEnvironmentVariable($Name, "User")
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


# ============================================================================
# Paths and profile store
# ============================================================================

function Get-CodexHomePath { $script:CodexHome }
function Get-ClaudeHomePath { $script:ClaudeHome }
function Get-CodexConfigPath { Join-Path (Get-CodexHomePath) "config.toml" }
function Get-CodexAuthPath { Join-Path (Get-CodexHomePath) "auth.json" }
function Get-ClaudeSettingsPath { Join-Path (Get-ClaudeHomePath) "settings.json" }
function Get-ApiSwitchRoot { Join-Path (Get-CodexHomePath) "api_switch" }
function Get-RestartLogPath {
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) { return $LogPath }
    Ensure-Dir (Get-ApiSwitchRoot)
    Join-Path (Get-ApiSwitchRoot) "last_restart.log"
}

function Get-ProfileFolderName {
    param($Profile)
    "{0}__{1}" -f (Normalize-AppType $Profile.app_type), (Get-SafeFolderName $Profile.profile_key "profile")
}

function Get-ProfileDir {
    param($Profile)
    Join-Path (Get-ApiSwitchRoot) (Get-ProfileFolderName $Profile)
}

function Get-CodexRuntimeProviderId { "relay" }
function Get-CodexEnvKey { "RELAY_API_KEY" }

# API keys are stored with Windows DPAPI (current user). Only this Windows account on this machine
# can decrypt them; a reinstall or a different account means re-entering the keys.
function Protect-Secret {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return "" }
    ConvertTo-SecureString -String $Value -AsPlainText -Force | ConvertFrom-SecureString
}

function Unprotect-Secret {
    param([string]$Protected)
    if ([string]::IsNullOrWhiteSpace($Protected)) { return "" }
    $secure = ConvertTo-SecureString -String $Protected
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

# ----------------------------------------------------------------------------
# Data model: one profile file per API key. Keys are grouped as
#   tool (app_type: codex / claudecode) -> relay (name + base_url) -> group (key label)
# A relay has exactly one base_url; every key under it shares that address.
# ----------------------------------------------------------------------------

function Get-RelayNameFromUrl {
    # "https://api.relay-a.example/v1" -> "relay-a"
    param([string]$Url)
    $uri = $null
    if (-not [Uri]::TryCreate(([string]$Url).Trim(), [UriKind]::Absolute, [ref]$uri)) { return "relay" }
    $labels = @($uri.Host.Split(".") | Where-Object { $_ -and $_ -notmatch '^(www|api)$' })
    if ($labels.Count -ge 2) { return $labels[$labels.Count - 2] }
    if ($labels.Count -eq 1) { return $labels[0] }
    $uri.Host
}

function Get-LegacyGroupName {
    # Old profiles had "id" (provider id, often just codex/claudecode) and "display_name" (often the
    # relay brand). Use whichever one actually names a channel; otherwise "默认".
    param($Raw)
    $id = ([string](Get-NoteProperty $Raw "id" "")).Trim()
    $dn = ([string](Get-NoteProperty $Raw "display_name" "")).Trim()
    if ($id -and $id -notin @("codex", "claudecode", "relay")) { return $id }
    if ($dn -match '\(导入\)') { return "导入" }
    # Skip the display name only when it is just the relay's own name (e.g. "relay-a" for relay-a.example).
    if ($dn -and $dn -ine [string]$Raw.relay) { return $dn }
    "默认"
}

function Get-UniqueName {
    param([string[]]$Existing, [string]$Base)
    $taken = @($Existing | ForEach-Object { ([string]$_).ToLowerInvariant() })
    if ($taken -notcontains $Base.ToLowerInvariant()) { return $Base }
    for ($i = 2; ; $i++) { if ($taken -notcontains "$Base $i".ToLowerInvariant()) { return "$Base $i" } }
}

function Test-SameUrl {
    param([string]$A, [string]$B)
    ([string]$A).Trim().TrimEnd("/") -ieq ([string]$B).Trim().TrimEnd("/")
}

function Assert-ItemName {
    param([string]$Value, [string]$What)
    if ([string]::IsNullOrWhiteSpace($Value)) { throw "$What 不能为空。" }
    if ($Value.Trim().Length -gt 40) { throw "$What 不能超过 40 个字符。" }
    if ($Value -match '[/\\]') { throw "$What 不能包含 / 或 \。" }
}

function Assert-BaseUrl {
    param([string]$Url)
    if ([string]::IsNullOrWhiteSpace($Url)) { throw "Base URL 不能为空。" }
    $uri = $null
    if (-not [Uri]::TryCreate($Url.Trim(), [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -notin @("http", "https")) {
        throw "Base URL 必须是 http:// 或 https:// 开头的完整地址。"
    }
}

function ConvertTo-IsoString {
    # pwsh 7 parses ISO date strings from JSON into DateTime, Windows PowerShell keeps strings, and older
    # files also contain "MM/dd/yyyy HH:mm:ss". Normalize all of them to "yyyy-MM-ddTHH:mm:ss".
    param($Value)
    if ($null -eq $Value) { return "" }
    if ($Value -is [datetime]) { return $Value.ToString("s") }
    $text = ([string]$Value).Trim()
    if (-not $text) { return "" }
    $parsed = [datetime]::MinValue
    $formats = [string[]]@("yyyy-MM-ddTHH:mm:ss", "yyyy-MM-ddTHH:mm:ss.FFFFFFFK", "MM/dd/yyyy HH:mm:ss", "yyyy/M/d H:mm:ss")
    if ([datetime]::TryParseExact($text, $formats, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)) {
        return $parsed.ToString("s")
    }
    $text
}

function Normalize-Profile {
    param($Profile)
    if ($null -eq $Profile) { return $null }

    if ($Profile.PSObject.Properties.Name -contains "api_key_protected") {
        $protected = [string]$Profile.api_key_protected
        if (-not [string]::IsNullOrWhiteSpace($protected) -and [string]::IsNullOrWhiteSpace([string](Get-NoteProperty $Profile "api_key" ""))) {
            try { Set-NoteProperty $Profile "api_key" (Unprotect-Secret $protected) } catch {}
        }
        Remove-NoteProperty $Profile "api_key_protected"
    }

    $app = if ([string]::IsNullOrWhiteSpace([string](Get-NoteProperty $Profile "app_type" ""))) { "codex" } else { Normalize-AppType $Profile.app_type }
    Set-NoteProperty $Profile "app_type" $app
    if ([string]::IsNullOrWhiteSpace([string](Get-NoteProperty $Profile "profile_key" ""))) {
        Set-NoteProperty $Profile "profile_key" (New-ProfileKey)
    }
    foreach ($name in @("api_key", "model", "base_url")) {
        if ($null -eq (Get-NoteProperty $Profile $name $null)) { Set-NoteProperty $Profile $name "" }
    }
    Set-NoteProperty $Profile "base_url" ([string]$Profile.base_url).Trim()

    # Legacy profiles (before relay/group existed): relay from the host name, group from the old labels.
    if ([string]::IsNullOrWhiteSpace([string](Get-NoteProperty $Profile "relay" ""))) {
        Set-NoteProperty $Profile "relay" (Get-RelayNameFromUrl $Profile.base_url)
    }
    if ([string]::IsNullOrWhiteSpace([string](Get-NoteProperty $Profile "group" ""))) {
        Set-NoteProperty $Profile "group" (Get-LegacyGroupName $Profile)
    }
    if (-not ($Profile.PSObject.Properties.Name -contains "last_test")) { Set-NoteProperty $Profile "last_test" $null }

    # Derived fields used by the config writers, self check and log messages.
    Set-NoteProperty $Profile "id" $app
    Set-NoteProperty $Profile "display_name" "$($Profile.relay) / $($Profile.group)"
    Set-NoteProperty $Profile "wire_api" "responses"
    if ($app -eq "codex") {
        Set-NoteProperty $Profile "env_key" (Get-CodexEnvKey)
        Set-NoteProperty $Profile "requires_openai_auth" $true
    } else {
        Remove-NoteProperty $Profile "env_key"
        Remove-NoteProperty $Profile "requires_openai_auth"
        Set-NoteProperty $Profile "model" ""
    }
    $Profile
}

function ConvertTo-ProfileStorageObject {
    param($Profile)
    $appNorm = Normalize-AppType $Profile.app_type
    $ordered = [ordered]@{
        app_type = $appNorm
        profile_key = [string]$Profile.profile_key
        relay = [string]$Profile.relay
        group = [string]$Profile.group
        base_url = [string]$Profile.base_url
        model = [string]$Profile.model
    }
    if ($appNorm -eq "codex") {
        $ordered.wire_api = "responses"
        $ordered.env_key = Get-CodexEnvKey
        $ordered.requires_openai_auth = $true
    }
    $ordered.api_key_protected = Protect-Secret ([string]$Profile.api_key)
    $lt = $Profile.last_test
    $ordered.last_test = if ($null -eq $lt) { $null } else {
        [ordered]@{
            at = ConvertTo-IsoString $lt.at
            ok = [bool]$lt.ok
            status = [string]$lt.status
            error = [string]$lt.error
            code = [int]$lt.code
            ms = [int]$lt.ms
            latest = [string]$lt.latest
            quota = [string](Get-NoteProperty $lt "quota" "")
            models = @($lt.models | ForEach-Object { [string]$_ })
        }
    }
    $ordered.created_at = ConvertTo-IsoString $Profile.created_at
    $ordered.updated_at = ConvertTo-IsoString $Profile.updated_at
    [pscustomobject]$ordered
}

function Read-AllProfiles {
    Ensure-Dir (Get-CodexHomePath)
    $root = Get-ApiSwitchRoot
    if (-not (Test-Path -LiteralPath $root)) { return @() }

    $entries = @()
    foreach ($dir in Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue) {
        $configPath = Join-Path $dir.FullName "config.json"
        if (-not (Test-Path -LiteralPath $configPath)) { continue }
        try {
            $raw = Read-TextUtf8 $configPath | ConvertFrom-Json
            $isLegacy = -not [string]::IsNullOrWhiteSpace([string](Get-NoteProperty $raw "api_key" "")) -or
                [string]::IsNullOrWhiteSpace([string](Get-NoteProperty $raw "relay" ""))
            $p = Normalize-Profile $raw
            if ($isLegacy) {
                # One-time migration (plaintext key and/or no relay/group yet). Only rewrite once encryption round-trips.
                try {
                    if ((Unprotect-Secret (Protect-Secret $p.api_key)) -eq $p.api_key) {
                        Save-Profile $p -KeepTimestamp | Out-Null
                        $configPath = Join-Path (Get-ProfileDir $p) "config.json"
                    }
                } catch {}
            }
            $entries += [pscustomobject]@{
                Profile = $p
                LastWriteTime = (Get-Item -LiteralPath $configPath).LastWriteTime
            }
        } catch {}
    }

    $list = @()
    foreach ($group in @($entries | Group-Object { $_.Profile.profile_key })) {
        $list += @($group.Group | Sort-Object LastWriteTime -Descending | Select-Object -First 1).Profile
    }
    @($list | Sort-Object app_type, relay, group, profile_key)
}

function Save-Profile {
    param($Profile, [switch]$KeepTimestamp)
    Ensure-Dir (Get-CodexHomePath)
    Ensure-Dir (Get-ApiSwitchRoot)
    Normalize-Profile $Profile | Out-Null
    if (-not $KeepTimestamp -or [string]::IsNullOrWhiteSpace((ConvertTo-IsoString (Get-NoteProperty $Profile "updated_at" "")))) {
        Set-NoteProperty $Profile "updated_at" (Get-Date).ToString("s")
    }
    if ([string]::IsNullOrWhiteSpace((ConvertTo-IsoString (Get-NoteProperty $Profile "created_at" "")))) {
        Set-NoteProperty $Profile "created_at" $Profile.updated_at
    }
    $dir = Get-ProfileDir $Profile
    Ensure-Dir $dir
    $configPath = Join-Path $dir "config.json"
    Write-TextUtf8NoBom $configPath (((ConvertTo-ProfileStorageObject $Profile) | ConvertTo-Json -Depth 12) + [Environment]::NewLine)

    foreach ($item in Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue) {
        if ($item.Name -ne "config.json") { Remove-Item -LiteralPath $item.FullName -Recurse -Force }
    }
    Remove-StaleProfileDirs $Profile $dir
    $dir
}

function Remove-StaleProfileDirs {
    param($Profile, [string]$KeepDir)
    $root = Get-ApiSwitchRoot
    if (-not (Test-Path -LiteralPath $root)) { return }
    # Folder names are "<prefix>__<profile_key>"; older versions used other prefixes for the same key.
    $suffix = "__" + (Get-SafeFolderName $Profile.profile_key "profile")
    $keepName = Split-Path -Leaf $KeepDir
    foreach ($dir in Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue) {
        if ($dir.Name -ieq $keepName) { continue }
        if ($dir.Name.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $dir.FullName -Recurse -Force
        }
    }
}

function Remove-ProfileDir {
    param($Profile)
    $removed = 0
    $suffix = "__" + (Get-SafeFolderName $Profile.profile_key "profile")
    foreach ($dir in Get-ChildItem -LiteralPath (Get-ApiSwitchRoot) -Directory -ErrorAction SilentlyContinue) {
        if ($dir.Name.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $dir.FullName -Recurse -Force
            $removed++
        }
    }
    $removed
}

function Find-ProfileByKey {
    param($Profiles, [string]$ProfileKey)
    @($Profiles | Where-Object { $_.profile_key -eq $ProfileKey } | Select-Object -First 1)[0]
}

function Get-RelayProfiles {
    param($Profiles, [string]$AppType, [string]$Relay)
    $appNorm = Normalize-AppType $AppType
    @($Profiles | Where-Object { $_.app_type -eq $appNorm -and ([string]$_.relay).Trim() -ieq ([string]$Relay).Trim() })
}

function Resolve-Profile {
    # Selector: a profile_key, "relay/group", or a relay name that has exactly one key.
    param($Profiles, [string]$Selector, [string]$AppType = "")
    $byKey = Find-ProfileByKey $Profiles $Selector
    if ($byKey) { return $byKey }
    $appNorm = if ([string]::IsNullOrWhiteSpace($AppType)) { "" } else { Normalize-AppType $AppType }
    $relayPart, $groupPart = ([string]$Selector).Split("/", 2)
    $matches = @($Profiles | Where-Object {
        ([string]::IsNullOrWhiteSpace($appNorm) -or $_.app_type -eq $appNorm) -and
        ([string]$_.relay -ieq $relayPart.Trim()) -and
        ([string]::IsNullOrWhiteSpace($groupPart) -or [string]$_.group -ieq $groupPart.Trim())
    })
    if ($matches.Count -eq 1) { return $matches[0] }
    if ($matches.Count -gt 1) { throw "'$Selector' 匹配到 $($matches.Count) 个 Key，请用 中转站/分组 或 ProfileKey 指定。" }
    throw "找不到配置 '$Selector'。"
}

function Add-KeyProfile {
    # Adds one key. A new relay name creates the relay; an existing one must keep its base_url.
    param([string]$AppType, [string]$Relay, [string]$BaseUrl, [string]$Group = "默认", [string]$ApiKey, [string]$Model = "")
    $appNorm = Normalize-AppType $AppType
    Assert-ItemName $Relay "中转站名称"
    Assert-BaseUrl $BaseUrl
    if ([string]::IsNullOrWhiteSpace($Group)) { $Group = "默认" }
    Assert-ItemName $Group "分组名称"
    if ([string]::IsNullOrWhiteSpace($ApiKey)) { throw "API Key 不能为空。" }

    $siblings = @(Get-RelayProfiles (Read-AllProfiles) $appNorm $Relay)
    if ($siblings.Count -gt 0 -and -not (Test-SameUrl $siblings[0].base_url $BaseUrl)) {
        throw "中转站 '$($siblings[0].relay)' 已存在，地址是 $($siblings[0].base_url)。要换地址请选中该中转站后修改。"
    }
    if (@($siblings | Where-Object { [string]$_.group -ieq $Group.Trim() }).Count -gt 0) {
        throw "中转站 '$($siblings[0].relay)' 下已有分组 '$($Group.Trim())'。"
    }
    $now = (Get-Date).ToString("s")
    $p = [pscustomobject]@{
        app_type = $appNorm
        profile_key = New-ProfileKey
        relay = if ($siblings.Count -gt 0) { $siblings[0].relay } else { $Relay.Trim() }
        group = $Group.Trim()
        base_url = if ($siblings.Count -gt 0) { $siblings[0].base_url } else { $BaseUrl.Trim() }
        model = if ($appNorm -eq "codex") { ([string]$Model).Trim() } else { "" }
        api_key = $ApiKey.Trim()
        last_test = $null
        created_at = $now
        updated_at = $now
    }
    Save-Profile $p | Out-Null
    $p
}

function Update-KeyProfile {
    # Blank -ApiKey keeps the saved key. -Model "" means "always use the relay's latest model".
    param([string]$ProfileKey, [string]$Group, [string]$ApiKey = "", [string]$Model = "")
    $profiles = Read-AllProfiles
    $p = Find-ProfileByKey $profiles $ProfileKey
    if ($null -eq $p) { throw "找不到配置 '$ProfileKey'。" }
    if ([string]::IsNullOrWhiteSpace($Group)) { $Group = "默认" }
    Assert-ItemName $Group "分组名称"
    $clash = @(Get-RelayProfiles $profiles $p.app_type $p.relay | Where-Object { $_.profile_key -ne $p.profile_key -and [string]$_.group -ieq $Group.Trim() })
    if ($clash.Count -gt 0) { throw "中转站 '$($p.relay)' 下已有分组 '$($Group.Trim())'。" }

    $p.group = $Group.Trim()
    if (-not [string]::IsNullOrWhiteSpace($ApiKey) -and $ApiKey.Trim() -ne $p.api_key) {
        $p.api_key = $ApiKey.Trim()
        $p.last_test = $null   # the old result was for the old key
    }
    if ($p.app_type -eq "codex") { $p.model = ([string]$Model).Trim() }
    Save-Profile $p | Out-Null
    $p
}

function Update-Relay {
    # Renames a relay and/or moves it to a new address; applies to every key under it.
    param([string]$AppType, [string]$Relay, [string]$NewName, [string]$NewBaseUrl)
    $appNorm = Normalize-AppType $AppType
    $profiles = Read-AllProfiles
    $keys = @(Get-RelayProfiles $profiles $appNorm $Relay)
    if ($keys.Count -eq 0) { throw "找不到中转站 '$Relay'。" }
    Assert-ItemName $NewName "中转站名称"
    Assert-BaseUrl $NewBaseUrl
    if ($NewName.Trim() -ine $keys[0].relay -and @(Get-RelayProfiles $profiles $appNorm $NewName).Count -gt 0) {
        throw "$(Get-AppDisplayName $appNorm) 下已有中转站 '$($NewName.Trim())'。"
    }
    $urlChanged = -not (Test-SameUrl $keys[0].base_url $NewBaseUrl)
    foreach ($p in $keys) {
        $p.relay = $NewName.Trim()
        $p.base_url = $NewBaseUrl.Trim()
        if ($urlChanged) { $p.last_test = $null }
        Save-Profile $p | Out-Null
    }
    [pscustomobject]@{ Count = $keys.Count; UrlChanged = $urlChanged; Relay = $NewName.Trim() }
}

function Remove-KeyProfile {
    param([string]$ProfileKey)
    $p = Find-ProfileByKey (Read-AllProfiles) $ProfileKey
    if ($null -eq $p) { throw "找不到配置 '$ProfileKey'。" }
    Remove-ProfileDir $p | Out-Null
    $p
}

function Remove-Relay {
    param([string]$AppType, [string]$Relay)
    $keys = @(Get-RelayProfiles (Read-AllProfiles) $AppType $Relay)
    if ($keys.Count -eq 0) { throw "找不到中转站 '$Relay'。" }
    foreach ($p in $keys) { Remove-ProfileDir $p | Out-Null }
    $keys.Count
}


# ============================================================================
# TOML helpers
# ============================================================================

function Split-TomlPreamble {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) {
        return [pscustomobject]@{ Preamble = ""; Rest = "" }
    }
    $firstTable = [regex]::Match($Text, "(?m)^\[")
    if ($firstTable.Success) {
        return [pscustomobject]@{
            Preamble = $Text.Substring(0, $firstTable.Index)
            Rest = $Text.Substring($firstTable.Index)
        }
    }
    [pscustomobject]@{ Preamble = $Text; Rest = "" }
}

function Get-TomlTopString {
    param([string]$Text, [string]$Key)
    if ([string]::IsNullOrWhiteSpace($Text) -or [string]::IsNullOrWhiteSpace($Key)) { return "" }
    $pattern = '(?m)^\s*' + [regex]::Escape($Key) + '\s*=\s*"((?:[^"\\]|\\.)*)"'
    $match = [regex]::Match($Text, $pattern)
    if (-not $match.Success) { return "" }
    [regex]::Replace([string]$match.Groups[1].Value, '\\([\\"])', '$1')
}

function Get-TomlTopBoolean {
    param([string]$Text, [string]$Key, [bool]$Default)
    if ([string]::IsNullOrWhiteSpace($Text) -or [string]::IsNullOrWhiteSpace($Key)) { return $Default }
    $pattern = '(?m)^\s*' + [regex]::Escape($Key) + '\s*=\s*(true|false)\s*(?:#.*)?$'
    $match = [regex]::Match($Text, $pattern)
    if (-not $match.Success) { return $Default }
    ([string]$match.Groups[1].Value).Equals("true", [StringComparison]::OrdinalIgnoreCase)
}

function Set-TomlTopString {
    param([string]$Text, [string]$Key, [string]$Value)
    $escaped = ([string]$Value).Replace('\', '\\').Replace('"', '\"')
    $line = "$Key = `"$escaped`""
    $parts = Split-TomlPreamble $Text
    $pattern = "(?m)^\s*$([regex]::Escape($Key))\s*=.*$"
    if ($parts.Preamble -match $pattern) {
        $safeLine = $line.Replace('$', '$$')
        return ([regex]::Replace($parts.Preamble, $pattern, $safeLine, 1) + $parts.Rest)
    }
    $line + [Environment]::NewLine + $Text
}

function Remove-TomlTopKey {
    param([string]$Text, [string]$Key)
    $parts = Split-TomlPreamble $Text
    $pattern = "(?m)^\s*$([regex]::Escape($Key))\s*=.*\r?\n?"
    [regex]::Replace($parts.Preamble, $pattern, "", 1) + $parts.Rest
}

function Get-TomlProviderBlock {
    param([string]$Text, [string]$ProviderId)
    if ([string]::IsNullOrWhiteSpace($Text) -or [string]::IsNullOrWhiteSpace($ProviderId)) { return "" }
    $pattern = '(?ms)^\[model_providers\.' + [regex]::Escape($ProviderId) + '\]\r?\n.*?(?=^\[|\z)'
    $match = [regex]::Match($Text, $pattern)
    if ($match.Success) { return $match.Value }
    ""
}

function Build-CodexProviderBlock {
    param($Profile)
    $runtimeId = Get-CodexRuntimeProviderId
    $envKey = Get-CodexEnvKey
    $requiresOpenAiAuth = if (Get-BoolProperty $Profile "requires_openai_auth" $true) { "true" } else { "false" }
    $esc = {
        param([string]$Value)
        ([string]$Value).Replace('\', '\\').Replace('"', '\"')
    }
    @(
        "[model_providers.$runtimeId]"
        "name = `"relay`""
        "base_url = `"$(& $esc $Profile.base_url)`""
        "wire_api = `"$(& $esc $Profile.wire_api)`""
        "env_key = `"$(& $esc $envKey)`""
        "experimental_bearer_token = `"$(& $esc $Profile.api_key)`""
        "requires_openai_auth = $requiresOpenAiAuth"
    ) -join [Environment]::NewLine
}

function Set-CodexConfigFrontOrder {
    param([string]$Text, [string]$ProviderBlock)
    $nl = [Environment]::NewLine
    $frontKeys = @("model", "model_provider", "model_reasoning_effort", "service_tier")
    $frontLines = @()

    # Only the part before the first [table] header holds top-level keys. Matching against the whole
    # file would pick up same-named keys inside tables, and anything left above the provider block
    # would end up inside [model_providers.relay] after the rewrite.
    $firstTable = [regex]::Match($Text, "(?m)^\[")
    $preamble = if ($firstTable.Success) { $Text.Substring(0, $firstTable.Index) } else { $Text }
    $Text = if ($firstTable.Success) { $Text.Substring($firstTable.Index) } else { "" }

    foreach ($key in $frontKeys) {
        $pattern = "(?m)^\s*$([regex]::Escape($key))\s*=.*$"
        $match = [regex]::Match($preamble, $pattern)
        if ($match.Success) {
            $frontLines += $match.Value.TrimEnd()
            $preamble = [regex]::Replace($preamble, $pattern + "\r?\n?", "", 1)
        }
    }
    # Other top-level keys (model_context_window, notify, ...) stay top-level: keep them in the head,
    # after the front keys and before the provider table.
    $otherTop = $preamble.Trim("`r", "`n")

    $runtimeId = Get-CodexRuntimeProviderId
    $providerPattern = "(?ms)^\[model_providers\.$([regex]::Escape($runtimeId))\]\r?\n.*?(?=^\[|\z)"
    $Text = [regex]::Replace($Text, $providerPattern, "", 1)
    $rest = $Text.TrimStart("`r", "`n")

    $headParts = @()
    if ($frontLines.Count -gt 0) { $headParts += ($frontLines -join $nl) }
    if (-not [string]::IsNullOrWhiteSpace($otherTop)) { $headParts += $otherTop }
    $headParts += $ProviderBlock
    $head = ($headParts -join ($nl + $nl)).TrimEnd()

    if ([string]::IsNullOrWhiteSpace($rest)) {
        return $head + $nl
    }
    $head + $nl + $nl + $rest
}


# ============================================================================
# Codex and Claude config adapters
# ============================================================================

function Get-CodexAuthApiKey {
    $authPath = Get-CodexAuthPath
    if (-not (Test-Path -LiteralPath $authPath)) { return "" }
    try {
        $auth = Read-TextUtf8 $authPath | ConvertFrom-Json
        if ($auth.PSObject.Properties.Name -contains "OPENAI_API_KEY") { return [string]$auth.OPENAI_API_KEY }
    } catch {}
    ""
}

function Read-CodexCurrent {
    $cfg = Get-CodexConfigPath
    if (-not (Test-Path -LiteralPath $cfg)) { return $null }
    $text = Read-TextUtf8 $cfg
    $preamble = (Split-TomlPreamble $text).Preamble
    $id = Get-TomlTopString $preamble "model_provider"
    if ([string]::IsNullOrWhiteSpace($id)) { return $null }
    $block = Get-TomlProviderBlock $text $id
    $envKey = Get-TomlTopString $block "env_key"
    if ([string]::IsNullOrWhiteSpace($envKey)) { $envKey = Get-CodexEnvKey }
    $apiKey = Get-TomlTopString $block "experimental_bearer_token"
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = [Environment]::GetEnvironmentVariable($envKey, "User") }
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = [Environment]::GetEnvironmentVariable($envKey, "Process") }
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = Get-TomlTopString $block "api_key" }
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = Get-CodexAuthApiKey }
    $wire = Get-TomlTopString $block "wire_api"
    if ([string]::IsNullOrWhiteSpace($wire)) { $wire = "responses" }
    [pscustomobject]@{
        app_type = "codex"
        id = $id
        display_name = $id
        base_url = Get-TomlTopString $block "base_url"
        model = Get-TomlTopString $preamble "model"
        wire_api = $wire
        env_key = $envKey
        requires_openai_auth = Get-TomlTopBoolean $block "requires_openai_auth" $true
        api_key = $apiKey
    }
}

function Write-CodexProvider {
    # $Model: the model to write; empty keeps whatever config.toml already has.
    param($Profile, [string]$Model = "")
    Ensure-Dir (Get-CodexHomePath)
    $path = Get-CodexConfigPath
    $text = if (Test-Path -LiteralPath $path) { Read-TextUtf8 $path } else { "" }
    $runtimeId = Get-CodexRuntimeProviderId

    $text = Set-TomlTopString $text "model_provider" $runtimeId
    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        $text = Set-TomlTopString $text "model" $Model
    }

    $newBlock = Build-CodexProviderBlock $Profile
    $text = Set-CodexConfigFrontOrder -Text $text -ProviderBlock $newBlock
    Write-TextUtf8NoBom $path $text
    $path
}

function Set-CodexProviderApiKey {
    param($Profile)
    $apiKey = [string]$Profile.api_key
    if ([string]::IsNullOrWhiteSpace($apiKey)) { throw "目标 Codex 配置没有保存 API Key。" }
    $envKey = Get-CodexEnvKey
    $changed = [Environment]::GetEnvironmentVariable($envKey, "User") -ne $apiKey
    if ($changed) { Set-UserEnvVarNoBroadcast -Name $envKey -Value $apiKey }
    [Environment]::SetEnvironmentVariable($envKey, $apiKey, "Process")
    Set-Item -Path "Env:$envKey" -Value $apiKey
    if ($changed) { Notify-EnvironmentChanged }
    $envKey
}

function Read-ClaudeCurrent {
    $path = Get-ClaudeSettingsPath
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { $settings = Read-TextUtf8 $path | ConvertFrom-Json } catch { return $null }
    if ($null -eq $settings.env) { return $null }
    $base = [string](Get-NoteProperty $settings.env "ANTHROPIC_BASE_URL" "")
    $key = [string](Get-NoteProperty $settings.env "ANTHROPIC_AUTH_TOKEN" "")
    if ([string]::IsNullOrWhiteSpace($base) -and [string]::IsNullOrWhiteSpace($key)) { return $null }
    [pscustomobject]@{
        app_type = "claudecode"
        id = "claudecode"
        display_name = "Claude Code"
        base_url = $base
        model = ""
        wire_api = "responses"
        api_key = $key
    }
}

function Get-ClaudeModelEnvNames {
    # Clear mappings from the previous provider before installing this key's catalog.
    @("ANTHROPIC_MODEL", "ANTHROPIC_DEFAULT_MODEL", "ANTHROPIC_SMALL_FAST_MODEL",
      "ANTHROPIC_CUSTOM_MODEL_OPTION", "ANTHROPIC_CUSTOM_MODEL_OPTION_NAME", "ANTHROPIC_CUSTOM_MODEL_OPTION_DESCRIPTION")
    foreach ($family in @("OPUS", "FABLE", "SONNET", "HAIKU")) {
        "ANTHROPIC_DEFAULT_${family}_MODEL"
        "ANTHROPIC_DEFAULT_${family}_MODEL_NAME"
        "ANTHROPIC_DEFAULT_${family}_MODEL_DESCRIPTION"
    }
}

function Clear-ClaudeUserEnvOverrides {
    $names = @(
        "ANTHROPIC_BASE_URL",
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_AUTH_TOKEN",
        "CLAUDE_CODE_MAX_OUTPUT_TOKENS",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"
    ) + @(Get-ClaudeModelEnvNames)
    $present = @($names | Where-Object { $null -ne [Environment]::GetEnvironmentVariable($_, "User") })
    foreach ($name in $names) { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
    if ($present.Count -eq 0) { return }
    foreach ($name in $present) { Set-UserEnvVarNoBroadcast -Name $name -Value $null }
    Notify-EnvironmentChanged
}

function Write-ClaudeProvider {
    param($Profile, $ModelMap)
    $apiKey = [string]$Profile.api_key
    if ([string]::IsNullOrWhiteSpace($apiKey)) { throw "目标 Claude Code 配置没有保存 API Key。" }
    if ($null -eq $ModelMap -or $ModelMap.Count -eq 0) { throw "没有可用的 Claude 模型映射，未改动当前配置。" }
    Ensure-Dir (Get-ClaudeHomePath)

    $path = Get-ClaudeSettingsPath
    $settings = if (Test-Path -LiteralPath $path) {
        Read-TextUtf8 $path | ConvertFrom-Json
    } else {
        [pscustomobject]@{}
    }
    if ($null -eq $settings.env) { Set-NoteProperty $settings "env" ([pscustomobject]@{}) }
    Set-NoteProperty $settings.env "ANTHROPIC_BASE_URL" ([string]$Profile.base_url)
    Set-NoteProperty $settings.env "ANTHROPIC_AUTH_TOKEN" $apiKey
    Remove-NoteProperty $settings.env "ANTHROPIC_API_KEY"
    $previousModel = [string](Get-NoteProperty $settings "model" "")
    foreach ($name in @(Get-ClaudeModelEnvNames)) { Remove-NoteProperty $settings.env $name }
    foreach ($family in $ModelMap.Keys) {
        Set-NoteProperty $settings.env ("ANTHROPIC_DEFAULT_{0}_MODEL" -f $family.ToUpperInvariant()) $ModelMap[$family]
    }
    $preferredFamily = Get-ClaudeModelFamily $previousModel
    if (-not $preferredFamily -or -not $ModelMap.Contains($preferredFamily)) {
        $preferredFamily = @("opus", "fable", "sonnet", "haiku" | Where-Object { $ModelMap.Contains($_) })[0]
    }
    # Save the stable alias, not a provider-specific model ID (or an effort/fast suffix).
    Set-NoteProperty $settings "model" $preferredFamily
    Write-TextUtf8NoBom $path (($settings | ConvertTo-Json -Depth 60) + [Environment]::NewLine)

    # .claude.json is Claude Code's own state file: only touch it when onboarding isn't marked yet,
    # and never overwrite it when it fails to parse.
    $claudeJsonPath = Join-Path (Split-Path -Parent (Get-ClaudeHomePath)) ".claude.json"
    $claudeJson = $null
    if (Test-Path -LiteralPath $claudeJsonPath) {
        try { $claudeJson = Read-TextUtf8 $claudeJsonPath | ConvertFrom-Json } catch { $claudeJson = $null }
    } else {
        $claudeJson = [pscustomobject]@{}
    }
    if ($null -ne $claudeJson -and -not (Get-BoolProperty $claudeJson "hasCompletedOnboarding" $false)) {
        Set-NoteProperty $claudeJson "hasCompletedOnboarding" $true
        Write-TextUtf8NoBom $claudeJsonPath (($claudeJson | ConvertTo-Json -Depth 60) + [Environment]::NewLine)
    }

    Clear-ClaudeUserEnvOverrides
    $path
}

function Use-Profile {
    # Applies a key to its tool. For Codex with no pinned model, the relay is probed first so the
    # newest model is written (falls back to the last known latest if the probe fails).
    param($Profile)
    Normalize-Profile $Profile | Out-Null
    $appType = Normalize-AppType $Profile.app_type
    $note = ""
    if ($appType -eq "codex") {
        if ([string]::IsNullOrWhiteSpace([string]$Profile.model)) {
            try {
                $probe = Invoke-ProviderProbe -AppType $appType -BaseUrl $Profile.base_url -ApiKey $Profile.api_key -TimeoutSec 8
                $saved = Save-ProbeResult $Profile.profile_key $probe
                if ($saved) { $Profile.last_test = $saved.last_test }
                if (-not $probe.ok) { $note = "测试未通过（$($probe.error)），沿用上次记录的模型。" }
            } catch { $note = "测试失败（$($_.Exception.Message)），沿用上次记录的模型。" }
        }
        $model = Get-EffectiveModel $Profile
        Set-CodexProviderApiKey $Profile | Out-Null
        $target = Write-CodexProvider $Profile $model
    } else {
        $knownModels = @()
        if ($Profile.last_test -and $Profile.last_test.ok) { $knownModels = @($Profile.last_test.models) }
        $probe = Invoke-ProviderProbe -AppType $appType -BaseUrl $Profile.base_url -ApiKey $Profile.api_key -TimeoutSec 15
        if ($probe.ok) {
            $knownModels = @($probe.models)
            $saved = Save-ProbeResult $Profile.profile_key $probe
            if ($saved) { $Profile.last_test = $saved.last_test }
        } else {
            $note = "模型列表获取失败（$($probe.error)），使用此 Key 上次成功测试的模型。"
        }
        $modelMap = Get-ClaudeModelMap $knownModels
        if ($modelMap.Count -eq 0) { throw "无法获取此 Key 可用的 Claude 模型，未切换供应商。请先测试该 Key。" }
        $target = Write-ClaudeProvider $Profile $modelMap
        $model = (Read-ClaudeCurrentModelAlias)
    }
    [pscustomobject]@{
        AppType = $appType
        TargetPath = $target
        ProfileKey = $Profile.profile_key
        Model = $model
        Note = $note
    }
}

function Ensure-SeededStore {
    # If the live Codex / Claude Code config uses a base_url + key that no saved key has, import it, so the
    # current setup always shows as active. It joins the relay with the same address, or becomes a new relay.
    $profiles = Read-AllProfiles
    $changed = $false
    foreach ($current in @((Read-CodexCurrent), (Read-ClaudeCurrent))) {
        if ($null -eq $current) { continue }
        if ([string]::IsNullOrWhiteSpace([string]$current.base_url)) { continue }
        if ([string]::IsNullOrWhiteSpace([string]$current.api_key)) { continue }
        if (-not [string]::IsNullOrWhiteSpace((Get-ActiveProfileKey $profiles $current.app_type))) { continue }
        $sameUrl = @($profiles | Where-Object { $_.app_type -eq $current.app_type -and (Test-SameUrl $_.base_url $current.base_url) })
        if ($sameUrl.Count -gt 0) {
            $relay = $sameUrl[0].relay
        } else {
            $names = @($profiles | Where-Object { $_.app_type -eq $current.app_type } | ForEach-Object { $_.relay })
            $relay = Get-UniqueName $names (Get-RelayNameFromUrl $current.base_url)
        }
        $groups = @(Get-RelayProfiles $profiles $current.app_type $relay | ForEach-Object { $_.group })
        Add-KeyProfile -AppType $current.app_type -Relay $relay -BaseUrl $(if ($sameUrl.Count -gt 0) { $sameUrl[0].base_url } else { $current.base_url }) `
            -Group (Get-UniqueName $groups "导入") -ApiKey $current.api_key | Out-Null
        $profiles = Read-AllProfiles
        $changed = $true
    }
    $profiles
}

function Get-ActiveProfileKey {
    param($Profiles, [string]$AppType)
    $appNorm = Normalize-AppType $AppType
    $current = if ($appNorm -eq "codex") { Read-CodexCurrent } else { Read-ClaudeCurrent }
    if ($null -eq $current) { return "" }
    foreach ($p in @($Profiles)) {
        if ((Normalize-AppType $p.app_type) -ne $appNorm) { continue }
        if (-not (Test-SameUrl $p.base_url $current.base_url)) { continue }
        if (-not [string]::IsNullOrWhiteSpace([string]$current.api_key) -and [string]$p.api_key -ne [string]$current.api_key) { continue }
        return $p.profile_key
    }
    ""
}


function Get-ModelVersionKey {
    # Sortable key for "newest first": integer major/minor/patch (so 6.10 > 6.2), then a tier rank
    # (newer families like sol/astra outrank plain names), then date suffixes.
    param([string]$Id)
    $s = ([string]$Id).ToLowerInvariant() -replace '\[\d+[km]\]', ''
    $nums = @([regex]::Matches($s, '\d+(?:\.\d+)?') | ForEach-Object { $_.Value })
    $major = 0; $minor = 0; $patch = 0; $date = 0L
    $hasMajor = $false; $hasMinor = $false; $hasPatch = $false
    foreach ($n in $nums) {
        if ($n.Length -ge 8 -and $n -notmatch '\.') { $date = [long]$n; continue }   # 20251001
        if ($n -match '^(\d+)\.(\d+)$') {
            if (-not $hasMajor) {
                $major = [int]$Matches[1]; $minor = [int]$Matches[2]
                $hasMajor = $true; $hasMinor = $true
            } elseif (-not $hasPatch) {
                $patch = [int]$Matches[1]; $hasPatch = $true
            }
            continue
        }
        $val = [int]$n
        if (-not $hasMajor) { $major = $val; $hasMajor = $true }
        elseif (-not $hasMinor) { $minor = $val; $hasMinor = $true }
        elseif (-not $hasPatch) { $patch = $val; $hasPatch = $true }
    }
    # Claude ids like "opus-4-5" write the minor version with a dash.
    $tier = switch -Regex ($s) {
        'astra|opus|fable' { 4; break }
        'sol' { 3; break }
        'terra|sonnet' { 2; break }
        'luna|haiku|mini|nano' { 1; break }
        default { 2 }
    }
    "{0:0000}|{1:0000}|{2:0000}|{3}|{4:00000000}" -f $major, $minor, $patch, $tier, $date
}

function Test-ChatModelId {
    # Drops ids that Codex / Claude Code can't use as the main chat model.
    param([string]$AppType, [string]$Id)
    $s = ([string]$Id).ToLowerInvariant()
    if ($s -match 'image|embedding|whisper|tts|audio|realtime|moderation|transcribe|dall-e|compact|auto-review|-thinking$') { return $false }
    if ((Normalize-AppType $AppType) -eq "codex") { return $s -match '^(gpt|o\d|codex)' }
    $s -match '^claude'
}

function Get-LatestModel {
    # The newest usable chat model in a relay's list: highest version, then highest tier at that version
    # (matches the order of the official Codex catalog: gpt-6.1-sol > gpt-6-astra > gpt-6-sol > gpt-6-luna).
    param([string]$AppType, [string[]]$Models)
    $candidates = @($Models | Where-Object { Test-ChatModelId $AppType $_ })
    if ($candidates.Count -eq 0) { return "" }
    @($candidates | Sort-Object `
        @{ Expression = { Get-ModelVersionKey $_ }; Descending = $true },
        @{ Expression = { $_.Length }; Descending = $false })[0]
}

function Get-ClaudeModelFamily {
    param([string]$Id)
    if ($Id -match '^(opus|fable|sonnet|haiku)(?:\[1m\])?$') { return $Matches[1].ToLowerInvariant() }
    if ($Id -match '(?i)(?:^|[/.:])claude-(opus|fable|sonnet|haiku)(?:-|$)') { return $Matches[1].ToLowerInvariant() }
    # Older Anthropic model IDs put the version before the family.
    if ($Id -match '(?i)(?:^|[/.:])claude-\d+(?:[.-]\d+)?-(opus|fable|sonnet|haiku)(?:-|$)') { return $Matches[1].ToLowerInvariant() }
    ""
}

function Get-ClaudeModelMap {
    # Resolve each family independently. Never manufacture an ID absent from the provider's list.
    param([string[]]$Models)
    $map = [ordered]@{}
    foreach ($family in @("opus", "fable", "sonnet", "haiku")) {
        $candidates = @($Models | Where-Object {
            (Get-ClaudeModelFamily $_) -eq $family -and
            $_ -notmatch '(?i)image|embedding|audio|realtime|moderation|compact|auto-review|thinking'
        })
        $selected = @($candidates | Sort-Object `
            @{ Expression = {
                $version = [regex]::Match($_, '(?i)claude-(?:opus|fable|sonnet|haiku)-(\d+)(?:[.-](\d{1,3})(?=-|@|:|\[|$))?')
                if (-not $version.Success) { $version = [regex]::Match($_, '(?i)claude-(\d+)(?:[.-](\d{1,3}))?-(?:opus|fable|sonnet|haiku)') }
                "{0:0000}|{1:0000}" -f [int]$version.Groups[1].Value, $(if ($version.Groups[2].Success) { [int]$version.Groups[2].Value } else { 0 })
            }; Descending = $true },
            @{ Expression = { $_.Length }; Descending = $false },
            @{ Expression = { $_ }; Descending = $true } | Select-Object -First 1)
        if ($selected.Count) { $map[$family] = [string]$selected[0] }
    }
    return ,$map
}

function Read-ClaudeCurrentModelAlias {
    $settings = Read-TextUtf8 (Get-ClaudeSettingsPath) | ConvertFrom-Json
    [string](Get-NoteProperty $settings "model" "")
}

function Get-EffectiveModel {
    # What will actually be written for Codex: the pinned model, or the latest one from the last test.
    param($Profile)
    if ($Profile.app_type -ne "codex") { return "" }
    if (-not [string]::IsNullOrWhiteSpace([string]$Profile.model)) { return [string]$Profile.model }
    if ($Profile.last_test -and $Profile.last_test.latest) { return [string]$Profile.last_test.latest }
    ""
}


# ============================================================================
# Connectivity probe
# ============================================================================

function Get-ProbeRequest {
    param([string]$AppType, [string]$BaseUrl, [string]$ApiKey)
    $base = ([string]$BaseUrl).Trim().TrimEnd("/")
    if ((Normalize-AppType $AppType) -eq "codex") {
        return @{ Url = "$base/models"; Headers = @{ Authorization = "Bearer $ApiKey" } }
    }
    $url = if ($base -match "/v1$") { "$base/models" } else { "$base/v1/models" }
    @{ Url = $url; Headers = @{ "x-api-key" = $ApiKey; Authorization = "Bearer $ApiKey"; "anthropic-version" = "2023-06-01" } }
}

function Get-BillingEndpoints {
    param([string]$BaseUrl)
    $base = ([string]$BaseUrl).Trim().TrimEnd("/")
    $apiRoot = if ($base -match "(?i)/v1$") { $base } else { "$base/v1" }
    $now = [DateTime]::UtcNow
    $start = $now.AddDays(-99).ToString("yyyy-MM-dd")
    $end = $now.AddDays(1).ToString("yyyy-MM-dd")
    @{
        SubUrl = "$apiRoot/dashboard/billing/subscription"
        UsageUrl = "$apiRoot/dashboard/billing/usage?start_date=$start&end_date=$end"
    }
}

function ConvertFrom-BillingQuota {
    # Parses OpenAI / OneAPI / NewAPI token billing endpoints if supported by the relay; returns "" otherwise.
    param([int]$SubCode, [string]$SubBody, [int]$UsageCode, [string]$UsageBody)
    if ($SubCode -lt 200 -or $SubCode -ge 300 -or [string]::IsNullOrWhiteSpace($SubBody)) { return "" }
    $sub = $null
    try { $sub = $SubBody | ConvertFrom-Json } catch { return "" }
    if ($null -eq $sub) { return "" }
    $rawLimit = Get-NoteProperty $sub "hard_limit_usd" $null
    if ($null -eq $rawLimit) { $rawLimit = Get-NoteProperty $sub "system_hard_limit_usd" $null }
    if ($null -eq $rawLimit) { return "" }
    $limit = 0.0
    if (-not [double]::TryParse([string]$rawLimit, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$limit)) { return "" }
    if ($limit -le 0) { return "" }

    $hasUsage = $false
    $usedUsd = 0.0
    if ($UsageCode -ge 200 -and $UsageCode -lt 300 -and -not [string]::IsNullOrWhiteSpace($UsageBody)) {
        try {
            $u = $UsageBody | ConvertFrom-Json
            $rawTotal = Get-NoteProperty $u "total_usage" $null
            $cents = 0.0
            if ($null -ne $rawTotal -and [double]::TryParse([string]$rawTotal, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$cents)) {
                $usedUsd = [Math]::Max(0.0, $cents / 100.0)
                $hasUsage = $true
            }
        } catch {}
    }

    if ($limit -ge 99999999) {
        if ($hasUsage -and $usedUsd -gt 0.005) {
            return [string]::Format([Globalization.CultureInfo]::InvariantCulture, "无限 (已用 `${0:F2})", $usedUsd)
        }
        return "无限额度"
    }
    if ($hasUsage) {
        $rem = $limit - $usedUsd
        return [string]::Format([Globalization.CultureInfo]::InvariantCulture, "余 `${0:F2}", $rem)
    }
    [string]::Format([Globalization.CultureInfo]::InvariantCulture, "总额 `${0:F2}", $limit)
}

function ConvertTo-ProbeResult {
    # Classifies an HTTP outcome. "key" = the address answers but rejects the key; "url" = can't reach
    # the address or it isn't an API (DNS/TLS/timeout/404/HTML); "server" = relay-side error.
    param([string]$AppType, [string]$Url, [int]$Ms, [int]$Code, [string]$Body, [string]$TransportError, [string]$Quota = "")
    $result = [ordered]@{ ok = $false; status = ""; error = ""; code = $Code; ms = $Ms; url = $Url; models = @(); latest = ""; quota = "" }
    if ($TransportError) {
        $result.status = "url"; $result.error = "无法连接: $TransportError"
    } elseif ($Code -eq 401 -or $Code -eq 403) {
        $result.status = "key"; $result.error = "Key 无效或已失效 (HTTP $Code)"
    } elseif ($Code -eq 402 -or $Code -eq 429) {
        $result.status = "quota"; $result.error = "额度不足或被限流 (HTTP $Code)"
    } elseif ($Code -eq 404 -or $Code -eq 405) {
        $result.status = "url"; $result.error = "地址不对，接口不存在 (HTTP $Code)"
    } elseif ($Code -ge 500) {
        $result.status = "server"; $result.error = "中转站服务端错误 (HTTP $Code)"
    } elseif ($Code -ge 200 -and $Code -lt 300) {
        $json = $null
        try { $json = $Body | ConvertFrom-Json } catch {}
        $hasData = $null -ne $json -and $json.PSObject.Properties.Name -contains "data" -and $null -ne $json.data
        $hasModels = $null -ne $json -and $json.PSObject.Properties.Name -contains "models" -and $null -ne $json.models
        if (-not $hasData -and -not $hasModels) {
            $result.status = "url"; $result.error = "返回的不是 API 数据，地址可能已被更换"
        } else {
            $items = if ($hasData) { @($json.data) } else { @($json.models) }
            $ids = @($items | ForEach-Object { if ($_.id) { [string]$_.id } elseif ($_.slug) { [string]$_.slug } } | Where-Object { $_ } | Sort-Object -Unique)
            $result.ok = $true; $result.status = "ok"; $result.models = $ids
            $result.latest = Get-LatestModel $AppType $ids
            $result.quota = [string]$Quota
            if ($ids.Count -eq 0) { $result.status = "empty"; $result.error = "可以连接，但这个 Key 没有任何可用模型" ; $result.ok = $false; $result.quota = "" }
        }
    } else {
        $result.status = "url"; $result.error = "意外的响应 (HTTP $Code)"
    }
    [pscustomobject]$result
}

function Invoke-ProbeBatch {
    # Phase 1: probe GET /models in parallel for all items (never wastes extra requests on dead/slow relays).
    # Phase 2: only for keys where /models succeeded, query OneAPI/NewAPI billing endpoints concurrently (capped at 2.5s).
    param([object[]]$Items, [int]$TimeoutSec = 15)
    Add-Type -AssemblyName System.Net.Http
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $true
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    $batchWatch = [Diagnostics.Stopwatch]::StartNew()
    $ctsList = [System.Collections.Generic.List[System.Threading.CancellationTokenSource]]::new()
    $reqList = [System.Collections.Generic.List[System.Net.Http.HttpRequestMessage]]::new()
    try {
        $pending = for ($idx = 0; $idx -lt @($Items).Count; $idx++) {
            $it = $Items[$idx]
            $req = Get-ProbeRequest $it.AppType $it.BaseUrl $it.ApiKey
            $msg = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $req.Url)
            $reqList.Add($msg)
            foreach ($h in $req.Headers.GetEnumerator()) { [void]$msg.Headers.TryAddWithoutValidation($h.Key, $h.Value) }
            [pscustomobject]@{
                Index = $idx
                Item = $it
                Url = $req.Url
                Watch = [Diagnostics.Stopwatch]::StartNew()
                Task = $client.SendAsync($msg)
            }
        }
        $results = foreach ($x in @($pending)) {
            $code = 0; $body = ""; $transport = ""; $ms = 0
            $resp = $null
            try {
                $resp = $x.Task.GetAwaiter().GetResult()
                $code = [int]$resp.StatusCode
                $bytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                $ms = $x.Watch.ElapsedMilliseconds
                $body = [Text.Encoding]::UTF8.GetString($bytes)
            } catch {
                $ms = $x.Watch.ElapsedMilliseconds
                $e = $_.Exception.GetBaseException()
                $timedOut = $e -is [TimeoutException] -or $e -is [OperationCanceledException] -or $x.Watch.Elapsed.TotalSeconds -ge ($TimeoutSec - 0.5)
                $transport = if ($timedOut) { "超时 (${TimeoutSec}s)" } else { $e.Message }
            } finally {
                if ($null -ne $resp) { $resp.Dispose() }
            }
            ConvertTo-ProbeResult -AppType $x.Item.AppType -Url $x.Url -Ms $ms -Code $code -Body $body -TransportError $transport
        }
        $results = @($results)

        $remainBudgetMs = ($TimeoutSec * 1000) - [int]$batchWatch.ElapsedMilliseconds
        $billingTimeoutMs = [Math]::Min(2500, $remainBudgetMs)
        $billingPending = if ($billingTimeoutMs -ge 250) {
            for ($idx = 0; $idx -lt $results.Count; $idx++) {
                if (-not $results[$idx].ok) { continue }
                $it = $Items[$idx]
                $billing = Get-BillingEndpoints $it.BaseUrl
                $bCts = New-Object System.Threading.CancellationTokenSource($billingTimeoutMs)
                $ctsList.Add($bCts)
                $subMsg = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $billing.SubUrl)
                $reqList.Add($subMsg)
                [void]$subMsg.Headers.TryAddWithoutValidation("Authorization", "Bearer $($it.ApiKey)")
                $usageMsg = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $billing.UsageUrl)
                $reqList.Add($usageMsg)
                [void]$usageMsg.Headers.TryAddWithoutValidation("Authorization", "Bearer $($it.ApiKey)")
                [pscustomobject]@{
                    Index = $idx
                    Cts = $bCts
                    SubTask = $client.SendAsync($subMsg, $bCts.Token)
                    UsageTask = $client.SendAsync($usageMsg, $bCts.Token)
                }
            }
        } else { @() }
        foreach ($b in @($billingPending)) {
            $subCode = 0; $subBody = ""; $usageCode = 0; $usageBody = ""
            $sResp = $null; $uResp = $null
            try {
                $sResp = $b.SubTask.GetAwaiter().GetResult()
                $subCode = [int]$sResp.StatusCode
                if ($subCode -ge 200 -and $subCode -lt 300) {
                    $subBody = [Text.Encoding]::UTF8.GetString($sResp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult())
                }
            } catch {} finally {
                if ($null -ne $sResp) { $sResp.Dispose() }
            }
            if ($subCode -ge 200 -and $subCode -lt 300 -and -not [string]::IsNullOrWhiteSpace($subBody)) {
                try {
                    $uResp = $b.UsageTask.GetAwaiter().GetResult()
                    $usageCode = [int]$uResp.StatusCode
                    if ($usageCode -ge 200 -and $usageCode -lt 300) {
                        $usageBody = [Text.Encoding]::UTF8.GetString($uResp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult())
                    }
                } catch {} finally {
                    if ($null -ne $uResp) { $uResp.Dispose() }
                }
                $results[$b.Index].quota = ConvertFrom-BillingQuota -SubCode $subCode -SubBody $subBody -UsageCode $usageCode -UsageBody $usageBody
            } else {
                try { $b.Cts.Cancel() } catch {}
                $uUnused = $null
                try { $uUnused = $b.UsageTask.GetAwaiter().GetResult() } catch {}
                finally { if ($null -ne $uUnused) { $uUnused.Dispose() } }
            }
        }
        return $results
    } finally {
        foreach ($r in $reqList) { try { $r.Dispose() } catch {} }
        foreach ($c in $ctsList) { try { $c.Dispose() } catch {} }
        $client.Dispose()
    }
}

function Invoke-ProviderProbe {
    # GET <base>/models (Codex, OpenAI-style) or <base>/v1/models (Claude Code, Anthropic-style).
    # Sends the key only to the profile's own base_url.
    param([string]$AppType, [string]$BaseUrl, [string]$ApiKey, [int]$TimeoutSec = 15)
    if ([string]::IsNullOrWhiteSpace($BaseUrl)) { throw "Base URL 不能为空。" }
    if ([string]::IsNullOrWhiteSpace($ApiKey)) { throw "没有 API Key，无法测试。" }
    @(Invoke-ProbeBatch -Items @(@{ AppType = $AppType; BaseUrl = $BaseUrl; ApiKey = $ApiKey }) -TimeoutSec $TimeoutSec)[0]
}

function Format-ProbeStatus {
    # Short text for the tree / list.
    param($Test)
    if ($null -eq $Test) { return "未测试" }
    $at = ConvertTo-IsoString $Test.at
    $when = if ($at) { try { ([datetime]$at).ToString("MM-dd HH:mm") } catch { "" } } else { "" }
    $quota = [string](Get-NoteProperty $Test "quota" "")
    $quotaTail = if ($quota) { " · $quota" } else { "" }
    $head = switch ([string]$Test.status) {
        "ok" { "✔ 正常 $($Test.ms)ms$quotaTail" }
        "key" { "✘ Key 失效" }
        "url" { "✘ 地址不可达" }
        "quota" { "⚠ 额度/限流" }
        "server" { "⚠ 服务端错误" }
        "empty" { "⚠ 无可用模型" }
        default { "✘ 失败" }
    }
    if ($when) { "$head ($when)" } else { $head }
}

function Format-ProbeReport {
    param($Probe, $Profile = $null)
    $name = if ($Profile) { "$(Get-AppDisplayName $Profile.app_type) / $($Profile.relay) / $($Profile.group)`r`n" } else { "" }
    if (-not $Probe.ok) { return "$name$(Format-ProbeStatus $Probe)`r`n$($Probe.error)`r`n$($Probe.url)" }
    $lines = @("${name}连接正常 ($($Probe.ms) ms)，可用模型 $(@($Probe.models).Count) 个。")
    if ($Probe.latest) { $lines += "最新模型: $($Probe.latest)" }
    $quota = [string](Get-NoteProperty $Probe "quota" "")
    if ($quota) { $lines += "额度信息: $quota" }
    if ($Profile -and $Profile.app_type -eq "codex" -and $Profile.model -and @($Probe.models) -notcontains $Profile.model) {
        $lines += "注意: 固定的模型 $($Profile.model) 不在中转站列表里。"
    }
    $lines -join "`r`n"
}

function Save-ProbeResult {
    # Stores the result on the profile (re-read from disk so concurrent edits aren't lost).
    param([string]$ProfileKey, $Probe)
    $p = Find-ProfileByKey (Read-AllProfiles) $ProfileKey
    if ($null -eq $p) { return $null }
    $p.last_test = [pscustomobject]@{
        at = (Get-Date).ToString("s"); ok = [bool]$Probe.ok; status = [string]$Probe.status; error = [string]$Probe.error
        code = [int]$Probe.code; ms = [int]$Probe.ms; latest = [string]$Probe.latest
        quota = [string](Get-NoteProperty $Probe "quota" ""); models = @($Probe.models)
    }
    Save-Profile $p -KeepTimestamp | Out-Null
    $p
}

function Test-Profiles {
    # Probes several keys in parallel (HttpClient, one request per key) and saves every result.
    # Returns one row per key: Profile + Probe.
    param([string[]]$ProfileKeys, [int]$TimeoutSec = 15)
    $all = Read-AllProfiles
    $targets = @($ProfileKeys | ForEach-Object { Find-ProfileByKey $all $_ } | Where-Object { $_ })
    if ($targets.Count -eq 0) { return @() }
    $items = @($targets | ForEach-Object { @{ AppType = $_.app_type; BaseUrl = $_.base_url; ApiKey = $_.api_key } })
    $probes = @(Invoke-ProbeBatch -Items $items -TimeoutSec $TimeoutSec)
    $rows = for ($i = 0; $i -lt $targets.Count; $i++) {
        $saved = Save-ProbeResult $targets[$i].profile_key $probes[$i]
        [pscustomobject]@{ Profile = $(if ($saved) { $saved } else { $targets[$i] }); Probe = $probes[$i] }
    }
    @($rows)
}

function Format-TestSummary {
    param($Rows)
    $ok = @($Rows | Where-Object { $_.Probe.ok }).Count
    $lines = @("共测试 $(@($Rows).Count) 个 Key：正常 $ok 个，异常 $(@($Rows).Count - $ok) 个。", "")
    foreach ($r in @($Rows | Sort-Object { $_.Probe.ok }, { $_.Profile.app_type }, { $_.Profile.relay }, { $_.Profile.group })) {
        $p = $r.Profile; $t = $r.Probe
        $q = [string](Get-NoteProperty $t "quota" "")
        $qPart = if ($q) { " · $q" } else { "" }
        $tail = if ($t.ok) { "最新模型 $($t.latest)$qPart" } else { $t.error }
        $lines += "{0} {1} / {2} / {3}: {4}" -f $(if ($t.ok) { "✔" } else { "✘" }), (Get-AppDisplayName $p.app_type), $p.relay, $p.group, $tail
    }
    $lines -join "`r`n"
}


# ============================================================================
# Self check
# ============================================================================

function Invoke-ApiSwitchSelfCheck {
    param($Profile)
    Normalize-Profile $Profile | Out-Null
    $appType = Normalize-AppType $Profile.app_type
    $issues = @()
    $lines = @()

    if ($appType -eq "codex") {
        $current = Read-CodexCurrent
        if ($null -eq $current) {
            $issues += "未读取到 Codex config.toml"
        } else {
            $envKey = if ([string]::IsNullOrWhiteSpace([string]$current.env_key)) { Get-CodexEnvKey } else { [string]$current.env_key }
            $userValue = [Environment]::GetEnvironmentVariable($envKey, "User")
            $procValue = [Environment]::GetEnvironmentVariable($envKey, "Process")
            if ([string]$current.id -ne (Get-CodexRuntimeProviderId)) { $issues += "model_provider=$($current.id)" }
            if (([string]$current.base_url).TrimEnd("/") -ne ([string]$Profile.base_url).TrimEnd("/")) { $issues += "base_url=$($current.base_url)" }
            if (([string]$current.wire_api).Trim() -ne ([string]$Profile.wire_api).Trim()) { $issues += "wire_api=$($current.wire_api)" }
            if ($envKey -ne (Get-CodexEnvKey)) { $issues += "env_key=$envKey" }
            if ([string]$current.api_key -ne [string]$Profile.api_key) { $issues += "provider token 不是当前 API Key" }
            if ([string]::IsNullOrWhiteSpace($userValue)) { $issues += "用户环境变量 RELAY_API_KEY 缺失" }
            if (-not [string]::IsNullOrWhiteSpace($userValue) -and [string]$userValue -ne [string]$Profile.api_key) { $issues += "用户环境变量不是当前 API Key" }
            if (-not [string]::IsNullOrWhiteSpace($procValue) -and [string]$procValue -ne [string]$userValue) { $issues += "当前进程环境与用户环境不一致" }
            $cfgText = if (Test-Path -LiteralPath (Get-CodexConfigPath)) { Read-TextUtf8 (Get-CodexConfigPath) } else { "" }
            # Only the provider block matters here; ANTHROPIC_* under [shell_environment_policy.set] is intentional.
            if ((Get-TomlProviderBlock $cfgText (Get-CodexRuntimeProviderId)) -match "ANTHROPIC_") { $issues += "Codex provider 配置中出现 ANTHROPIC_ 字段" }
            try {
                $cfgTime = (Get-Item -LiteralPath (Get-CodexConfigPath)).LastWriteTime
                $runtimeProcesses = @(Get-CimInstance Win32_Process -Filter "Name='Codex.exe' OR Name='ChatGPT.exe' OR Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
                    [int]$_.ProcessId -ne [int]$PID -and (
                        (Test-CodexDesktopProcess $_) -or
                        ($_.Name -ieq "codex.exe" -and [string]$_.CommandLine -match "(?i)\bapp-server\b") -or
                        ($_.Name -ieq "node.exe" -and [string]$_.CommandLine -match "(?i)\\node_modules\\happy\\dist\\index\.mjs\s+(codex|daemon)\b")
                    )
                })
                $staleRuntime = @($runtimeProcesses | Where-Object {
                    $started = $_.CreationDate
                    if ($started -isnot [datetime]) {
                        try { $started = [Management.ManagementDateTimeConverter]::ToDateTime([string]$_.CreationDate) } catch { $started = $null }
                    }
                    $null -ne $started -and $started -lt $cfgTime.AddSeconds(-2)
                })
                if ($staleRuntime.Count -gt 0) {
                    $issues += "检测到 $($staleRuntime.Count) 个 Codex/Happy 运行进程早于配置写入时间启动，可能仍使用旧环境，请执行重启自检"
                }
                $lines += "运行中 Codex/Happy 进程: $($runtimeProcesses.Count)，早于配置写入: $($staleRuntime.Count)"
            } catch {
                $lines += "运行中 Codex/Happy 进程检查失败: $($_.Exception.Message)"
            }
            $lines += "应用: Codex"
            $lines += "provider: $($current.id)"
            $lines += "base_url: $($current.base_url)"
            $lines += "wire_api: $($current.wire_api)"
            $lines += "env_key: $envKey"
            $lines += "provider token: $(Get-MaskedSecretSummary $current.api_key)"
            $lines += "用户环境变量: $(Get-MaskedSecretSummary $userValue)"
            $lines += "本次检查进程环境: $(Get-MaskedSecretSummary $procValue)"
        }
    } else {
        $current = Read-ClaudeCurrent
        if ($null -eq $current) {
            $issues += "未读取到 Claude Code settings.json"
        } else {
            $settingsPath = Get-ClaudeSettingsPath
            $settings = Read-TextUtf8 $settingsPath | ConvertFrom-Json
            $anthropicApiKey = if ($settings.env) { [string](Get-NoteProperty $settings.env "ANTHROPIC_API_KEY" "") } else { "" }
            $userAnthropic = [Environment]::GetEnvironmentVariable("ANTHROPIC_AUTH_TOKEN", "User")
            $userAnthropicKey = [Environment]::GetEnvironmentVariable("ANTHROPIC_API_KEY", "User")
            $userAnthropicBase = [Environment]::GetEnvironmentVariable("ANTHROPIC_BASE_URL", "User")
            $userAnthropicModel = [Environment]::GetEnvironmentVariable("ANTHROPIC_MODEL", "User")
            if (([string]$current.base_url).TrimEnd("/") -ne ([string]$Profile.base_url).TrimEnd("/")) { $issues += "ANTHROPIC_BASE_URL=$($current.base_url)" }
            if ([string]$current.api_key -ne [string]$Profile.api_key) { $issues += "ANTHROPIC_AUTH_TOKEN 不是当前 API Key" }
            if (-not [string]::IsNullOrWhiteSpace($anthropicApiKey)) { $issues += "settings.json 中仍有 ANTHROPIC_API_KEY" }
            if (-not [string]::IsNullOrWhiteSpace($userAnthropic) -or -not [string]::IsNullOrWhiteSpace($userAnthropicKey) -or -not [string]::IsNullOrWhiteSpace($userAnthropicBase) -or -not [string]::IsNullOrWhiteSpace($userAnthropicModel)) {
                $issues += "用户级 Anthropic 环境变量仍存在"
            }
            $lines += "应用: Claude Code"
            $lines += "base_url: $($current.base_url)"
            $lines += "settings token: $(Get-MaskedSecretSummary $current.api_key)"
            $lines += "用户级 ANTHROPIC_BASE_URL: $(if ($userAnthropicBase) { $userAnthropicBase } else { 'unset' })"
            $lines += "用户级 ANTHROPIC_AUTH_TOKEN: $(Get-MaskedSecretSummary $userAnthropic)"
            $lines += "用户级 ANTHROPIC_API_KEY: $(Get-MaskedSecretSummary $userAnthropicKey)"
            $lines += "用户级 ANTHROPIC_MODEL: $(if ($userAnthropicModel) { $userAnthropicModel } else { 'unset' })"
        }
    }

    $ok = $issues.Count -eq 0
    if ($ok) {
        $lines += "自检结果: 通过"
    } else {
        $lines += "自检结果: 失败"
        $lines += ("问题: " + ($issues -join "；"))
    }
    [pscustomobject]@{
        Ok = $ok
        Report = ($lines -join "`r`n")
    }
}


# ============================================================================
# Restart handling, including Happy remote sessions
# ============================================================================

function Test-CodexDesktopProcess {
    param([object]$Process)
    $path = [string]$Process.ExecutablePath
    $cmd = [string]$Process.CommandLine
    # Newer desktop builds ship the main executable as ChatGPT.exe inside the OpenAI.Codex package.
    return ($Process.Name -match "(?i)^(Codex|ChatGPT)\.exe$" -and (@($path, $cmd) -join "`n") -match "(?i)\\WindowsApps\\OpenAI\.Codex_.*\\app\\(Codex|ChatGPT)\.exe")
}

function Test-HappyProcess {
    param([object]$Process)
    $text = @([string]$Process.ExecutablePath, [string]$Process.CommandLine) -join "`n"
    $text -match "(?i)\\node_modules\\happy\\|happy-mcp|happy\\dist\\index\.mjs|happy\\bin\\happy|\\happy\.(cmd|ps1|mjs)\b"
}

function Test-CodexRelatedProcess {
    param([object]$Process)
    $name = [string]$Process.Name
    $path = [string]$Process.ExecutablePath
    $cmd = [string]$Process.CommandLine
    $text = @($path, $cmd) -join "`n"
    if (Test-CodexDesktopProcess $Process) { return $true }
    if (Test-HappyProcess $Process) { return $true }
    if ($name -ieq "codex.exe" -and $cmd -match "(?i)\bapp-server\b") { return $true }
    if ($name -ieq "codex.exe" -and $text -match "(?i)(\\OpenAI\\Codex\\|@openai[\\/]codex|\\OpenAI\.Codex_.*\\app\\resources\\codex\.exe)") { return $true }
    if ($name -ieq "cmd.exe" -and $cmd -match "(?i)\bcodex\b.*\bapp-server\b") { return $true }
    if ($name -ieq "node.exe" -and $cmd -match "(?i)\\node_modules\\happy\\dist\\index\.mjs\s+(codex|daemon)\b") { return $true }
    if ($name -ieq "node.exe" -and $cmd -match "(?i)happy-mcp|\\node_modules\\happy\\bin\\happy-mcp\.mjs") { return $true }
    if ($name -ieq "node_repl.exe" -and $path -match "(?i)\\OpenAI\\Codex\\") { return $true }
    if ($name -ieq "extension-host.exe" -and $path -match "(?i)\\\.codex\\plugins\\") { return $true }
    if ($name -match "(?i)^(py|python)\.exe$" -and $cmd -match "(?i)(\\\.codex\\bin\\.*(_mcp|mcp)\.py|mcp_vcd\.server|imagegen_mcp\.py|codex_restart_mcp\.py)") { return $true }
    $false
}

function Test-ClaudeRelatedProcess {
    param([object]$Process)
    $name = [string]$Process.Name
    $path = [string]$Process.ExecutablePath
    $cmd = [string]$Process.CommandLine
    $text = @($path, $cmd) -join "`n"
    if (Test-HappyProcess $Process) { return $true }
    if ($name -ieq "claude.exe") { return $true }
    if ($text -match "(?i)@anthropic-ai\\claude-agent-sdk|\\node_modules\\@anthropic-ai\\") { return $true }
    if ($name -ieq "node.exe" -and $cmd -match "(?i)\\node_modules\\happy\\dist\\index\.mjs\s+(claude|daemon)\b") { return $true }
    if ($name -ieq "node.exe" -and $cmd -match "(?i)happy-mcp|\\node_modules\\happy\\bin\\happy-mcp\.mjs") { return $true }
    $false
}

function Get-DescendantProcessIds {
    param([object[]]$Processes, [int[]]$RootIds)
    $allByParent = @{}
    foreach ($p in @($Processes)) {
        $parent = [int]$p.ParentProcessId
        if (-not $allByParent.ContainsKey($parent)) { $allByParent[$parent] = @() }
        $allByParent[$parent] += [int]$p.ProcessId
    }
    $seen = @{}
    $queue = [System.Collections.Generic.Queue[int]]::new()
    foreach ($id in @($RootIds)) {
        if ($id -gt 0 -and -not $seen.ContainsKey($id)) {
            $seen[$id] = $true
            $queue.Enqueue($id)
        }
    }
    while ($queue.Count -gt 0) {
        $id = $queue.Dequeue()
        if (-not $allByParent.ContainsKey($id)) { continue }
        foreach ($child in @($allByParent[$id])) {
            if (-not $seen.ContainsKey($child)) {
                $seen[$child] = $true
                $queue.Enqueue($child)
            }
        }
    }
    @($seen.Keys | ForEach-Object { [int]$_ })
}

function Get-HappyMjsPathFromCommandLine {
    param([string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return "" }
    $patterns = @(
        '(?i)"([^"]*\\node_modules\\happy\\(?:dist\\index|bin\\happy)\.mjs)"',
        '(?i)([A-Z]:\\[^\s"]*\\node_modules\\happy\\(?:dist\\index|bin\\happy)\.mjs)'
    )
    foreach ($pattern in $patterns) {
        $match = [regex]::Match($CommandLine, $pattern)
        if ($match.Success) { return [string]$match.Groups[1].Value }
    }
    ""
}

function Resolve-NodePath {
    param($Info)
    $fromInfo = if ($Info) { [string]$Info.NodePath } else { "" }
    if (-not [string]::IsNullOrWhiteSpace($fromInfo) -and (Test-Path -LiteralPath $fromInfo)) { return $fromInfo }
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd -and -not [string]::IsNullOrWhiteSpace([string]$cmd.Source)) { return [string]$cmd.Source }
    "node"
}

function Get-HappyLaunchCandidates {
    # Ordered ways to start "happy daemon start-sync". The npm-shim lookup (Get-Command, ~0.5s) is only
    # done when -IncludeShims is set, i.e. after the direct node + index.mjs attempts failed.
    param($Info, [switch]$IncludeShims)
    $list = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    $npmDirs = @()
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) { $npmDirs += (Join-Path $env:APPDATA "npm") }
    $shims = @()
    if ($IncludeShims) {
        foreach ($name in @("happy.cmd", "happy.ps1", "happy.exe")) {
            foreach ($cmd in @(Get-Command $name -ErrorAction SilentlyContinue)) {
                if ($cmd.Source) { $shims += [string]$cmd.Source; $npmDirs += (Split-Path -Parent $cmd.Source) }
            }
        }
    }
    $mjs = @()
    if ($Info -and $Info.IndexPath) { $mjs += [string]$Info.IndexPath }
    foreach ($dir in $npmDirs) {
        $mjs += (Join-Path $dir "node_modules\happy\dist\index.mjs")
        $mjs += (Join-Path $dir "node_modules\happy\bin\happy.mjs")
    }
    $node = Resolve-NodePath $Info
    foreach ($path in $mjs) {
        if ($seen.ContainsKey($path.ToLowerInvariant()) -or -not (Test-Path -LiteralPath $path)) { continue }
        $seen[$path.ToLowerInvariant()] = $true
        $list.Add([pscustomobject]@{ Label = "node $path"; File = $node; Args = @("--no-warnings", "--no-deprecation", $path, "daemon", "start-sync") })
    }
    foreach ($shim in $shims) {
        if ($seen.ContainsKey($shim.ToLowerInvariant())) { continue }
        $seen[$shim.ToLowerInvariant()] = $true
        if ([IO.Path]::GetExtension($shim) -ieq ".ps1") {
            $list.Add([pscustomobject]@{ Label = $shim; File = (Get-PwshPath); Args = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $shim, "daemon", "start-sync") })
        } else {
            $list.Add([pscustomobject]@{ Label = $shim; File = $shim; Args = @("daemon", "start-sync") })
        }
    }
    $list.ToArray()
}

function Get-HappyDaemonStartInfo {
    param([object[]]$Processes)
    $daemon = @($Processes | Where-Object {
        $_.Name -ieq "node.exe" -and [string]$_.CommandLine -match "(?i)\\node_modules\\happy\\(dist\\index|bin\\happy)\.mjs\s+daemon\s+start-sync\b"
    } | Sort-Object ProcessId | Select-Object -First 1)[0]
    if ($daemon) {
        $mjsPath = Get-HappyMjsPathFromCommandLine ([string]$daemon.CommandLine)
        return [pscustomobject]@{
            WasRunning = $true
            NodePath = if (-not [string]::IsNullOrWhiteSpace([string]$daemon.ExecutablePath)) { [string]$daemon.ExecutablePath } else { "node" }
            IndexPath = if (-not [string]::IsNullOrWhiteSpace($mjsPath)) { $mjsPath } else { Join-Path $env:APPDATA "npm\node_modules\happy\dist\index.mjs" }
        }
    }
    [pscustomobject]@{
        WasRunning = $false
        NodePath = "node"
        IndexPath = Join-Path $env:APPDATA "npm\node_modules\happy\dist\index.mjs"
    }
}

function Test-HappyDaemonRunning {
    $daemon = @(Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -ieq "node.exe" -and [string]$_.CommandLine -match "(?i)\\node_modules\\happy\\(dist\\index|bin\\happy)\.mjs\s+daemon\s+start-sync\b"
    })
    $daemon.Count -gt 0
}

function Wait-HappyDaemonRunning {
    param([int]$TimeoutSeconds = 30)
    $deadline = (Get-Date).AddSeconds([Math]::Max(1, $TimeoutSeconds))
    do {
        if (Test-HappyDaemonRunning) { return $true }
        Start-Sleep -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    $false
}

function Start-CodexDesktop {
    try {
        # Get-StartApps enumerates every Start menu entry (~3s); Get-AppxPackage by name is much cheaper.
        $pkg = Get-AppxPackage -Name "OpenAI.Codex" -ErrorAction SilentlyContinue | Select-Object -First 1
        $appId = if ($pkg) { "$($pkg.PackageFamilyName)!App" } else { "OpenAI.Codex_2p2nqsd0c76g0!App" }
        Start-Process -FilePath "explorer.exe" -ArgumentList "shell:AppsFolder\$appId" | Out-Null
        return "Codex 桌面版已通过开始菜单入口启动。"
    } catch {
        return "未能自动启动 Codex 桌面版：$($_.Exception.Message)"
    }
}

function Start-HappyDaemon {
    param($Info, [int]$TimeoutSeconds = 30)
    if (Test-HappyDaemonRunning) {
        return "happy daemon 已在线，无需重复启动。"
    }

    $messages = [System.Collections.Generic.List[string]]::new()
    $deadline = (Get-Date).AddSeconds([Math]::Max(8, $TimeoutSeconds))
    $tried = @{}
    # First pass: direct node + index.mjs. Second pass adds npm shims (slower to resolve).
    foreach ($includeShims in @($false, $true)) {
        foreach ($c in Get-HappyLaunchCandidates -Info $Info -IncludeShims:$includeShims) {
            if ($tried.ContainsKey($c.Label)) { continue }
            $tried[$c.Label] = $true
            try {
                Start-Process -FilePath $c.File -ArgumentList $c.Args -WindowStyle Hidden | Out-Null
                $messages.Add("已尝试启动 happy daemon: $($c.Label)")
            } catch {
                $messages.Add("启动 happy daemon 失败 ($($c.Label)): $($_.Exception.Message)")
                continue
            }
            $remaining = [int][Math]::Max(1, [Math]::Ceiling(($deadline - (Get-Date)).TotalSeconds))
            if (Wait-HappyDaemonRunning -TimeoutSeconds ([Math]::Min(10, $remaining))) {
                $messages.Add("happy daemon 运行确认: online")
                return ($messages -join [Environment]::NewLine)
            }
        }
    }

    if ($messages.Count -eq 0) { $messages.Add("未找到可用的 happy 启动入口。") }
    $messages.Add($(if (Test-HappyDaemonRunning) { "happy daemon 运行确认: online" } else { "happy daemon 运行确认: missing" }))
    $messages -join [Environment]::NewLine
}

function Start-HappyResurrector {
    param($Profile, [int]$DelaySeconds = 7)
    Normalize-Profile $Profile | Out-Null
    $delay = [Math]::Max(0, $DelaySeconds)
    $args = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", $script:ScriptPath,
        "-CodexHome", (Get-CodexHomePath),
        "-ClaudeHome", (Get-ClaudeHomePath),
        "-HappyResurrect",
        "-ExpectedApp", (Normalize-AppType $Profile.app_type),
        "-ExpectedProfileKey", [string]$Profile.profile_key,
        "-LogPath", (Get-RestartLogPath),
        "-DelaySeconds", [string]$delay
    )
    try {
        $proc = Start-Process -FilePath (Get-PwshPath) -ArgumentList $args -WindowStyle Hidden -PassThru
        "happy daemon 恢复器已安排: PID $($proc.Id)，延迟 $delay 秒。"
    } catch {
        "happy daemon 恢复器安排失败: $($_.Exception.Message)"
    }
}

function Invoke-HappyResurrect {
    param([string]$AppType, [string]$ProfileKey, [int]$DelaySeconds = 7)
    $lines = @()
    try {
        Start-Sleep -Seconds ([Math]::Max(0, $DelaySeconds))
        $lines += ""
        $lines += "$(Get-Date -Format o) happy daemon 恢复器"
        $profiles = Read-AllProfiles
        $appNorm = Normalize-AppType $AppType
        $activeKey = Get-ActiveProfileKey $profiles $appNorm
        if (-not [string]::IsNullOrWhiteSpace($activeKey) -and [string]$activeKey -ne [string]$ProfileKey) {
            $lines += "恢复器检测到当前配置已变化，改用当前激活配置: $activeKey"
            $ProfileKey = $activeKey
        }
        $profile = Find-ProfileByKey $profiles $ProfileKey
        if ($null -eq $profile) { throw "找不到恢复目标配置 '$ProfileKey'。" }
        if ((Normalize-AppType $profile.app_type) -ne $appNorm) { throw "恢复目标应用不一致: 参数=$appNorm，配置=$($profile.app_type)。" }

        # Only rewrite the config if something reverted it; otherwise just re-sync this process's env.
        if ([string]::IsNullOrWhiteSpace($activeKey)) {
            $applyResult = Use-Profile $profile
            $lines += "恢复器检测到配置被改动，已重新应用: $($profile.id) / $($profile.base_url) -> $($applyResult.TargetPath)"
        } else {
            $lines += "配置仍为目标: $($profile.id) / $($profile.base_url)"
        }
        $lines += (Sync-ProcessEnvironmentForProfile $profile)

        $processes = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
        $happyInfo = Get-HappyDaemonStartInfo $processes
        $happyStartReport = Start-HappyDaemon -Info $happyInfo -TimeoutSeconds 40
        $lines += ($happyStartReport -split "`r`n|`n")
        if (Test-HappyDaemonRunning) {
            $lines += "恢复器最终状态: happy daemon online"
        } else {
            $lines += "恢复器最终状态: happy daemon missing"
        }
    } catch {
        $lines += ""
        $lines += "$(Get-Date -Format o) happy daemon 恢复器失败: $($_.Exception.Message)"
    } finally {
        Add-TextUtf8NoBom (Get-RestartLogPath) (($lines -join [Environment]::NewLine) + [Environment]::NewLine)
    }
}

function Sync-ProcessEnvironmentForProfile {
    param($Profile)
    Normalize-Profile $Profile | Out-Null
    $appType = Normalize-AppType $Profile.app_type
    if ($appType -eq "codex") {
        $apiKey = [string]$Profile.api_key
        if ([string]::IsNullOrWhiteSpace($apiKey)) { throw "目标 Codex 配置没有保存 API Key，不能启动新进程。" }
        Set-ProcessEnvValue -Name (Get-CodexEnvKey) -Value $apiKey | Out-Null
        return "进程环境 RELAY_API_KEY 已设置为目标配置: $(Get-MaskedSecretSummary $apiKey)"
    }
    foreach ($name in (@("ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_MAX_OUTPUT_TOKENS", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC") + @(Get-ClaudeModelEnvNames))) {
        Remove-Item "Env:$name" -ErrorAction SilentlyContinue
        [Environment]::SetEnvironmentVariable($name, $null, "Process")
    }
    Set-ProcessEnvValue -Name "ANTHROPIC_BASE_URL" -Value ([string]$Profile.base_url) | Out-Null
    Set-ProcessEnvValue -Name "ANTHROPIC_AUTH_TOKEN" -Value ([string]$Profile.api_key) | Out-Null
    $claudeSettings = Read-TextUtf8 (Get-ClaudeSettingsPath) | ConvertFrom-Json
    foreach ($name in @(Get-ClaudeModelEnvNames)) {
        $value = [string](Get-NoteProperty $claudeSettings.env $name "")
        if ($value) { Set-ProcessEnvValue -Name $name -Value $value | Out-Null }
    }
    "进程环境已设置目标 Claude Code base/token，并清空其他用户级 Anthropic/Claude 覆盖变量。"
}

function Invoke-BackgroundRestart {
    param([string]$AppType, [string]$ProfileKey)
    $profiles = Read-AllProfiles
    $profile = Find-ProfileByKey $profiles $ProfileKey
    if ($null -eq $profile) { throw "找不到重启目标配置 '$ProfileKey'。" }
    $appNorm = Normalize-AppType $AppType
    $profileApp = Normalize-AppType $profile.app_type
    if ($profileApp -ne $appNorm) { throw "重启目标应用不一致: 参数=$appNorm，配置=$profileApp。" }

    $applyResult = Use-Profile $profile

    $log = Get-RestartLogPath
    $lines = @()
    $lines += (Get-Date -Format o)
    $lines += "目标应用: $(Get-AppDisplayName $appNorm)"
    $lines += "目标配置: $($profile.id) / $($profile.base_url)"
    $lines += "重启前已重新应用配置: $($applyResult.TargetPath)"
    # Process env set here is inherited by everything this process starts below (happy daemon, Codex).
    $lines += (Sync-ProcessEnvironmentForProfile $profile)
    Write-TextUtf8NoBom $log (($lines -join [Environment]::NewLine) + [Environment]::NewLine)

    $before = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $desktopWasRunning = $appNorm -eq "codex" -and @($before | Where-Object { Test-CodexDesktopProcess $_ }).Count -gt 0
    $happyInfo = Get-HappyDaemonStartInfo $before
    $resurrectorLine = Start-HappyResurrector -Profile $profile -DelaySeconds 8
    $lines += $resurrectorLine
    Add-TextUtf8NoBom $log ($resurrectorLine + [Environment]::NewLine)

    $seed = @($before | Where-Object {
        [int]$_.ProcessId -ne [int]$PID -and (
            ($appNorm -eq "codex" -and (Test-CodexRelatedProcess $_)) -or
            ($appNorm -eq "claudecode" -and (Test-ClaudeRelatedProcess $_))
        )
    })
    $ids = Get-DescendantProcessIds -Processes $before -RootIds @($seed | ForEach-Object { [int]$_.ProcessId })
    $ids = @($ids | Where-Object { $_ -ne [int]$PID } | Sort-Object -Unique)
    $lines += "将停止进程数: $($ids.Count)"
    $lines += "PIDs: " + ($ids -join ",")

    foreach ($procId in @($ids | Sort-Object -Descending)) {
        try { Stop-Process -Id $procId -Force -ErrorAction Stop } catch {}
    }
    # Wait only until the stopped processes are actually gone (max 2s) instead of a fixed sleep.
    $stopDeadline = (Get-Date).AddSeconds(2)
    while ((Get-Date) -lt $stopDeadline -and @(Get-Process -Id $ids -ErrorAction SilentlyContinue).Count -gt 0) {
        Start-Sleep -Milliseconds 100
    }

    $happyStartReport = Start-HappyDaemon $happyInfo
    $lines += ($happyStartReport -split "`r`n|`n")
    if ($appNorm -eq "codex" -and $desktopWasRunning) {
        $lines += (Start-CodexDesktop)
        # Give the desktop app a moment to spawn; stop waiting as soon as it shows up (max 3s).
        $launchDeadline = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $launchDeadline -and -not (Get-Process -Name "ChatGPT", "Codex" -ErrorAction SilentlyContinue)) {
            Start-Sleep -Milliseconds 200
        }
    }

    $report = Invoke-ApiSwitchSelfCheck $profile
    if (-not (Test-HappyDaemonRunning)) {
        $report = [pscustomobject]@{
            Ok = $false
            Report = $report.Report + "`r`n问题: happy daemon 未运行，手机端会显示电脑离线"
        }
    }
    $lines += "重启后自检:"
    $lines += ($report.Report -split "`r`n|`n")
    Write-TextUtf8NoBom $log (($lines -join [Environment]::NewLine) + [Environment]::NewLine)

    try {
        Add-Type -AssemblyName System.Windows.Forms
        $icon = if ($report.Ok) { "Information" } else { "Warning" }
        [Windows.Forms.MessageBox]::Show(($lines -join "`r`n"), "api_switch 重启自检", "OK", $icon) | Out-Null
    } catch {}
}

function Start-BackgroundRestart {
    param($Profile)
    $appType = Normalize-AppType $Profile.app_type
    $log = Get-RestartLogPath
    $args = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", $script:ScriptPath,
        "-CodexHome", (Get-CodexHomePath),
        "-ClaudeHome", (Get-ClaudeHomePath),
        "-BackgroundRestart",
        "-ExpectedApp", $appType,
        "-ExpectedProfileKey", [string]$Profile.profile_key,
        "-LogPath", $log
    )
    Start-Process -FilePath (Get-PwshPath) -ArgumentList $args -WindowStyle Hidden | Out-Null
    $log
}


# ============================================================================
# UI
# ============================================================================

function New-AppTrayIcon {
    if (-not ("ApiSwitch.IconNative" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace ApiSwitch {
    public static class IconNative {
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool DestroyIcon(IntPtr hIcon);
    }
}
"@
    }
    $bmp = New-Object Drawing.Bitmap(16, 16)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $hIcon = [IntPtr]::Zero
    try {
        $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear([Drawing.Color]::Transparent)
        $bg = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 37, 99, 235))
        $pen = New-Object Drawing.Pen([Drawing.Color]::White, 1.7)
        try {
            $g.FillEllipse($bg, 1, 1, 14, 14)
            $g.DrawLine($pen, 4, 6, 11, 6)
            $g.DrawLine($pen, 9, 4, 11, 6)
            $g.DrawLine($pen, 12, 10, 5, 10)
            $g.DrawLine($pen, 7, 12, 5, 10)
        } finally {
            $pen.Dispose()
            $bg.Dispose()
        }
        $hIcon = $bmp.GetHicon()
        $tmpIcon = [Drawing.Icon]::FromHandle($hIcon)
        try {
            return $tmpIcon.Clone()
        } finally {
            $tmpIcon.Dispose()
        }
    } finally {
        if ($hIcon -ne [IntPtr]::Zero) { try { [void][ApiSwitch.IconNative]::DestroyIcon($hIcon) } catch {} }
        $g.Dispose()
        $bmp.Dispose()
    }
}

function Get-InstanceId {
    param([string]$Path = (Get-CodexHomePath))
    $norm = ([string]$Path).Trim().TrimEnd('\', '/').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($norm)
        $hash = $sha.ComputeHash($bytes)
        ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant().Substring(0, 12)
    } finally {
        $sha.Dispose()
    }
}

function Set-TextBoxPlaceholder {
    param($TextBox, [string]$Text)
    if ($null -eq $TextBox) { return }
    if ($TextBox.PSObject.Properties.Name -contains "PlaceholderText") {
        $TextBox.PlaceholderText = $Text
        return
    }
    try {
        if (-not ("ApiSwitch.CueBanner" -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace ApiSwitch {
    public static class CueBanner {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, string lParam);
    }
}
"@
        }
        if ($TextBox.IsHandleCreated) {
            [void][ApiSwitch.CueBanner]::SendMessage($TextBox.Handle, 0x1501, [IntPtr]1, $Text)
        }
    } catch {}
}

function Start-Ui {
    param([switch]$StartInTray)
    $instId = Get-InstanceId
    $mutexName = "Local\api_switch_$instId"
    $showEventName = "Local\api_switch_show_$instId"
    $createdNew = $false
    $instanceMutex = New-Object System.Threading.Mutex($true, $mutexName, [ref]$createdNew)
    if (-not $createdNew) {
        if (-not $StartInTray) {
            try {
                $existingEvent = [System.Threading.EventWaitHandle]::OpenExisting($showEventName)
                try { [void]$existingEvent.Set() } finally { $existingEvent.Dispose() }
            } catch {}
        }
        $instanceMutex.Dispose()
        return
    }

    $showEvent = $null
    $showTimer = $null
    $appContext = $null
    $form = $null
    $trayIcon = $null
    $trayMenu = $null
    $appIcon = $null
    $font = $null
    $boldFont = $null
    $titleFont = $null
    try {
    $showEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, $showEventName)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    try { [Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::CatchException) } catch {}
    [Windows.Forms.Application]::EnableVisualStyles()
    $appContext = New-Object Windows.Forms.ApplicationContext

    $script:profiles = @()
    $script:activeKeys = @{ codex = ""; claudecode = "" }
    $script:job = $null
    $script:mode = "none"      # none | tool | relay | key | new-relay | new-key
    $script:sel = $null        # @{ App; Relay; Key } of the current tree selection
    $script:keyVisible = $false
    $script:keyAutoFilled = $false
    $script:stayInTray = [bool]$StartInTray
    $script:forceExit = $false
    $script:trayTipShown = $false

    # File, registry and network work runs in one background runspace so the window never freezes.
    $script:worker = [runspacefactory]::CreateRunspace()
    $script:worker.Open()

    $font = New-Object Drawing.Font("Microsoft YaHei UI", 9)
    $boldFont = New-Object Drawing.Font("Microsoft YaHei UI", 9, [Drawing.FontStyle]::Bold)
    $titleFont = New-Object Drawing.Font("Microsoft YaHei UI", 11, [Drawing.FontStyle]::Bold)
    $appIcon = $null
    try { $appIcon = New-AppTrayIcon } catch {}

    $form = New-Object Windows.Forms.Form
    $form.Text = "api_switch"
    $form.StartPosition = "CenterScreen"
    $form.Size = New-Object Drawing.Size(1080, 640)
    $form.MinimumSize = New-Object Drawing.Size(960, 560)
    $form.Font = $font
    if ($appIcon) { $form.Icon = $appIcon }
    if ($StartInTray) {
        $form.WindowState = "Minimized"
        $form.ShowInTaskbar = $false
    }

    $topBar = New-Object Windows.Forms.Panel
    $topBar.Dock = "Top"
    $topBar.Height = 32
    $topBar.Padding = New-Object Windows.Forms.Padding(0, 2, 10, 0)

    $btnToTray = New-Object Windows.Forms.Button
    $btnToTray.Text = "缩到托盘"
    $btnToTray.Width = 80
    $btnToTray.Height = 26
    $btnToTray.Dock = "Right"

    $activeLabel = New-Object Windows.Forms.Label
    $activeLabel.Dock = "Fill"
    $activeLabel.Padding = New-Object Windows.Forms.Padding(10, 6, 10, 0)
    $activeLabel.Font = $boldFont
    $activeLabel.Text = "正在加载..."

    $topBar.Controls.Add($activeLabel)
    $topBar.Controls.Add($btnToTray)

    $status = New-Object Windows.Forms.Label
    $status.Dock = "Bottom"
    $status.Height = 28
    $status.Padding = New-Object Windows.Forms.Padding(10, 6, 10, 0)
    $status.AutoEllipsis = $true

    $content = New-Object Windows.Forms.Panel
    $content.Dock = "Fill"
    $leftPane = New-Object Windows.Forms.Panel
    $leftPane.Dock = "Left"
    $leftPane.Width = 400
    $splitter = New-Object Windows.Forms.Splitter
    $splitter.Dock = "Left"
    $splitter.Width = 5
    $splitter.MinSize = 240
    $splitter.MinExtra = 420
    $splitter.BackColor = [Drawing.SystemColors]::ControlLight
    $rightPane = New-Object Windows.Forms.Panel
    $rightPane.Dock = "Fill"
    $content.Controls.Add($rightPane)
    $content.Controls.Add($splitter)
    $content.Controls.Add($leftPane)

    # ---- left: tree + toolbar --------------------------------------------------
    $tree = New-Object Windows.Forms.TreeView
    $tree.Dock = "Fill"
    $tree.HideSelection = $false
    $tree.FullRowSelect = $true
    $tree.ItemHeight = 24
    $tree.ShowNodeToolTips = $true

    $treeBar = New-Object Windows.Forms.FlowLayoutPanel
    $treeBar.Dock = "Bottom"
    $treeBar.Height = 40
    $treeBar.Padding = New-Object Windows.Forms.Padding(4, 4, 4, 0)
    function New-Button([string]$Text, [int]$Width = 96) {
        $b = New-Object Windows.Forms.Button
        $b.Text = $Text
        $b.Width = $Width
        $b.Height = 30
        $b
    }
    $btnNewRelay = New-Button "＋ 中转站"
    $btnNewKey = New-Button "＋ Key"
    $btnTestAll = New-Button "测试全部" 90
    $btnReload = New-Button "刷新" 64
    $treeBar.Controls.AddRange(@($btnNewRelay, $btnNewKey, $btnTestAll, $btnReload))
    $leftPane.Controls.Add($tree)
    $leftPane.Controls.Add($treeBar)

    # ---- right: detail panel ---------------------------------------------------
    $detail = New-Object Windows.Forms.TableLayoutPanel
    $detail.Dock = "Fill"
    $detail.Padding = New-Object Windows.Forms.Padding(12, 10, 12, 4)
    $detail.ColumnCount = 2
    [void]$detail.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute, 96)))
    [void]$detail.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent, 100)))
    $rightPane.Controls.Add($detail)

    $title = New-Object Windows.Forms.Label
    $title.AutoSize = $true
    $title.Font = $titleFont
    $title.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 10)
    $detail.Controls.Add($title, 0, 0)
    $detail.SetColumnSpan($title, 2)

    $script:row = 1
    function Add-Field([string]$Label, $Control) {
        $l = New-Object Windows.Forms.Label
        $l.Text = $Label
        $l.AutoSize = $true
        $l.Anchor = "Left"
        $l.Margin = New-Object Windows.Forms.Padding(0, 7, 0, 7)
        $Control.Dock = "Fill"
        $Control.Margin = New-Object Windows.Forms.Padding(0, 3, 0, 3)
        $detail.Controls.Add($l, 0, $script:row)
        $detail.Controls.Add($Control, 1, $script:row)
        $script:row++
        $l
    }
    $comboApp = New-Object Windows.Forms.ComboBox
    $comboApp.DropDownStyle = "DropDownList"
    [void]$comboApp.Items.AddRange(@("Codex", "Claude Code"))
    $lblApp = Add-Field "AI 工具" $comboApp
    $textRelay = New-Object Windows.Forms.TextBox
    $lblRelay = Add-Field "中转站" $textRelay
    $textBase = New-Object Windows.Forms.TextBox
    $lblBase = Add-Field "Base URL" $textBase
    $textGroup = New-Object Windows.Forms.TextBox
    $lblGroup = Add-Field "分组 / 渠道" $textGroup

    $keyRow = New-Object Windows.Forms.TableLayoutPanel
    $keyRow.ColumnCount = 2
    $keyRow.Height = 26
    [void]$keyRow.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent, 100)))
    [void]$keyRow.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute, 56)))
    $textKey = New-Object Windows.Forms.TextBox
    $textKey.Dock = "Fill"
    $textKey.UseSystemPasswordChar = $true
    $textKey.Margin = New-Object Windows.Forms.Padding(0)
    $btnEye = New-Object Windows.Forms.Button
    $btnEye.Text = "显示"
    $btnEye.Dock = "Fill"
    $btnEye.Margin = New-Object Windows.Forms.Padding(4, 0, 0, 0)
    $keyRow.Controls.Add($textKey, 0, 0)
    $keyRow.Controls.Add($btnEye, 1, 0)
    $lblKey = Add-Field "API Key" $keyRow

    # First entry "（自动：最新）" = always use the relay's newest model; other entries pin one model.
    $comboModel = New-Object Windows.Forms.ComboBox
    $comboModel.DropDownStyle = "DropDown"
    $lblModel = Add-Field "模型" $comboModel
    $autoModel = "（自动：最新）"

    $info = New-Object Windows.Forms.TextBox
    $info.Multiline = $true
    $info.ReadOnly = $true
    $info.ScrollBars = "Vertical"
    $info.BorderStyle = "None"
    $info.BackColor = $form.BackColor
    $info.Height = 120
    $detail.Controls.Add($info, 0, $script:row)
    $detail.SetColumnSpan($info, 2)
    $info.Dock = "Fill"
    $info.Margin = New-Object Windows.Forms.Padding(0, 10, 0, 6)
    [void]$detail.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::AutoSize)))
    $script:row++

    $actionBar = New-Object Windows.Forms.FlowLayoutPanel
    $actionBar.Dock = "Fill"
    $actionBar.AutoSize = $true
    $btnSave = New-Button "保存" 80
    $btnCancel = New-Button "取消" 70
    $btnTest = New-Button "测试" 70
    $btnUse = New-Button "切换到此 Key" 110
    $btnDelete = New-Button "删除" 70
    $btnSelfCheck = New-Button "自检" 70
    $btnRestart = New-Button "重启自检" 90
    $actionBar.Controls.AddRange(@($btnSave, $btnCancel, $btnTest, $btnUse, $btnDelete, $btnSelfCheck, $btnRestart))
    $detail.Controls.Add($actionBar, 0, $script:row)
    $detail.SetColumnSpan($actionBar, 2)

    $form.Controls.Add($content)
    $form.Controls.Add($status)
    $form.Controls.Add($topBar)
    $allButtons = @($btnNewRelay, $btnNewKey, $btnTestAll, $btnReload, $btnSave, $btnCancel, $btnTest, $btnUse, $btnDelete, $btnSelfCheck, $btnRestart)

    $trayMenu = New-Object Windows.Forms.ContextMenuStrip
    $trayMenu.Font = $font
    $trayIcon = New-Object Windows.Forms.NotifyIcon
    $trayIcon.Text = "api_switch - AI 线路切换"
    $trayIcon.Icon = if ($appIcon) { $appIcon } else { [Drawing.SystemIcons]::Application }
    $trayIcon.ContextMenuStrip = $trayMenu
    $trayIcon.Visible = [bool]$StartInTray

    function Restore-FromTray {
        $form.ShowInTaskbar = $true
        if (-not $form.Visible) { $form.Show() }
        if ($form.WindowState -eq "Minimized") { $form.WindowState = "Normal" }
        $form.Activate()
        $form.BringToFront()
    }
    # ---- helpers --------------------------------------------------------------
    function Show-Error([string]$Title, [string]$Message) {
        [Windows.Forms.MessageBox]::Show($Message, $Title, "OK", "Error") | Out-Null
    }

    # Any error escaping an event handler: show where it happened instead of the generic WinForms dialog.
    # (The exception mode itself is set at the top of Start-Ui, before any control exists.)
    [Windows.Forms.Application]::add_ThreadException({
        param($sender, $e)
        $ex = $e.Exception
        $where = if ($ex.ErrorRecord) { "`r`n`r`n$($ex.ErrorRecord.InvocationInfo.PositionMessage)`r`n$($ex.ErrorRecord.ScriptStackTrace)" } else { "`r`n`r`n$($ex.StackTrace)" }
        [Windows.Forms.MessageBox]::Show("$($ex.Message)$where", "api_switch 内部错误", "OK", "Error") | Out-Null
    })

    function Set-Busy([bool]$Busy, [string]$Text = "") {
        foreach ($b in $allButtons) { $b.Enabled = -not $Busy }
        $tree.Enabled = -not $Busy
        $form.UseWaitCursor = $Busy
        if ($Text) { $status.Text = $Text }
        if (-not $Busy) { Update-Buttons }
    }

    # Runs $Work in the worker runspace; $Done(result, error, context) runs on the UI thread afterwards.
    function Invoke-Background {
        param([scriptblock]$Work, [object[]]$Arguments = @(), [scriptblock]$Done, $Context = $null, [string]$BusyText = "处理中...")
        if ($null -ne $script:job) { return }
        $ps = [powershell]::Create()
        $ps.Runspace = $script:worker
        [void]$ps.AddScript($Work.ToString())
        foreach ($a in $Arguments) { [void]$ps.AddArgument($a) }
        $timer = New-Object Windows.Forms.Timer
        $timer.Interval = 50
        $script:job = [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Timer = $timer; Done = $Done; Context = $Context }
        Set-Busy $true $BusyText
        $timer.add_Tick({
            $j = $script:job
            if ($null -eq $j -or -not $j.Handle.IsCompleted) { return }
            $j.Timer.Stop()
            $j.Timer.Dispose()
            $result = $null
            $err = ""
            try {
                $out = $j.Ps.EndInvoke($j.Handle)
                if ($j.Ps.Streams.Error.Count -gt 0) { $err = [string]$j.Ps.Streams.Error[0] }
                elseif ($out.Count -gt 0) { $result = $out[$out.Count - 1] }
            } catch {
                $err = $_.Exception.GetBaseException().Message
            }
            $j.Ps.Dispose()
            $script:job = $null
            Set-Busy $false
            try { & $j.Done $result $err $j.Context } catch { Show-Error "api_switch" $_.Exception.Message }
        })
        $timer.Start()
    }

    function Get-Relays([string]$App) {
        @($script:profiles | Where-Object { $_.app_type -eq $App } | Group-Object relay | ForEach-Object {
            [pscustomobject]@{ App = $App; Relay = $_.Name; BaseUrl = $_.Group[0].base_url; Keys = @($_.Group | Sort-Object group) }
        } | Sort-Object Relay)
    }

    function Get-RelayStatus($Keys) {
        $tested = @($Keys | Where-Object { $_.last_test })
        if ($tested.Count -eq 0) { return "" }
        $ok = @($tested | Where-Object { $_.last_test.ok }).Count
        if ($ok -eq $Keys.Count) { return "✔" }
        if ($ok -eq 0) { return "✘" }
        "⚠ $ok/$($Keys.Count)"
    }

    function Render-Tree {
        $tree.BeginUpdate()
        $tree.Nodes.Clear()
        $select = $null
        foreach ($app in @("codex", "claudecode")) {
            $relays = Get-Relays $app
            $count = ($relays | ForEach-Object { $_.Keys.Count } | Measure-Object -Sum).Sum
            $toolNode = $tree.Nodes.Add("$(Get-AppDisplayName $app)   ($([int]$count) 个 Key)")
            $toolNode.Tag = @{ Type = "tool"; App = $app }
            $toolNode.NodeFont = $boldFont
            foreach ($r in $relays) {
                $flag = Get-RelayStatus $r.Keys
                $relayNode = $toolNode.Nodes.Add(("{0}   {1}" -f $r.Relay, $flag).TrimEnd())
                $relayNode.Tag = @{ Type = "relay"; App = $app; Relay = $r.Relay }
                $relayNode.ToolTipText = $r.BaseUrl
                foreach ($p in $r.Keys) {
                    $active = $p.profile_key -eq $script:activeKeys[$app]
                    $text = "{0}{1}   {2}" -f $(if ($active) { "● " } else { "" }), $p.group, (Format-ProbeStatus $p.last_test)
                    $keyNode = $relayNode.Nodes.Add($text)
                    $keyNode.Tag = @{ Type = "key"; App = $app; Relay = $r.Relay; Key = $p.profile_key }
                    if ($p.last_test -and -not $p.last_test.ok) { $keyNode.ForeColor = [Drawing.Color]::Firebrick }
                    if ($active) { $keyNode.NodeFont = $boldFont }
                    if ($script:sel -and $script:sel.Key -eq $p.profile_key) { $select = $keyNode }
                }
                if (-not $select -and $script:sel -and $script:sel.Type -eq "relay" -and $script:sel.App -eq $app -and $script:sel.Relay -ieq $r.Relay) { $select = $relayNode }
            }
            if (-not $select -and $script:sel -and $script:sel.Type -eq "tool" -and $script:sel.App -eq $app) { $select = $toolNode }
        }
        $tree.ExpandAll()
        $tree.EndUpdate()
        if ($select) { $tree.SelectedNode = $select; $select.EnsureVisible() } else { Show-Detail $null }

        $summary = foreach ($app in @("codex", "claudecode")) {
            $p = Find-ProfileByKey $script:profiles $script:activeKeys[$app]
            $text = if ($p) { "$($p.relay) / $($p.group)" } else { "未记录" }
            if ($p -and $app -eq "codex") { $m = Get-EffectiveModel $p; if ($m) { $text += " ($m)" } }
            "{0}: {1}" -f (Get-AppDisplayName $app), $text
        }
        $activeLabel.Text = "当前使用  " + ($summary -join "     ")
        $tipText = "api_switch`r`n" + ($summary -join "`r`n")
        $trayIcon.Text = if ($tipText.Length -gt 63) { $tipText.Substring(0, 63) } else { $tipText }
        Rebuild-TrayMenu
    }

    function Refresh-Data([string]$Message = "", [switch]$Seed) {
        Invoke-Background -BusyText "正在读取配置..." -Arguments @([bool]$Seed) -Context $Message -Work {
            param($seed)
            $profiles = if ($seed) { Ensure-SeededStore } else { Read-AllProfiles }
            [pscustomobject]@{
                Profiles = @($profiles)
                CodexActive = Get-ActiveProfileKey $profiles "codex"
                ClaudeActive = Get-ActiveProfileKey $profiles "claudecode"
            }
        } -Done {
            param($result, $err, $message)
            if ($err) { Show-Error "读取配置失败" $err; return }
            $script:profiles = @($result.Profiles)
            $script:activeKeys = @{ codex = [string]$result.CodexActive; claudecode = [string]$result.ClaudeActive }
            Render-Tree
            if ($message) { $status.Text = $message } else { $status.Text = "共 $($script:profiles.Count) 个 Key。" }
        }
    }
    # ---- detail panel modes ---------------------------------------------------
    function Set-Fields([hashtable]$Visible, [hashtable]$Editable) {
        foreach ($pair in @(@($lblApp, $comboApp, "app"), @($lblRelay, $textRelay, "relay"), @($lblBase, $textBase, "base"),
                             @($lblGroup, $textGroup, "group"), @($lblKey, $keyRow, "key"), @($lblModel, $comboModel, "model"))) {
            $on = [bool]$Visible[$pair[2]]
            $pair[0].Visible = $on
            $pair[1].Visible = $on
            $pair[1].Enabled = [bool]$Editable[$pair[2]]
        }
    }

    function Set-KeyVisibility([bool]$Visible) {
        $script:keyVisible = $Visible
        $textKey.UseSystemPasswordChar = -not $Visible
        $btnEye.Text = if ($Visible) { "隐藏" } else { "显示" }
    }

    function Fill-ModelCombo($Profile) {
        $comboModel.Items.Clear()
        [void]$comboModel.Items.Add($autoModel)
        if ($Profile -and $Profile.last_test) { foreach ($m in @($Profile.last_test.models)) { [void]$comboModel.Items.Add($m) } }
        $comboModel.Text = if ($Profile -and $Profile.model) { $Profile.model } else { $autoModel }
    }

    function Update-Buttons {
        $m = $script:mode
        $btnSave.Visible = $m -in @("relay", "key", "new-relay", "new-key")
        $btnCancel.Visible = $m -in @("new-relay", "new-key")
        $btnTest.Visible = $m -in @("tool", "relay", "key", "new-relay", "new-key")
        $btnTest.Text = if ($m -in @("tool", "relay")) { "测试全部 Key" } else { "测试" }
        $btnTest.Width = if ($m -in @("tool", "relay")) { 110 } else { 70 }
        $btnUse.Visible = $m -eq "key"
        $btnDelete.Visible = $m -in @("relay", "key")
        $btnDelete.Text = if ($m -eq "relay") { "删除中转站" } else { "删除" }
        $btnDelete.Width = if ($m -eq "relay") { 96 } else { 70 }
        $btnSelfCheck.Visible = $m -eq "key"
        $btnRestart.Visible = $m -eq "key"
        $btnNewKey.Enabled = $btnNewKey.Enabled -and $null -ne $script:sel -and $script:sel.Type -in @("relay", "key")
    }

    function Get-SelectedProfile { if ($script:sel -and $script:sel.Key) { Find-ProfileByKey $script:profiles $script:sel.Key } }

    function Show-Detail($Tag) {
        $script:sel = $Tag
        $script:keyAutoFilled = $false
        $textKey.Text = ""
        Set-TextBoxPlaceholder $textKey ""
        Set-KeyVisibility $false
        if ($null -eq $Tag) {
            $script:mode = "none"
            $title.Text = "选择左侧的中转站或 Key"
            Set-Fields @{} @{}
            $info.Text = "结构: AI 工具 → 中转站 → 分组 Key。`r`n用「＋ 中转站」添加新的中转站（同时录入第一个 Key），用「＋ Key」给选中的中转站加分组。"
        } elseif ($Tag.Type -eq "tool") {
            $script:mode = "tool"
            $relays = Get-Relays $Tag.App
            $title.Text = Get-AppDisplayName $Tag.App
            Set-Fields @{} @{}
            $info.Text = (@("中转站 $($relays.Count) 个：") + @($relays | ForEach-Object { "  $($_.Relay)  —  $($_.BaseUrl)  ($($_.Keys.Count) 个 Key)" })) -join "`r`n"
        } elseif ($Tag.Type -eq "relay") {
            $script:mode = "relay"
            $r = @(Get-Relays $Tag.App | Where-Object { $_.Relay -ieq $Tag.Relay })[0]
            $title.Text = "$(Get-AppDisplayName $Tag.App) / $($r.Relay)"
            Set-Fields @{ relay = 1; base = 1 } @{ relay = 1; base = 1 }
            $textRelay.Text = $r.Relay
            $textBase.Text = $r.BaseUrl
            $info.Text = (@("修改名称或地址会作用到这个中转站下的全部 $($r.Keys.Count) 个 Key。", "") +
                @($r.Keys | ForEach-Object { "  $($_.group)：$(Format-ProbeStatus $_.last_test)" })) -join "`r`n"
        } else {
            $script:mode = "key"
            $p = Get-SelectedProfile
            $title.Text = "$(Get-AppDisplayName $p.app_type) / $($p.relay) / $($p.group)"
            $isCodex = $p.app_type -eq "codex"
            Set-Fields @{ base = 1; group = 1; key = 1; model = $isCodex } @{ group = 1; key = 1; model = $isCodex }
            $textBase.Text = $p.base_url
            $textGroup.Text = $p.group
            $textKey.Text = ""
            Set-TextBoxPlaceholder $textKey "已保存 $(Get-MaskedSecretSummary $p.api_key)（留空保留原 Key，点「显示」查看）"
            Fill-ModelCombo $p
            $lines = @("状态: $(Format-ProbeStatus $p.last_test)")
            if ($p.last_test -and -not $p.last_test.ok) { $lines += "原因: $($p.last_test.error)" }
            if ($p.last_test -and $p.last_test.latest) { $lines += "最新模型: $($p.last_test.latest)" }
            $savedQuota = if ($p.last_test) { [string](Get-NoteProperty $p.last_test "quota" "") } else { "" }
            if ($savedQuota) { $lines += "额度信息: $savedQuota" }
            if ($isCodex) { $lines += "切换时写入的模型: $(if (Get-EffectiveModel $p) { Get-EffectiveModel $p } else { '（切换时自动获取最新）' })" }
            else {
                $lines += "切换时自动刷新模型别名；在 Claude 中选择 opus / fable / sonnet / haiku 即可。"
                if ($p.last_test -and $p.last_test.ok) {
                    $map = Get-ClaudeModelMap @($p.last_test.models)
                    foreach ($family in $map.Keys) { $lines += "  ${family} → $($map[$family])" }
                }
            }
            if ($p.profile_key -eq $script:activeKeys[$p.app_type]) { $lines += "这是 $(Get-AppDisplayName $p.app_type) 当前正在使用的 Key。" }
            $info.Text = $lines -join "`r`n"
        }
        Update-Buttons
    }

    function Start-NewRelay {
        $app = if ($script:sel) { $script:sel.App } else { "codex" }
        $script:mode = "new-relay"
        $script:keyAutoFilled = $false
        $title.Text = "新增中转站"
        Set-Fields @{ app = 1; relay = 1; base = 1; group = 1; key = 1; model = 1 } @{ app = 1; relay = 1; base = 1; group = 1; key = 1; model = 1 }
        $comboApp.SelectedItem = Get-AppDisplayName $app
        $textRelay.Text = ""; $textBase.Text = ""; $textGroup.Text = "默认"; $textKey.Text = ""
        Set-TextBoxPlaceholder $textKey "输入 API Key（如 sk-...）"
        Fill-ModelCombo $null
        $info.Text = "中转站名称可以留空，会用网址自动生成（比如 relay-a）。`r`n建议先点「测试」确认地址和 Key 可用。"
        Update-Buttons
        $textBase.Focus()
    }

    function Start-NewKey {
        if (-not $script:sel -or $script:sel.Type -notin @("relay", "key")) { Show-Error "api_switch" "请先在左侧选择一个中转站。"; return }
        $r = @(Get-Relays $script:sel.App | Where-Object { $_.Relay -ieq $script:sel.Relay })[0]
        $script:mode = "new-key"
        $script:keyAutoFilled = $false
        $title.Text = "给 $($r.Relay) 新增 Key"
        $isCodex = $r.App -eq "codex"
        Set-Fields @{ relay = 1; base = 1; group = 1; key = 1; model = $isCodex } @{ group = 1; key = 1; model = $isCodex }
        $textRelay.Text = $r.Relay; $textBase.Text = $r.BaseUrl; $textGroup.Text = ""; $textKey.Text = ""
        Set-TextBoxPlaceholder $textKey "输入 API Key（如 sk-...）"
        Fill-ModelCombo $null
        $info.Text = "分组名用来区分同一个中转站的不同渠道，比如 plus、team、官转。"
        Update-Buttons
        $textGroup.Focus()
    }

    function Get-ModelInput {
        $m = $comboModel.Text.Trim()
        if ($m -eq $autoModel) { "" } else { $m }
    }
    # ---- actions --------------------------------------------------------------
    function Invoke-Save {
        $m = $script:mode
        $f = [pscustomobject]@{
            Mode = $m
            App = if ($m -eq "new-relay") { Normalize-AppType ([string]$comboApp.SelectedItem) } else { $script:sel.App }
            Relay = $textRelay.Text.Trim(); OldRelay = if ($script:sel) { $script:sel.Relay } else { "" }
            BaseUrl = $textBase.Text.Trim(); Group = $textGroup.Text.Trim(); ApiKey = $textKey.Text; Model = Get-ModelInput
            ProfileKey = if ($script:sel) { $script:sel.Key } else { "" }
        }
        if ($m -eq "new-relay" -and [string]::IsNullOrWhiteSpace($f.Relay) -and $f.BaseUrl) { $f.Relay = Get-RelayNameFromUrl $f.BaseUrl }
        Invoke-Background -BusyText "正在保存..." -Arguments @($f) -Context $f -Work {
            param($f)
            switch ($f.Mode) {
                "new-relay" {
                    if (@(Get-RelayProfiles (Read-AllProfiles) $f.App $f.Relay).Count -gt 0) { throw "$(Get-AppDisplayName $f.App) 下已有中转站 '$($f.Relay)'。要加 Key 请选中它后点「＋ Key」。" }
                    $p = Add-KeyProfile -AppType $f.App -Relay $f.Relay -BaseUrl $f.BaseUrl -Group $f.Group -ApiKey $f.ApiKey -Model $f.Model
                    [pscustomobject]@{ Sel = @{ Type = "key"; App = $p.app_type; Relay = $p.relay; Key = $p.profile_key }; Msg = "已新增中转站 $($p.relay)（分组 $($p.group)）。" }
                }
                "new-key" {
                    $p = Add-KeyProfile -AppType $f.App -Relay $f.OldRelay -BaseUrl $f.BaseUrl -Group $f.Group -ApiKey $f.ApiKey -Model $f.Model
                    [pscustomobject]@{ Sel = @{ Type = "key"; App = $p.app_type; Relay = $p.relay; Key = $p.profile_key }; Msg = "已给 $($p.relay) 新增 Key：$($p.group)。" }
                }
                "relay" {
                    $r = Update-Relay -AppType $f.App -Relay $f.OldRelay -NewName $f.Relay -NewBaseUrl $f.BaseUrl
                    $tail = if ($r.UrlChanged) { "地址已更新，之前的测试结果已清空。" } else { "" }
                    [pscustomobject]@{ Sel = @{ Type = "relay"; App = $f.App; Relay = $r.Relay }; Msg = "已保存中转站 $($r.Relay)（$($r.Count) 个 Key）。$tail" }
                }
                "key" {
                    $p = Update-KeyProfile -ProfileKey $f.ProfileKey -Group $f.Group -ApiKey $f.ApiKey -Model $f.Model
                    [pscustomobject]@{ Sel = @{ Type = "key"; App = $p.app_type; Relay = $p.relay; Key = $p.profile_key }; Msg = "已保存 $($p.relay) / $($p.group)。" }
                }
            }
        } -Done {
            param($r, $err, $f)
            if ($err) { Show-Error "保存失败" $err; return }
            $script:sel = $r.Sel
            Refresh-Data $r.Msg
        }
    }

    function Invoke-Delete {
        if ($script:mode -eq "relay") {
            $r = @(Get-Relays $script:sel.App | Where-Object { $_.Relay -ieq $script:sel.Relay })[0]
            $q = "删除中转站 '$($r.Relay)' 和它下面的全部 $($r.Keys.Count) 个 Key？`r`n只删除 api_switch 保存的记录，不会改动当前 Codex / Claude Code 的配置文件。"
            if ([Windows.Forms.MessageBox]::Show($q, "确认删除", "YesNo", "Warning") -ne "Yes") { return }
            Invoke-Background -BusyText "正在删除..." -Arguments @($r.App, $r.Relay) -Context $r -Work {
                param($app, $relay); Remove-Relay -AppType $app -Relay $relay
            } -Done {
                param($n, $err, $r)
                if ($err) { Show-Error "删除失败" $err; return }
                $script:sel = @{ Type = "tool"; App = $r.App }
                Refresh-Data "已删除中转站 $($r.Relay)（$n 个 Key）。"
            }
            return
        }
        $p = Get-SelectedProfile
        $extra = if ($p.profile_key -eq $script:activeKeys[$p.app_type]) { "`r`n注意: 这是当前正在使用的 Key，删除后 $(Get-AppDisplayName $p.app_type) 仍会继续使用它，直到你切换到别的 Key。" } else { "" }
        if ([Windows.Forms.MessageBox]::Show("删除 $($p.relay) / $($p.group)？$extra", "确认删除", "YesNo", "Warning") -ne "Yes") { return }
        $remaining = @(Get-Relays $p.app_type | Where-Object { $_.Relay -ieq $p.relay })[0].Keys.Count - 1
        Invoke-Background -BusyText "正在删除..." -Arguments @($p.profile_key) -Context @{ P = $p; Remaining = $remaining } -Work {
            param($key); Remove-KeyProfile -ProfileKey $key
        } -Done {
            param($removed, $err, $c)
            if ($err) { Show-Error "删除失败" $err; return }
            $script:sel = if ($c.Remaining -gt 0) { @{ Type = "relay"; App = $c.P.app_type; Relay = $c.P.relay } } else { @{ Type = "tool"; App = $c.P.app_type } }
            Refresh-Data "已删除 $($c.P.relay) / $($c.P.group)。"
        }
    }

    function Invoke-TestKeys([string[]]$Keys, [string]$Label) {
        if (@($Keys).Count -eq 0) { Show-Error "测试" "没有可测试的 Key。"; return }
        Invoke-Background -BusyText "正在测试 $Label（$(@($Keys).Count) 个 Key）..." -Arguments @(, $Keys) -Context $Label -Work {
            param($keys); , @(Test-Profiles -ProfileKeys $keys)
        } -Done {
            param($rows, $err, $label)
            if ($err) { Show-Error "测试失败" $err; return }
            $rows = @($rows)
            $bad = @($rows | Where-Object { -not $_.Probe.ok }).Count
            Refresh-Data "测试完成：$label 正常 $($rows.Count - $bad) / $($rows.Count)。"
            $text = if ($rows.Count -eq 1) { Format-ProbeReport $rows[0].Probe $rows[0].Profile } else { Format-TestSummary $rows }
            [Windows.Forms.MessageBox]::Show($text, "测试结果", "OK", $(if ($bad -eq 0) { "Information" } else { "Warning" })) | Out-Null
        }
    }

    function Invoke-TestForm {
        # New relay / new key: test what's typed, without saving.
        $f = [pscustomobject]@{
            App = if ($script:mode -eq "new-relay") { Normalize-AppType ([string]$comboApp.SelectedItem) } else { $script:sel.App }
            BaseUrl = $textBase.Text.Trim(); ApiKey = $textKey.Text.Trim()
        }
        Invoke-Background -BusyText "正在测试 $($f.BaseUrl) ..." -Arguments @($f) -Context $f -Work {
            param($f); Assert-BaseUrl $f.BaseUrl; Invoke-ProviderProbe -AppType $f.App -BaseUrl $f.BaseUrl -ApiKey $f.ApiKey
        } -Done {
            param($probe, $err, $f)
            if ($err) { Show-Error "测试失败" $err; return }
            if ($probe.ok -and $f.App -eq "codex") {
                $current = $comboModel.Text
                $comboModel.Items.Clear(); [void]$comboModel.Items.Add($autoModel)
                foreach ($m in @($probe.models)) { [void]$comboModel.Items.Add($m) }
                $comboModel.Text = $current
            }
            $status.Text = Format-ProbeStatus $probe
            [Windows.Forms.MessageBox]::Show((Format-ProbeReport $probe), "测试结果", "OK", $(if ($probe.ok) { "Information" } else { "Warning" })) | Out-Null
        }
    }
    function Invoke-SwitchProfileKey([string]$ProfileKey) {
        $p = Find-ProfileByKey $script:profiles $ProfileKey
        if (-not $p) { return }
        Invoke-Background -BusyText "正在切换到 $($p.relay) / $($p.group) ..." -Arguments @($p.profile_key) -Work {
            param($key)
            $p = Find-ProfileByKey (Read-AllProfiles) $key
            if ($null -eq $p) { throw "找不到配置 '$key'。" }
            $r = Use-Profile $p
            [pscustomobject]@{ Profile = $p; Result = $r }
        } -Done {
            param($x, $err)
            if ($err) { Show-Error "切换失败" $err; return }
            $p = $x.Profile; $r = $x.Result
            $model = if ($r.Model) { "，模型 $($r.Model)" } else { "" }
            $msg = "已切换 $(Get-AppDisplayName $r.AppType) 到 $($p.relay) / $($p.group)$model。"
            $q = "$msg$(if ($r.Note) { "`r`n$($r.Note)" })`r`n`r`n是否现在重启 $(Get-AppDisplayName $r.AppType) 及 happy 远程相关进程，并在重启后自检？"
            if ([Windows.Forms.MessageBox]::Show($q, "重启并自检", "YesNo", "Question") -eq "Yes") { $msg += " 已启动后台重启+自检，日志: $(Start-BackgroundRestart $p)" }
            Refresh-Data $msg
        }
    }

    function Rebuild-TrayMenu {
        $trayMenu.Items.Clear()
        foreach ($app in @("codex", "claudecode")) {
            $appName = Get-AppDisplayName $app
            $activeP = Find-ProfileByKey $script:profiles $script:activeKeys[$app]
            $activeTxt = if ($activeP) { "$($activeP.relay)/$($activeP.group)" } else { "未选择" }
            $sub = New-Object Windows.Forms.ToolStripMenuItem("$appName ($activeTxt)")
            $relays = Get-Relays $app
            if ($relays.Count -eq 0) {
                $empty = New-Object Windows.Forms.ToolStripMenuItem("（暂无保存的 Key）")
                $empty.Enabled = $false
                [void]$sub.DropDownItems.Add($empty)
            } else {
                foreach ($r in $relays) {
                    foreach ($p in $r.Keys) {
                        $label = "$($r.Relay) / $($p.group)   $(Format-ProbeStatus $p.last_test)"
                        $item = New-Object Windows.Forms.ToolStripMenuItem($label)
                        $item.Checked = ($p.profile_key -eq $script:activeKeys[$app])
                        $item.Tag = $p.profile_key
                        $item.add_Click({
                            param($s, $e)
                            if ($null -eq $script:job -and $s.Tag) { Invoke-SwitchProfileKey ([string]$s.Tag) }
                        })
                        [void]$sub.DropDownItems.Add($item)
                    }
                }
            }
            [void]$trayMenu.Items.Add($sub)
        }
        [void]$trayMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
        $miTestAll = New-Object Windows.Forms.ToolStripMenuItem("测试全部 Key")
        $miTestAll.add_Click({ if ($null -eq $script:job) { Invoke-TestKeys @($script:profiles | ForEach-Object { $_.profile_key }) "全部" } })
        [void]$trayMenu.Items.Add($miTestAll)

        $miOpen = New-Object Windows.Forms.ToolStripMenuItem("打开主界面")
        $miOpen.Font = $boldFont
        $miOpen.add_Click({ Restore-FromTray })
        [void]$trayMenu.Items.Add($miOpen)

        $miExit = New-Object Windows.Forms.ToolStripMenuItem("退出程序")
        $miExit.add_Click({
            $script:forceExit = $true
            if ($form.IsHandleCreated) { $form.Close() } else { $appContext.ExitThread() }
        })
        [void]$trayMenu.Items.Add($miExit)
    }

    # ---- wiring ---------------------------------------------------------------
    $tree.add_AfterSelect({ if ($null -eq $script:job -and $_.Node) { Show-Detail $_.Node.Tag } })
    $btnEye.add_Click({
        if (-not $script:keyVisible) {
            if ($script:mode -eq "key" -and [string]::IsNullOrEmpty($textKey.Text)) {
                $curP = Get-SelectedProfile
                if ($curP) { $textKey.Text = $curP.api_key; $script:keyAutoFilled = $true }
            }
            Set-KeyVisibility $true
        } else {
            if ($script:mode -eq "key" -and $script:keyAutoFilled) {
                $curP = Get-SelectedProfile
                if ($curP -and $textKey.Text -eq $curP.api_key) { $textKey.Text = "" }
                $script:keyAutoFilled = $false
            }
            Set-KeyVisibility $false
        }
    })
    $btnToTray.add_Click({
        $script:stayInTray = $true
        $trayIcon.Visible = $true
        $form.Hide()
        $form.ShowInTaskbar = $false
        if (-not $script:trayTipShown) {
            $script:trayTipShown = $true
            try { $trayIcon.ShowBalloonTip(2000, "api_switch", "已缩到系统托盘，右键图标可快速切换线路，双击可恢复主界面。", [Windows.Forms.ToolTipIcon]::Info) } catch {}
        }
    })
    $trayIcon.add_DoubleClick({ Restore-FromTray })
    $comboApp.add_SelectedIndexChanged({
        if ($script:mode -eq "new-relay") {
            $isCodex = (Normalize-AppType ([string]$comboApp.SelectedItem)) -eq "codex"
            $lblModel.Visible = $isCodex; $comboModel.Visible = $isCodex
        }
    })
    $btnNewRelay.add_Click({ Start-NewRelay })
    $btnNewKey.add_Click({ Start-NewKey })
    $btnCancel.add_Click({ Show-Detail $script:sel })
    $btnReload.add_Click({ Refresh-Data -Seed })
    $btnSave.add_Click({ Invoke-Save })
    $btnDelete.add_Click({ Invoke-Delete })

    $btnTestAll.add_Click({ Invoke-TestKeys @($script:profiles | ForEach-Object { $_.profile_key }) "全部" })
    $btnTest.add_Click({
        switch ($script:mode) {
            "tool" { Invoke-TestKeys @($script:profiles | Where-Object { $_.app_type -eq $script:sel.App } | ForEach-Object { $_.profile_key }) (Get-AppDisplayName $script:sel.App) }
            "relay" { Invoke-TestKeys @($script:profiles | Where-Object { $_.app_type -eq $script:sel.App -and $_.relay -ieq $script:sel.Relay } | ForEach-Object { $_.profile_key }) $script:sel.Relay }
            "key" {
                $curP = Get-SelectedProfile
                $typedKey = $textKey.Text.Trim()
                if ($curP -and -not [string]::IsNullOrWhiteSpace($typedKey) -and $typedKey -ne [string]$curP.api_key) {
                    Invoke-TestForm
                } else {
                    Invoke-TestKeys @($script:sel.Key) "$($script:sel.Relay)"
                }
            }
            default { Invoke-TestForm }
        }
    })

    $btnUse.add_Click({
        $p = Get-SelectedProfile
        if ($p) { Invoke-SwitchProfileKey $p.profile_key }
    })

    $btnSelfCheck.add_Click({
        Invoke-Background -BusyText "正在自检..." -Arguments @($script:sel.Key) -Work {
            param($key)
            $p = Find-ProfileByKey (Read-AllProfiles) $key
            if ($null -eq $p) { throw "找不到配置 '$key'。" }
            Invoke-ApiSwitchSelfCheck $p
        } -Done {
            param($report, $err)
            if ($err) { Show-Error "自检失败" $err; return }
            $status.Text = ($report.Report -split "`r`n|`n" | Select-Object -Last 1)
            [Windows.Forms.MessageBox]::Show($report.Report, "api_switch 自检", "OK", $(if ($report.Ok) { "Information" } else { "Warning" })) | Out-Null
        }
    })

    $btnRestart.add_Click({
        $p = Get-SelectedProfile
        $q = "将重启 $(Get-AppDisplayName $p.app_type)、happy daemon/远程会话相关进程。远程会话可能会断开，需要重新连接。是否继续？"
        if ([Windows.Forms.MessageBox]::Show($q, "重启并自检", "YesNo", "Warning") -ne "Yes") { return }
        $status.Text = "已启动后台重启+自检。日志: $(Start-BackgroundRestart $p)"
    })

    $script:initStarted = $false
    function Start-InitialLoad {
        if ($script:initStarted) { return }
        $script:initStarted = $true
        Invoke-Background -BusyText "正在加载..." -Arguments @($script:ScriptPath, (Get-CodexHomePath), (Get-ClaudeHomePath)) -Work {
            param($scriptPath, $codexHome, $claudeHome)
            . $scriptPath -LibraryOnly -CodexHome $codexHome -ClaudeHome $claudeHome
            "ok"
        } -Done {
            param($r, $err)
            if ($err) { Show-Error "api_switch 初始化失败" $err; return }
            Refresh-Data -Seed
        }
    }

    $form.add_Shown({ Start-InitialLoad })
    $form.add_FormClosing({
        if ($script:stayInTray -and -not $script:forceExit -and $_.CloseReason -eq [Windows.Forms.CloseReason]::UserClosing) {
            $_.Cancel = $true
            $trayIcon.Visible = $true
            $form.Hide()
            $form.ShowInTaskbar = $false
        }
    })
    $showTimer = New-Object Windows.Forms.Timer
    $showTimer.Interval = 300
    $showTimer.add_Tick({
        if ($null -ne $showEvent -and $showEvent.WaitOne(0)) { Restore-FromTray }
    })
    $showTimer.Start()

    $form.add_FormClosed({
        try { if ($showTimer) { $showTimer.Stop(); $showTimer.Dispose() } } catch {}
        try { if ($script:job) { $script:job.Timer.Stop(); $script:job.Timer.Dispose(); $script:job.Ps.Dispose(); $script:job = $null } } catch {}
        try { $trayIcon.Visible = $false; $trayIcon.Dispose() } catch {}
        try { $trayMenu.Dispose() } catch {}
        try { if ($appIcon) { $appIcon.Dispose() } } catch {}
        try { $boldFont.Dispose(); $titleFont.Dispose(); $font.Dispose() } catch {}
        try { $script:worker.Dispose() } catch {}
        try { if ($appContext) { $appContext.ExitThread() } } catch {}
    })

    Show-Detail $null
    if ($StartInTray) {
        $trayIcon.Visible = $true
        Start-InitialLoad
    } else {
        $form.Show()
    }
    [Windows.Forms.Application]::Run($appContext)
    } finally {
        try { if ($showTimer) { $showTimer.Stop(); $showTimer.Dispose() } } catch {}
        try { if ($showEvent) { $showEvent.Dispose() } } catch {}
        try { if ($script:job) { $script:job.Timer.Stop(); $script:job.Timer.Dispose(); $script:job.Ps.Dispose(); $script:job = $null } } catch {}
        try { if ($trayIcon) { $trayIcon.Visible = $false; $trayIcon.Dispose() } } catch {}
        try { if ($trayMenu) { $trayMenu.Dispose() } } catch {}
        try { if ($appIcon) { $appIcon.Dispose() } } catch {}
        try { if ($boldFont) { $boldFont.Dispose() } } catch {}
        try { if ($titleFont) { $titleFont.Dispose() } } catch {}
        try { if ($font) { $font.Dispose() } } catch {}
        try { if ($script:worker) { $script:worker.Dispose() } } catch {}
        try { if ($form) { $form.Dispose() } } catch {}
        try { if ($appContext) { $appContext.Dispose() } } catch {}
        try { $instanceMutex.ReleaseMutex() } catch {}
        try { $instanceMutex.Dispose() } catch {}
    }
}


# ============================================================================
# CLI
# ============================================================================

function Show-List {
    param($Profiles)
    if (@($Profiles).Count -eq 0) { return "尚未保存配置。" }
    $active = @{ codex = Get-ActiveProfileKey $Profiles "codex"; claudecode = Get-ActiveProfileKey $Profiles "claudecode" }
    $lines = @()
    foreach ($app in @("codex", "claudecode")) {
        $mine = @($Profiles | Where-Object { $_.app_type -eq $app })
        $lines += "$(Get-AppDisplayName $app)  ($($mine.Count) 个 Key)"
        foreach ($g in @($mine | Group-Object relay | Sort-Object Name)) {
            $lines += "  $($g.Name)   $($g.Group[0].base_url)"
            foreach ($p in @($g.Group | Sort-Object group)) {
                $mark = if ($p.profile_key -eq $active[$app]) { "*" } else { " " }
                $model = if ($app -eq "codex") { $m = Get-EffectiveModel $p; if ($m) { "  [$m]" } else { "" } } else { "" }
                $lines += "   $mark $($p.group)   $(Format-ProbeStatus $p.last_test)$model   ($($p.profile_key))"
            }
        }
        $lines += ""
    }
    $lines -join [Environment]::NewLine
}

# Dot-sourced by the UI worker runspace and by tests: define functions only.
if ($LibraryOnly) { return }

if ($Version) {
    "api_switch $script:AppVersion"
    exit 0
}

if ($Help) {
    @(
        "api_switch $script:AppVersion - Codex / Claude Code API 中转站切换器"
        ""
        "用法:"
        "  -Ui                           打开图形界面（无参数时默认）"
        "  -Tray                         以系统托盘常驻模式启动"
        "  -List                         树形列出所有中转站、分组 Key 与状态"
        "  -App <codex|claudecode>       指定目标工具（默认 codex）"
        "  -Add -BaseUrl <url> [-Relay <name>] [-Group <name>] -ApiKey <key> [-Model <id>]"
        "                                新增中转站或给已有中转站添加分组 Key"
        "  -Use <中转站/分组|ProfileKey>  切换到指定线路"
        "  -Remove <中转站/分组|ProfileKey> 删除指定 Key"
        "  -Test <中转站/分组|ProfileKey> 测试单个 Key 连通性与余额"
        "  -TestAll                      并行测试全部 Key"
        "  -SelfCheck                    对当前激活配置执行环境与配置自检"
        "  -Restart                      触发后台重启（含 happy daemon / Codex 桌面端）并自检"
        "  -Version                      显示版本号"
        "  -Help                         显示本帮助信息"
    ) -join [Environment]::NewLine
    exit 0
}

if ($HappyResurrect) {
    Invoke-HappyResurrect -AppType $ExpectedApp -ProfileKey $ExpectedProfileKey -DelaySeconds $DelaySeconds
    exit 0
}

if ($BackgroundRestart) {
    Invoke-BackgroundRestart -AppType $ExpectedApp -ProfileKey $ExpectedProfileKey
    exit 0
}

$hasCommand = $List -or $Add -or $SelfCheck -or $Restart -or $TestAll -or
    -not [string]::IsNullOrWhiteSpace($Test) -or -not [string]::IsNullOrWhiteSpace($Use) -or -not [string]::IsNullOrWhiteSpace($Remove)
if (-not $hasCommand -or $Ui -or $Tray) {
    Start-Ui -StartInTray:$Tray
    exit 0
}

$appNorm = Normalize-AppType $App
$profiles = Ensure-SeededStore

if ($List) {
    Show-List $profiles
}

if ($Add) {
    if ([string]::IsNullOrWhiteSpace($Relay) -and $BaseUrl) { $Relay = Get-RelayNameFromUrl $BaseUrl }
    $existing = @(Get-RelayProfiles $profiles $appNorm $Relay)
    $url = if ($existing.Count -gt 0 -and [string]::IsNullOrWhiteSpace($BaseUrl)) { $existing[0].base_url } else { $BaseUrl }
    $p = Add-KeyProfile -AppType $appNorm -Relay $Relay -BaseUrl $url -Group $Group -ApiKey $ApiKey -Model $Model
    "已保存 $(Get-AppDisplayName $appNorm) / $($p.relay) / $($p.group) ($($p.profile_key))。"
}

if (-not [string]::IsNullOrWhiteSpace($Remove)) {
    $p = Resolve-Profile (Read-AllProfiles) $Remove $appNorm
    Remove-KeyProfile -ProfileKey $p.profile_key | Out-Null
    "已删除 $(Get-AppDisplayName $p.app_type) / $($p.relay) / $($p.group)。"
}

$profileForFollowUp = $null
if (-not [string]::IsNullOrWhiteSpace($Use)) {
    $profileForFollowUp = Resolve-Profile (Read-AllProfiles) $Use $appNorm
    $result = Use-Profile $profileForFollowUp
    $model = if ($result.Model) { "，模型 $($result.Model)" } else { "" }
    "已切换 $(Get-AppDisplayName $result.AppType) 到 $($profileForFollowUp.relay) / $($profileForFollowUp.group)$model。写入: $($result.TargetPath)"
    if ($result.Note) { $result.Note }
    if ($result.AppType -eq "codex") {
        "注意: 已运行的 Codex/Happy 会话可能仍继承旧 RELAY_API_KEY；请执行 -Restart 或重启应用后再验证实际调用。"
    }
}

if (-not [string]::IsNullOrWhiteSpace($Test)) {
    $p = Resolve-Profile (Read-AllProfiles) $Test $appNorm
    $row = @(Test-Profiles -ProfileKeys @($p.profile_key))[0]
    Format-ProbeReport $row.Probe $row.Profile
}

if ($TestAll) {
    Format-TestSummary (Test-Profiles -ProfileKeys @(Read-AllProfiles | ForEach-Object { $_.profile_key }))
}

if ($SelfCheck -or $Restart) {
    if ($null -eq $profileForFollowUp) {
        $all = Read-AllProfiles
        $active = Get-ActiveProfileKey $all $appNorm
        if ([string]::IsNullOrWhiteSpace($active)) { throw "没有找到当前激活的 $(Get-AppDisplayName $appNorm) 配置。" }
        $profileForFollowUp = Find-ProfileByKey $all $active
    }
}

if ($SelfCheck) {
    (Invoke-ApiSwitchSelfCheck $profileForFollowUp).Report
}

if ($Restart) {
    $log = Start-BackgroundRestart $profileForFollowUp
    "已启动后台重启+自检。日志: $log"
}
