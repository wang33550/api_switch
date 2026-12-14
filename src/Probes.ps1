function Get-ModelVersionKey {
    # Sortable key for "newest first": integer major/minor/patch (so 6.10 > 6.2), then a tier rank
    # (newer families like sol/astra outrank plain names), then date suffixes.
    param([string]$Id)
    $s = ([string]$Id).ToLowerInvariant() -replace '\[\d+[km]\]', ''
    # Date snapshots are tiebreakers. A parameter count such as 120b is not a version.
    $snapshot = [regex]::Match($s, '(?<!\d)(20\d{2})[-.]?([01]\d)[-.]?([0-3]\d)(?!\d)')
    $versionText = $s
    if ($snapshot.Success) { $versionText = $s.Remove($snapshot.Index, $snapshot.Length) }
    $versionText = $versionText -replace '(?<!\d)\d+(\.\d+)?[bkm]\b', ''
    $nums = @([regex]::Matches($versionText, '\d+(?:\.\d+)?') | ForEach-Object { $_.Value })
    $major = 0; $minor = 0; $patch = 0; $date = 0L
    if ($snapshot.Success) { $date = [long]($snapshot.Value -replace '\D','') }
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
    # Local heuristic for auto-selection. A manual pin takes precedence in Get-EffectiveModel.
    param([string]$AppType, [string[]]$Models)
    $candidates = @($Models | Where-Object { Test-ChatModelId $AppType $_ })
    if ($candidates.Count -eq 0) { return "" }
    if ((Normalize-AppType $AppType) -eq 'codex') {
        $versioned = @($candidates | Where-Object { $_ -match '^gpt-\d+(?:[.-]|$)' })
        if ($versioned.Count) { $candidates = $versioned }
    }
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
    if ($Profile.last_success -and $Profile.last_success.latest) { return [string]$Profile.last_success.latest }
    if ($Profile.last_test -and $Profile.last_test.ok -and $Profile.last_test.latest) { return [string]$Profile.last_test.latest }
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
            elseif ((Normalize-AppType $AppType) -eq 'codex' -and -not $result.latest) {
                $result.status = "incompatible"; $result.error = "模型列表中没有可识别的 Codex 主模型"; $result.ok = $false
            } elseif ((Normalize-AppType $AppType) -eq 'claudecode' -and (Get-ClaudeModelMap $ids).Count -eq 0) {
                $result.status = "incompatible"; $result.error = "模型列表中没有可映射的 Claude 系列"; $result.ok = $false
            }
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
    $handler.AllowAutoRedirect = $false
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
        # Stamp completions as they arrive. Preserve input order in the returned array.
        $waiting = [Collections.Generic.List[object]]::new()
        foreach ($x in @($pending)) { $waiting.Add($x) }
        while ($waiting.Count) {
            $tasks = [Threading.Tasks.Task[]]@($waiting | ForEach-Object { $_.Task })
            $done = [Threading.Tasks.Task]::WaitAny($tasks)
            $waiting[$done].Watch.Stop()
            $waiting.RemoveAt($done)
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
    $quotaTail = if ($quota) { " · 估算 $quota" } else { "" }
    $head = switch ([string]$Test.status) {
        "ok" { "✔ 正常 $($Test.ms)ms$quotaTail" }
        "key" { "✘ Key 失效" }
        "url" { "✘ 地址不可达" }
        "quota" { "⚠ 额度/限流" }
        "server" { "⚠ 服务端错误" }
        "empty" { "⚠ 无可用模型" }
        "stale" { "已跳过过期结果" }
        "incompatible" { "⚠ 无匹配主模型" }
        default { "✘ 失败" }
    }
    if ($when) { "$head ($when)" } else { $head }
}

function Format-ProbeReport {
    param($Probe, $Profile = $null)
    $name = if ($Profile) { "$(Get-AppDisplayName $Profile.app_type) / $($Profile.relay) / $($Profile.group)`r`n" } else { "" }
    if (-not $Probe.ok) { return "$name$(Format-ProbeStatus $Probe)`r`n$($Probe.error)`r`n$($Probe.url)" }
    $lines = @("${name}连接正常 ($($Probe.ms) ms)，接口列出 $(@($Probe.models).Count) 个模型。未测试实际推理。")
    if ($Probe.latest) { $lines += "最新模型: $($Probe.latest)" }
    $quota = [string](Get-NoteProperty $Probe "quota" "")
    if ($quota) { $lines += "额度估算: $quota" }
    if ($Profile -and $Profile.app_type -eq "codex" -and $Profile.model -and @($Probe.models) -notcontains $Profile.model) {
        $lines += "注意: 固定的模型 $($Profile.model) 不在中转站列表里。"
    }
    $lines -join "`r`n"
}

function Save-ProbeResultUnlocked {
    # Stores the result on the profile (re-read from disk so concurrent edits aren't lost).
    param([string]$ProfileKey, $Probe, $ExpectedProfile = $null, [object[]]$KnownProfiles = $null)
    if ($null -ne $KnownProfiles) {
        $p = Read-ProfileSnapshot -ProfileKey $ProfileKey -KnownProfiles $KnownProfiles
    } else {
        $p = Find-ProfileByKey (Read-AllProfiles) $ProfileKey
    }
    if ($null -eq $p) {
        if ($ExpectedProfile -and $ExpectedProfile._source_config_path) { throw "测试期间线路已修改或删除。" }
        return $null
    }
    if ($ExpectedProfile -and (
        [string]$p.revision -cne [string]$ExpectedProfile.revision -or
        $p.relay -cne $ExpectedProfile.relay -or
        $p.api_key -cne $ExpectedProfile.api_key -or
        $p.base_url -cne $ExpectedProfile.base_url -or
        $p.app_type -cne $ExpectedProfile.app_type -or
        $p.model -cne $ExpectedProfile.model -or
        $p.group -cne $ExpectedProfile.group -or
        (ConvertTo-IsoString (Get-NoteProperty $p.last_test "at" "")) -cne
            (ConvertTo-IsoString (Get-NoteProperty $ExpectedProfile.last_test "at" ""))
    )) {
        throw "测试期间线路已修改，请刷新后重试。"
    }
    $p.last_test = [pscustomobject]@{
        at = (Get-Date).ToString("s"); ok = [bool]$Probe.ok; status = [string]$Probe.status; error = [string]$Probe.error
        code = [int]$Probe.code; ms = [int]$Probe.ms; latest = [string]$Probe.latest
        quota = [string](Get-NoteProperty $Probe "quota" ""); models = @($Probe.models)
    }
    if ($Probe.ok) {
        $p.last_success = $p.last_test
        $samples = @($p.latencies | Where-Object { $null -ne $_ } | Select-Object -Last 11)
        Set-NoteProperty $p "latencies" ($samples + [int]$Probe.ms)
    }
    elseif ($Probe.status -in @('key','empty','incompatible')) { $p.last_success = $null }
    Save-Profile $p -KeepTimestamp | Out-Null
    $p
}

function Save-ProbeResult {
    param([string]$ProfileKey, $Probe, $ExpectedProfile = $null, [object[]]$KnownProfiles = $null)
    $gate = Enter-SwitchLock
    try {
        Save-ProbeResultUnlocked -ProfileKey $ProfileKey -Probe $Probe -ExpectedProfile $ExpectedProfile -KnownProfiles $KnownProfiles
    } finally { Exit-SwitchLock $gate }
}

function Test-Profiles {
    # Probes several keys in parallel (HttpClient, one request per key) and saves every result.
    # Returns one row per key: Profile + Probe.
    param([string[]]$ProfileKeys, [int]$TimeoutSec = 15)
    $all = Read-AllProfiles
    $index = @{}
    foreach ($row in $all) { $index[$row.profile_key] = $row }
    $targets = @($ProfileKeys | ForEach-Object { $index[$_] } | Where-Object { $_ })
    if ($targets.Count -eq 0) { return @() }
    $items = @($targets | ForEach-Object { @{ AppType = $_.app_type; BaseUrl = $_.base_url; ApiKey = $_.api_key } })
    $probes = @(Invoke-ProbeBatch -Items $items -TimeoutSec $TimeoutSec)
    $rows = for ($i = 0; $i -lt $targets.Count; $i++) {
        try {
            $saved = Save-ProbeResult $targets[$i].profile_key $probes[$i] -ExpectedProfile $targets[$i] -KnownProfiles @($targets[$i])
        } catch {
            if ($_.Exception.Message -notlike '测试期间线路已修改*') { throw }
            $saved = $null
            $probes[$i] = [pscustomobject]@{ok=$false;status='stale';error='线路已修改或删除，已丢弃旧结果。';models=@()}
        }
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
