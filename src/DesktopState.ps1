# Desktop state is local to CODEX_HOME. Never persist form text, URLs, search strings or credentials.
function Read-DesktopPreferences {
    $prefs = @{ Width = 0; Height = 0; Sidebar = 0; Tray = $true; Dark = $false; Pins = @(); Recent = @(); Collapsed = @() }
    $path = Join-Path (Get-ApiSwitchRoot) "desktop.json"
    if (Test-Path -LiteralPath $path) {
        try {
            $data = Read-TextUtf8 $path | ConvertFrom-Json
            foreach ($name in "Width","Height","Sidebar") {
                if ($data.$name -is [int] -or $data.$name -is [long]) {
                    if ($data.$name -gt 0 -and $data.$name -lt 20000) { $prefs[$name] = [int]$data.$name }
                }
            }
            foreach ($name in "Tray","Dark") {
                if ($data.$name -is [bool]) { $prefs[$name] = $data.$name }
            }
            foreach ($name in "Pins","Recent","Collapsed") {
                $prefs[$name] = @($data.$name | Where-Object { $_ -is [string] -and $_.Length -le 128 })
            }
        } catch { Write-Warning "无法读取界面偏好，已采用默认布局。" }
    }
    return $prefs
}

function Write-DesktopPreferences($Prefs) {
    $data = [ordered]@{}
    foreach ($name in "Width","Height","Sidebar","Tray","Dark","Pins","Recent","Collapsed") {
        $data[$name] = $Prefs[$name]
    }
    Write-TextUtf8NoBom (Join-Path (Get-ApiSwitchRoot) "desktop.json") ($data | ConvertTo-Json -Depth 3)
}

function Get-DesktopSnapshot([bool]$Import = $false) {
    $gate = Enter-SwitchLock
    try {
        $profiles = @(Read-AllProfiles)
        $before = $profiles.Count
        if ($Import) { $profiles = @(Ensure-SeededStore) }
        $active = @{}
        $pending = @{}
        $revisions = @{}
        $model = [string](Read-CodexCurrent).model
        foreach ($app in "codex","claudecode") {
            $active[$app] = [string](Get-ActiveProfileKey $profiles $app)
            $p = Find-ProfileByKey $profiles $active[$app]
            $marker = Read-SelectionState $app
            $revisions[$app] = if ($marker.revision) { $marker.revision } else { 'legacy' }
            # A saved edit can change the URL or key, so matching the live profile may fail.
            # A marker is only a hint about what to apply, never evidence of the active route.
            # Another group may still match the old URL and key after saving this edit.
            if ($marker -and $marker.profile_key -cne $active[$app]) {
                $pending[$app] = [string]$marker.profile_key
            }
            if ($p -and $app -eq "codex") {
                $policyChanged = $marker.profile_key -eq $p.profile_key -and
                    $marker.PSObject.Properties.Name -contains "model_policy" -and $marker.model_policy -cne $p.model
                if (($p.model -and $model -cne $p.model) -or $policyChanged) { $pending[$app] = $p.profile_key }
            }
        }
        [pscustomobject]@{
            Profiles = $profiles; Active = $active; Pending = $pending; Revisions = $revisions
            Model = $model; Imported = $profiles.Count - $before
        }
    } finally { Exit-SwitchLock $gate }
}

function Get-RouteAction([bool]$Dirty, [bool]$Matched, [bool]$Pending, [bool]$Adding) {
    if ($Dirty -or $Adding) { return "保存并切换" }
    if ($Pending) { return "应用更改" }
    if ($Matched) { return "重启并自检" }
    return "切换线路"
}

function Get-RecentRoutes($Profiles, $Recent, [string]$App, [string]$Exclude) {
    foreach ($id in $Recent) {
        if ($id -eq $Exclude) { continue }
        $p = Find-ProfileByKey $Profiles $id
        if ($p -and $p.app_type -eq $App) { $p }
    }
}

function Save-DesktopEdit($Edit) {
    $gate = Enter-SwitchLock
    try {
        # An edit must not overwrite changes made by the CLI while the editor was open.
        if ($Edit.Mode -eq "key") {
            $previous = Find-ProfileByKey (Read-AllProfiles) $Edit.ProfileKey
            if (!$previous -or $previous.revision -cne $Edit.Revision) { throw "分组已在其他位置更新，请刷新后重试。" }
            return Update-KeyProfile -ProfileKey $Edit.ProfileKey -Group $Edit.Group -ApiKey $Edit.ApiKey -Model $Edit.Model
        }
        $siblings = @(Get-RelayProfiles (Read-AllProfiles) $Edit.App $Edit.OldRelay)
        if ($Edit.Mode -eq "relay") {
            $versions = @($siblings | ForEach-Object { $_.revision } | Sort-Object)
            if (!$siblings.Count -or ($versions -join "/") -cne $Edit.RelayVersion) { throw "中转站已变更，请刷新后重试。" }
            return Update-Relay -AppType $Edit.App -Relay $Edit.OldRelay -NewName $Edit.Relay -NewBaseUrl $Edit.BaseUrl
        }
        if ($Edit.Mode -eq "new-relay") {
            if (@(Get-RelayProfiles (Read-AllProfiles) $Edit.App $Edit.Relay).Count) { throw "中转站已存在，请使用「新增 Key」。" }
        } elseif ($Edit.Mode -eq "new-key") {
            if (!$siblings.Count -or !(Test-SameUrl $siblings[0].base_url $Edit.BaseUrl)) { throw "中转站已变更，请刷新后重试。" }
        } else { throw "请选择需要保存的分组。" }
        return Add-KeyProfile -AppType $Edit.App -Relay $Edit.Relay -BaseUrl $Edit.BaseUrl -Group $Edit.Group -ApiKey $Edit.ApiKey -Model $Edit.Model
    } finally { Exit-SwitchLock $gate }
}

function Submit-DesktopEdit($Edit, [bool]$Apply) {
    $p = Save-DesktopEdit $Edit
    if ($Edit.Mode -eq "relay") {
        $tail = if ($p.UrlChanged) { "请重新应用线路。" } else { "" }
        return [pscustomobject]@{ Sel = @{ Type="relay"; App=$Edit.App; Relay=$p.Relay }; Message="已保存中转站 $($p.Relay)。$tail" }
    }
    $outcome = [pscustomobject]@{
        Sel = @{ Type="key"; App=$p.app_type; Relay=$p.relay; Key=$p.profile_key }
        Message = "已保存 $($p.relay) / $($p.group)"; Applied = $false; Error = ""; SelectionRevision = ""
    }
    if ($Apply) {
        # Use exactly the saved revision. Do not hold the write lock during network I/O.
        try {
            $result = Use-Profile $p
            $outcome.Applied = $true
            $outcome.SelectionRevision = $result.SelectionRevision
            $outcome.Message = "已保存并切换到 $($p.relay) / $($p.group)  $($result.Note)"
        } catch { $outcome.Error = "分组已保存，但切换失败。$($_.Exception.Message)" }
    }
    return $outcome
}
