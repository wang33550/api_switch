# Paths and profile store
# ============================================================================

function Get-CodexHomePath { $script:CodexHome }
function Get-ClaudeHomePath { $script:ClaudeHome }
function Get-CodexConfigPath { Join-Path (Get-CodexHomePath) "config.toml" }
function Get-CodexAuthPath { Join-Path (Get-CodexHomePath) "auth.json" }
function Get-ClaudeSettingsPath { Join-Path (Get-ClaudeHomePath) "settings.json" }
function Get-ApiSwitchRoot { Join-Path (Get-CodexHomePath) "api_switch" }
function Get-SelectionStatePath([string]$AppType) {
    if ((Normalize-AppType $AppType) -eq "claudecode") {
        return Join-Path (Get-ClaudeHomePath) "api_switch_active.json"
    }
    Join-Path (Get-ApiSwitchRoot) "active_profile.json"
}

function Read-SelectionState([string]$AppType) {
    $path = Get-SelectionStatePath $AppType
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $state = Read-TextUtf8 $path | ConvertFrom-Json
        if ((Normalize-AppType ([string]$state.app_type)) -ne (Normalize-AppType $AppType)) { return $null }
        if ([string]::IsNullOrWhiteSpace([string]$state.profile_key)) { return $null }
        $state
    } catch { return $null }
}

function Save-SelectionState([string]$AppType, [string]$ProfileKey, [string]$ModelPolicy, [switch]$PassThru) {
    $normalized = Normalize-AppType $AppType
    $path = Get-SelectionStatePath $normalized
    Ensure-Dir (Split-Path -Parent $path)
    $state = [ordered]@{ app_type = $normalized; profile_key = $ProfileKey; revision = [guid]::NewGuid().ToString("N"); updated_at = (Get-Date).ToString("s") }
    if ($normalized -eq "codex" -and $PSBoundParameters.ContainsKey("ModelPolicy")) {
        $state.model_policy = $ModelPolicy
    }
    Write-TextUtf8NoBom $path (($state | ConvertTo-Json -Depth 4) + [Environment]::NewLine)
    if ($PassThru) { $state.revision }
}

function Read-ProfileSnapshot([string]$ProfileKey, [object[]]$KnownProfiles = @()) {
    $known = Find-ProfileByKey $KnownProfiles $ProfileKey
    if ($null -eq $known) { return $null }
    $path = [string](Get-NoteProperty $known "_source_config_path" (Join-Path (Get-ProfileDir $known) "config.json"))
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $fresh = Normalize-Profile (Read-TextUtf8 $path | ConvertFrom-Json)
        if ($fresh.profile_key -cne $ProfileKey -or $fresh.app_type -cne $known.app_type) { throw 'profile mismatch' }
        Set-NoteProperty $fresh '_source_config_path' $path
        $fresh
    }
    catch { throw "无法读取测试目标存档，已保留原文件。" }
}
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
            try { Set-NoteProperty $Profile "api_key" (Unprotect-Secret $protected) }
            catch { throw "无法读取受保护的配置，保留原文件。" }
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
    if (-not ($Profile.PSObject.Properties.Name -contains "last_success")) {
        $known = if ($Profile.last_test -and $Profile.last_test.ok) { $Profile.last_test } else { $null }
        Set-NoteProperty $Profile "last_success" $known
    }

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
    $ordered.revision = [string]$Profile.revision
    $ordered.latencies = @($Profile.latencies | Where-Object { $null -ne $_ } | Select-Object -Last 12)
    $ordered.api_key_protected = Protect-Secret ([string]$Profile.api_key)
    if ($Profile.last_success) {
        $ordered.last_success = [ordered]@{
            at = ConvertTo-IsoString $Profile.last_success.at
            latest = [string]$Profile.last_success.latest
            models = @($Profile.last_success.models)
        }
    }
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

function Read-AllProfilesUnlocked {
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
                        if ([IO.Path]::GetFullPath($dir.FullName) -ne [IO.Path]::GetFullPath((Split-Path -Parent $configPath))) {
                            $oldFiles = @(Get-ChildItem -LiteralPath $dir.FullName -Force -ErrorAction SilentlyContinue)
                            if ($oldFiles.Count -eq 1 -and $oldFiles[0].Name -eq "config.json" -and -not $oldFiles[0].PSIsContainer) {
                                Remove-Item -LiteralPath $oldFiles[0].FullName -Force
                                Remove-Item -LiteralPath $dir.FullName -Force
                            }
                        }
                    }
                } catch {}
            }
            Set-NoteProperty $p "_source_config_path" $configPath
            $entries += [pscustomobject]@{
                Profile = $p
                LastWriteTime = (Get-Item -LiteralPath $configPath).LastWriteTime
            }
        } catch { Write-Warning "无法读取存档 $($dir.Name)，已跳过并保留原件。" }
    }

    $list = @()
    foreach ($group in @($entries | Group-Object { $_.Profile.profile_key })) {
        $list += @($group.Group | Sort-Object LastWriteTime -Descending | Select-Object -First 1).Profile
    }
    @($list | Sort-Object app_type, relay, group, profile_key)
}

function Read-AllProfiles {
    $gate = Enter-SwitchLock
    try { Read-AllProfilesUnlocked }
    finally { Exit-SwitchLock $gate }
}

function Save-ProfileUnlocked {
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
    Set-NoteProperty $Profile "revision" ([guid]::NewGuid().ToString("N"))
    $dir = Get-ProfileDir $Profile
    Ensure-Dir $dir
    $configPath = Join-Path $dir "config.json"
    Write-TextUtf8NoBom $configPath (((ConvertTo-ProfileStorageObject $Profile) | ConvertTo-Json -Depth 12) + [Environment]::NewLine)
    Set-NoteProperty $Profile "_source_config_path" $configPath

    # Other files here may be user notes or an in-progress write by another instance.
    $dir
}

function Save-Profile {
    param($Profile, [switch]$KeepTimestamp)
    $gate = Enter-SwitchLock
    try { Save-ProfileUnlocked -Profile $Profile -KeepTimestamp:$KeepTimestamp }
    finally { Exit-SwitchLock $gate }
}

function Get-ProfileFilePath($Profile) {
    $root = [IO.Path]::GetFullPath((Get-ApiSwitchRoot)).TrimEnd('\','/')
    $dir = [IO.Path]::GetFullPath((Get-ProfileDir $Profile))
    if ([IO.Path]::GetDirectoryName($dir) -ne $root -or
        ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "分组目录异常，操作已取消。"
    }
    $file = Join-Path $dir 'config.json'
    if ((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "分组文件是链接。" }
    $file
}

function Remove-ProfileDir {
    param($Profile)
    $file = Get-ProfileFilePath $Profile
    $dir = Split-Path -Parent $file
    Remove-Item -LiteralPath $file -Force -ErrorAction Stop
    if (@(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0) { [IO.Directory]::Delete($dir,$false) }
    1
}

function Invoke-RelayTransaction($Profiles, [scriptblock]$Operation) {
    $snapshots = foreach ($item in $Profiles) {
        $file = Get-ProfileFilePath $item
        [pscustomobject]@{ Path=$file; Bytes=[IO.File]::ReadAllBytes($file) }
    }
    $attempted = 0
    try {
        foreach ($item in $Profiles) {
            $attempted++
            & $Operation $item | Out-Null
        }
    } catch {
        $failure = $_
        $restoreFailed = $false
        for ($n=$attempted-1; $n -ge 0; $n--) {
            $snapshot = @($snapshots)[$n]
            try {
                if ([IO.File]::Exists($snapshot.Path) -and
                    [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($snapshot.Path), $snapshot.Bytes)) { continue }
                Write-BytesAtomic $snapshot.Path $snapshot.Bytes
            } catch { $restoreFailed = $true }
        }
        if ($restoreFailed) { throw '中转站变更失败，部分文件无法恢复。请检查存档后再切换。' }
        throw $failure
    }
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
    $appNorm = if ([string]::IsNullOrWhiteSpace($AppType)) { "" } else { Normalize-AppType $AppType }
    if ($byKey) {
        if ($appNorm -and (Normalize-AppType $byKey.app_type) -ne $appNorm) {
            throw "配置 '$Selector' 属于 $(Get-AppDisplayName $byKey.app_type)，与指定应用 $(Get-AppDisplayName $appNorm) 不符。"
        }
        return $byKey
    }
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

function Add-KeyProfileUnlocked {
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

function Add-KeyProfile {
    param([string]$AppType, [string]$Relay, [string]$BaseUrl, [string]$Group = "默认", [string]$ApiKey, [string]$Model = "")
    $gate = Enter-SwitchLock
    try { Add-KeyProfileUnlocked -AppType $AppType -Relay $Relay -BaseUrl $BaseUrl -Group $Group -ApiKey $ApiKey -Model $Model }
    finally { Exit-SwitchLock $gate }
}

function Update-KeyProfileUnlocked {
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
    if (-not [string]::IsNullOrWhiteSpace($ApiKey) -and $ApiKey.Trim() -cne $p.api_key) {
        $p.api_key = $ApiKey.Trim()
        $p.last_test = $null   # the old result was for the old key
        $p.last_success = $null
        Set-NoteProperty $p "latencies" @()
    }
    if ($p.app_type -eq "codex") { $p.model = ([string]$Model).Trim() }
    Save-Profile $p | Out-Null
    $p
}

function Update-KeyProfile {
    param([string]$ProfileKey, [string]$Group, [string]$ApiKey = "", [string]$Model = "")
    $gate = Enter-SwitchLock
    try { Update-KeyProfileUnlocked -ProfileKey $ProfileKey -Group $Group -ApiKey $ApiKey -Model $Model }
    finally { Exit-SwitchLock $gate }
}

function Update-RelayUnlocked {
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
    Invoke-RelayTransaction $keys {
        param($entry)
        $entry.relay = $NewName.Trim()
        $entry.base_url = $NewBaseUrl.Trim()
        if ($urlChanged) {
            $entry.last_test = $null; $entry.last_success = $null
            Set-NoteProperty $entry "latencies" @()
        }
        Save-Profile $entry
    }
    [pscustomobject]@{ Count = $keys.Count; UrlChanged = $urlChanged; Relay = $NewName.Trim() }
}

function Update-Relay {
    param([string]$AppType, [string]$Relay, [string]$NewName, [string]$NewBaseUrl)
    $gate = Enter-SwitchLock
    try { Update-RelayUnlocked -AppType $AppType -Relay $Relay -NewName $NewName -NewBaseUrl $NewBaseUrl }
    finally { Exit-SwitchLock $gate }
}

function Remove-KeyProfileUnlocked {
    param([string]$ProfileKey)
    $p = Find-ProfileByKey (Read-AllProfiles) $ProfileKey
    if ($null -eq $p) { throw "找不到配置 '$ProfileKey'。" }
    Remove-ProfileDir $p | Out-Null
    $p
}

function Remove-KeyProfile {
    param([string]$ProfileKey)
    $gate = Enter-SwitchLock
    try { Remove-KeyProfileUnlocked -ProfileKey $ProfileKey }
    finally { Exit-SwitchLock $gate }
}

function Remove-RelayUnlocked {
    param([string]$AppType, [string]$Relay)
    $keys = @(Get-RelayProfiles (Read-AllProfiles) $AppType $Relay)
    if ($keys.Count -eq 0) { throw "找不到中转站 '$Relay'。" }
    Invoke-RelayTransaction $keys { param($entry) Remove-ProfileDir $entry }
    $keys.Count
}

function Remove-Relay {
    param([string]$AppType, [string]$Relay)
    $gate = Enter-SwitchLock
    try { Remove-RelayUnlocked -AppType $AppType -Relay $Relay }
    finally { Exit-SwitchLock $gate }
}
