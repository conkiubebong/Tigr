param(
    [Parameter(Mandatory)][string]$Chrome,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [switch]$RequireDebug,
    [int]$ViewportWidth = 1280,
    [int]$ViewportHeight = 800,
    [switch]$ReducedMotion
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Chrome = (Resolve-Path -LiteralPath $Chrome).Path
$Output = (Resolve-Path -LiteralPath $Output).Path
$port = 18765
$server = $null
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$serverBinary = Join-Path $Output 'tigr-web-dev-gate.exe'
$netRoot = Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_net'
$serverArgs = @(Get-WebModuleArgs @($ModuleRoot, $netRoot))
& $Runner build (Join-Path $ModuleRoot 'daomaiui\web\dev.tg') -o $serverBinary @serverArgs --no-cache
if ($LASTEXITCODE -ne 0) { throw 'Tigr-native Web dev server build failed' }
$server = Start-Process -WindowStyle Hidden -FilePath $serverBinary -ArgumentList @($Output, ([string]$port), '--no-reload') -PassThru
$profile = Join-Path ([IO.Path]::GetTempPath()) ('tigr-web-smoke-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $profile | Out-Null
$browserFlags = @('--headless=new','--disable-gpu','--no-sandbox',("--window-size=" + $ViewportWidth + "," + $ViewportHeight))
$motionSuffix = ''
if ($ReducedMotion) { $browserFlags += '--force-prefers-reduced-motion'; $motionSuffix = ', reduced-motion' }
try {
    Start-Sleep -Milliseconds 500
    $base = "http://127.0.0.1:$port"
    $serverDom = (& $Chrome @browserFlags --disable-javascript `
        "--user-data-dir=$profile/server" --dump-dom "$base/fixture.html" 2>&1 | Out-String)
    if ($serverDom -match '<script\b') { throw 'server browser fixture contains a script' }
    if ($serverDom -notmatch 'No JavaScript') { throw 'server browser fixture did not render' }
    if ($serverDom -notmatch 'class="tigr-skip-link"' -or $serverDom -notmatch 'href="#main"' -or $serverDom -notmatch 'id="main"') {
        throw 'server browser accessibility skip link/landmark missing'
    }
    if ($serverDom -notmatch 'role="tablist"' -or $serverDom -notmatch 'role="tabpanel"' -or $serverDom -notmatch 'scope="col"' -or $serverDom -notmatch 'for="asset-name"' -or $serverDom -notmatch 'aria-live="polite"') {
        throw 'server browser semantic accessibility landmarks missing'
    }

    $enhancedDom = (& $Chrome @browserFlags `
        "--user-data-dir=$profile/enhanced" --virtual-time-budget=1000 `
        --dump-dom "$base/enhanced.html" 2>&1 | Out-String)
    if ($enhancedDom -notmatch 'enhanced\.js') { throw 'enhanced browser fixture did not link runtime' }
    if ($enhancedDom -notmatch 'data-tigr-enhance-ready=') {
        throw 'enhancement runtime did not execute in browser'
    }
    if ($enhancedDom -notmatch 'data-tigr-state-ready="1"') {
        throw 'state runtime did not execute in browser'
    }
    $a11yHtml = Join-Path $Output 'a11y.html'
    if (Test-Path -LiteralPath $a11yHtml) {
        $a11yDom = (& $Chrome @browserFlags `
            "--user-data-dir=$profile/a11y" --virtual-time-budget=1000 `
            --dump-dom "$base/a11y.html" 2>&1 | Out-String)
        if ($a11yDom -notmatch 'data-tigr-a11y-test="pass"') {
            throw 'browser accessibility keyboard/focus fixture failed'
        }
    }
    $debugHtml = Join-Path $Output 'debug.html'
    if (Test-Path -LiteralPath $debugHtml) {
        $debugDom = (& $Chrome @browserFlags `
            "--user-data-dir=$profile/debug" --virtual-time-budget=1000 `
            --dump-dom "$base/debug.html" 2>&1 | Out-String)
        if ($debugDom -notmatch 'data-tigr-debug-ready="1"') {
            throw 'debug inspector runtime did not execute in browser'
        }
    } elseif ($RequireDebug) {
        throw 'debug fixture is required but debug.html is absent'
    }
    'web browser smoke: scripting-disabled server and JavaScript-enabled enhancement pass (' + $ViewportWidth + 'x' + $ViewportHeight + $motionSuffix + ')'
}
finally {
    if ($server -and -not $server.HasExited) { Stop-Process -Id $server.Id -Force }
    if (Test-Path -LiteralPath $profile) { Remove-Item -LiteralPath $profile -Recurse -Force }
}
