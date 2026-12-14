# UI
# ============================================================================

function Import-SwitchView {
    if ("ApiSwitch.Desktop" -as [type]) { return }
    $references = @("System.Windows.Forms", "System.Drawing", "System")
    if ($PSVersionTable.PSEdition -eq "Core") {
        $references = @("System.Windows.Forms", "System.Windows.Forms.Primitives", "System.Drawing.Common",
            "System.Drawing.Primitives", "System.ComponentModel", "System.ComponentModel.Primitives",
            "System.ComponentModel.TypeConverter", "System.Runtime.InteropServices")
        foreach ($name in "System.Private.Windows.Core", "System.Private.Windows.GdiPlus") {
            if (Test-Path -LiteralPath (Join-Path $PSHOME "$name.dll")) { $references += $name }
        }
    }
    Add-Type -Path (Join-Path $script:ToolDir "src\Desktop.cs") -ReferencedAssemblies $references
}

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
        $bg = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 0, 121, 110))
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
    $boldFont = $null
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
    $script:prefs = Read-DesktopPreferences
    $script:stayInTray = $script:prefs.Tray
    $script:dirty = $script:rendering = $script:editing = $false
    $script:switching = $false
    $script:pending = @{}
    $script:restartHint = @{}
    $script:details = ""
    $script:filter = ""
    $script:ignoreSearch = $false
    $script:forceExit = $false
    $script:trayTipShown = $false

    # File, registry and network work runs in one background runspace so the window never freezes.
    $script:worker = [runspacefactory]::CreateRunspace()
    $script:worker.Open()

    Import-SwitchView
    $form = [ApiSwitch.Desktop]::new($script:AppVersion)
    $form.RestoreLayout($script:prefs.Width, $script:prefs.Height, $script:prefs.Sidebar)
    $form.SetTheme($script:prefs.Dark)
    $boldFont = [Drawing.Font]::new($form.Font, [Drawing.FontStyle]::Bold)
    try { $appIcon = New-AppTrayIcon } catch {}
    if ($appIcon) { $form.Icon = $appIcon }
    if ($StartInTray) {
        $form.WindowState = "Minimized"
        $form.ShowInTaskbar = $false
    }
    $tree = $form.Tree
    $status = $form.Status
    $comboApp = $form.App
    $comboModel = $form.Model
    $autoModel = "自动选择最新模型"
    $textRelay = $form.Relay
    $textBase = $form.BaseUrl
    $textGroup = $form.Group
    $textKey = $form.Secret
    $btnEye = $form.Eye
    $btnTestAll = $form.TestAll
    $btnReload = $form.Reload
    $btnSave = $form.Save
    $btnCancel = $form.CancelEdit
    $btnTest = $form.Test
    $btnUse = $form.UseKey
    $menu = New-Object Windows.Forms.ContextMenuStrip
    $menu.Font = $form.Font

    $trayMenu = New-Object Windows.Forms.ContextMenuStrip
    $trayMenu.Font = $form.Font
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
    # An explicit owner keeps confirmation dialogs above the editor even after focus changes.
    function Get-DialogOwner {
        if ($form.Visible) { return $form }
        return $null
    }

    function Show-Error([string]$Title, [string]$Message) {
        [void][ApiSwitch.Notice]::Ask((Get-DialogOwner), $Title, "", $Message, "error", "", "知道了", "")
    }

    # Any error escaping an event handler: show where it happened instead of the generic WinForms dialog.
    # (The exception mode itself is set at the top of Start-Ui, before any control exists.)
    [Windows.Forms.Application]::add_ThreadException({
        param($sender, $e)
        $ex = $e.Exception
        $where = if ($ex.ErrorRecord) { "`r`n`r`n$($ex.ErrorRecord.InvocationInfo.PositionMessage)`r`n$($ex.ErrorRecord.ScriptStackTrace)" } else { "`r`n`r`n$($ex.StackTrace)" }
        [void][ApiSwitch.Notice]::Ask((Get-DialogOwner), "内部错误", "", $ex.Message, "error", "", "知道了", $where.Trim())
    })

    function Save-Preferences {
        if ($form.WindowState -eq "Normal") {
            $script:prefs.Width = $form.Width
            $script:prefs.Height = $form.Height
            $script:prefs.Sidebar = $form.SidebarWidth
        }
        try { Write-DesktopPreferences $script:prefs }
        catch { $form.ShowNotice("界面偏好保存失败。", $false, $false) }
    }

    function Notify-Result([string]$Message, [string]$Details = "", [bool]$Keep = $false) {
        $script:details = $Details
        $form.ShowNotice($Message, !$Keep, [bool]$Details)
        if (!$form.Visible -and $trayIcon.Visible -and $Message) {
            try { $trayIcon.ShowBalloonTip(2400, "API Switch", $Message, [Windows.Forms.ToolTipIcon]::Info) } catch {}
        }
    }

    function Set-Busy([bool]$Busy, [string]$Text = "") {
        if ($Busy) {
            if ($script:keyVisible) { $btnEye.PerformClick() }
            $form.ShowNotice($Text,$false,$false)
        } else {
            $script:switching = $false
            $form.ShowNotice("",$false,$false)
        }
        $form.UseWaitCursor = $Busy
        Update-Buttons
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

    function Get-HealthLabel($Test) {
        if (-not $Test) { return "未测试" }
        if ($Test.ok) { return "正常" }
        (Format-ProbeStatus $Test) -replace '^[✘⚠] ', '' -replace ' [(].+[)]$', ''
    }

    function Confirm-Discard {
        if (!$script:dirty) { return $true }
        if (!$form.Visible) { Restore-FromTray }
        if (![ApiSwitch.Notice]::Ask($form,"未保存的修改","","继续操作会丢失当前尚未保存的修改。","warning","放弃修改","继续编辑","")) { return $false }
        $script:dirty = $false
        return $true
    }

    function Set-Filter([string]$Query) {
        $script:ignoreSearch = $true
        try { $form.Search.Text = $Query; $script:filter = $Query }
        finally { $script:ignoreSearch = $false }
    }

    function Set-ExpandedState($Node, [bool]$Expanded) {
        if ($script:rendering -or $script:filter -or !$Node.Name) { return }
        $names = @($script:prefs.Collapsed | Where-Object { $_ -ne $Node.Name })
        if (!$Expanded) { $names += $Node.Name }
        $script:prefs.Collapsed = $names
    }

    function Render-Tree([switch]$KeepEditor) {
        $script:rendering = $true
        $visible = 0
        $query = $script:filter
        $tree.BeginUpdate()
        $select = $initial = $firstKey = $null
        try {
            $tree.Nodes.Clear()
            foreach ($app in @("codex", "claudecode")) {
                $relays = @(Get-Relays $app)
                $relays = @($relays | Sort-Object @{ Expression = { @($_.Keys | Where-Object { $_.profile_key -in $script:prefs.Pins }).Count -gt 0 }; Descending=$true }, Relay)
                $count = [int]($relays | ForEach-Object { $_.Keys.Count } | Measure-Object -Sum).Sum
                $name = Get-AppDisplayName $app
                $toolNode = [ApiSwitch.RouteNode]::new("$name   ($count 个 Key)", $name, "$count 个 Key", $app, 0, $false)
                $toolNode.Name = $app
                [void]$tree.Nodes.Add($toolNode)
                $toolNode.Tag = @{ Type = "tool"; App = $app }
                foreach ($r in $relays) {
                    $keys = @($r.Keys | Where-Object {
                        !$query -or "$name $($r.Relay) $($_.group) $($_.base_url) $($_.model)".IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0
                    } | Sort-Object @{Expression = { $_.profile_key -in $script:prefs.Pins }; Descending=$true }, group)
                    if (!$keys.Count) { continue }
                    $visible += $keys.Count
                    $tested = @($r.Keys | Where-Object { $_.last_test }).Count
                    $ok = @($r.Keys | Where-Object { $_.last_test.ok }).Count
                    $total = $r.Keys.Count
                    $state = if (!$tested) { 0 } elseif ($ok -eq $total) { 1 } elseif (!$ok -and $tested -eq $total) { -1 } else { -2 }
                    $flag = if ($tested) { "$ok/$total" } else { "" }
                    $relayNode = [ApiSwitch.RouteNode]::new($r.Relay, $r.Relay, $flag, "server", $state, $false)
                    [void]$toolNode.Nodes.Add($relayNode)
                    $relayNode.Name = "$app/$($r.Relay)"
                    $relayNode.Tag = @{ Type = "relay"; App = $app; Relay = $r.Relay }
                    $relayNode.ToolTipText = "$($r.Relay)    $($r.BaseUrl)"
                    foreach ($p in $keys) {
                        $active = $p.profile_key -eq $script:activeKeys[$app] -and $p.profile_key -ne $script:pending[$app]
                        $test = $p.last_test
                        $text = "{0}{1}   {2}" -f $(if ($active) { "● " } else { "" }), $p.group, (Format-ProbeStatus $test)
                        $state = if (!$test) { 0 } elseif ($test.ok) { 1 } else { -1 }
                        $note = if ($test.ok) { "$($test.ms) ms" } else { Get-HealthLabel $test }
                        $keyNode = [ApiSwitch.RouteNode]::new($text, $p.group, $note, "key", $state, $active)
                        $keyNode.Pinned = $p.profile_key -in $script:prefs.Pins
                        [void]$relayNode.Nodes.Add($keyNode)
                        $keyNode.Tag = @{ Type = "key"; App = $app; Relay = $r.Relay; Key = $p.profile_key }
                        if (!$firstKey) { $firstKey = $keyNode }
                        if ($active -and !$initial) { $initial = $keyNode }
                        if ($script:sel -and $script:sel.Key -eq $p.profile_key) { $select = $keyNode }
                    }
                    if ($query -or $relayNode.Name -notin $script:prefs.Collapsed) { $relayNode.Expand() }
                    if ($script:sel.Type -eq "relay" -and $script:sel.App -eq $app -and $script:sel.Relay -ieq $r.Relay) { $select = $relayNode }
                }
                if ($query -or $app -notin $script:prefs.Collapsed) { $toolNode.Expand() }
                if ($script:sel.Type -eq "tool" -and $script:sel.App -eq $app) { $select = $toolNode }
            }
            if (!$select -and (!$KeepEditor -or !$script:dirty)) { $select = if ($initial) { $initial } else { $firstKey } }
            if ($select -and (!$select.Parent -or ($select.Parent.IsExpanded -and (!$select.Parent.Parent -or $select.Parent.Parent.IsExpanded)))) {
                $tree.SelectedNode = $select
                $select.EnsureVisible()
            }
        } finally { $tree.EndUpdate(); $script:rendering = $false }
        $form.SetCount($script:profiles.Count,$visible)
        if ($KeepEditor) {
            if (!$script:dirty) {
                if ($query -and !$visible) {
                    $script:sel = $null
                    $script:mode = "filter"
                    Reset-KeyEntry
                    $form.ShowPage("filter","线路管理","没有匹配的线路",$false,$true,$false)
                    $form.SetNotes("试试中转站、分组、地址或模型名称。按 Esc 清除筛选。")
                    Update-Buttons
                } elseif ($select -and $select.Tag -ne $script:sel) { Show-Detail $select.Tag }
                Notify-Result ""
            }
            return
        }
        Show-Detail $select.Tag
        $summary = foreach ($app in @("codex", "claudecode")) {
            $p = Find-ProfileByKey $script:profiles $script:activeKeys[$app]
            $text = if ($p) { "$($p.relay) / $($p.group)" } else { "未确认" }
            if ($p -and $p.profile_key -eq $script:pending[$app]) { $text += "  ·  模型待应用" }
            $model = if ($p -and $app -eq "codex") { $script:configuredModel } else { "" }
            $form.SetSummary([int]($app -eq "claudecode"), $text, $model)
            if ($model) { $text += " ($model)" }
            "{0}: {1}" -f (Get-AppDisplayName $app), $text
        }
        $tipText = "api_switch`r`n" + ($summary -join "`r`n")
        $trayIcon.Text = if ($tipText.Length -gt 63) { $tipText.Substring(0, 63) } else { $tipText }
        Rebuild-TrayMenu
    }

    function Refresh-Data([string]$Message = "", [switch]$Import, [string]$Details = "", [bool]$Keep = $false, [string]$AppliedRevision = "") {
        $ctx = @{Message=$Message; Details=$Details; Import=[bool]$Import; Keep=$Keep; Revision=$AppliedRevision; Target=$script:sel}
        Invoke-Background -BusyText "正在读取配置…" -Arguments @([bool]$Import) -Context $ctx -Work {
            param($doImport)
            Get-DesktopSnapshot $doImport
        } -Done {
            param($result, $err, $ctx)
            if ($err) { Show-Error "读取配置失败" $err; return }
            $script:profiles = @($result.Profiles)
            $script:configuredModel = $result.Model
            $script:activeKeys = $result.Active
            $script:selectionRevisions = $result.Revisions
            $script:pending = $result.Pending
            Render-Tree
            if ($ctx.Import) { $ctx.Message = "已导入 $($result.Imported) 个新分组" }
            Notify-Result $ctx.Message $ctx.Details $ctx.Keep
            if ($ctx.Revision) {
                $app = $ctx.Target.App
                if ($ctx.Revision -cne $result.Revisions[$app] -or $ctx.Target.Key -cne $result.Active[$app] -or
                    $ctx.Target.Key -eq $result.Pending[$app]) {
                    Notify-Result "线路已变更，已取消重启提示。" "" $true
                    return
                }
                Request-Restart -AfterApply -Profile (Find-ProfileByKey $script:profiles $ctx.Target.Key)
            }
        }
    }
    # ---- detail panel modes ---------------------------------------------------
    function Set-KeyVisibility([bool]$Visible) {
        $script:keyVisible = $Visible
        $textKey.UseSystemPasswordChar = -not $Visible
        $form.SetEye($Visible)
    }

    function Fill-ModelCombo($Profile) {
        $comboModel.Items.Clear()
        [void]$comboModel.Items.Add($autoModel)
        if ($Profile -and $Profile.last_test) { foreach ($m in @($Profile.last_test.models)) { [void]$comboModel.Items.Add($m) } }
        $comboModel.Text = if ($Profile -and $Profile.model) { $Profile.model } else { $autoModel }
    }

    function Update-Buttons {
        $busy = $null -ne $script:job
        $key = $script:mode -eq "key"
        $adding = $script:mode -in @("new-key","new-relay")
        $matched = $key -and $script:sel.Key -eq $script:activeKeys[$script:sel.App]
        $pending = $key -and $script:sel.Key -eq $script:pending[$script:sel.App]
        $action = Get-RouteAction $script:dirty $matched $pending $adding
        $form.SetAction($script:dirty, $pending, $action, $busy, $script:switching)
        $btnTestAll.Enabled = !$busy -and $script:profiles.Count -gt 0
    }

    function Update-Draft {
        if ($script:editing -or $script:rendering -or $script:job) { return }
        $changed = switch ($script:mode) {
            "key" {
                $p = Get-SelectedProfile
                $typed = $textKey.Text.Trim()
                ($textGroup.Text.Trim() -cne $p.group -or ($typed -and $typed -cne $p.api_key) -or
                    ($p.app_type -eq "codex" -and (Get-ModelInput) -cne $p.model))
            }
            "relay" {
                $r = @(Get-RelayProfiles $script:profiles $script:sel.App $script:sel.Relay)[0]
                ($textRelay.Text.Trim() -cne $r.relay -or $textBase.Text.Trim() -cne $r.base_url)
            }
            "new-key" { [bool]($textGroup.Text -or $textKey.Text -or (Get-ModelInput)) }
            "new-relay" { [bool]($textRelay.Text -or $textBase.Text -or $textGroup.Text -cne "默认" -or $textKey.Text -or (Get-ModelInput) -or $comboApp.Text -ne $script:startApp) }
            default { $false }
        }
        if ($script:dirty -ne $changed) {
            $script:dirty = $changed
            Update-Buttons
        }
        if ($script:details) { Notify-Result "" }
    }

    function Get-SelectedProfile { if ($script:sel -and $script:sel.Key) { Find-ProfileByKey $script:profiles $script:sel.Key } }

    function Reset-KeyEntry {
        $script:keyAutoFilled = $false
        $textKey.Clear()
        Set-KeyVisibility $false
    }

    function Show-Detail($Tag) {
        $script:editing = $true
        $script:dirty = $false
        try { Set-DetailFields $Tag }
        finally { $script:editing = $false; Update-Buttons }
    }

    function Set-DetailFields($Tag) {
        $script:sel = $Tag
        Reset-KeyEntry
        if ($null -eq $Tag) {
            $script:mode = "none"
            $form.ShowPage("none", "API Switch", "线路管理", $false, $true, $true)
            Update-Buttons
            return
        }
        $script:mode = $Tag.Type
        $appName = Get-AppDisplayName $Tag.App
        $codex = $Tag.App -eq "codex"
        if ($Tag.Type -eq "tool") {
            $relays = @(Get-Relays $Tag.App)
            $form.ShowPage("tool", "线路管理", $appName, $false, $codex, ($relays.Count -eq 0))
            $form.SetNotes((@($relays | ForEach-Object { "$($_.Relay)    ·    $($_.Keys.Count) 个 Key    ·    $($_.BaseUrl)" }) -join "`r`n`r`n"))
        } elseif ($Tag.Type -eq "relay") {
            $r = @(Get-Relays $Tag.App | Where-Object { $_.Relay -ieq $Tag.Relay })[0]
            $form.ShowPage("relay", "$appName    /    中转站", $r.Relay, $false, $codex, $false)
            $textRelay.Text = $r.Relay
            $textBase.Text = $r.BaseUrl
            $lines = @("修改名称或地址会影响此中转站下的全部 $($r.Keys.Count) 个 Key。", "")
            $lines += @($r.Keys | ForEach-Object { "$($_.group)      $(Format-ProbeStatus $_.last_test)" })
            $form.SetNotes(($lines -join "`r`n"))
        } else {
            $p = Get-SelectedProfile
            $matched = $p.profile_key -eq $script:activeKeys[$p.app_type] -and $p.profile_key -ne $script:pending[$p.app_type]
            $form.ShowPage("key", "$appName    /    $($p.relay)", $p.group, $matched, $codex, $false)
            $textBase.Text = $p.base_url
            $textGroup.Text = $p.group
            Fill-ModelCombo $p
            $test = $p.last_test
            $time = $latency = ""
            if ($test) {
                $at = ConvertTo-IsoString $test.at
                if ($at) { try { $time = ([datetime]$at).ToString("yyyy-MM-dd  HH:mm") } catch {} }
                if ($null -ne $test.ms) { $latency = "$($test.ms) ms" }
            }
            $health = if (!$test) { 0 } elseif ($test.ok) { 1 } else { -1 }
            $lines = @()
            if ($health -lt 0) { $lines += $test.error }
            if ($codex) {
                $effective = Get-EffectiveModel $p
                $lines += if ($effective) { "切换时使用 $effective" } else { "切换时自动获取最新模型" }
            } else {
                $lines += "切换时自动更新 Claude Code 的模型别名"
                if ($test.ok) {
                    $map = Get-ClaudeModelMap @($test.models)
                    foreach ($family in $map.Keys) { $lines += "$family   →   $($map[$family])" }
                }
            }
            if ($matched) {
                $lines[0] += if ($script:restartHint[$p.profile_key]) { "    ·    自检发现旧进程，建议重启" } else { "    ·    现有会话可能需要重启" }
            }
            if ($p.latencies.Count -gt 1) { $lines += "最近成功响应（ms）   " + ($p.latencies -join "   ·   ") }
            $form.ShowReport($time, (Get-HealthLabel $test), $health, $latency, $test.quota, $test.latest, ($lines -join "`r`n"))
        }
        Update-Buttons
    }

    function Start-Adding([string]$Kind) {
        if ($script:job -or !(Confirm-Discard)) { return }
        $script:editing = $true
        try {
            Notify-Result ""
            if ($Kind -eq "relay") { Start-NewRelay } else { Start-NewKey }
        } finally { $script:editing = $false; Update-Buttons }
    }

    function Start-NewRelay {
        $app = if ($script:sel) { $script:sel.App } else { "codex" }
        $script:mode = "new-relay"
        Reset-KeyEntry
        $form.ShowPage("new-relay", "线路管理    /    中转站", "新增中转站", $false, ($app -eq "codex"), $false)
        $script:startApp = Get-AppDisplayName $app
        $comboApp.SelectedItem = $script:startApp
        $textRelay.Text = ""; $textBase.Text = ""; $textGroup.Text = "默认"
        Fill-ModelCombo $null
        $form.SetNotes("中转站名称可留空。保存前可以先测试地址和 Key 是否可用。")
        Update-Buttons
        [void]$textBase.Focus()
    }

    function Start-NewKey {
        if (-not $script:sel -or $script:sel.Type -notin @("relay", "key")) { Show-Error "api_switch" "请先在左侧选择一个中转站。"; return }
        $r = @(Get-Relays $script:sel.App | Where-Object { $_.Relay -ieq $script:sel.Relay })[0]
        $script:mode = "new-key"
        Reset-KeyEntry
        $form.ShowPage("new-key", "$(Get-AppDisplayName $r.App)    /    $($r.Relay)", "新增 Key", $false, ($r.App -eq "codex"), $false)
        $textRelay.Text = $r.Relay; $textBase.Text = $r.BaseUrl; $textGroup.Text = ""
        Fill-ModelCombo $null
        $form.SetNotes("用分组名区分同一中转站下的不同渠道，每个分组独立保存一个 Key。")
        Update-Buttons
        [void]$textGroup.Focus()
    }

    function Get-ModelInput {
        $m = $comboModel.Text.Trim()
        if ($m -eq $autoModel) { "" } else { $m }
    }
    # ---- actions --------------------------------------------------------------
    function Remember-Route($Tag) {
        $old = $script:activeKeys[$Tag.App]
        $ids = @($Tag.Key)
        if ($old -and $old -ne $Tag.Key) { $ids += $old }
        $script:prefs.Recent = @($ids + @($script:prefs.Recent | Where-Object { $_ -notin $ids }) | Select-Object -First 16)
        $script:restartHint.Remove($Tag.Key)
        Save-Preferences
    }

    function Select-AfterWrite($Tag) {
        $script:sel = $Tag
        $script:dirty = $false
        Set-Filter ""
        $script:prefs.Collapsed = @($script:prefs.Collapsed | Where-Object { $_ -ne $Tag.App -and $_ -ne "$($Tag.App)/$($Tag.Relay)" })
    }

    function Invoke-Save([switch]$Apply) {
        $m = $script:mode
        $app = if ($m -eq "new-relay") { Normalize-AppType $comboApp.Text } else { $script:sel.App }
        $f = [pscustomobject]@{
            Mode=$m; App=$app; Relay=$textRelay.Text.Trim(); OldRelay=$script:sel.Relay
            BaseUrl=$textBase.Text.Trim(); Group=$textGroup.Text.Trim(); ApiKey=$textKey.Text
            Model=Get-ModelInput; ProfileKey=$script:sel.Key; Revision=(Get-SelectedProfile).revision
            RelayVersion = if ($m -eq "relay") { (@(Get-RelayProfiles $script:profiles $app $script:sel.Relay | ForEach-Object { $_.revision } | Sort-Object) -join "/") }
        }
        if ($m -eq "new-relay" -and !$f.Relay -and $f.BaseUrl) { $f.Relay = Get-RelayNameFromUrl $f.BaseUrl }
        $script:switching = [bool]$Apply
        $label = if ($Apply) { "正在保存并切换…" } else { "正在保存…" }
        Invoke-Background -BusyText $label -Arguments @($f,[bool]$Apply) -Work {
            param($edit,$apply)
            Submit-DesktopEdit $edit $apply
        } -Done {
            param($r,$err)
            if ($err) { Show-Error "保存失败" $err; return }
            Select-AfterWrite $r.Sel
            if ($r.Applied) { Remember-Route $r.Sel }
            if ($r.Error) { Show-Error "已保存，切换失败" $r.Error }
            Refresh-Data $r.Message -AppliedRevision $r.SelectionRevision
        }
    }

    function Invoke-Delete {
        if (!(Confirm-Discard)) { return }
        Show-Detail $script:sel
        if ($script:mode -eq "relay") {
            $r = @(Get-Relays $script:sel.App | Where-Object { $_.Relay -ieq $script:sel.Relay })[0]
            $q = "删除中转站 '$($r.Relay)' 和它下面的全部 $($r.Keys.Count) 个 Key？`r`n只删除 api_switch 保存的记录，不会改动当前 Codex / Claude Code 的配置文件。"
            if (@($r.Keys.profile_key) -contains $script:activeKeys[$r.App]) { $q += "`r`n如需恢复，可在「新增」中导入当前配置。" }
            if (![ApiSwitch.Notice]::Ask((Get-DialogOwner),"删除中转站","",$q,"error","确认删除","取消","")) { return }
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
        $extra = if ($p.profile_key -eq $script:activeKeys[$p.app_type]) { "`r`n这是当前配置。删除记录不会停用它，可从「新增」菜单重新导入当前配置。" } else { "" }
        if (![ApiSwitch.Notice]::Ask((Get-DialogOwner),"删除分组","","删除 $($p.relay) / $($p.group)？$extra","error","确认删除","取消","")) { return }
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
        if ($script:dirty -and !(Confirm-Discard)) { return }
        if ($script:mode -in @("new-key","new-relay","key","relay")) { Show-Detail $script:sel }
        if (@($Keys).Count -eq 0) { Show-Error "测试" "没有可测试的 Key。"; return }
        Invoke-Background -BusyText "正在测试 $Label（$(@($Keys).Count) 个 Key）..." -Arguments @(, $Keys) -Context $Label -Work {
            param($keys); , @(Test-Profiles -ProfileKeys $keys)
        } -Done {
            param($rows, $err, $label)
            if ($err) { Show-Error "测试失败" $err; return }
            $rows = @($rows)
            $bad = @($rows | Where-Object { -not $_.Probe.ok }).Count
            $summary = "正常 $($rows.Count - $bad) 个，异常 $bad 个"
            $details = if ($rows.Count -eq 1) { Format-ProbeReport $rows[0].Probe $rows[0].Profile } else { Format-TestSummary $rows }
            Refresh-Data "测试完成    $summary" -Details $details
        }
    }

    function Invoke-TestForm {
        # New relay / new key: test what's typed, without saving.
        $f = [pscustomobject]@{
            App = if ($script:mode -eq "new-relay") { Normalize-AppType ([string]$comboApp.SelectedItem) } else { $script:sel.App }
            BaseUrl = $textBase.Text.Trim(); ApiKey = $textKey.Text.Trim()
        }
        if ($script:mode -eq "key" -and !$f.ApiKey) { $f.ApiKey = (Get-SelectedProfile).api_key }
        if (!$f.ApiKey) { Show-Error "无法测试" "请输入 API Key。"; return }
        Invoke-Background -BusyText "正在测试填写的配置…" -Arguments @($f) -Context $f -Work {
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
            $detail = Format-ProbeReport $probe
            $short = if ($probe.ok) { "连接正常    $($probe.ms) ms    $($probe.latest)" } else { Get-HealthLabel $probe }
            Notify-Result "未保存的配置    $short" $detail
        }
    }
    function Invoke-SwitchProfileKey([string]$ProfileKey) {
        $p = Find-ProfileByKey $script:profiles $ProfileKey
        if (-not $p) { return }
        if (!(Confirm-Discard)) { return }
        Show-Detail $script:sel
        $script:switching = $true
        Invoke-Background -BusyText "正在切换到 $($p.relay) / $($p.group) ..." -Arguments @($p.profile_key,$p.revision) -Work {
            param($key,$revision)
            $p = Find-ProfileByKey (Read-AllProfiles) $key
            if (!$p -or $p.revision -cne $revision) { throw "线路已变更，请先刷新。" }
            $r = Use-Profile $p
            [pscustomobject]@{ Profile = $p; Result = $r }
        } -Done {
            param($x, $err)
            if ($err) {
                # A rejected switch can still have persisted a newer probe revision.
                Show-Error "切换失败" $err
                Refresh-Data "切换失败，请检查最近测试结果。"
                return
            }
            $p = $x.Profile; $r = $x.Result
            $model = if ($r.Model) { "，模型 $($r.Model)" } else { "" }
            $msg = "已切换 $(Get-AppDisplayName $r.AppType) 到 $($p.relay) / $($p.group)$model。"
            $tag = @{ Type="key"; App=$p.app_type; Relay=$p.relay; Key=$p.profile_key }
            Select-AfterWrite $tag
            Remember-Route $tag
            if ($r.Note) { $msg += " $($r.Note)" }
            Refresh-Data $msg -Keep ([bool]$r.Note) -AppliedRevision $r.SelectionRevision
        }
    }

    function Rebuild-TrayMenu {
        while ($trayMenu.Items.Count) { $trayMenu.Items[0].Dispose() }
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
                $item.Checked = ($p.profile_key -eq $script:activeKeys[$app] -and $p.profile_key -ne $script:pending[$app])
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
        $miTestAll.Enabled = $script:profiles.Count -gt 0
        $miTestAll.add_Click({ if ($null -eq $script:job) { Invoke-TestKeys @($script:profiles | ForEach-Object { $_.profile_key }) "全部" } })
        [void]$trayMenu.Items.Add($miTestAll)

        $miOpen = New-Object Windows.Forms.ToolStripMenuItem("打开主界面")
        $miOpen.Font = $boldFont
        $miOpen.add_Click({ Restore-FromTray })
        [void]$trayMenu.Items.Add($miOpen)

        $miExit = New-Object Windows.Forms.ToolStripMenuItem("退出程序")
        $miExit.add_Click({
            Exit-SwitchWindow
        })
        [void]$trayMenu.Items.Add($miExit)
    }

    # ---- wiring ---------------------------------------------------------------
    $tree.add_BeforeSelect({
        if (!$script:rendering -and ($script:job -or !(Confirm-Discard))) { $_.Cancel = $true }
    })
    $tree.add_AfterSelect({
        if (!$script:rendering -and !$script:job -and $_.Node) {
            Notify-Result ""
            Show-Detail $_.Node.Tag
        }
    })
    $tree.add_AfterCollapse({ Set-ExpandedState $_.Node $false })
    $tree.add_AfterExpand({ Set-ExpandedState $_.Node $true })
    $form.Search.add_TextChanged({
        if (!$script:ignoreSearch -and !$script:dirty -and !$script:job) {
            $script:filter = $form.Search.Text.Trim()
            Render-Tree -KeepEditor
        }
    })
    $form.Search.add_KeyDown({
        if ($_.KeyCode -eq "Escape") { $form.Search.Clear(); $_.SuppressKeyPress=$true }
        if ($_.KeyCode -eq "Enter" -or $_.KeyCode -eq "Down") {
            $_.SuppressKeyPress=$true
            foreach ($root in $tree.Nodes) {
                if ($root.Nodes.Count) {
                    $tree.SelectedNode = $root.Nodes[0].Nodes[0]
                    [void]$tree.Focus()
                    break
                }
            }
        }
    })
    foreach ($editor in @($textBase,$textRelay,$textKey,$textGroup,$comboModel,$comboApp)) {
        $editor.add_TextChanged({ Update-Draft })
    }
    $form.KeyPreview = $true
    $form.add_KeyDown({
        if ($_.Control -and $_.KeyCode -eq "F" -and $form.Search.Enabled) {
            [void]$form.Search.Focus(); $form.Search.SelectAll(); $_.SuppressKeyPress=$true
        } elseif ($_.Control -and $_.KeyCode -eq "S") {
            $btnSave.PerformClick(); $_.SuppressKeyPress=$true
        } elseif ($_.KeyCode -eq "F5") { $btnReload.PerformClick(); $_.Handled=$true }
    })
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
                if ($curP -and $textKey.Text -ceq $curP.api_key) { $textKey.Text = "" }
                $script:keyAutoFilled = $false
            }
            Set-KeyVisibility $false
        }
    })
    function Hide-ToTray {
        if ($script:keyVisible) { $btnEye.PerformClick() }
        Save-Preferences
        $trayIcon.Visible = $true
        $form.Hide()
        $form.ShowInTaskbar = $false
        if (!$script:trayTipShown) {
            $script:trayTipShown = $true
            try { $trayIcon.ShowBalloonTip(2000, "API Switch", "双击托盘图标恢复窗口，右键可切换线路或退出。", [Windows.Forms.ToolTipIcon]::Info) } catch {}
        }
    }
    function Exit-SwitchWindow {
        if ($script:job) { Restore-FromTray; return }
        $script:forceExit = $true
        if ($form.IsHandleCreated) { $form.Close() } else { $appContext.ExitThread() }
    }
    $trayIcon.add_DoubleClick({ Restore-FromTray })
    $comboApp.add_SelectedIndexChanged({
        if ($script:mode -eq "new-relay") {
            $isCodex = (Normalize-AppType ([string]$comboApp.SelectedItem)) -eq "codex"
            $form.SetCodex($isCodex)
        }
    })
    $form.First.add_Click({ Start-Adding "relay" })
    $btnCancel.add_Click({ Notify-Result ""; Show-Detail $script:sel })
    $btnReload.add_Click({ Reload-Profiles })
    function Reload-Profiles([switch]$Import) {
        if ($script:job -or !(Confirm-Discard)) { return }
        Show-Detail $script:sel
        Set-Filter ""
        Refresh-Data "已刷新" -Import:$Import
    }
    $btnSave.add_Click({ Invoke-Save })
    $form.Details.add_Click({
        if ($script:details) { [void][ApiSwitch.Notice]::Ask($form,"测试详情","","","info","","关闭",$script:details) }
    })

    $btnTestAll.add_Click({ Invoke-TestKeys @($script:profiles | ForEach-Object { $_.profile_key }) "全部" })
    $btnTest.add_Click({
        switch ($script:mode) {
            "tool" { Invoke-TestKeys @($script:profiles | Where-Object { $_.app_type -eq $script:sel.App } | ForEach-Object { $_.profile_key }) (Get-AppDisplayName $script:sel.App) }
            "relay" { Invoke-TestKeys @($script:profiles | Where-Object { $_.app_type -eq $script:sel.App -and $_.relay -ieq $script:sel.Relay } | ForEach-Object { $_.profile_key }) $script:sel.Relay }
            "key" {
                if ($script:dirty) {
                    Invoke-TestForm
                } else {
                    Invoke-TestKeys @($script:sel.Key) "$($script:sel.Relay)"
                }
            }
            default { Invoke-TestForm }
        }
    })

    $btnUse.add_Click({
        if ($script:dirty -or $script:mode -in @("new-relay","new-key")) { Invoke-Save -Apply; return }
        $p = Get-SelectedProfile
        if ($p) { Invoke-SwitchProfileKey $p.profile_key }
    })

    function Invoke-Diagnostics {
        Invoke-Background -BusyText "正在自检..." -Arguments @($script:sel.Key) -Work {
            param($key)
            $p = Find-ProfileByKey (Read-AllProfiles) $key
            if ($null -eq $p) { throw "找不到配置 '$key'。" }
            Invoke-ApiSwitchSelfCheck $p
        } -Done {
            param($report, $err)
            if ($err) { Show-Error "自检失败" $err; return }
            $script:restartHint[$script:sel.Key] = $report.RestartSuggested
            Show-Detail $script:sel
            $status.Text = if ($report.Ok) { "配置自检通过" } else { "配置自检发现问题" }
            $p = Get-SelectedProfile
            $route = "$(Get-AppDisplayName $p.app_type)    ·    $($p.relay) / $($p.group)"
            [void][ApiSwitch.Notice]::Ask((Get-DialogOwner),$status.Text,$route,$report.Summary,$(if ($report.Ok) {"success"} else {"warning"}),"","关闭",$report.Report)
        }
    }

    function Request-Restart([switch]$AfterApply, $Profile = (Get-SelectedProfile)) {
        $p = $Profile
        if (!$p -or $script:dirty -or $script:job -or $p.profile_key -cne $script:activeKeys[$p.app_type] -or
            $p.profile_key -eq $script:pending[$p.app_type]) { return }
        $revision = $script:selectionRevisions[$p.app_type]
        $appName = Get-AppDisplayName $p.app_type
        $route = "$appName    ·    $($p.relay) / $($p.group)"
        $title = if ($AfterApply) { "新配置已写入" } else { "重启相关进程？" }
        $dismiss = if ($AfterApply) { "仅修改配置" } else { "取消" }
        $message = if ($AfterApply) { "新进程可读取新配置，现有会话可能仍用旧线路。`r`n`r`n" } else { "" }
        $message += "重启会强制停止匹配的 $appName、Happy 及其子进程。`r`n"
        $message += if ($p.app_type -eq "codex") { "请先保存工作。桌面版会尝试恢复，终端会话需手动重开。" } else { "请先保存工作，自检后手动重开 Claude Code。" }
        if (![ApiSwitch.Notice]::Ask((Get-DialogOwner),$title,$route,$message,$(if ($AfterApply) {"success"} else {"warning"}),"重启并自检",$dismiss,"")) { return }
        try {
            [void](Start-BackgroundRestart $p -SelectionRevision $revision)
            Notify-Result "已启动后台重启和自检，完成后将显示结果。"
        } catch {
            Show-Error "重启并自检失败" $_.Exception.Message
        }
    }
    $form.Restart.add_Click({ Request-Restart })

    function Add-MenuItem([string]$Label,[scriptblock]$Handler,[bool]$Enabled=$true,[bool]$Checked=$false,[string]$Id="") {
        $item = [Windows.Forms.ToolStripMenuItem]::new($Label)
        $item.Enabled = $Enabled
        $item.Checked = $Checked
        $item.Tag = $Id
        $item.add_Click($Handler)
        [void]$menu.Items.Add($item)
    }

    function Show-ActionMenu([string]$Kind, $Anchor, $Location) {
        if ($script:job) { return }
        while ($menu.Items.Count) { $menu.Items[0].Dispose() }
        $canAdd = $script:sel.Type -in @("key","relay")
        if ($Kind -eq "add") {
            Add-MenuItem "新增中转站" { Start-Adding "relay" }
            Add-MenuItem "新增 Key" { Start-Adding "key" } $canAdd
            Add-MenuItem "导入当前配置" { Reload-Profiles -Import }
        } elseif ($Kind -eq "settings") {
            Add-MenuItem "深色模式" {
                $script:prefs.Dark = !$script:prefs.Dark
                $form.SetTheme($script:prefs.Dark)
                Save-Preferences
            } $true $script:prefs.Dark
            Add-MenuItem "关闭窗口时驻留托盘" {
                $script:stayInTray = !$script:stayInTray
                $script:prefs.Tray = $script:stayInTray
                Save-Preferences
            } $true $script:stayInTray
            Add-MenuItem "缩到托盘" { Hide-ToTray }
            [void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
            Add-MenuItem "退出程序" { Exit-SwitchWindow }
        } else {
            $key = $script:mode -eq "key"
            $relay = $script:mode -eq "relay"
            $app = $script:sel.App
            $id = $script:sel.Key
            $active = $key -and $id -eq $script:activeKeys[$app] -and $id -ne $script:pending[$app]
            if ($key) {
                if ($active -and !$script:dirty) {
                    Add-MenuItem "重新应用" { Invoke-SwitchProfileKey $script:sel.Key }
                } else { Add-MenuItem $btnUse.Text { $btnUse.PerformClick() } }
                $isPinned = $id -in $script:prefs.Pins
                $label = if ($isPinned) { "取消置顶" } else { "收藏置顶" }
                Add-MenuItem $label {
                    $id = $script:sel.Key
                    if ($id -in $script:prefs.Pins) { $script:prefs.Pins = @($script:prefs.Pins | Where-Object { $_ -ne $id }) }
                    else { $script:prefs.Pins += $id }
                    Save-Preferences
                    Render-Tree -KeepEditor
                }
            }
            if ($key -or $relay) {
                Add-MenuItem "编辑" { if ($script:mode -eq "key") { [void]$textGroup.Focus() } else { [void]$textRelay.Focus() } }
                Add-MenuItem "新增 Key" { Start-Adding "key" }
            } else { Add-MenuItem "新增中转站" { Start-Adding "relay" } }
            Add-MenuItem $btnTest.Text { $btnTest.PerformClick() } ($btnTest.Visible -and $btnTest.Enabled)
            if ($key) {
                Add-MenuItem "配置自检" { Invoke-Diagnostics } (!$script:dirty)
                Add-MenuItem "重启并自检" { [void]$form.BeginInvoke([Action]{ Request-Restart }) } ($active -and !$script:dirty)
            }
            $recent = @(Get-RecentRoutes $script:profiles $script:prefs.Recent $app $script:activeKeys[$app] | Select-Object -First 4)
            if ($recent.Count) {
                [void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
                $prefix = "切回上一条"
                foreach ($p in $recent) {
                    $label = "$prefix    $($p.relay) / $($p.group)".Replace("&","&&")
                    Add-MenuItem $label { param($s,$e) Invoke-SwitchProfileKey $s.Tag } $true $false $p.profile_key
                    $prefix = "最近使用"
                }
            }
            if ($relay -or $key) {
                [void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
                $label = if ($relay) { "删除中转站" } else { "删除分组" }
                # Let the menu close (including its UI Automation invocation) before showing a modal prompt.
                Add-MenuItem $label { [void]$form.BeginInvoke([Action]{ Invoke-Delete }) }
            }
        }
        if ($Location) { $menu.Show($Anchor,$Location) }
        else { $menu.Show($Anchor,0,$Anchor.Height) }
    }
    $form.Options.add_Click({ Show-ActionMenu "settings" $form.Options })
    $form.AddRoute.add_Click({ Show-ActionMenu "add" $form.AddRoute })
    $form.More.add_Click({ Show-ActionMenu "more" $form.More })
    $tree.add_NodeMouseClick({
        param($sender,$e)
        if ($e.Button -ne "Right" -or $script:job) { return }
        if ($e.Node -ne $tree.SelectedNode) { $tree.SelectedNode = $e.Node }
        if ($tree.SelectedNode -eq $e.Node -and $script:mode -in @("key","relay","tool")) {
            Show-ActionMenu "more" $tree $e.Location
        }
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
            Refresh-Data
        }
    }

    $form.add_Shown({ Start-InitialLoad })
    $form.add_FormClosing({
        if ($_.CloseReason -eq [Windows.Forms.CloseReason]::UserClosing) {
            if (!$script:forceExit -and $script:stayInTray) {
                $_.Cancel = $true
                Hide-ToTray
                return
            }
            if ($script:job -or !(Confirm-Discard)) {
                $_.Cancel = $true
                $script:forceExit = $false
                return
            }
        }
        Save-Preferences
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
        try { if ($menu) { $menu.Dispose() } } catch {}
        try { if ($appIcon) { $appIcon.Dispose() } } catch {}
        try { if ($boldFont) { $boldFont.Dispose() } } catch {}
        try { if ($script:worker) { $script:worker.Dispose() } } catch {}
        try { if ($form) { $form.Dispose() } } catch {}
        try { if ($appContext) { $appContext.Dispose() } } catch {}
        try { $instanceMutex.ReleaseMutex() } catch {}
        try { $instanceMutex.Dispose() } catch {}
    }
}
