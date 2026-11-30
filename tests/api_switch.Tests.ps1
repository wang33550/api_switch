# Automated tests for api_provider_switcher.ps1 (add / edit / delete / test / switch).
# Everything runs against throwaway CODEX_HOME / CLAUDE_HOME folders and a local mock HTTP server,
# so real configs, real keys and real relays are never touched.
#
#   pwsh -NoProfile -File .\tests\run-tests.ps1

$script:Failures = [System.Collections.Generic.List[string]]::new()
$script:Passed = 0
$script:SuiteWatch = [Diagnostics.Stopwatch]::StartNew()

function Assert-True([bool]$Condition, [string]$Message) {
    if ($Condition) { $script:Passed++ } else { $script:Failures.Add($Message) }
}
function Assert-Equal($Expected, $Actual, [string]$Message) {
    Assert-True ([string]$Expected -eq [string]$Actual) "$Message (expected '$Expected', got '$Actual')"
}
function Assert-Throws([scriptblock]$Block, [string]$Pattern, [string]$Message) {
    try { & $Block | Out-Null; $script:Failures.Add("$Message (no error thrown)") }
    catch {
        if ($_.Exception.Message -match $Pattern) { $script:Passed++ }
        else { $script:Failures.Add("$Message (wrong error: $($_.Exception.Message))") }
    }
}
function Test-Case([string]$Name, [scriptblock]$Body) {
    $before = $script:Failures.Count
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { & $Body } catch { $script:Failures.Add("$Name threw: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)") }
    $sw.Stop()
    $mark = if ($script:Failures.Count -eq $before) { "PASS" } else { "FAIL" }
    Write-Host ("[{0}] ({1,5} ms) {2}" -f $mark, $sw.ElapsedMilliseconds, $Name)
}

# ---- sandbox ------------------------------------------------------------------
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("api_switch_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$codexHome = Join-Path $sandbox ".codex"
$claudeHome = Join-Path $sandbox ".claude"
New-Item -ItemType Directory -Path $codexHome, $claudeHome -Force | Out-Null
$script:SandboxRoot = $sandbox

# The script writes RELAY_API_KEY to HKCU\Environment on switch; remember and restore it.
$savedRelayKey = [Environment]::GetEnvironmentVariable("RELAY_API_KEY", "User")

. (Join-Path $PSScriptRoot "..\api_provider_switcher.ps1") -LibraryOnly -CodexHome $codexHome -ClaudeHome $claudeHome
$script:CodexHome = $codexHome
$script:ClaudeHome = $claudeHome
# Never broadcast WM_SETTINGCHANGE from tests.
function Notify-EnvironmentChanged {}
# These tests exercise config files; never clear the real user's Anthropic environment.
function Clear-ClaudeUserEnvOverrides {}

# ---- concurrent mock relay (C# ThreadPool, zero head-of-line blocking) -------
# /good/v1/models   -> 200 model list (needs key containing "sk-good")
# /bad/v1/models    -> 401
# /rate/v1/models   -> 429
# /pay/v1/models    -> 402
# /err500/v1/models -> 500
# /empty/v1/models  -> 200 empty model list
# /html/v1/models   -> 200 HTML page (address replaced by a landing page)
# /slow/v1/models   -> sleeps 2.2s concurrently (tests timeout and parallel batching)
if (-not ("ApiSwitchTest.MockRelayServer" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Net;
using System.Text;
using System.Threading;

namespace ApiSwitchTest {
    public sealed class MockRelayServer : IDisposable {
        private readonly HttpListener _listener = new HttpListener();
        private readonly Thread _acceptThread;
        private volatile bool _stopped;

        public MockRelayServer(int port) {
            _listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
            _listener.Start();
            _acceptThread = new Thread(AcceptLoop);
            _acceptThread.IsBackground = true;
            _acceptThread.Start();
        }

        private void AcceptLoop() {
            while (!_stopped && _listener.IsListening) {
                HttpListenerContext ctx;
                try { ctx = _listener.GetContext(); }
                catch { break; }
                ThreadPool.QueueUserWorkItem(HandleRequest, ctx);
            }
        }

        private static void HandleRequest(object state) {
            HttpListenerContext ctx = (HttpListenerContext)state;
            try {
                string path = ctx.Request.Url.AbsolutePath;
                string auth = ctx.Request.Headers["Authorization"] ?? "";
                int code = 200;
                string contentType = "application/json";
                string body;

                if (path.Equals("/slow/v1/models", StringComparison.OrdinalIgnoreCase)) {
                    Thread.Sleep(2200);
                }
                if (path.StartsWith("/notype/", StringComparison.OrdinalIgnoreCase)) {
                    contentType = null;
                    path = "/good/v1/models";
                }

                if (path.StartsWith("/html/", StringComparison.OrdinalIgnoreCase)) {
                    contentType = "text/html";
                    body = "<html><body>moved</body></html>";
                } else if (path.StartsWith("/rate/", StringComparison.OrdinalIgnoreCase)) {
                    code = 429;
                    body = "{\"error\":\"rate limited\"}";
                } else if (path.StartsWith("/pay/", StringComparison.OrdinalIgnoreCase)) {
                    code = 402;
                    body = "{\"error\":\"insufficient quota\"}";
                } else if (path.StartsWith("/err500/", StringComparison.OrdinalIgnoreCase)) {
                    code = 500;
                    body = "{\"error\":\"internal server error\"}";
                } else if (path.StartsWith("/empty/", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"list\",\"data\":[]}";
                } else if (path.StartsWith("/bad/", StringComparison.OrdinalIgnoreCase) ||
                           (path.StartsWith("/good/", StringComparison.OrdinalIgnoreCase) && auth.IndexOf("sk-good", StringComparison.OrdinalIgnoreCase) < 0)) {
                    code = 401;
                    body = "{\"error\":\"invalid key\"}";
                } else if (path.Equals("/quota/v1/models", StringComparison.OrdinalIgnoreCase) ||
                           path.Equals("/unlim/v1/models", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"list\",\"data\":[{\"id\":\"gpt-6.2-sol\"},{\"id\":\"gpt-6.10-sol\"},{\"id\":\"claude-opus-4-10\"}]}";
                } else if (path.Equals("/quota/v1/dashboard/billing/subscription", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"billing_subscription\",\"hard_limit_usd\":50.0}";
                } else if (path.StartsWith("/quota/v1/dashboard/billing/usage", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"list\",\"total_usage\":1250.0}";
                } else if (path.Equals("/unlim/v1/dashboard/billing/subscription", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"billing_subscription\",\"hard_limit_usd\":100000000}";
                } else if (path.StartsWith("/unlim/v1/dashboard/billing/usage", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"list\",\"total_usage\":125.0}";
                } else if (path.Equals("/good/v1/models", StringComparison.OrdinalIgnoreCase) ||
                           path.Equals("/slow/v1/models", StringComparison.OrdinalIgnoreCase)) {
                    body = "{\"object\":\"list\",\"data\":[{\"id\":\"gpt-5.5\"},{\"id\":\"gpt-6-astra\"},{\"id\":\"gpt-6.1-sol\"},{\"id\":\"gpt-6-luna\"},{\"id\":\"gpt-image-2\"},{\"id\":\"codex-auto-review\"},{\"id\":\"claude-opus-5-5\"},{\"id\":\"claude-sonnet-5\"}]}";
                } else {
                    code = 404;
                    body = "{\"error\":\"not found\"}";
                }

                byte[] bytes = Encoding.UTF8.GetBytes(body);
                ctx.Response.StatusCode = code;
                if (contentType != null) ctx.Response.ContentType = contentType;
                ctx.Response.OutputStream.Write(bytes, 0, bytes.Length);
                ctx.Response.Close();
            } catch {
                try { ctx.Response.Abort(); } catch {}
            }
        }

        public void Dispose() {
            _stopped = true;
            try { _listener.Stop(); } catch {}
            try { _listener.Close(); } catch {}
        }
    }
}
"@
}
$port = Get-Random -Minimum 20000 -Maximum 40000
$mockServer = New-Object ApiSwitchTest.MockRelayServer($port)
$base = "http://127.0.0.1:$port"

try {
    Test-Case "latest model selection follows the official ordering" {
        $codex = 'codex-auto-review', 'gpt-5.5', 'gpt-5.5-openai-compact', 'gpt-5.6-sol', 'gpt-6-astra', 'gpt-6-luna', 'gpt-6-sol', 'gpt-6.1-sol', 'gpt-image-2'
        Assert-Equal "gpt-6.1-sol" (Get-LatestModel codex $codex) "codex newest"
        Assert-Equal "gpt-6.10-sol" (Get-LatestModel codex @('gpt-6.1-sol', 'gpt-6.2-sol', 'gpt-6.10-sol')) "two-digit minor version beats 6.2"
        Assert-Equal "gpt-6-astra" (Get-LatestModel codex @('gpt-5.4', 'gpt-6-sol', 'gpt-6-astra', 'gpt-6-luna', 'gpt-5.4-mini')) "codex without 6.1"
        Assert-Equal "claude-opus-5-5" (Get-LatestModel claudecode @('claude-sonnet-4-6', 'claude-opus-5', 'claude-opus-5-5', 'claude-fable-5-1', 'claude-haiku-4-5-20251001')) "claude newest"
        Assert-Equal "claude-opus-4-10" (Get-LatestModel claudecode @('claude-opus-4-9', 'claude-opus-4-10')) "claude two-digit minor"
        Assert-Equal "claude-opus-4-6" (Get-LatestModel claudecode @('claude-haiku-4-5-20251001', 'claude-opus-4-6', 'claude-sonnet-4-6')) "claude 4.6 tier"
        Assert-Equal "" (Get-LatestModel codex @('gpt-image-2', 'codex-auto-review')) "no chat model"
    }

    Test-Case "relay name is derived from the URL" {
        Assert-Equal "relay-a" (Get-RelayNameFromUrl "https://relay-a.example/v1") "plain host"
        Assert-Equal "relay-a" (Get-RelayNameFromUrl "https://api.relay-a.example/v1") "api. prefix"
        Assert-Equal "relay-b" (Get-RelayNameFromUrl "https://relay-b.top") "no path"
    }

    Test-Case "add: new relay, second key, validation" {
        $a = Add-KeyProfile -AppType codex -Relay "mock" -BaseUrl "$base/good/v1" -Group "plus" -ApiKey "sk-good"
        Assert-Equal "mock" $a.relay "relay saved"
        Assert-Equal "plus" $a.group "group saved"
        $b = Add-KeyProfile -AppType codex -Relay "MOCK" -BaseUrl "$base/good/v1/" -Group "team" -ApiKey "sk-good2"
        Assert-Equal "mock" $b.relay "second key joins existing relay (case-insensitive)"
        Assert-Equal "$base/good/v1" $b.base_url "second key inherits relay URL"
        Assert-Equal 2 @(Read-AllProfiles).Count "two keys stored"
        Assert-Throws { Add-KeyProfile -AppType codex -Relay "mock" -BaseUrl "$base/good/v1" -Group "PLUS" -ApiKey "x" } "已有分组" "duplicate group rejected"
        Assert-Throws { Add-KeyProfile -AppType codex -Relay "mock" -BaseUrl "https://other.example/v1" -Group "z" -ApiKey "x" } "已存在" "relay with different URL rejected"
        Assert-Throws { Add-KeyProfile -AppType codex -Relay "x" -BaseUrl "not a url" -Group "g" -ApiKey "k" } "Base URL" "bad URL rejected"
        Assert-Throws { Add-KeyProfile -AppType codex -Relay "x" -BaseUrl "https://x.example" -Group "g" -ApiKey " " } "API Key" "empty key rejected"
        $c = Add-KeyProfile -AppType claudecode -Relay "mock" -BaseUrl "$base/good" -Group "默认" -ApiKey "sk-good"
        Assert-Equal "claudecode" $c.app_type "same relay name allowed under another tool"
    }

    Test-Case "keys are stored encrypted, never in plaintext" {
        foreach ($f in Get-ChildItem (Join-Path $codexHome "api_switch") -Recurse -Filter config.json) {
            $text = Get-Content $f.FullName -Raw
            Assert-True ($text -notmatch "sk-good") "plaintext key found in $($f.Name)"
            Assert-True ($text -match "api_key_protected") "protected field missing in $($f.FullName)"
        }
        $p = @(Read-AllProfiles | Where-Object { $_.group -eq "plus" })[0]
        Assert-Equal "sk-good" $p.api_key "key decrypts back"
    }

    Test-Case "edit: group, key, model; relay rename and URL change" {
        $p = @(Read-AllProfiles | Where-Object { $_.app_type -eq "codex" -and $_.group -eq "team" })[0]
        $u = Update-KeyProfile -ProfileKey $p.profile_key -Group "team-2" -ApiKey "" -Model "gpt-6-astra"
        Assert-Equal "team-2" $u.group "group renamed"
        Assert-Equal "sk-good2" $u.api_key "blank key keeps saved key"
        Assert-Equal "gpt-6-astra" $u.model "model pinned"
        Assert-Throws { Update-KeyProfile -ProfileKey $p.profile_key -Group "plus" } "已有分组" "rename onto existing group rejected"
        $u = Update-KeyProfile -ProfileKey $p.profile_key -Group "team-2" -ApiKey "sk-good3" -Model ""
        Assert-Equal "sk-good3" $u.api_key "key replaced"
        Assert-Equal "" $u.model "model back to auto"

        $r = Update-Relay -AppType codex -Relay "mock" -NewName "mock2" -NewBaseUrl "$base/good/v1"
        Assert-Equal 2 $r.Count "rename touches both keys"
        Assert-True (-not $r.UrlChanged) "URL unchanged"
        Assert-Equal 2 @(Get-RelayProfiles (Read-AllProfiles) codex "mock2").Count "both keys moved to new name"
        Assert-Equal 1 @(Get-RelayProfiles (Read-AllProfiles) claudecode "mock").Count "other tool's relay untouched"
        Assert-Throws { Update-Relay -AppType codex -Relay "mock2" -NewName "x" -NewBaseUrl "ftp://x" } "Base URL" "bad relay URL rejected"
        Add-KeyProfile -AppType codex -Relay "other" -BaseUrl "$base/bad/v1" -Group "g" -ApiKey "sk-x" | Out-Null
        Assert-Throws { Update-Relay -AppType codex -Relay "other" -NewName "mock2" -NewBaseUrl "$base/bad/v1" } "已有中转站" "rename onto existing relay rejected"
    }

    Test-Case "test: ok / bad key / wrong address / html / unreachable / timeout" {
        $ok = Invoke-ProviderProbe -AppType codex -BaseUrl "$base/good/v1" -ApiKey "sk-good"
        Assert-True $ok.ok "good key ok"
        Assert-Equal "gpt-6.1-sol" $ok.latest "latest model from list"
        $nt = Invoke-ProviderProbe -AppType codex -BaseUrl "$base/notype/v1" -ApiKey "sk-good"
        Assert-True $nt.ok "response without Content-Type still parsed ($($nt.status): $($nt.error))"
        Assert-Equal "key" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/good/v1" -ApiKey "sk-wrong").status "wrong key -> key"
        Assert-Equal "key" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/bad/v1" -ApiKey "sk-good").status "401 -> key"
        Assert-Equal "quota" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/rate/v1" -ApiKey "sk-good").status "429 -> quota"
        Assert-Equal "quota" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/pay/v1" -ApiKey "sk-good").status "402 -> quota"
        Assert-Equal "server" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/err500/v1" -ApiKey "sk-good").status "500 -> server"
        Assert-Equal "empty" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/empty/v1" -ApiKey "sk-good").status "empty models -> empty"
        Assert-Equal "url" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/missing/v1" -ApiKey "k").status "404 -> url"
        Assert-Equal "url" (Invoke-ProviderProbe -AppType codex -BaseUrl "$base/html/v1" -ApiKey "k").status "html -> url"
        Assert-Equal "url" (Invoke-ProviderProbe -AppType codex -BaseUrl "http://127.0.0.1:1/v1" -ApiKey "k" -TimeoutSec 2).status "refused -> url"
        $claude = Invoke-ProviderProbe -AppType claudecode -BaseUrl "$base/good" -ApiKey "sk-good"
        Assert-True $claude.ok "claude path appends /v1"
        Assert-Equal "claude-opus-5-5" $claude.latest "claude latest"
        Assert-Equal "" $claude.quota "unsupported billing endpoint stays silent"

        $qFinite = Invoke-ProviderProbe -AppType codex -BaseUrl "$base/quota/v1" -ApiKey "sk-good"
        Assert-True $qFinite.ok "quota relay ok"
        Assert-Equal "gpt-6.10-sol" $qFinite.latest "quota relay picks 6.10 over 6.2"
        Assert-Equal "余 `$37.50" $qFinite.quota "remaining USD computed from subscription - usage"
        Assert-True ((Format-ProbeStatus $qFinite) -match '余 \$37\.50') "status displays remaining balance"

        $qUnlim = Invoke-ProviderProbe -AppType claudecode -BaseUrl "$base/unlim" -ApiKey "sk-good"
        Assert-True $qUnlim.ok "unlimited quota relay ok"
        Assert-Equal "无限 (已用 `$1.25)" $qUnlim.quota "unlimited token displays used USD"

        $slow = @(Test-Profiles -ProfileKeys @((Add-KeyProfile -AppType codex -Relay "slow" -BaseUrl "$base/slow/v1" -Group "g" -ApiKey "sk-good").profile_key) -TimeoutSec 1)[0]
        Assert-Equal "url" $slow.Probe.status "timeout -> url"
        Assert-True ($slow.Probe.error -match "超时") "timeout message"
    }

    Test-Case "test all: parallel, results saved per key" {
        $keys = @(Read-AllProfiles | ForEach-Object { $_.profile_key })
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $rows = @(Test-Profiles -ProfileKeys $keys -TimeoutSec 4)
        Assert-Equal $keys.Count $rows.Count "one row per key"
        Assert-True ($sw.ElapsedMilliseconds -lt 3800) "runs in parallel (took $($sw.ElapsedMilliseconds) ms; slow relay alone is 2.2s)"
        $saved = Read-AllProfiles
        Assert-True (@($saved | Where-Object { $null -eq $_.last_test }).Count -eq 0) "every key has a saved result"
        $bad = @($saved | Where-Object { $_.relay -eq "other" })[0]
        Assert-Equal "key" $bad.last_test.status "bad relay marked key-invalid"
        $good = @($saved | Where-Object { $_.relay -eq "mock2" -and $_.group -eq "plus" })[0]
        Assert-True $good.last_test.ok "good key marked ok"
        Assert-Equal "gpt-6.1-sol" (Get-EffectiveModel $good) "auto model resolves to latest"
        Assert-True ((Format-TestSummary $rows) -match "正常 \d+ 个，异常 \d+ 个") "summary text"
        $p = @($saved | Where-Object { $_.group -eq "team-2" })[0]
        $u = Update-KeyProfile -ProfileKey $p.profile_key -Group "team-2" -ApiKey "sk-good-new"
        Assert-True ($null -eq $u.last_test) "changing the key clears the old test result"
        Update-Relay -AppType codex -Relay "mock2" -NewName "mock2" -NewBaseUrl "$base/good/v1/" | Out-Null
        Assert-True (-not (Update-Relay -AppType codex -Relay "mock2" -NewName "mock2" -NewBaseUrl "$base/good/v1").UrlChanged) "trailing slash is the same URL"
    }

    Test-Case "switch: writes Codex config with latest model, keeps other settings" {
        $cfg = Join-Path $codexHome "config.toml"
        @(
            'model = "old-model"', 'model_provider = "relay"', 'model_context_window = 872000', '',
            '[model_providers.relay]', 'name = "relay"', 'base_url = "https://old.example/v1"', '',
            '[features]', 'goals = true', '',
            '[shell_environment_policy.set]', 'ANTHROPIC_BASE_URL = "https://keep.example"'
        ) -join "`n" | Set-Content -LiteralPath $cfg -NoNewline -Encoding utf8
        $p = @(Read-AllProfiles | Where-Object { $_.relay -eq "mock2" -and $_.group -eq "plus" })[0]
        $r = Use-Profile $p
        Assert-Equal "gpt-6.1-sol" $r.Model "auto model written"
        $text = Get-Content $cfg -Raw
        Assert-True ($text -match '(?m)^model = "gpt-6\.1-sol"') "model line"
        Assert-True ($text -match [regex]::Escape("base_url = `"$base/good/v1`"")) "provider base_url"
        Assert-True ($text -match '(?m)^model_context_window = 872000') "top-level key preserved"
        Assert-True ($text -match '(?ms)^\[features\]\s+goals = true') "features preserved"
        Assert-True ($text -match 'ANTHROPIC_BASE_URL = "https://keep.example"') "shell env preserved"
        $head = $text.Substring(0, $text.IndexOf("[model_providers.relay]"))
        Assert-True ($head -match 'model_context_window') "top-level key stays above provider table"
        Assert-Equal $p.profile_key (Get-ActiveProfileKey (Read-AllProfiles) codex) "active key detected"
        Assert-True ((Invoke-ApiSwitchSelfCheck $p).Report -match "base_url: $([regex]::Escape($base))") "self check reads new config"

        $pinned = @(Read-AllProfiles | Where-Object { $_.group -eq "team-2" })[0]
        Update-KeyProfile -ProfileKey $pinned.profile_key -Group "team-2" -ApiKey "sk-good" -Model "gpt-6-astra" | Out-Null
        $r = Use-Profile (Find-ProfileByKey (Read-AllProfiles) $pinned.profile_key)
        Assert-Equal "gpt-6-astra" $r.Model "pinned model wins over latest"

        $badKey = @(Read-AllProfiles | Where-Object { $_.relay -eq "other" })[0]
        $r = Use-Profile $badKey
        Assert-True ($r.Note -match "测试未通过") "switching to a dead key warns"
        Assert-True ((Get-Content $cfg -Raw) -match '(?m)^model = "gpt-6-astra"') "dead key with no known model leaves model unchanged"
    }

    Test-Case "switch: Claude Code settings.json" {
        $settings = Join-Path $claudeHome "settings.json"
        '{"env":{"ANTHROPIC_API_KEY":"old","OTHER":"1"},"theme":"dark"}' | Set-Content -LiteralPath $settings -Encoding utf8
        $p = @(Read-AllProfiles | Where-Object { $_.app_type -eq "claudecode" })[0]
        Use-Profile $p | Out-Null
        $j = Get-Content $settings -Raw | ConvertFrom-Json
        Assert-Equal "$base/good" $j.env.ANTHROPIC_BASE_URL "base url"
        Assert-Equal "sk-good" $j.env.ANTHROPIC_AUTH_TOKEN "token"
        Assert-True (-not ($j.env.PSObject.Properties.Name -contains "ANTHROPIC_API_KEY")) "conflicting key removed"
        Assert-Equal "1" $j.env.OTHER "other env kept"
        Assert-Equal "dark" $j.theme "other settings kept"
        Assert-Equal $p.profile_key (Get-ActiveProfileKey (Read-AllProfiles) claudecode) "active claude key"
        Assert-Equal "opus" $j.model "stable default alias saved"
        Assert-Equal "claude-opus-5-5" $j.env.ANTHROPIC_DEFAULT_OPUS_MODEL "opus resolves to provider ID"
        Assert-Equal "claude-sonnet-5" $j.env.ANTHROPIC_DEFAULT_SONNET_MODEL "sonnet resolves independently"
        Assert-True (-not ($j.env.PSObject.Properties.Name -contains 'ANTHROPIC_DEFAULT_HAIKU_MODEL')) "missing family is not invented"
    }

    Test-Case "Claude aliases: numeric versions, dated IDs, and provider suffixes" {
        $map = Get-ClaudeModelMap @('claude-opus-5-9', 'claude-opus-5-10-high-fast', 'claude-opus-5-10',
            'claude-fable-5-2-high-fast', 'claude-fable-5-1', 'claude-sonnet-4-6',
            'claude-sonnet-4-5-20250929', 'claude-haiku-4-5-20251001', 'claude-haiku-5-5',
            'claude-opus-9-thinking', 'gpt-6.1-sol')
        Assert-Equal 'claude-opus-5-10' $map.opus "version 5.10 beats 5.9; standard name beats suffix at same version"
        Assert-Equal 'claude-fable-5-2-high-fast' $map.fable "suffix retained when required by provider"
        Assert-Equal 'claude-sonnet-4-6' $map.sonnet "date is not misread as model minor version"
        Assert-Equal 'claude-haiku-5-5' $map.haiku "haiku selected from its own family"
        Assert-Equal 0 (Get-ClaudeModelMap @('gpt-6-sol', 'claude-opus-9-thinking')).Count "nonchat and unrelated models rejected"
    }

    Test-Case "Claude aliases: switching providers replaces old mappings and keeps family and effort" {
        $settings = Join-Path $claudeHome 'settings.json'
        $j = Get-Content $settings -Raw | ConvertFrom-Json
        Set-NoteProperty $j 'model' 'claude-fable-5-2-high-fast'
        Set-NoteProperty $j 'effortLevel' 'high'
        Set-NoteProperty $j.env 'ANTHROPIC_MODEL' 'claude-fable-5-2-high-fast'
        Set-NoteProperty $j.env 'ANTHROPIC_DEFAULT_HAIKU_MODEL' 'claude-haiku-stale'
        Set-NoteProperty $j.env 'ANTHROPIC_CUSTOM_MODEL_OPTION' 'claude-fable-stale'
        $j | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $settings -Encoding utf8
        $p = @(Read-AllProfiles | Where-Object { $_.app_type -eq 'claudecode' })[0]
        $nextMap = Get-ClaudeModelMap @('claude-fable-5-2', 'claude-opus-5-5')
        Write-ClaudeProvider $p $nextMap | Out-Null
        $j = Get-Content $settings -Raw | ConvertFrom-Json
        Assert-Equal 'fable' $j.model "chosen family survives changing exact provider IDs"
        Assert-Equal 'claude-fable-5-2' $j.env.ANTHROPIC_DEFAULT_FABLE_MODEL "new provider gets its own exact ID"
        Assert-Equal 'high' $j.effortLevel "effort retained separately"
        Assert-True (-not ($j.env.PSObject.Properties.Name -contains 'ANTHROPIC_MODEL')) "pinned model env removed"
        Assert-True (-not ($j.env.PSObject.Properties.Name -contains 'ANTHROPIC_DEFAULT_HAIKU_MODEL')) "unavailable old family removed"
        Assert-True (-not ($j.env.PSObject.Properties.Name -contains 'ANTHROPIC_CUSTOM_MODEL_OPTION')) "old custom menu item removed"
    }

    Test-Case "Claude aliases: failed probe uses only same-key cache, or leaves config untouched" {
        $settings = Join-Path $claudeHome 'settings.json'
        $p = [pscustomobject]@{ app_type='claudecode'; api_key='sk-bad'; base_url="$base/bad";
            last_test=[pscustomobject]@{ok=$true; models=@('claude-sonnet-4-6')} }
        $r = Use-Profile $p
        Assert-True ($r.Note -match '上次成功') "cached fallback is reported"
        $j = Get-Content $settings -Raw | ConvertFrom-Json
        Assert-Equal 'sonnet' $j.model "unsupported previous family falls back to advertised family"
        Assert-Equal 'claude-sonnet-4-6' $j.env.ANTHROPIC_DEFAULT_SONNET_MODEL "same-key cache used"
        Assert-True (-not ($j.env.PSObject.Properties.Name -contains 'ANTHROPIC_DEFAULT_OPUS_MODEL')) "previous provider mapping not reused"
        $p.last_test = $null
        $before = Get-Content $settings -Raw
        Assert-Throws { Use-Profile $p } '未切换供应商' "no same-key cache aborts switch"
        Assert-Equal $before (Get-Content $settings -Raw) "failure leaves config unchanged"
        # Restore a saved profile so the following import test sees no unsaved Claude provider.
        Use-Profile (@(Read-AllProfiles | Where-Object { $_.app_type -eq 'claudecode' })[0]) | Out-Null
    }

    Test-Case "import: unsaved live config joins relay with same URL" {
        # Point the live config back at the mock2 relay, with a key that isn't saved anywhere.
        Use-Profile (@(Read-AllProfiles | Where-Object { $_.relay -eq "mock2" -and $_.group -eq "plus" })[0]) | Out-Null
        $cfg = Join-Path $codexHome "config.toml"
        $text = (Get-Content $cfg -Raw) -replace 'experimental_bearer_token = "[^"]*"', 'experimental_bearer_token = "sk-good-live"'
        Set-Content -LiteralPath $cfg -Value $text -NoNewline -Encoding utf8
        $before = @(Read-AllProfiles).Count
        $after = @(Ensure-SeededStore)
        Assert-Equal ($before + 1) $after.Count "one key imported"
        $imp = @($after | Where-Object { $_.api_key -eq "sk-good-live" })[0]
        Assert-Equal "mock2" $imp.relay "joined relay with same base_url"
        Assert-Equal "导入" $imp.group "named 导入"
        Assert-Equal $before ([int]@(Ensure-SeededStore).Count - 1) "second run imports nothing"
    }

    Test-Case "migration: legacy plaintext profile files" {
        $legacyDir = Join-Path $codexHome "api_switch\plus__profile_legacy01"
        New-Item -ItemType Directory -Path $legacyDir -Force | Out-Null
        '{"app_type":"codex","profile_key":"profile_legacy01","id":"plus","display_name":"relay-a","base_url":"https://relay-a.example/v1","model":"gpt-5.5","wire_api":"responses","api_key":"sk-legacy","created_at":"05/17/2026 01:40:47","updated_at":"2026-08-20T22:06:24"}' |
            Set-Content -LiteralPath (Join-Path $legacyDir "config.json") -Encoding utf8
        $legacyDir2 = Join-Path $codexHome "api_switch\codex__profile_legacy02"
        New-Item -ItemType Directory -Path $legacyDir2 -Force | Out-Null
        '{"app_type":"codex","profile_key":"profile_legacy02","id":"codex","display_name":"vip-chan","base_url":"https://relay-b.top/v1","api_key_protected":"","api_key":"sk-legacy2"}' |
            Set-Content -LiteralPath (Join-Path $legacyDir2 "config.json") -Encoding utf8
        $all = Read-AllProfiles
        $l1 = Find-ProfileByKey $all "profile_legacy01"
        Assert-Equal "relay-a" $l1.relay "relay from host"
        Assert-Equal "plus" $l1.group "group from old id"
        Assert-Equal "sk-legacy" $l1.api_key "key kept"
        Assert-Equal "gpt-5.5" $l1.model "pinned model kept"
        $l2 = Find-ProfileByKey $all "profile_legacy02"
        Assert-Equal "relay-b" $l2.relay "relay from host"
        Assert-Equal "vip-chan" $l2.group "group from old display name when id is generic"
        $legacyDir3 = Join-Path $codexHome "api_switch\claudecode__profile_legacy03"
        New-Item -ItemType Directory -Path $legacyDir3 -Force | Out-Null
        '{"app_type":"claudecode","profile_key":"profile_legacy03","id":"claudecode","display_name":"relay-a","base_url":"https://relay-a.example","api_key":"sk-legacy3"}' |
            Set-Content -LiteralPath (Join-Path $legacyDir3 "config.json") -Encoding utf8
        Assert-Equal "默认" (Find-ProfileByKey (Read-AllProfiles) "profile_legacy03").group "display name equal to relay name -> 默认"
        Assert-True (-not (Test-Path $legacyDir)) "old folder renamed"
        $new = Get-Content (Join-Path $codexHome "api_switch\codex__profile_legacy01\config.json") -Raw
        Assert-True ($new -notmatch "sk-legacy") "migrated file encrypted"
        # Windows PowerShell's ConvertTo-Json pads with two spaces after the colon.
        Assert-True ($new -match '"updated_at":\s+"2026-08-20T22:06:24"') "timestamp preserved"
        Assert-True ($new -match '"created_at":\s+"2026-05-17T01:40:47"') "legacy US-format timestamp normalized"
    }

    Test-Case "delete: key, relay, CLI selector" {
        $one = @(Read-AllProfiles | Where-Object { $_.relay -eq "slow" })[0]
        Remove-KeyProfile -ProfileKey $one.profile_key | Out-Null
        Assert-True ($null -eq (Find-ProfileByKey (Read-AllProfiles) $one.profile_key)) "key deleted"
        Assert-True (@(Get-ChildItem (Join-Path $codexHome "api_switch") -Directory | Where-Object { $_.Name -like "*$($one.profile_key)" }).Count -eq 0) "folder gone"
        Assert-Throws { Remove-KeyProfile -ProfileKey "profile_nope" } "找不到" "unknown key"
        Assert-Equal "plus" (Resolve-Profile (Read-AllProfiles) "mock2/plus" codex).group "relay/group selector"
        Assert-Throws { Resolve-Profile (Read-AllProfiles) "mock2" codex } "匹配到" "ambiguous relay selector"
        $expected = @(Get-RelayProfiles (Read-AllProfiles) codex "mock2").Count
        Assert-True ($expected -ge 3) "mock2 has plus, team-2 and the imported key ($expected)"
        $n = Remove-Relay -AppType codex -Relay "mock2"
        Assert-Equal $expected $n "relay delete removes all its keys"
        Assert-Equal 0 @(Get-RelayProfiles (Read-AllProfiles) codex "mock2").Count "relay gone"
        Assert-Equal 1 @(Get-RelayProfiles (Read-AllProfiles) claudecode "mock").Count "same-named relay under Claude kept"
        Assert-True ((Get-Content (Join-Path $codexHome "config.toml") -Raw) -match "model_provider") "deleting never touches the live config"
    }

    Test-Case "CLI: version / help / list / add / test / test-all / remove" {
        $script = Join-Path $PSScriptRoot "..\api_provider_switcher.ps1"
        $pwsh = (Get-Process -Id $PID).Path
        $common = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $script, "-CodexHome", $codexHome, "-ClaudeHome", $claudeHome)
        # Run read-only -Version and -Help concurrently to cut subprocess startup overhead.
        $verJob = Start-Job -ScriptBlock { param($exe, $args_) & $exe @args_ -Version 2>&1 | Out-String } -ArgumentList $pwsh, $common
        $helpOut = & $pwsh @common -Help 2>&1 | Out-String
        $verOut = Receive-Job $verJob -Wait -AutoRemoveJob
        Assert-True ($verOut -match "api_switch 1\.1\.2") "version: $verOut"
        Assert-True ($helpOut -match "-List" -and $helpOut -match "-Tray") "help: $helpOut"
        # Combine -Add + -Test in one CLI invocation, and -List + -TestAll in one invocation.
        $out = & $pwsh @common -App codex -Add -Relay "cli" -BaseUrl "$base/good/v1" -Group "g1" -ApiKey "sk-good" -Test "cli/g1" 2>&1 | Out-String
        Assert-True ($out -match "已保存 Codex / cli / g1") "add: $out"
        Assert-True ($out -match "连接正常" -and $out -match "gpt-6\.1-sol") "test: $out"
        $out = & $pwsh @common -List -TestAll 2>&1 | Out-String
        Assert-True ($out -match "cli" -and $out -match "g1" -and $out -match "正常") "list: $out"
        Assert-True ($out -match "共测试 \d+ 个 Key") "test-all: $out"
        $out = & $pwsh @common -App codex -Remove "cli/g1" 2>&1 | Out-String
        Assert-True ($out -match "已删除 Codex / cli / g1") "remove: $out"
    }

    Test-Case "TOML preamble scoping, escaping, billing edge cases, and instance id" {
        $tomlWithTable = @(
            'model_provider = "relay"',
            '',
            '[profiles.demo]',
            'model = "table-model"',
            'model_provider = "table-provider"'
        ) -join "`n"
        $updatedToml = Set-TomlTopString $tomlWithTable "model" 'top-$1-$&-a\b"c'
        $parts = Split-TomlPreamble $updatedToml
        Assert-Equal 'top-$1-$&-a\b"c' (Get-TomlTopString $parts.Preamble "model") "top-level TOML value round-trips with `$ and quotes/backslashes"
        Assert-True ($parts.Rest -match '(?m)^model = "table-model"') "table-level model key untouched"
        Assert-True ($parts.Rest -match '(?m)^model_provider = "table-provider"') "table-level model_provider untouched"
        $removed = Remove-TomlTopKey $updatedToml "model"
        Assert-True ($removed -match '(?m)^model = "table-model"') "Remove-TomlTopKey only removes top-level key"

        $cfgPath = Join-Path $codexHome "config.toml"
        @(
            'model_provider = "relay"',
            '',
            '[profiles.demo]',
            'model = "wrong-table-model"',
            '',
            '[model_providers.relay]',
            'base_url = "https://relay.example/v1"',
            'experimental_bearer_token = "sk-test"'
        ) -join "`n" | Set-Content -LiteralPath $cfgPath -NoNewline -Encoding utf8
        $cur = Read-CodexCurrent
        Assert-Equal "" $cur.model "Read-CodexCurrent ignores model inside [table]"

        Assert-Equal "" (ConvertFrom-BillingQuota -SubCode 200 -SubBody '{"hard_limit_usd":0}' -UsageCode 200 -UsageBody '{"total_usage":0}') "zero limit returns empty"
        Assert-Equal "" (ConvertFrom-BillingQuota -SubCode 200 -SubBody 'not-json' -UsageCode 0 -UsageBody '') "invalid JSON returns empty"
        Assert-Equal "总额 `$50.00" (ConvertFrom-BillingQuota -SubCode 200 -SubBody '{"hard_limit_usd":50}' -UsageCode 404 -UsageBody '') "subscription without usage returns total limit"

        $id1 = Get-InstanceId "C:\Temp\CodexHome\"
        $id2 = Get-InstanceId "c:\temp\codexhome"
        $id3 = Get-InstanceId "C:\Temp\OtherHome"
        Assert-Equal $id1 $id2 "instance id normalizes trailing slash and case"
        Assert-True ($id1.Length -eq 12 -and $id1 -ne $id3) "instance id differs for distinct paths"
    }

    Test-Case "Claude self-check and process tree helpers" {
        $cp = @(Read-AllProfiles | Where-Object { $_.app_type -eq "claudecode" })[0]
        Use-Profile $cp | Out-Null
        $cleanCheck = Invoke-ApiSwitchSelfCheck $cp
        Assert-True ($cleanCheck.Report -match [regex]::Escape("base_url: $($cp.base_url)")) "claude self-check prints active base_url"
        Assert-True ($cleanCheck.Report -notmatch "settings\.json 中仍有 ANTHROPIC_API_KEY") "no conflicting key reported when clean"

        $settingsPath = Join-Path $claudeHome "settings.json"
        $j = Get-Content $settingsPath -Raw | ConvertFrom-Json
        Set-NoteProperty $j.env "ANTHROPIC_API_KEY" "sk-conflict"
        $j | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $settingsPath -Encoding utf8
        $dirtyCheck = Invoke-ApiSwitchSelfCheck $cp
        Assert-True (-not $dirtyCheck.Ok) "claude self-check fails on conflicting ANTHROPIC_API_KEY"
        Assert-True ($dirtyCheck.Report -match "settings\.json 中仍有 ANTHROPIC_API_KEY") "conflict reason reported"

        $desktopProc = [pscustomobject]@{ Name = "ChatGPT.exe"; ExecutablePath = "C:\Program Files\WindowsApps\OpenAI.Codex_1.0\app\ChatGPT.exe"; CommandLine = "" }
        $happyProc = [pscustomobject]@{ Name = "node.exe"; ExecutablePath = "C:\Program Files\nodejs\node.exe"; CommandLine = 'node "C:\Tools\npm\node_modules\happy\dist\index.mjs" daemon start-sync' }
        $claudeProc = [pscustomobject]@{ Name = "claude.exe"; ExecutablePath = "C:\Tools\claude.exe"; CommandLine = "" }
        $otherProc = [pscustomobject]@{ Name = "notepad.exe"; ExecutablePath = "C:\Windows\notepad.exe"; CommandLine = "" }
        Assert-True (Test-CodexDesktopProcess $desktopProc) "detects Codex desktop process"
        Assert-True (Test-HappyProcess $happyProc) "detects happy daemon process"
        Assert-True (Test-CodexRelatedProcess $desktopProc) "Codex desktop is Codex-related"
        Assert-True (Test-ClaudeRelatedProcess $claudeProc) "claude.exe is Claude-related"
        Assert-True (-not (Test-CodexRelatedProcess $otherProc)) "unrelated process ignored for Codex"
        Assert-True (-not (Test-ClaudeRelatedProcess $otherProc)) "unrelated process ignored for Claude"
        Assert-Equal "C:\Tools\npm\node_modules\happy\dist\index.mjs" (Get-HappyMjsPathFromCommandLine $happyProc.CommandLine) "extracts happy mjs path"

        $tree = @(
            [pscustomobject]@{ ProcessId = 10; ParentProcessId = 1 },
            [pscustomobject]@{ ProcessId = 20; ParentProcessId = 10 },
            [pscustomobject]@{ ProcessId = 30; ParentProcessId = 20 },
            [pscustomobject]@{ ProcessId = 40; ParentProcessId = 99 }
        )
        $desc = @(Get-DescendantProcessIds -Processes $tree -RootIds @(10) | Sort-Object)
        Assert-Equal "10,20,30" ($desc -join ",") "descendant traversal finds full subtree only"
    }
} finally {
    if ($mockServer) { $mockServer.Dispose() }
    Set-UserEnvVarNoBroadcast -Name "RELAY_API_KEY" -Value $savedRelayKey
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

$script:SuiteWatch.Stop()
Write-Host ""
Write-Host ("Passed assertions: {0} ({1:F2}s)" -f $script:Passed, $script:SuiteWatch.Elapsed.TotalSeconds)
if ($script:Failures.Count -gt 0) {
    Write-Host "Failures: $($script:Failures.Count)"
    $script:Failures | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
Write-Host "All tests passed."
