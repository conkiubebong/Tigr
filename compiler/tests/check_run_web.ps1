param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$root = New-Item -ItemType Directory -Path $Output
$source = Join-Path $root.FullName 'main.tg'
@'
print("run-web")
'@ | Set-Content -LiteralPath $source -Encoding ascii
$paths = @('--path', (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'compiler/wasm/lib'))
$output = & $Compiler run $source --web @paths --no-cache 2>&1
if ($LASTEXITCODE -ne 0) { throw "daomai run --web failed ($LASTEXITCODE): $($output -join ' ')" }
$package = Join-Path $root.FullName 'main.web'
if (-not (Test-Path -LiteralPath (Join-Path $package 'app.wasm'))) { throw 'run --web did not create app.wasm' }
foreach ($name in @('tigr_web.js', 'index.html', 'daomaiui.css')) {
    if (-not (Test-Path -LiteralPath (Join-Path $package $name))) { throw "run --web package is missing $name" }
}
if (($output -join "`n") -notmatch 'serve: node compiler/wasm/host/serve.mjs') { throw 'run --web did not print serve command' }
Write-Output 'RUN WEB CHECK PASSED'
