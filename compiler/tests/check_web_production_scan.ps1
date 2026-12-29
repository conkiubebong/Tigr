param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$moduleArgs = @(Get-WebModuleArgs @($ModuleRoot))
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null

$app = Join-Path $Output 'web-production-app.exe'
$fixtureApp = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests\fixtures\web_production_app.tg'
& $Runner build $fixtureApp -o $app @moduleArgs
if ($LASTEXITCODE -ne 0) { throw "web production app build failed ($LASTEXITCODE)" }

$binary = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($app))
$binaryForbidden = @('__daomaiuiDebug', 'tigr-debug-endpoint', 'debug-inspector', 'debug_inspector', 'ui.inspect_tree', 'WebMcpBridge', 'bridge-mcp-web')
foreach ($needle in $binaryForbidden) {
    if ($binary.Contains($needle)) { throw "production binary contains debug marker '$needle'" }
}

$appAssets = Join-Path $Output 'app-assets'
New-Item -ItemType Directory -Force -Path $appAssets | Out-Null
& $app $appAssets
if ($LASTEXITCODE -ne 0) { throw "production app smoke failed ($LASTEXITCODE)" }
if (-not (Test-Path -LiteralPath (Join-Path $appAssets 'production.html'))) { throw 'production app did not emit HTML' }
$appHtml = [IO.File]::ReadAllText((Join-Path $appAssets 'production.html'))
if ($appHtml -match '<script\b') { throw 'production app emitted JavaScript' }

$fixture = Get-WebFixturePath $ModuleRoot 'test_web_assets.tg'
& $Runner run @moduleArgs $fixture $Output
if ($LASTEXITCODE -ne 0) { throw "web production fixture failed ($LASTEXITCODE)" }

$files = @(
    (Join-Path $Output 'fixture.html'),
    (Join-Path $Output 'fixture.css'),
    (Join-Path $Output 'enhanced.html'),
    (Join-Path $Output 'enhanced.css'),
    (Join-Path $Output 'enhanced.js'),
    (Join-Path $Output 'enhanced.js.map')
)
$forbidden = @('__daomaiuiDebug', 'tigr-debug-endpoint', 'debug-inspector', 'ui.inspect_tree', 'bridge-mcp-web')
foreach ($file in $files) {
    if (-not (Test-Path -LiteralPath $file)) { throw "production asset missing: $file" }
    $text = [IO.File]::ReadAllText($file)
    foreach ($needle in $forbidden) {
        if ($text.Contains($needle)) { throw "production asset contains debug marker '$needle': $file" }
    }
}
if (Test-Path -LiteralPath (Join-Path $Output 'fixture.js')) { throw 'server production fixture emitted JavaScript' }

'web production scan: binary and server/enhanced assets contain no debug/MCP markers'
