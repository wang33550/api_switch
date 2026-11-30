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
function Wait-Idle { Start-Sleep -Milliseconds 120; [void](Wait-Until { $b = Btn "刷新"; $b -and $b.Current.IsEnabled }) }
function Btn([string]$name) { All $script:w $CT::Button | Where-Object { $_.Current.Name -eq $name -and -not $_.Current.IsOffscreen } | Select-Object -First 1 }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace W -Name N -MemberDefinition '[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hDlg, int nIDDlgItem);'
# BM_CLICK is posted, not sent: UIA Invoke would block while the handler shows a modal MessageBox.
function Click([string]$name) {
    $b = Btn $name; if (-not $b) { throw "button '$name' not found" }
    [void][W.N]::PostMessage([IntPtr]$b.Current.NativeWindowHandle, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 150
}
function Edits { All $script:w $CT::Edit | Where-Object { -not $_.Current.IsOffscreen -and $_.Current.IsEnabled } | Sort-Object { $_.Current.BoundingRectangle.Top } }
function Set-Edit($el, [string]$v) { $el.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($v) }
function Tree-Item([string]$prefix) { All $script:w $CT::TreeItem | Where-Object { $_.Current.Name -like "$prefix*" } | Select-Object -First 1 }
function Select-Node([string]$prefix) {
    $n = Wait-Until { Tree-Item $prefix } 5
    if (-not $n) { throw "tree node '$prefix' not found" }
    $n.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select(); Start-Sleep -Milliseconds 150
}
function Close-Dialog {
    # Returns the MessageBox text, then clicks OK / Yes (or No when -No is set) via Win32 GetDlgItem + BM_CLICK.
    param([switch]$No)
    $d = Wait-Until { $script:w.FindFirst([Windows.Automation.TreeScope]::Children, (Cond ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Window))) }
    if (-not $d) { return $null }
    Start-Sleep -Milliseconds 150
    $text = (@($d.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition)) |
        ForEach-Object { $_.Current.Name } | Where-Object { $_ -and $_ -notmatch '^(确定|是\(Y\)|否\(N\)|OK|Yes|No)$' }) -join " "
    $hDlg = [IntPtr]$d.Current.NativeWindowHandle
    $ids = if ($No) { @(7, 2) } else { @(1, 6, 2) }
    $hBtn = [IntPtr]::Zero
    foreach ($id in $ids) {
        $cand = [W.N]::GetDlgItem($hDlg, $id)
        if ($cand -ne [IntPtr]::Zero) { $hBtn = $cand; break }
    }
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
        $ctx.Response.StatusCode = if ($good) { 200 } else { 401 }
        $bytes = [Text.Encoding]::UTF8.GetBytes($body)
        try { $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length); $ctx.Response.Close() } catch {}
    }
}).AddArgument($listener)
$serverHandle = $server.BeginInvoke()
$base = "http://127.0.0.1:$port"

$script_ = Join-Path $PSScriptRoot "..\api_provider_switcher.ps1"
$pwsh = @(
    (Join-Path $env:LOCALAPPDATA "Programs\PowerShell\7\pwsh.exe"),
    (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
    (Get-Command pwsh -ErrorAction SilentlyContinue | ForEach-Object { $_.Source }),
    "powershell.exe"
) | Where-Object { $_ -and (Test-Path $_ -ErrorAction SilentlyContinue) -or $_ -eq "powershell.exe" } | Select-Object -First 1
$proc = Start-Process $pwsh -ArgumentList @("-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", "`"$script_`"", "-Ui", "-CodexHome", "`"$sandbox\.codex`"", "-ClaudeHome", "`"$sandbox\.claude`"") -PassThru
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

    Write-Host "add relay"
    Select-Node "Codex"
    Click "＋ 中转站"; Start-Sleep -Milliseconds 120
    $e = @(Edits)   # relay, base url, group, key, model(combo edit)
    Set-Edit $e[0] "mockrelay"; Set-Edit $e[1] "$base/good/v1"; Set-Edit $e[2] "plus"; Set-Edit $e[3] "sk-good"
    Click "测试"; $t = Close-Dialog; Wait-Idle
    Check ($t -match "连接正常") "test before saving: $t"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "mockrelay")) "relay node appears"
    Check ($null -ne (Tree-Item "● plus") -or $null -ne (Tree-Item "plus")) "key node appears"

    Write-Host "add second key"
    Select-Node "mockrelay"
    Click "＋ Key"; Start-Sleep -Milliseconds 120
    $e = @(Edits)   # group, key, model
    Set-Edit $e[0] "team"; Set-Edit $e[1] "sk-wrong"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "team")) "second key under same relay"
    Click "＋ Key"; Start-Sleep -Milliseconds 120
    $e = @(Edits); Set-Edit $e[0] "PLUS"; Set-Edit $e[1] "sk-x"
    Click "保存"; $t = Close-Dialog; Wait-Idle
    Check ($t -match "已有分组") "duplicate group rejected: $t"

    Write-Host "test all"
    Click "测试全部"; $t = Close-Dialog; Wait-Idle
    Check ($t -match "正常 1 个，异常 1 个") "summary: $t"
    Check ((Tree-Item "team").Current.Name -match "Key 失效") "bad key flagged in tree: $((Tree-Item 'team').Current.Name)"
    Check ((Tree-Item "plus").Current.Name -match "正常") "good key flagged ok: $((Tree-Item 'plus').Current.Name)"

    Write-Host "edit key"
    Select-Node "team"
    $e = @(Edits)   # group, key, model
    Set-Edit $e[0] "team-fixed"; Set-Edit $e[1] "sk-good"
    Click "测试"; $t = Close-Dialog; Wait-Idle
    Check ($t -match "连接正常" -and $t -match "gpt-6\.1-sol") "test unsaved replacement key before saving: $t"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "team-fixed")) "group renamed"
    Check ((Tree-Item "team-fixed").Current.Name -match "未测试") "new key clears old result"
    Click "测试"; $t = Close-Dialog; Wait-Idle
    Check ($t -match "连接正常" -and $t -match "gpt-6\.1-sol") "single test with new key: $t"

    Write-Host "edit relay"
    Select-Node "mockrelay"
    $e = @(Edits); Set-Edit $e[0] "renamed"
    Click "保存"; Wait-Idle
    Check ($null -ne (Tree-Item "renamed")) "relay renamed"
    Check ($null -eq (Tree-Item "mockrelay")) "old relay name gone"

    Write-Host "delete"
    Select-Node "team-fixed"
    Click "删除"; $t = Close-Dialog; Wait-Idle
    Check ($null -eq (Tree-Item "team-fixed")) "key deleted"
    Check ($null -ne (Tree-Item "plus")) "sibling key kept"
    Select-Node "renamed"
    Click "删除中转站"; $t = Close-Dialog -No; Wait-Idle
    Check ($null -ne (Tree-Item "renamed")) "cancel keeps relay"
    Click "删除中转站"; $t = Close-Dialog; Wait-Idle
    Check ($null -eq (Tree-Item "renamed")) "relay deleted"
    Check (@(Get-ChildItem "$sandbox\.codex\api_switch" -Directory -ErrorAction SilentlyContinue).Count -eq 0) "no profile folders left on disk"

    Write-Host "minimize to tray & wake"
    Click "缩到托盘"
    $hidden = Wait-Until { -not [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $proc.Id)))) } 5
    Check ([bool]$hidden) "window hides to tray"
    Start-Sleep -Seconds 1
    Check (-not $proc.HasExited) "stays alive in tray"
    $p2 = Start-Process $pwsh -ArgumentList @("-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", "`"$script_`"", "-Ui", "-CodexHome", "`"$sandbox\.codex`"", "-ClaudeHome", "`"$sandbox\.claude`"") -PassThru
    $p2Exited = Wait-Until { $p2.HasExited } 8
    Check ([bool]$p2Exited) "second instance exits via single-instance guard"
    $woken = Wait-Until { [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $proc.Id)))) } 8
    Check ($null -ne $woken) "second launch wakes original window from tray"
    if ($woken) { $script:w = $woken }

    Write-Host "start directly in -Tray & wake"
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    $sandbox2 = Join-Path $sandbox "tray_only"
    New-Item -ItemType Directory "$sandbox2\.codex", "$sandbox2\.claude" -Force | Out-Null
    $trayProc = Start-Process $pwsh -ArgumentList @("-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", "`"$script_`"", "-Tray", "-CodexHome", "`"$sandbox2\.codex`"", "-ClaudeHome", "`"$sandbox2\.claude`"") -PassThru
    Start-Sleep -Seconds 2
    $trayWinBefore = [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $trayProc.Id))))
    Check (-not $trayProc.HasExited) "-Tray process stays alive"
    Check ($null -eq $trayWinBefore) "-Tray starts without showing main window"
    $trayWake = Start-Process $pwsh -ArgumentList @("-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", "`"$script_`"", "-Ui", "-CodexHome", "`"$sandbox2\.codex`"", "-ClaudeHome", "`"$sandbox2\.claude`"") -PassThru
    $wakeExited = Wait-Until { $trayWake.HasExited } 8
    Check ([bool]$wakeExited) "-Ui secondary launch exits cleanly against -Tray"
    $trayWinAfter = Wait-Until { [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.AndCondition((Cond ([Windows.Automation.AutomationElement]::NameProperty) "api_switch"), (Cond ([Windows.Automation.AutomationElement]::ProcessIdProperty) $trayProc.Id)))) } 8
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
    Remove-Item $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}
$uiWatch.Stop()
Write-Host ""
if ($fail.Count) { Write-Host ("UI smoke: {0} failure(s) ({1:F2}s)" -f $fail.Count, $uiWatch.Elapsed.TotalSeconds); exit 1 }
Write-Host ("UI smoke: all checks passed ({0:F2}s)" -f $uiWatch.Elapsed.TotalSeconds)
