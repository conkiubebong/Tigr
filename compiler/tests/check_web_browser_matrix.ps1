param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [Parameter(Mandatory)][string]$Output,
    [string]$Chrome = '',
    [string]$Firefox = '',
    [string]$WebKit = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$moduleArgs = @(Get-WebModuleArgs @($ModuleRoot))
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null

# Build one identical fixture directory for every browser adapter.  The matrix
# runner is intentionally capability-detecting: a host without Firefox/WebKit
# reports a skip instead of pretending Chromium coverage proves those engines.
$fixture = Get-WebFixturePath $ModuleRoot 'test_web_assets.tg'
& $Runner run --features ui-debug @moduleArgs $fixture $Output
if ($LASTEXITCODE -ne 0) { throw "browser matrix fixture failed ($LASTEXITCODE)" }
$a11yFixture = Get-WebFixturePath $ModuleRoot 'test_web_a11y_browser.tg'
& $Runner run @moduleArgs $a11yFixture $Output
if ($LASTEXITCODE -ne 0) { throw "browser accessibility fixture failed ($LASTEXITCODE)" }

function Resolve-Optional([string]$Value, [string[]]$Names) {
    if ($Value -ne '') { return (Resolve-Path -LiteralPath $Value).Path }
    foreach ($name in $Names) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if ($command) { return $command.Source }
    }
    return ''
}

$chromePath = Resolve-Optional $Chrome @('chrome.exe','chromium.exe','google-chrome')
if ($chromePath -eq '') {
    $candidates = @()
    if ($env:ProgramFiles) {
        $candidates += Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'
        $candidates += Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'
    }
    if (${env:ProgramFiles(x86)}) {
        $candidates += Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'
        $candidates += Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { $chromePath = (Resolve-Path -LiteralPath $candidate).Path; break }
    }
}
if ($chromePath -ne '') {
    & $PSScriptRoot/check_web_browser.ps1 -Chrome $chromePath -Output $Output -Runner $Runner -ModuleRoot $ModuleRoot -RequireDebug -ViewportWidth 1280 -ViewportHeight 800
    if ($LASTEXITCODE -ne 0) { throw "Chromium browser gate failed ($LASTEXITCODE)" }
    & $PSScriptRoot/check_web_browser.ps1 -Chrome $chromePath -Output $Output -Runner $Runner -ModuleRoot $ModuleRoot -RequireDebug -ViewportWidth 390 -ViewportHeight 844 -ReducedMotion
    if ($LASTEXITCODE -ne 0) { throw "Chromium mobile/reduced-motion gate failed ($LASTEXITCODE)" }
    $mcpOutput = Join-Path $Output 'mcp-mobile'
    & $PSScriptRoot/check_web_mcp_browser.ps1 -Runner $Runner -ModuleRoot $ModuleRoot -Output $mcpOutput -Chrome $chromePath -StressCount 20 -ViewportWidth 390 -ViewportHeight 844
    if ($LASTEXITCODE -ne 0) { throw "Chromium mobile MCP gate failed ($LASTEXITCODE)" }
    'browser matrix: Chromium desktop, mobile/reduced-motion and mobile MCP passed'
} else {
    'browser matrix: Chromium skipped (executable not found)'
}

$firefoxPath = Resolve-Optional $Firefox @('firefox.exe','firefox')
if ($firefoxPath -eq '') {
    'browser matrix: Firefox skipped (executable not found)'
} else {
    # Keep the executable visible in CI output until the Firefox adapter has a
    # first-class dump/accessibility runner; never silently count it as pass.
    'browser matrix: Firefox available but adapter gate is not implemented'
}

$webkitPath = Resolve-Optional $WebKit @('webkit.exe','MiniBrowser.exe','WebKitWebProcess')
if ($webkitPath -eq '') {
    'browser matrix: WebKit skipped (executable not found)'
} else {
    'browser matrix: WebKit available but adapter gate is not implemented'
}
