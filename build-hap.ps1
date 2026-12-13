# 本机命令行构建（不签名）
# 用法：右键「使用 PowerShell 运行」，或  powershell -ExecutionPolicy Bypass -File build-hap.ps1
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

$env:NODE_HOME = 'C:\tools\node'
$env:JAVA_HOME = 'C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot'
$env:DEVECO_SDK_HOME = 'E:\ohos-sdk\sdkroot'
$env:OHOS_BASE_SDK_HOME = 'E:\ohos-sdk\sdkroot'
$env:NODE_PATH = Join-Path $root 'hvigor\hvigor-node-modules\node_modules'
$env:Path = "$($env:NODE_HOME);$($env:JAVA_HOME)\bin;$($env:Path)"

$hvigor = Join-Path $root 'hvigor\hvigor-node-modules\node_modules\@ohos\hvigor\bin\hvigor.js'
if (-not (Test-Path $hvigor)) {
    Write-Host "缺少 hvigor，请先执行：npm install --prefix hvigor\hvigor-node-modules --registry=https://repo.harmonyos.com/npm @ohos/hvigor@6.26.8 @ohos/hvigor-ohos-plugin@6.26.8" -ForegroundColor Red
    exit 1
}

Write-Host '[构建] assembleHap ...' -ForegroundColor Cyan
& "$($env:NODE_HOME)\node.exe" $hvigor --mode module -p product=default -p buildMode=debug assembleHap --no-daemon
if ($LASTEXITCODE -ne 0) {
    Write-Host '构建失败，日志在 .hvigor\outputs\build-logs\' -ForegroundColor Red
    exit $LASTEXITCODE
}

$hap = Join-Path $root 'entry\build\default\outputs\default\entry-default-unsigned.hap'
if (Test-Path $hap) {
    $f = Get-Item $hap
    Write-Host ("[完成] {0}  {1:N1} KB" -f $f.FullName, ($f.Length / 1KB)) -ForegroundColor Green
    Write-Host ("        sha256 = {0}" -f (Get-FileHash $hap -Algorithm SHA256).Hash.ToLower())
} else {
    Write-Host '构建成功但没找到 HAP 产物' -ForegroundColor Yellow
}
