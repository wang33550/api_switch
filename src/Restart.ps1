# Self check
# ============================================================================

function Invoke-ApiSwitchSelfCheck {
    param($Profile)
    $staleRuntime = @()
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
            $userValue = Get-SwitchUserValue $envKey
            $procValue = [Environment]::GetEnvironmentVariable($envKey, "Process")
            if ([string]$current.id -ne (Get-CodexRuntimeProviderId)) { $issues += "model_provider=$($current.id)" }
            if (([string]$current.base_url).TrimEnd("/") -ne ([string]$Profile.base_url).TrimEnd("/")) { $issues += "base_url=$($current.base_url)" }
            if (([string]$current.wire_api).Trim() -ne ([string]$Profile.wire_api).Trim()) { $issues += "wire_api=$($current.wire_api)" }
            if ($envKey -ne (Get-CodexEnvKey)) { $issues += "env_key=$envKey" }
            if ([string]$current.api_key -cne [string]$Profile.api_key) { $issues += "provider token 不是当前 API Key" }
            if ([string]::IsNullOrWhiteSpace($userValue)) { $issues += "用户环境变量 RELAY_API_KEY 缺失" }
            if (-not [string]::IsNullOrWhiteSpace($userValue) -and [string]$userValue -cne [string]$Profile.api_key) { $issues += "用户环境变量不是当前 API Key" }
            if (-not [string]::IsNullOrWhiteSpace($procValue) -and [string]$procValue -cne [string]$userValue) { $issues += "当前进程环境与用户环境不一致" }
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
            $userAnthropic = Get-SwitchUserValue "ANTHROPIC_AUTH_TOKEN"
            $userAnthropicKey = Get-SwitchUserValue "ANTHROPIC_API_KEY"
            $userAnthropicBase = Get-SwitchUserValue "ANTHROPIC_BASE_URL"
            $userAnthropicModel = Get-SwitchUserValue "ANTHROPIC_MODEL"
            if (([string]$current.base_url).TrimEnd("/") -ne ([string]$Profile.base_url).TrimEnd("/")) { $issues += "ANTHROPIC_BASE_URL=$($current.base_url)" }
            if ([string]$current.api_key -cne [string]$Profile.api_key) { $issues += "ANTHROPIC_AUTH_TOKEN 不是当前 API Key" }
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
        Summary = if ($ok) { "已写入的配置与所选分组一致。现有会话的实际请求线路仍需在客户端确认。" } else { $issues[0] }
        RestartSuggested = ($staleRuntime.Count -gt 0)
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

function Get-RestartRevision($Profile) {
    $state = Read-SelectionState $Profile.app_type
    if (!$state -or !$state.revision) { return 'legacy' }
    if ($state.profile_key -cne $Profile.profile_key) { throw '请先切换到所选分组。' }
    return $state.revision
}

function Assert-RestartRevision($Profile, [string]$Revision) {
    if ($Revision -and (Get-RestartRevision $Profile) -cne $Revision) { throw '重启请求已过期。' }
}

function Start-HappyResurrector {
    param($Profile, [int]$DelaySeconds = 7)
    Normalize-Profile $Profile | Out-Null
    $revision = Get-RestartRevision $Profile
    $delay = [Math]::Max(0, $DelaySeconds)
    $args = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", ('"' + $script:ScriptPath + '"'),
        "-CodexHome", ('"' + (Get-CodexHomePath) + '"'),
        "-ClaudeHome", ('"' + (Get-ClaudeHomePath) + '"'),
        "-HappyResurrect",
        "-ExpectedApp", (Normalize-AppType $Profile.app_type),
        "-ExpectedProfileKey", [string]$Profile.profile_key,
        "-ExpectedRevision", $revision,
        "-LogPath", ('"' + (Get-RestartLogPath) + '"'),
        "-DelaySeconds", [string]$delay
    )
    try {
        $proc = Start-Process -FilePath (Get-PwshPath) -ArgumentList $args -WindowStyle Hidden -PassThru
        "happy daemon 恢复器已安排: PID $($proc.Id)，延迟 $delay 秒。"
    } catch {
        "happy daemon 恢复器安排失败: $($_.Exception.Message)"
    }
}

function Invoke-HappyResurrectUnlocked {
    param([string]$AppType, [string]$ProfileKey, [int]$DelaySeconds = 7)
    $lines = @()
    try {

        $lines += ""
        $lines += "$(Get-Date -Format o) happy daemon 恢复器"
        $profiles = Read-AllProfiles
        $appNorm = Normalize-AppType $AppType
        $activeKey = Get-ActiveProfileKey $profiles $appNorm
        if ($activeKey -cne $ProfileKey) { $lines += '恢复任务已过期，跳过。'; return }
        $profile = Resolve-Profile $profiles $ProfileKey $appNorm
        Assert-RestartRevision $profile $ExpectedRevision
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

function Invoke-HappyResurrect {
    param([string]$AppType, [string]$ProfileKey, [int]$DelaySeconds = 7)
    Start-Sleep -Seconds ([Math]::Max(0, $DelaySeconds))
    $gate = Enter-SwitchLock 60
    try { Invoke-HappyResurrectUnlocked -AppType $AppType -ProfileKey $ProfileKey -DelaySeconds $DelaySeconds }
    finally { Exit-SwitchLock $gate }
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

function Invoke-BackgroundRestartUnlocked {
    param([string]$AppType, [string]$ProfileKey)
    $profiles = Read-AllProfiles
    $profile = Find-ProfileByKey $profiles $ProfileKey
    if ($null -eq $profile) { throw "找不到重启目标配置 '$ProfileKey'。" }
    $appNorm = Normalize-AppType $AppType
    $profileApp = Normalize-AppType $profile.app_type
    if ($profileApp -ne $appNorm) { throw "重启目标应用不一致: 参数=$appNorm，配置=$profileApp。" }

    $active = Get-ActiveProfileKey $profiles $appNorm
    if ($active -cne $ProfileKey) { throw "重启目标已过期，当前线路已变化。未停止任何进程。" }
    Assert-RestartRevision $profile $ExpectedRevision

    $log = Get-RestartLogPath
    $lines = @()
    $lines += (Get-Date -Format o)
    $lines += "目标应用: $(Get-AppDisplayName $appNorm)"
    $lines += "目标配置: $($profile.id) / $($profile.base_url)"
    $lines += "已验证当前分组，未重复写入配置。"
    # Process env set here is inherited by everything this process starts below (happy daemon, Codex).
    $lines += (Sync-ProcessEnvironmentForProfile $profile)
    Write-TextUtf8NoBom $log (($lines -join [Environment]::NewLine) + [Environment]::NewLine)

    $before = @(Get-CimInstance Win32_Process -ErrorAction Stop)
    $desktopWasRunning = $appNorm -eq "codex" -and @($before | Where-Object { Test-CodexDesktopProcess $_ }).Count -gt 0
    $happyInfo = Get-HappyDaemonStartInfo $before
    $resurrectorLine = if ($happyInfo.WasRunning) { Start-HappyResurrector -Profile $profile -DelaySeconds 8 } else { "Happy 此前未运行，跳过恢复。" }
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
    while ($ids.Count -and (Get-Date) -lt $stopDeadline -and @(Get-Process -Id $ids -ErrorAction SilentlyContinue).Count -gt 0) {
        Start-Sleep -Milliseconds 100
    }

    $remaining = if ($ids.Count) { @(Get-Process -Id $ids -ErrorAction SilentlyContinue).Count } else { 0 }
    $summary = @()
    $problems = @()
    if ($remaining) { $problems += "仍有 $remaining 个相关进程未退出，可能沿用旧配置。" }
    $summary += if ($ids.Count) { "已停止 $($ids.Count - $remaining) 个相关进程" } else { "未发现需要重启的进程" }
    $happyStartReport = if ($happyInfo.WasRunning) { Start-HappyDaemon $happyInfo } else { "未启动 Happy。" }
    $lines += ($happyStartReport -split "`r`n|`n")
    if ($appNorm -eq "codex" -and $desktopWasRunning) {
        $lines += (Start-CodexDesktop)
        # Give the desktop app a moment to spawn; stop waiting as soon as it shows up (max 3s).
        $launchDeadline = (Get-Date).AddSeconds(3)
        do {
            Start-Sleep -Milliseconds 200
            $desktopFound = @(Get-CimInstance Win32_Process -Filter "Name='Codex.exe' OR Name='ChatGPT.exe'" -ErrorAction SilentlyContinue |
                Where-Object { (Test-CodexDesktopProcess $_) -and [int]$_.ProcessId -notin $ids }).Count -gt 0
        } while (!$desktopFound -and (Get-Date) -lt $launchDeadline)
        if ($desktopFound) { $summary += "Codex 桌面版已重新启动" }
        else { $problems += "尚未检测到新启动的 Codex 桌面版，请确认是否需要手动打开。" }
    } elseif ($ids.Count) {
        $summary += "请手动重开需要的终端会话"
    }
    if ($happyInfo.WasRunning) {
        if (Test-HappyDaemonRunning) { $summary += "Happy 已在线，远程会话可能需要重连" }
        else { $problems += "Happy 未恢复，手机端可能显示离线。" }
    }
    foreach ($problem in $problems) {
        $lines += "问题: $problem"
    }
    $report = Invoke-ApiSwitchSelfCheck $profile
    if (!$report.Ok) { $problems += $report.Summary }
    if ($problems.Count) {
        $summary = @($problems) + $summary
    } else {
        $summary += "已写入的配置与所选分组一致"
    }
    $lines += "重启后自检:"
    $lines += ($report.Report -split "`r`n|`n")
    Write-TextUtf8NoBom $log (($lines -join [Environment]::NewLine) + [Environment]::NewLine)

    [pscustomobject]@{
        Ok=($problems.Count -eq 0)
        Route="$(Get-AppDisplayName $appNorm)    ·    $($profile.relay) / $($profile.group)"
        Summary=($summary -join "`r`n")
        Text=($lines -join [Environment]::NewLine)
    }
}

function Invoke-BackgroundRestart {
    param([string]$AppType, [string]$ProfileKey)
    $gate = Enter-SwitchLock 120
    try { $result = Invoke-BackgroundRestartUnlocked -AppType $AppType -ProfileKey $ProfileKey }
    finally { Exit-SwitchLock $gate }
    Show-RestartResult $result
}

function Show-RestartResult($Result) {
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Application]::EnableVisualStyles()
    $title = if ($Result.Ok) { "重启自检通过" } else { "重启需要检查" }
    try {
        Import-SwitchView
        [ApiSwitch.Notice]::SetTheme((Read-DesktopPreferences).Dark)
        $tone = if ($Result.Ok) { "success" } else { "warning" }
        [void][ApiSwitch.Notice]::Ask($null,$title,$Result.Route,$Result.Summary,$tone,"","关闭",$Result.Text)
    } catch {
        # Keep feedback visible if WinForms compilation failed in the hidden worker.
        [void][Windows.Forms.MessageBox]::Show($Result.Summary,$title)
    }
}

function Start-RestartWorker([string[]]$Arguments) {
    # SW_HIDE also hides the worker's first WinForms dialog. Suppress only the console.
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = Get-PwshPath
    $start.Arguments = $Arguments -join " "
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $worker = [Diagnostics.Process]::Start($start)
    if (!$worker) { throw "无法启动重启自检进程。" }
    $worker.Dispose()
}

function Start-BackgroundRestart {
    param($Profile, [string]$SelectionRevision)
    $appType = Normalize-AppType $Profile.app_type
    $revision = Get-RestartRevision $Profile
    if ($SelectionRevision -and $revision -cne $SelectionRevision) { throw "重启请求已过期，请刷新后重试。" }
    $log = Get-RestartLogPath
    $args = @(
        "-NoProfile",
        "-STA",
        "-ExecutionPolicy", "Bypass",
        "-File", ('"' + $script:ScriptPath + '"'),
        "-CodexHome", ('"' + (Get-CodexHomePath) + '"'),
        "-ClaudeHome", ('"' + (Get-ClaudeHomePath) + '"'),
        "-BackgroundRestart",
        "-ExpectedApp", $appType,
        "-ExpectedProfileKey", [string]$Profile.profile_key,
        "-ExpectedRevision", $revision,
        "-LogPath", ('"' + $log + '"')
    )
    Start-RestartWorker $args
    $log
}
