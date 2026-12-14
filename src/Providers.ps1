# TOML helpers
# ============================================================================

function Split-TomlPreamble {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) {
        return [pscustomobject]@{ Preamble = ""; Rest = "" }
    }
    $firstTable = [regex]::Match($Text, "(?m)^[ \t]*\[")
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
    $pattern = '(?ms)^[ \t]*\[model_providers\.' + [regex]::Escape($ProviderId) + '\][ \t]*(?:#[^\r\n]*)?(?:\r?\n|\z).*?(?=^[ \t]*\[|\z)'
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
    $firstTable = [regex]::Match($Text, "(?m)^[ \t]*\[")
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
    $oldBlock = Get-TomlProviderBlock $Text $runtimeId
    if ($oldBlock) {
        $header, $body = $oldBlock -split '\r?\n',2
        $entries = $ProviderBlock -split '\r?\n' | Select-Object -Skip 1
        $other = foreach ($line in ($body -split '\r?\n')) {
            if ($line -match '^\s*(?:name|base_url|wire_api|env_key|requires_openai_auth|experimental_bearer_token|api_key)\s*=') { continue }
            if ($line -match '^\s*["''](?:name|base_url|wire_api|env_key|requires_openai_auth|experimental_bearer_token|api_key)["'']\s*=') {
                throw '服务配置含引号键名，请先确认配置格式。'
            }
            $line
        }
        $ProviderBlock = ((@($header) + @($entries) + @($other)) -join $nl).TrimEnd()
        $pos = $Text.IndexOf($oldBlock, [StringComparison]::Ordinal)
        $Text = $Text.Remove($pos, $oldBlock.Length)
    }
    if ($Text -match '(?m)^[ \t]*\[\s*["'']?model_providers["'']?\s*\.\s*["'']?relay["'']?\s*\]') {
        throw '已有其他形式的 relay 配置段，停止写入以避免重复。'
    }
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
    $explicitEnvKey = -not [string]::IsNullOrWhiteSpace($envKey)
    if ([string]::IsNullOrWhiteSpace($envKey)) { $envKey = Get-CodexEnvKey }
    $apiKey = Get-TomlTopString $block "experimental_bearer_token"
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = Get-SwitchUserValue $envKey }
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = [Environment]::GetEnvironmentVariable($envKey, "Process") }
    if ([string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = Get-TomlTopString $block "api_key" }
    if (-not $explicitEnvKey -and [string]::IsNullOrWhiteSpace($apiKey)) { $apiKey = Get-CodexAuthApiKey }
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
    if ($text.Contains('"""') -or $text.Contains("'''") -or $text -match '(?m)^\s*["'']?(?:model_providers|model_provider)["'']?\s*\.') {
        throw "当前 TOML 含多行字符串或点号提供方配置，无法安全改写。"
    }
    if ($Model -match '[\r\n]' -or $Profile.base_url -match '[\r\n]') { throw '模型和地址必须是单行。' }
    $old = Get-TomlProviderBlock $text $runtimeId
    $before = Get-TomlTopString $old 'base_url'
    if ($before.TrimEnd('/') -cne ([string]$Profile.base_url).TrimEnd('/') -and
        ($old -match '(?m)^\s*["'']?(?:http_headers|env_http_headers|query_params|auth)["'']?\s*[.=]' -or
         $text -match '(?m)^\s*\[\s*["'']?model_providers["'']?\s*\.\s*["'']?relay["'']?\s*\.')) {
        throw '原服务含专用请求参数或子表。请先核对这些设置是否适用于新地址，未切换。'
    }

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
    $changed = (Get-SwitchUserValue $envKey) -cne $apiKey
    if ($changed) { Set-UserEnvVarNoBroadcast -Name $envKey -Value $apiKey }
    [Environment]::SetEnvironmentVariable($envKey, $apiKey, "Process")
    Set-Item -Path "Env:$envKey" -Value $apiKey
    $envKey
}

function Invoke-CodexCommit {
    param($Profile, [string]$Model)
    # The user variable is shared by all Codex homes in this login session.
    $gate = Enter-SwitchLock 60
    try {
        $name = Get-CodexEnvKey
        $oldUser = Get-SwitchUserValue $name
        $oldProcess = [Environment]::GetEnvironmentVariable($name, "Process")
        try {
            Set-CodexProviderApiKey $Profile | Out-Null
            $path = Write-CodexProvider $Profile $Model
        } catch {
            $writeError = $_
            Set-ProcessEnvValue -Name $name -Value $oldProcess | Out-Null
            if ($oldUser -cne $Profile.api_key -and (Get-SwitchUserValue $name) -ceq $Profile.api_key) {
                try { Set-UserEnvVarNoBroadcast -Name $name -Value $oldUser }
                catch { throw "配置未写入，用户环境恢复失败。请先核对当前线路再使用。" }
            }
            throw $writeError
        }
        if ($oldUser -cne $Profile.api_key) { Notify-EnvironmentChanged }
        $path
    } finally {
        Exit-SwitchLock $gate
    }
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
    $present = @($names | Where-Object { $null -ne (Get-SwitchUserValue $_) })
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
