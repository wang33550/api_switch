param(
    [string]$CodexHome = (Join-Path $env:USERPROFILE ".codex"),
    [string]$ClaudeHome = (Join-Path $env:USERPROFILE ".claude"),
    [string]$App = "codex",
    [switch]$Ui,
    [switch]$Tray,
    [switch]$List,
    [switch]$ImportCurrent,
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
    [string]$ExpectedRevision = "",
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
$script:AppVersion = "1.3.0"

. (Join-Path $script:ToolDir 'src\Runtime.ps1')
. (Join-Path $script:ToolDir 'src\Profiles.ps1')
. (Join-Path $script:ToolDir 'src\Providers.ps1')
. (Join-Path $script:ToolDir 'src\Switching.ps1')
. (Join-Path $script:ToolDir 'src\Probes.ps1')
. (Join-Path $script:ToolDir 'src\Restart.ps1')
. (Join-Path $script:ToolDir 'src\DesktopState.ps1')
. (Join-Path $script:ToolDir 'src\Window.ps1')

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

# Convert the UI/CLI secure-string prompt to the API string only at the point of use.
function Read-ApiKeySecurely([scriptblock]$Prompt = $null) {
    if ($Prompt) { $secure = & $Prompt }
    else {
        if ([Console]::IsInputRedirected) {
            throw "非交互命令缺少 API Key。请使用图形界面，或在可信自动化中通过 -ApiKey 显式提供。"
        }
        $secure = Read-Host -Prompt "请输入 API Key（输入内容不会显示）" -AsSecureString
    }
    if ($null -eq $secure -or $secure.Length -eq 0) { throw "API Key 不能为空。" }
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
        $secure.Dispose()
    }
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
        "  -ImportCurrent                导入尚未保存的 Codex 和 Claude Code 当前配置"
        "  -App <codex|claudecode>       指定目标工具（默认 codex）"
        "  -Add -BaseUrl <url> [-Relay <name>] [-Group <name>] [-ApiKey <key>] [-Model <id>]"
        "                                交互终端省略 -ApiKey 时安全提示输入"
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
    try { Invoke-BackgroundRestart -AppType $ExpectedApp -ProfileKey $ExpectedProfileKey }
    catch {
        Show-RestartResult ([pscustomobject]@{ Ok=$false; Route=(Get-AppDisplayName $ExpectedApp); Summary=$_.Exception.Message; Text="" })
        exit 1
    }
    exit 0
}

$hasCommand = $List -or $ImportCurrent -or $Add -or $SelfCheck -or $Restart -or $TestAll -or
    -not [string]::IsNullOrWhiteSpace($Test) -or -not [string]::IsNullOrWhiteSpace($Use) -or -not [string]::IsNullOrWhiteSpace($Remove)
if (-not $hasCommand -or $Ui -or $Tray) {
    Start-Ui -StartInTray:$Tray
    exit 0
}

$appNorm = Normalize-AppType $App
$profiles = @(Read-AllProfiles)
if ($ImportCurrent) {
    $before = $profiles.Count
    $profiles = @(Ensure-SeededStore)
    "已导入 $($profiles.Count - $before) 个分组。"
}

if ($List) {
    Show-List $profiles
}

if ($Add) {
    if ([string]::IsNullOrWhiteSpace($Relay) -and $BaseUrl) { $Relay = Get-RelayNameFromUrl $BaseUrl }
    $existing = @(Get-RelayProfiles $profiles $appNorm $Relay)
    $url = if ($existing.Count -gt 0 -and [string]::IsNullOrWhiteSpace($BaseUrl)) { $existing[0].base_url } else { $BaseUrl }
    if ([string]::IsNullOrWhiteSpace($ApiKey)) { $ApiKey = Read-ApiKeySecurely }
    $p = Add-KeyProfile -AppType $appNorm -Relay $Relay -BaseUrl $url -Group $Group -ApiKey $ApiKey -Model $Model
    $ApiKey = $null
    "已保存 $(Get-AppDisplayName $appNorm) / $($p.relay) / $($p.group) ($($p.profile_key))。"
}

if (-not [string]::IsNullOrWhiteSpace($Remove)) {
    $p = Resolve-Profile (Read-AllProfiles) $Remove $appNorm
    if ($p.profile_key -eq (Get-ActiveProfileKey $profiles $p.app_type)) {
        Write-Warning "这是当前配置。删除存档不会停用客户端线路，可用 -ImportCurrent 再次导入。"
    }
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
    $checkResult = Invoke-ApiSwitchSelfCheck $profileForFollowUp
    $checkResult.Report
    if (-not $checkResult.Ok -and -not $Restart) { exit 1 }
}

if ($Restart) {
    $log = Start-BackgroundRestart $profileForFollowUp
    "已启动后台重启+自检。日志: $log"
}
