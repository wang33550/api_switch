# 使用 Windows 系统自带的 .NET Framework csc.exe 本地编译零黑框启动器 启动api_switch.exe
$ErrorActionPreference = "Stop"
$cscCandidates = @(
    "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe"
)
$csc = $cscCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $csc) { throw "未找到系统自带的 csc.exe 编译器，可直接双击 启动api_switch.cmd 或 启动托盘常驻.vbs 使用。" }

$src = Join-Path $PSScriptRoot "src\Launcher.cs"
$out = Join-Path $PSScriptRoot "启动api_switch.exe"
& $csc /nologo /target:winexe /optimize+ /out:$out $src
if ($LASTEXITCODE -ne 0) { throw "编译失败 (ExitCode=$LASTEXITCODE)" }
Write-Host "已生成: $out" -ForegroundColor Green
