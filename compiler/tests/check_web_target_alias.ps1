param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$root = New-Item -ItemType Directory -Path $Output
@'
print("web-target")
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'main.tg') -Encoding ascii
$package = Join-Path $root.FullName 'dist'
& $Compiler build --web --path (Join-Path $PWD 'compiler/wasm/lib') (Join-Path $root.FullName 'main.tg') -o $package --no-cache
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $package 'app.wasm'))) {
    throw 'daomai build --web did not produce a web package'
}
foreach ($name in @('app.wasm', 'tigr_web.js', 'index.html', 'daomaiui.css')) {
    if (-not (Test-Path -LiteralPath (Join-Path $package $name))) { throw "web package is missing $name" }
}
Write-Output 'WEB TARGET ALIAS CHECK PASSED'
