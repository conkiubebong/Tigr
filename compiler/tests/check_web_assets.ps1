param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null

$fixture = Join-Path $ModuleRoot 'test_web_assets.tg'
& $Runner run --path $ModuleRoot $fixture $Output
if ($LASTEXITCODE -ne 0) { throw "web asset fixture failed ($LASTEXITCODE)" }

$html = Get-Content -Raw -LiteralPath (Join-Path $Output 'fixture.html')
$enhancedHtml = Get-Content -Raw -LiteralPath (Join-Path $Output 'enhanced.html')
$enhancedJs = Get-Content -Raw -LiteralPath (Join-Path $Output 'enhanced.js')
if ($html -match '<script\b') { throw 'server fixture contains JavaScript' }
if ($html -notmatch 'fixture\.css') { throw 'server fixture does not link CSS' }
if ($enhancedHtml -notmatch 'enhanced\.js') { throw 'enhanced fixture does not link runtime' }
if ($enhancedJs -notmatch '\bfetch\b') { throw 'enhancement runtime is missing fetch' }
if (Test-Path -LiteralPath (Join-Path $Output 'fixture.js')) {
    throw 'server fixture emitted a JavaScript asset'
}

'web assets: server output is zero-JS; enhanced output is explicit and linked'
