function Invoke-UseProfileUnlocked {
    param($Profile, $Probe)
    $appType = Normalize-AppType $Profile.app_type
    $note = ""
    if ($null -ne $Probe) {
        $saved = Save-ProbeResult $Profile.profile_key $probe -ExpectedProfile $Profile
        if ($saved) {
            $Profile.last_test = $saved.last_test
            $Profile.last_success = $saved.last_success
            Set-NoteProperty $Profile "revision" $saved.revision
        } elseif ($probe.ok) {
            $Profile.last_success = $probe
        }
        if (-not $probe.ok) {
            $temporary = $probe.status -eq "server" -or ($probe.status -eq "url" -and $probe.code -eq 0)
            if (-not $temporary -or -not $Profile.last_success) {
                throw "未切换供应商。模型列表检查失败（$($probe.error)）。"
            }
            $note = "模型列表获取失败，使用此分组上次成功测试的模型。"
        }
    } else {
        $note = "已使用手动固定模型，未验证在线状态。"
    }
    if ($appType -eq "codex") {
        $model = Get-EffectiveModel $Profile
        if ([string]::IsNullOrWhiteSpace($model)) { throw "未获得适用的 Codex 主模型，未切换供应商。" }
        $target = Invoke-CodexCommit $Profile $model
    } else {
        $modelMap = Get-ClaudeModelMap @($Profile.last_success.models)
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
        SelectionRevision = ""
    }
}

function Use-Profile {
    param($Profile)
    Normalize-Profile $Profile | Out-Null
    $appType = Normalize-AppType $Profile.app_type
    $probe = $null
    $ticket = [guid]::NewGuid().ToString('N')
    $pending = Join-Path (Get-ApiSwitchRoot) ("pending-" + $appType + ".txt")
    $gate = Enter-SwitchLock
    try {
        Ensure-Dir (Get-ApiSwitchRoot)
        Write-TextUtf8NoBom $pending $ticket
    } finally { Exit-SwitchLock $gate }
    if ($appType -eq "claudecode" -or [string]::IsNullOrWhiteSpace([string]$Profile.model)) {
        $timeout = if ($appType -eq "codex") { 8 } else { 15 }
        $probe = Invoke-ProviderProbe -AppType $appType -BaseUrl $Profile.base_url -ApiKey $Profile.api_key -TimeoutSec $timeout
    }
    $gate = Enter-SwitchLock 60
    try {
        if ((Read-TextUtf8 $pending) -cne $ticket) { throw '新的切换请求已取代本次操作。' }
        if ($Profile._source_config_path) {
            $fresh = Read-ProfileSnapshot $Profile.profile_key @($Profile)
            if (!$fresh -or $fresh.revision -cne $Profile.revision -or $fresh.model -cne $Profile.model -or
                $fresh.api_key -cne $Profile.api_key -or $fresh.base_url -cne $Profile.base_url) {
                throw '线路已修改或删除，已取消切换。'
            }
        }
        $result = Invoke-UseProfileUnlocked $Profile $probe
        try {
            $result.SelectionRevision = Save-SelectionState $result.AppType $result.ProfileKey -ModelPolicy $Profile.model -PassThru
        }
        catch {
            $warning = "配置已写入，但无法保存分组选择标记。当前配置可继续使用，请修复 api_switch 存档目录的写入权限。"
            $result.Note = if ($result.Note) { $result.Note + " " + $warning } else { $warning }
        }
        $result
    } finally { Exit-SwitchLock $gate }
}

function Ensure-SeededStoreUnlocked {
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
        if (@($sameUrl | Where-Object { $_.api_key -ceq $current.api_key }).Count) { continue }
        if ($sameUrl.Count -gt 0) {
            $relay = $sameUrl[0].relay
        } else {
            $names = @($profiles | Where-Object { $_.app_type -eq $current.app_type } | ForEach-Object { $_.relay })
            $relay = Get-UniqueName $names (Get-RelayNameFromUrl $current.base_url)
        }
        $groups = @(Get-RelayProfiles $profiles $current.app_type $relay | ForEach-Object { $_.group })
        $imported = Add-KeyProfile -AppType $current.app_type -Relay $relay -BaseUrl $(if ($sameUrl.Count -gt 0) { $sameUrl[0].base_url } else { $current.base_url }) `
            -Group (Get-UniqueName $groups "导入") -ApiKey $current.api_key
        try { Save-SelectionState $current.app_type $imported.profile_key }
        catch { Write-Warning "线路已导入，但选择标记未保存。相同地址和密钥的重复分组将显示为未确认。" }
        $profiles = Read-AllProfiles
        $changed = $true
    }
    $profiles
}

function Ensure-SeededStore {
    $gate = Enter-SwitchLock
    try { Ensure-SeededStoreUnlocked }
    finally { Exit-SwitchLock $gate }
}

function Get-ActiveProfileKey {
    param($Profiles, [string]$AppType)
    $appNorm = Normalize-AppType $AppType
    $current = if ($appNorm -eq "codex") { Read-CodexCurrent } else { Read-ClaudeCurrent }
    if ($null -eq $current -or [string]::IsNullOrWhiteSpace($current.api_key)) { return "" }
    $matches = @()
    foreach ($p in @($Profiles)) {
        if ((Normalize-AppType $p.app_type) -ne $appNorm) { continue }
        if (-not (Test-SameUrl $p.base_url $current.base_url)) { continue }
        if ([string]$p.api_key -cne [string]$current.api_key) { continue }
        $matches += $p
    }
    if ($matches.Count -eq 0) { return "" }
    $marker = Read-SelectionState $appNorm
    if ($marker -and @($matches | Where-Object { $_.profile_key -ceq $marker.profile_key }).Count -eq 1) {
        return [string]$marker.profile_key
    }
    $modelMatches = @($matches | Where-Object {
        -not [string]::IsNullOrWhiteSpace([string]$_.model) -and [string]$_.model -ceq [string]$current.model
    })
    if ($modelMatches.Count -eq 1) { return [string]$modelMatches[0].profile_key }
    if ($matches.Count -eq 1) { return [string]$matches[0].profile_key }
    ""
}
