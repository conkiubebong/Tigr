param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output,
    [string]$Node = "node"
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$root = New-Item -ItemType Directory -Path $Output
$source = Join-Path $root.FullName 'main.tg'
@'
from daomaiui import Ui, UiInput

#if feature("ui-debug")
from daomaiui import DuiDebugBridge, DuiDebugOverlay, DuiInspectFrame
#endif

inp = UiInput()
ui = Ui()
ui.begin_frame(inp)
ui.button("Facade")
ui.end_frame()
print("DAOMAIUI FACADE CORE PASSED")
#if feature("ui-debug")
bridge = DuiDebugBridge("production-gate-token")
overlay = DuiDebugOverlay()
assert isinstance(ui.inspect, DuiInspectFrame)
assert bridge.last_status == 0
assert not overlay.enabled
print("DAOMAIUI FACADE DEBUG PASSED")
#endif
'@ | Set-Content -LiteralPath $source -Encoding ascii

$common = @('build', $source, '--path', (Join-Path $repo 'compiler'), '--path', (Join-Path $repo 'compiler/modules/daomaiui'), '-o')
$production = Join-Path $root.FullName 'production.exe'
$debug = Join-Path $root.FullName 'debug.exe'
& $Compiler @($common + @($production, '--no-cache'))
if ($LASTEXITCODE -ne 0) { throw "production DaomaiUI build failed ($LASTEXITCODE)" }
if ((& $production) -ne 'DAOMAIUI FACADE CORE PASSED') { throw 'production facade output mismatch' }

$prodBytes = [IO.File]::ReadAllBytes($production)
$prodText = [Text.Encoding]::ASCII.GetString($prodBytes)
foreach ($marker in @('DAOMAIUI-DEBUG/1', 'ui.inspect_tree', 'DuiDebugBridge', 'dui_debug_bridge')) {
    if ($prodText.Contains($marker)) { throw "production artifact retains debug marker: $marker" }
}

& $Compiler @($common + @($debug, '--features', 'ui-debug', '--no-cache'))
if ($LASTEXITCODE -ne 0) { throw "ui-debug DaomaiUI build failed ($LASTEXITCODE)" }
$debugOutput = @(& $debug)
if ($debugOutput -notcontains 'DAOMAIUI FACADE CORE PASSED' -or $debugOutput -notcontains 'DAOMAIUI FACADE DEBUG PASSED') {
    throw 'ui-debug facade output mismatch'
}

$web = Join-Path $root.FullName 'web'
& $Compiler build $source --web --path (Join-Path $repo 'compiler') --path (Join-Path $repo 'compiler/modules/daomaiui') --path (Join-Path $repo 'compiler/wasm/lib') -o $web --no-cache
if ($LASTEXITCODE -ne 0) { throw "production web build failed ($LASTEXITCODE)" }
foreach ($name in @('app.wasm', 'tigr_web.js', 'index.html', 'daomaiui.css')) {
    if (-not (Test-Path -LiteralPath (Join-Path $web $name))) { throw "web package is missing $name" }
}
$webBytes = [IO.File]::ReadAllBytes((Join-Path $web 'app.wasm'))
$webText = [Text.Encoding]::ASCII.GetString($webBytes)
foreach ($marker in @('DAOMAIUI-DEBUG/1', 'ui.inspect_tree', 'DuiDebugBridge', 'dui_debug_bridge')) {
    if ($webText.Contains($marker)) { throw "production web artifact retains debug marker: $marker" }
}
$webOutput = @(& $Node (Join-Path $repo 'compiler/wasm/host/run_node.mjs') (Join-Path $web 'app.wasm'))
if ($LASTEXITCODE -ne 0 -or $webOutput -notcontains 'DAOMAIUI FACADE CORE PASSED') {
    throw 'production web runtime output mismatch'
}

Write-Output 'DAOMAIUI PRODUCTION GATE PASSED'
