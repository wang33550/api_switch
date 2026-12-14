# UI smoke test: drives the real window through UI Automation against a sandbox CODEX_HOME / CLAUDE_HOME
# and a local mock relay. Covers add relay, add key, edit key, test one, test all, delete key, delete relay.
#   powershell -NoProfile -STA -File .\tests\ui-smoke.ps1
param([int]$TimeoutSec = 20)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$uiWatch = [Diagnostics.Stopwatch]::StartNew()
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$A = [Windows.Automation.AutomationElement]; $T = [Windows.Automation.TreeScope]; $CT = [Windows.Automation.ControlType]
$fail = [System.Collections.Generic.List[string]]::new()
function Check([bool]$ok, [string]$msg) { if ($ok) { Write-Host "  ok   $msg" } else { Write-Host "  FAIL $msg"; $fail.Add($msg) } }
# Full type names: these helpers also run inside Wait-Until script blocks, where $A / $T may not resolve.
function Cond($prop, $val) { New-Object Windows.Automation.PropertyCondition($prop, $val) }
function All($root, $type) {
    @($root.FindAll([Windows.Automation.TreeScope]::Descendants, (Cond ([Windows.Automation.AutomationElement]::ControlTypeProperty) $type)))
}
function Wait-Until([scriptblock]$Test, [int]$Sec = $TimeoutSec) {
    $deadline = (Get-Date).AddSeconds($Sec)
    while ((Get-Date) -lt $deadline) { $r = & $Test; if ($r) { return $r }; Start-Sleep -Milliseconds 100 }
    $null
}
function Get-Status { (All $script:w $CT::Text | Where-Object { $_.Current.BoundingRectangle.Bottom -gt $script:w.Current.BoundingRectangle.Bottom - 45 } | Select-Object -Last 1).Current.Name }
function Wait-Idle {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $stable = 0
    while ((Get-Date) -lt $deadline) {
        $b = Btn "刷新"
        if ($b -and $b.Current.IsEnabled) {
            Start-Sleep -Milliseconds 100
            $again = Btn "刷新"
            if ($again -and $again.Current.IsEnabled) { $stable++ } else { $stable = 0 }
            if ($stable -ge 3) { return }
        } else { $stable = 0 }
        Start-Sleep -Milliseconds 50
    }
    throw "application did not become idle"
}
function Btn([string]$name) { All $script:w $CT::Button | Where-Object { $_.Current.Name -eq $name -and -not $_.Current.IsOffscreen } | Select-Object -First 1 }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace W -Name N -MemberDefinition '[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);'
# Post BM_CLICK so modal dialogs don't block the test driver.
function Click([string]$name) {
    $b = Btn $name; if (-not $b) { throw "button '$name' not found" }
    [void][W.N]::PostMessage([IntPtr]$b.Current.NativeWindowHandle, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 150
}
function Find-MenuEntry([string]$name) {
    $roots = $A::RootElement.FindAll([Windows.Automation.TreeScope]::Children, (Cond $A::ProcessIdProperty $script:procId))
    foreach ($root in $roots) {
        $item = All $root $CT::MenuItem | Where-Object { $_.Current.Name -like "$name*" -and !$_.Current.IsOffscreen } | Select-Object -First 1
        if ($item) { return $item }
    }
}
function Open-MenuEntry([string]$button, [string]$entry) {
    # A system focus change can dismiss the popup between the click and UIA lookup.
    foreach ($attempt in 1..3) {
        [void][W.N]::SetForegroundWindow([IntPtr]$script:w.Current.NativeWindowHandle)
        Click $button
        $item = Wait-Until { Find-MenuEntry $entry } 3
        if ($item) { return $item }
    }
    throw "missing menu entry $button / $entry"
}
function Choose-Menu([string]$button, [string]$entry) {
    $item = Open-MenuEntry $button $entry
    $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 170
}
function Check-InlineResult {
    Wait-Idle
    $line = Get-Status
    Check ($null -ne (Btn "详情")) "inline result with optional details"
    return $line
}
function Edits {
    All $script:w $CT::Edit | Where-Object {
        !$_.Current.IsOffscreen -and $_.Current.IsEnabled -and $_.Current.Name -notin @("搜索线路","线路说明") -and
            $_.GetCurrentPropertyValue([Windows.Automation.ValuePattern]::IsReadOnlyProperty) -ne $true
    } | Sort-Object { $_.Current.BoundingRectangle.Top }
}
function Set-Edit($el, [string]$v) { $el.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($v) }
function Tree-Item([string]$prefix) { All $script:w $CT::TreeItem | Where-Object { $_.Current.Name -like "$prefix*" } | Select-Object -First 1 }
function Select-Node([string]$prefix) {
    $n = Wait-Until { Tree-Item $prefix } 5
    if (-not $n) { throw "tree node '$prefix' not found" }
    $n.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select(); Start-Sleep -Milliseconds 150
}
function Close-Dialog {
    param([switch]$No, [string]$Action, [switch]$Expand)
    $d = Wait-Until { $script:w.FindFirst([Windows.Automation.TreeScope]::Children, (Cond ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Window))) }
    if (-not $d) { throw "expected application dialog did not open" }
    Start-Sleep -Milliseconds 150
    if ($Expand) {
        Check (@(All $d $CT::Edit).Count -eq 0) "report initially collapsed"
        Click "查看详情"
    }
    $text = (@(All $d $CT::Text | ForEach-Object { $_.Current.Name }) +
        @(All $d $CT::Edit | ForEach-Object { $_.GetCurrentPropertyValue([Windows.Automation.ValuePattern]::ValueProperty) })) -join " "
    $choices = if ($Action) { @($Action) } elseif ($No) { @("继续编辑","取消","知道了") } else { @("确认删除","关闭","知道了") }
    $button = All $d $CT::Button | Where-Object { $_.Current.Name -in $choices -and !$_.Current.IsOffscreen -and $_.Current.NativeWindowHandle } | Select-Object -First 1
    if (!$button) { throw "missing dialog action ($choices) in '$text'" }
    $hBtn = [IntPtr]$button.Current.NativeWindowHandle
    if ($hBtn -eq [IntPtr]::Zero) { throw "dialog button not found ($text)" }
    [void][W.N]::PostMessage($hBtn, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    [void](Wait-Until { -not $script:w.FindFirst([Windows.Automation.TreeScope]::Children, (Cond ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Window))) } 5)
    if ($env:UI_DEBUG) { Write-Host "    [dialog] $text" }
    $text
}

# ---- sandbox + mock relay ----------------------------------------------------
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("api_switch_ui_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory "$sandbox\.codex", "$sandbox\.claude" -Force | Out-Null
$port = Get-Random -Minimum 40001 -Maximum 50000
$listener = [System.Net.HttpListener]::new(); $listener.Prefixes.Add("http://127.0.0.1:$port/"); $listener.Start()
$server = [powershell]::Create()
[void]$server.AddScript({
    param($l)
    while ($l.IsListening) {
        try { $ctx = $l.GetContext() } catch { break }
        $good = $ctx.Request.Url.AbsolutePath -like "/good/*" -and [string]$ctx.Request.Headers["Authorization"] -match "sk-good"
        $body = if ($good) { '{"data":[{"id":"gpt-6-astra"},{"id":"gpt-6.1-sol"},{"id":"gpt-5.5"}]}' } else { '{"error":"bad"}' }
        $ctx.Response.KeepAlive = $false
        $ctx.Response.StatusCode = if ($good) { 200 } else { 401 }
        $bytes = [Text.Encoding]::UTF8.GetBytes($body)
        try { $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length); $ctx.Response.Close() } catch {}
    }
}).AddArgument($listener)
$serverHandle = $server.BeginInvoke()
$base = "http://127.0.0.1:$port"

# The UI and its worker load this isolated copy. Successful applies are process-local.
$script_ = Join-Path $sandbox "api_provider_switcher.ps1"
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "..\api_provider_switcher.ps1") -Destination $script_ -ErrorAction Stop
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "..\src") -Destination $sandbox -Recurse -ErrorAction Stop
$overrides = @'

function Notify-EnvironmentChanged {}
function Get-SwitchUserValue([string]$Name) { [Environment]::GetEnvironmentVariable($Name,"Process") }
function Set-UserEnvVarNoBroadcast([string]$Name,[string]$Value) { [Environment]::SetEnvironmentVariable($Name,$Value,"Process") }
function Clear-ClaudeUserEnvOverrides {}
function Start-BackgroundRestart($Profile, $SelectionRevision) {
    if (!$SelectionRevision) { throw "Missing selection revision" }
    Assert-RestartRevision $Profile $SelectionRevision
    Set-Content -LiteralPath (Join-Path (Get-ApiSwitchRoot) 'restart-test.txt') -Value $Profile.group
}
'@
[IO.File]::AppendAllText((Join-Path $sandbox 'src\Window.ps1'),$overrides)

$pwsh = @(
    (Join-Path $env:LOCALAPPDATA "Programs\PowerShell\7\pwsh.exe"),
    (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
    (Get-Command pwsh -ErrorAction SilentlyContinue | ForEach-Object { $_.Source }),
    "powershell.exe"
) | Where-Object { $_ -and (Test-Path $_ -ErrorAction SilentlyContinue) -or $_ -eq "powershell.exe" } | Select-Object -First 1
# Match the launcher: hide the console only. WindowStyle Hidden also hides the form from UIA.
function Start-TestWindow([string]$Root, [string]$Mode) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $pwsh
    $start.Arguments = '-NoProfile -STA -ExecutionPolicy Bypass -File "{0}" {1} -CodexHome "{2}\.codex" -ClaudeHome "{2}\.claude"' -f $script_, $Mode, $Root
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.EnvironmentVariables.Remove("RELAY_API_KEY")
    $noProxyItems = @([string]$start.EnvironmentVariables["NO_PROXY"] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($hostItem in @("127.0.0.1", "localhost")) {
        if ($noProxyItems -notcontains $hostItem) { $noProxyItems += $hostItem }
    }
    $start.EnvironmentVariables["NO_PROXY"] = $noProxyItems -join ","
    [Diagnostics.Process]::Start($start)
}
$proc = Start-TestWindow $sandbox "-Ui"
$script:procId = $proc.Id
$p2 = $null
$trayProc = $null
$trayWake = $null
try {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $script:w = Wait-Until { $A::RootElement.FindFirst($T::Children, (New-Object Windows.Automation.AndCondition((Cond $A::NameProperty "api_switch"), (Cond $A::ProcessIdProperty $proc.Id)))) }
    Check ($null -ne $script:w) "window opens ($($sw.ElapsedMilliseconds) ms)"
    Wait-Idle
    Check ($null -ne (Tree-Item "Codex")) "tree shows Codex root"
    Check ($null -ne (Tree-Item "Claude Code")) "tree shows Claude Code root"
    Check ($null -ne (Btn "添加中转站")) "empty state has a direct setup action"
    Check (-not (Btn "测试全部").Current.IsEnabled) "empty state disables batch test"
    Select-Node "Claude Code"
    Choose-Menu "新增" "新增中转站"
    Check (@(All $script:w $CT::ComboBox | Where-Object { -not $_.Current.IsOffscreen }).Count -eq 1) "Claude form hides Codex model selector"
    Click "取消"

    Write-Host "add relay"
    Select-Node "Codex"
    Choose-Menu "新增" "新增中转站"; Start-Sleep -Milliseconds 120
    Check (@(All $script:w $CT::ComboBox | Where-Object { -not $_.Current.IsOffscreen }).Count -eq 2) "Codex form restores model selector"
    $e = @(Edits)   # relay, base url, group, key, model(combo edit)
    Set-Edit $e[0] "mockrelay"; Set-Edit $e[1] "$base/good/v1"; Set-Edit $e[2] "plus"; Set-Edit $e[3] "sk-good"
    Click "测试"; $t = Check-InlineResult
    Check ($t -match "连接正常") "test before saving: $t"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "mockrelay")) "relay node appears"
    Check ($null -ne (Tree-Item "● plus") -or $null -ne (Tree-Item "plus")) "key node appears"

    Write-Host "add second key"
    Click "显示"
    Check ($null -ne (Btn "隐藏")) "reveal switches to hide action"
    Choose-Menu "新增" "新增 Key"
    Check ($null -ne (Btn "显示")) "new key entry resets password visibility"
    Click "取消"
    Select-Node "mockrelay"
    Choose-Menu "新增" "新增 Key"; Start-Sleep -Milliseconds 120
    $e = @(Edits)   # group, key, model
    Set-Edit $e[0] "team"; Set-Edit $e[1] "sk-wrong"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "team")) "second key under same relay"
    Choose-Menu "新增" "新增 Key"; Start-Sleep -Milliseconds 120
    $e = @(Edits); Set-Edit $e[0] "PLUS"; Set-Edit $e[1] "sk-x"
    Click "保存"; $t = Close-Dialog; Wait-Idle
    Check ($t -match "已有分组") "duplicate group rejected: $t"

    Click "取消"
    Write-Host "test all"
    Click "测试全部"; $t = Check-InlineResult
    Check ($t -match "正常 1 个，异常 1 个") "summary: $t"
    Check ((Tree-Item "team").Current.Name -match "Key 失效") "bad key flagged in tree: $((Tree-Item 'team').Current.Name)"
    Check ((Tree-Item "plus").Current.Name -match "正常") "good key flagged ok: $((Tree-Item 'plus').Current.Name)"
    Select-Node "plus"
    Check (@(All $script:w $CT::Text | Where-Object { $_.Current.Name -eq "正常" }).Count -gt 0) "success shown in test details"

    Write-Host "edit key"
    Select-Node "team"
    Check (@(All $script:w $CT::Text | Where-Object { $_.Current.Name -eq "Key 失效" }).Count -gt 0) "failure shown in test details"
    Click "切换线路"; $t = Close-Dialog -No; Wait-Idle
    Check ($t -match '未切换供应商' -and !(Test-Path -LiteralPath "$sandbox\.codex\config.toml")) "401 leaves the active configuration unchanged"
    $restart = Open-MenuEntry "更多" "重启并自检"
    Check ($restart -and !$restart.Current.IsEnabled) "inactive profile cannot restart"
    (Find-MenuEntry "收藏置顶").GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 180
    Check ($null -eq (Btn "保存")) "no save button until modified"
    $e = @(Edits)   # group, key, model
    Set-Edit $e[0] "draft"
    Check ($null -ne (Btn "保存并切换") -and $null -ne (Btn "撤销")) "dirty actions"
    Click "刷新"; $t = Close-Dialog -No; Wait-Idle
    Check ($t -match "未保存|尚未保存" -and $null -ne (Btn "撤销")) "cancel refresh keeps draft"
    Click "撤销"
    Check ($null -eq (Btn "保存")) "undo clears dirty state"
    $e = @(Edits)
    Set-Edit $e[0] "team-fixed"; Set-Edit $e[1] "sk-good"
    Click "测试"; $t = Check-InlineResult
    Check ($t -match "连接正常" -and $t -match "gpt-6\.1-sol") "test unsaved replacement key before saving: $t"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "team-fixed")) "group renamed"
    Check ((Tree-Item "team-fixed").Current.Name -match "未测试") "new key clears old result"
    Click "测试"; $t = Check-InlineResult
    Check ($t -match "正常 1 个") "single test with new key: $t"
    Click "详情"; $detail = Close-Dialog
    Check ($detail -match "连接正常" -and $detail -match "gpt-6\.1-sol") "on-demand test details"

    $search = All $script:w $CT::Edit | Where-Object { $_.Current.Name -eq "搜索线路" } | Select-Object -First 1
    Set-Edit $search "team-fixed"
    Check ($null -eq (Tree-Item "plus") -and $null -ne (Tree-Item "team-fixed")) "search filters without changing profiles"
    Set-Edit $search ""
    $e = @(Edits)
    Set-Edit $e[0] "team-applied"
    $restartFile = "$sandbox\.codex\api_switch\restart-test.txt"
    Click "保存并切换"; $t = Close-Dialog -Action "仅修改配置"; Wait-Idle
    Check ($t -match '新配置已写入' -and $t -match 'team-applied' -and !(Test-Path $restartFile)) "save and apply offers configuration only"
    Check ($null -ne (Tree-Item "● team-applied") -and (Test-Path -LiteralPath "$sandbox\.codex\config.toml")) "save and apply the current draft"
    Check ((Btn "重启并自检").Current.IsEnabled -and !(Btn "切换线路")) "active route shows direct restart"
    Click "重启并自检"; $t = Close-Dialog -No; Wait-Idle
    Check ($t -match '强制停止' -and !(Test-Path $restartFile)) "cancel manual restart"
    Choose-Menu "更多" "配置自检"; $t = Close-Dialog -Expand; Wait-Idle
    Check ($t -match 'base_url' -and $t -notmatch 'sk-good') "expand self-check without secret"
    $e = @(Edits)
    Set-Edit $e[1] "sk-good-replacement"
    Click "保存"; Wait-Idle
    Check ((Btn "应用更改").Current.IsEnabled -and !(Btn "重启并自检")) "saved changes must be applied before restart"
    Click "应用更改"; $t = Close-Dialog -Action "仅修改配置"; Wait-Idle
    Check ((Btn "重启并自检").Current.IsEnabled -and !(Test-Path $restartFile)) "applying pending changes restores restart action"
    Select-Node "plus"
    Check (!(Btn "重启并自检")) "inactive route hides restart"
    Click "切换线路"; $t = Close-Dialog -Action "重启并自检"; Wait-Idle
    Check ($null -ne (Tree-Item "● plus") -and (Get-Content $restartFile) -eq 'plus') "switch with explicit simulated restart"
    Choose-Menu "更多" "切回上一条"; $t = Close-Dialog -Action "仅修改配置"; Wait-Idle
    Check ((Get-Content $restartFile) -eq 'plus') "switch back keeps existing processes"
    Check ($null -ne (Tree-Item "● team-applied")) "return to previous route"
    Choose-Menu "设置" "深色模式"
    $prefs = Get-Content -LiteralPath "$sandbox\.codex\api_switch\desktop.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($prefs.Dark -and $prefs.Pins.Count -eq 1) "theme and pin saved"

    Write-Host "edit relay"
    Select-Node "mockrelay"
    $e = @(Edits); Set-Edit $e[0] "renamed"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "renamed")) "relay renamed"
    Check ($null -eq (Tree-Item "mockrelay")) "old relay name gone"

    Write-Host "delete"
    Select-Node "● team-applied"
    Choose-Menu "更多" "删除分组"; $t = Close-Dialog; Wait-Idle
    Check ([bool](Wait-Until { $null -eq (Tree-Item "● team-applied") -and $null -eq (Tree-Item "team-applied") })) "key deleted"
    Check ($null -ne (Tree-Item "plus") -or $null -ne (Tree-Item "● plus")) "sibling key kept"
    Select-Node "renamed"
    Choose-Menu "更多" "删除中转站"; $t = Close-Dialog -No; Wait-Idle
    Check ($null -ne (Tree-Item "renamed")) "cancel keeps relay"
    Choose-Menu "更多" "删除中转站"; $t = Close-Dialog; Wait-Idle
    Check ([bool](Wait-Until { $null -eq (Tree-Item "renamed") })) "relay deleted"
    Check (@(Get-ChildItem "$sandbox\.codex\api_switch" -Directory -ErrorAction SilentlyContinue).Count -eq 0) "no profile folders left on disk"

    Write-Host "minimize to tray & wake"
    Click "刷新"; Wait-Idle
    Check ($null -eq (Tree-Item "renamed") -and $null -ne (Btn "添加中转站")) "refresh does not seed deleted routes"
    Choose-Menu "新增" "导入当前配置"; Wait-Idle
    Check ($null -ne (Tree-Item "● 导入")) "explicit import restores only active config"
    $script:w.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
    $hidden = Wait-Until { -not [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $proc.Id)))) } 5
    Check ([bool]$hidden) "window hides to tray"
    Start-Sleep -Seconds 1
    Check (-not $proc.HasExited) "stays alive in tray"
    $p2 = Start-TestWindow $sandbox "-Ui"
    $p2Exited = Wait-Until { $p2.HasExited } 15
    Check ([bool]$p2Exited) "second instance exits via single-instance guard"
    $woken = Wait-Until { [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $proc.Id)))) } 8
    Check ($null -ne $woken) "second launch wakes original window from tray"
    if ($woken) { $script:w = $woken }

    Write-Host "start directly in -Tray & wake"
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    $sandbox2 = Join-Path $sandbox "tray_only"
    New-Item -ItemType Directory "$sandbox2\.codex", "$sandbox2\.claude" -Force | Out-Null
    $trayProc = Start-TestWindow $sandbox2 "-Tray"
    Start-Sleep -Seconds 2
    $trayWinBefore = [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $trayProc.Id))))
    Check (-not $trayProc.HasExited) "-Tray process stays alive"
    Check ($null -eq $trayWinBefore) "-Tray starts without showing main window"
    $trayWake = Start-TestWindow $sandbox2 "-Ui"
    $wakeExited = Wait-Until { $trayWake.HasExited } 20
    Check ([bool]$wakeExited) "-Ui secondary launch exits cleanly against -Tray"
    $trayWinAfter = Wait-Until { [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $trayProc.Id)))) } 15
    Check ($null -ne $trayWinAfter) "-Ui secondary launch wakes hidden -Tray window"
} catch {
    $fail.Add("exception: $($_.Exception.Message) @ line $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())")
    Write-Host "  FAIL $($fail[$fail.Count-1])"
} finally {
    if ($trayWake -and -not $trayWake.HasExited) { try { Stop-Process -Id $trayWake.Id -Force } catch {} }
    if ($trayProc -and -not $trayProc.HasExited) { try { Stop-Process -Id $trayProc.Id -Force } catch {} }
    if ($p2 -and -not $p2.HasExited) { try { Stop-Process -Id $p2.Id -Force } catch {} }
    if ($script:w) { try { $script:w.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch {} }
    Start-Sleep -Milliseconds 300
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    $listener.Stop(); $listener.Close(); $server.Dispose()
    $safeRoot = [IO.Path]::GetFullPath($sandbox)
    if ((Split-Path -Parent $safeRoot) -ne [IO.Path]::GetTempPath().TrimEnd('\','/') -or (Split-Path -Leaf $safeRoot) -notmatch '^api_switch_ui_[0-9a-f]{8}$') {throw 'unexpected test path'}
    if (!$env:UI_DEBUG -or !$fail.Count) { Remove-Item -LiteralPath $safeRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
$uiWatch.Stop()
Write-Host ""
if ($fail.Count) {
    Write-Host ("UI smoke: {0} failure(s) ({1:F2}s)" -f $fail.Count, $uiWatch.Elapsed.TotalSeconds)
    $fail | ForEach-Object { Write-Host ("  - " + $_) }
    if ($env:UI_DEBUG -and (Test-Path -LiteralPath $sandbox)) {
        Write-Host "Preserved isolated UI fixture:"
        Get-ChildItem -LiteralPath (Join-Path $sandbox ".codex\api_switch") -Force -ErrorAction SilentlyContinue |
            Select-Object Name,PSIsContainer,LastWriteTime |
            Format-Table -AutoSize | Out-Host
    }
    exit 1
}
Write-Host ("UI smoke: all checks passed ({0:F2}s)" -f $uiWatch.Elapsed.TotalSeconds)
