param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output,
    [string]$Node = "node",
    [string]$Browser = ""
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$root = New-Item -ItemType Directory -Path $Output
$source = Join-Path $repo 'compiler/modules/daomaiui/test_dui_web_scene.tg'
$package = Join-Path $root.FullName 'web'
& $Compiler build $source --web --path (Join-Path $repo 'compiler') --path (Join-Path $repo 'compiler/modules/daomaiui') --path (Join-Path $repo 'compiler/wasm/lib') -o $package --no-cache
if ($LASTEXITCODE -ne 0) { throw "web scene build failed ($LASTEXITCODE)" }

$wasm = Join-Path $package 'app.wasm'
& $Node (Join-Path $repo 'compiler/wasm/host/run_node.mjs') $wasm
if ($LASTEXITCODE -ne 0) { throw 'web scene Node host run failed' }

if ($Browser -ne "") {
    & $Node (Join-Path $repo 'compiler/tests/wasm_browser_check.mjs') $Browser $wasm (Join-Path $repo 'compiler/modules/daomaiui/test_dui_web_scene_expected.txt')
    if ($LASTEXITCODE -ne 0) { throw 'web scene browser check failed' }
}
Write-Output 'DAOMAIUI WEB SCENE CHECK PASSED'
