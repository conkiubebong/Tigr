param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [Parameter(Mandatory)][string]$Chrome,
    [string]$Output = '.tmp/web-mcp-browser',
    [ValidateRange(1,1000)][int]$StressCount = 20,
    [ValidateRange(64,4096)][int]$MaxBrowserGrowthMB = 256,
    [ValidateRange(320,4096)][int]$ViewportWidth = 1024,
    [ValidateRange(240,4096)][int]$ViewportHeight = 768
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$moduleArgs = @(Get-WebModuleArgs @($ModuleRoot))
$Chrome = (Resolve-Path -LiteralPath $Chrome).Path
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$fixture = Get-WebFixturePath $ModuleRoot 'test_web_assets.tg'
& $Runner run --features ui-debug @moduleArgs $fixture $Output
if ($LASTEXITCODE -ne 0) { throw "debug asset fixture failed ($LASTEXITCODE)" }
$debugHtml = Join-Path $Output 'debug.html'
if (-not (Test-Path -LiteralPath $debugHtml)) { throw 'debug.html was not generated' }

$httpPort = 18795
$bridgePort = 18765
$origin = "http://127.0.0.1:$httpPort"
$netRoot = Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_net'
$serverArgs = @(Get-WebModuleArgs @($ModuleRoot, $netRoot))
$httpBinary = Join-Path $Output 'web-dev-browser-host.exe'
$devSource = Join-Path $ModuleRoot 'daomaiui/web/dev.tg'
& $Runner build $devSource -o $httpBinary @serverArgs --no-cache
if ($LASTEXITCODE -ne 0) { throw "browser Web host build failed ($LASTEXITCODE)" }
$http = Start-Process -WindowStyle Hidden -FilePath $httpBinary -ArgumentList @($Output, ([string]$httpPort), '--no-reload') -PassThru
$bridgeInfo = New-Object Diagnostics.ProcessStartInfo
$bridgeInfo.FileName = $Runner
$bridgeInfo.UseShellExecute = $false
$bridgeInfo.RedirectStandardInput = $true
$bridgeInfo.RedirectStandardOutput = $true
$bridgeInfo.RedirectStandardError = $true
$bridgeSource = Join-Path $ModuleRoot 'daomaiui/debug/mcp/web_bridge.tg'
$bridgeMcpRoot = Join-Path $ModuleRoot 'daomaiui/debug/mcp'
$shaRoot = Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_sha256'
$base64Root = Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_base64'
$jsonRoot = Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_json'
$bridgeArgs = @(Get-WebModuleArgs @($ModuleRoot, $netRoot, $shaRoot, $base64Root, $jsonRoot))
$bridgeBinary = Join-Path $Output 'web-mcp-bridge.exe'
& $Runner build $bridgeSource -o $bridgeBinary @bridgeArgs --path $bridgeMcpRoot --no-cache
if ($LASTEXITCODE -ne 0) { throw "browser bridge build failed ($LASTEXITCODE)" }
$bridgeInfo.FileName = $bridgeBinary
$bridgeInfo.Arguments = [string]$bridgePort
$bridge = New-Object Diagnostics.Process
$bridge.StartInfo = $bridgeInfo
$browserInfo = New-Object Diagnostics.ProcessStartInfo
$browserInfo.FileName = $Chrome
$browserInfo.UseShellExecute = $false
$browserProfile = Join-Path $Output 'chrome-profile'
$browserInfo.Arguments = '--headless=new --disable-gpu --no-sandbox --window-size=' + $ViewportWidth + ',' + $ViewportHeight + ' --remote-debugging-port=18797 --remote-allow-origins=* --user-data-dir="' + $browserProfile + '" "' + $origin + '/debug.html"'
$browser = New-Object Diagnostics.Process
$browser.StartInfo = $browserInfo

function Read-McpReply([Diagnostics.Process]$Process) {
    $task = $Process.StandardOutput.ReadLineAsync()
    if (-not $task.Wait(30000)) { throw 'browser MCP reply timed out' }
    if ($task.Result -eq $null -or $task.Result -eq '') { throw 'browser MCP bridge closed stdout' }
    return $task.Result | ConvertFrom-Json
}
function Call-Mcp([Diagnostics.Process]$Process, [int]$Id, [string]$Name, $Arguments) {
    $request = @{jsonrpc='2.0'; id=[string]$Id; method='tools/call'; params=@{name=$Name; arguments=$Arguments}} | ConvertTo-Json -Compress -Depth 8
    $Process.StandardInput.WriteLine($request)
    $Process.StandardInput.Flush()
    $reply = Read-McpReply $Process
    if ($reply.result.isError -eq $true) { throw ("browser MCP tool failed: " + $Name + " " + ($reply | ConvertTo-Json -Compress -Depth 8)) }
    if (-not $reply.result.content) { throw "browser MCP tool returned no content: $Name" }
    return $reply
}

try {
    Start-Sleep -Milliseconds 500
    [void]$bridge.Start()
    Start-Sleep -Milliseconds 250
    if ($bridge.HasExited) {
        $bridgeError = $bridge.StandardError.ReadToEnd()
        throw "browser bridge exited before MCP workflow: code=$($bridge.ExitCode) stderr=$bridgeError"
    }
    $list = @{jsonrpc='2.0';id='list';method='tools/list';params=@{}} | ConvertTo-Json -Compress
    $bridge.StandardInput.WriteLine($list)
    $bridge.StandardInput.Flush()
    $listed = Read-McpReply $bridge
    Start-Sleep -Milliseconds 300
    [void]$browser.Start()
    Start-Sleep -Milliseconds 2500
    if ($browser.HasExited) { throw 'Chrome exited before the MCP browser workflow started' }
    $browser.Refresh()
    $browserStartBytes = $browser.WorkingSet64
    $browserPeakBytes = $browserStartBytes
    $targets = @(Invoke-RestMethod 'http://127.0.0.1:18797/json/list' -ErrorAction Stop)
    if ($targets.Count -lt 1) { throw 'Chrome exposed no debug page target' }
    'Chrome target: ' + $targets[0].url
    $toolNames = @($listed.result.tools | ForEach-Object { $_.name })
    if ('ui.screenshot' -notin $toolNames -or 'ui.click' -notin $toolNames -or 'ui.key' -notin $toolNames -or 'ui.touch' -notin $toolNames -or 'ui.scenario' -notin $toolNames -or 'ui.accessibility_tree' -notin $toolNames) { throw 'browser MCP tool list is incomplete' }
    'MCP browser call: screenshot'
    $shot = Call-Mcp $bridge 1 'ui.screenshot' @{max_nodes=32}
    'MCP browser call: inspect_tree'
    $tree = Call-Mcp $bridge 2 'ui.inspect_tree' @{max_nodes=32}
    'MCP browser call: inspect_tree minimal profile'
    $minimalTree = Call-Mcp $bridge 13 'ui.inspect_tree' @{max_nodes=32;profile='minimal'}
    'MCP browser call: inspect_tree design profile'
    $designTree = Call-Mcp $bridge 14 'ui.inspect_tree' @{max_nodes=32;profile='design'}
    'MCP browser call: accessibility_tree'
    $a11y = Call-Mcp $bridge 3 'ui.accessibility_tree' @{max_nodes=32}
    'MCP browser call: click'
    $click = Call-Mcp $bridge 4 'ui.click' @{id='asset-name'}
    'MCP browser call: type'
    [void](Call-Mcp $bridge 5 'ui.type' @{id='asset-name';value='Ada'})
    'MCP browser call: key'
    [void](Call-Mcp $bridge 6 'ui.key' @{id='asset-name';key='Tab';code='Tab'})
    'MCP browser call: touch'
    [void](Call-Mcp $bridge 7 'ui.touch' @{id='asset-name'})
    'MCP browser call: drag'
    $drag = Call-Mcp $bridge 8 'ui.drag' @{id='asset-name';x1=10;y1=10;x2=80;y2=20;steps=3}
    'MCP browser call: wait'
    $wait = Call-Mcp $bridge 9 'ui.wait' @{ms=10}
    'MCP browser call: bounded stress'
    $stress = Call-Mcp $bridge 10 'ui.stress' @{id='asset-name';action='key';key='Tab';repeat=3}
    'MCP browser call: deterministic scenario'
    $scenario = Call-Mcp $bridge 15 'ui.scenario' @{seed=19;repeat=2;timeout_ms=100;steps=@(
        @{action='click';id='asset-name'},
        @{action='key';id='asset-name';key='Tab';code='Tab'},
        @{action='type';id='asset-name';text='Ada'},
        @{action='wait';ms=3}
    )}
    'MCP browser call: scroll'
    [void](Call-Mcp $bridge 11 'ui.scroll' @{x=0;y=40})
    'MCP browser call: highlight'
    [void](Call-Mcp $bridge 12 'ui.highlight' @{id='asset-name';border='#00ff00';width=4;radius=6})
    'MCP browser call: clear_highlight'
    [void](Call-Mcp $bridge 13 'ui.clear_highlight' @{})
    'MCP browser call: watch_events'
    $events = Call-Mcp $bridge 14 'ui.watch_events' @{}
    $shotText = ($shot.result.content | ForEach-Object { $_.text }) -join ''
    $treeText = ($tree.result.content | ForEach-Object { $_.text }) -join ''
    $minimalTreeText = ($minimalTree.result.content | ForEach-Object { $_.text }) -join ''
    $designTreeText = ($designTree.result.content | ForEach-Object { $_.text }) -join ''
    $a11yText = ($a11y.result.content | ForEach-Object { $_.text }) -join ''
    $clickText = ($click.result.content | ForEach-Object { $_.text }) -join ''
    $stressText = ($stress.result.content | ForEach-Object { $_.text }) -join ''
    $scenarioText = ($scenario.result.content | ForEach-Object { $_.text }) -join ''
    $dragText = ($drag.result.content | ForEach-Object { $_.text }) -join ''
    $waitText = ($wait.result.content | ForEach-Object { $_.text }) -join ''
    $eventText = ($events.result.content | ForEach-Object { $_.text }) -join ''
    if ($clickText -notmatch '"applied":true') { throw 'real browser click was not applied' }
    if ($dragText -notmatch '"applied":true' -or $dragText -notmatch '"steps":3') { throw 'real browser drag was not applied' }
    if ($waitText -notmatch '"applied":true' -or $waitText -notmatch '"ms":10') { throw 'real browser wait was not applied' }
    if ($stressText -notmatch '"applied":true' -or $stressText -notmatch '"repeat":3') { throw 'real browser bounded stress was not applied' }
    if ($scenarioText -notmatch 'tigr-ui-scenario/1' -or $scenarioText -notmatch '"ok":true' -or $scenarioText -notmatch '"completed":2' -or $scenarioText -notmatch '"steps_executed":8') { throw 'real browser deterministic scenario was not applied' }
    if ($eventText -notmatch '"type":"click"' -or $eventText -notmatch '"type":"keydown"' -or $eventText -notmatch '"type":"pointerdown"' -or $eventText -notmatch '"type":"pointermove"' -or $eventText -notmatch '"id":"asset-name"') { throw 'real browser event trace did not capture click/key/touch/drag target' }
    if ($shotText -notmatch 'tigr-ui-screenshot/1') { throw 'real browser screenshot schema missing' }
    if ($treeText -notmatch '"nodes"') { throw 'real browser tree missing' }
    if ($minimalTreeText -notmatch '"nodes"' -or $minimalTreeText -match '"style"') { throw 'minimal browser tree profile was not applied' }
    if ($designTreeText -notmatch '"style"' -or $designTreeText -notmatch '"x"') { throw 'design browser tree profile was not applied' }
    if ($a11yText -notmatch 'tigr-ui-accessibility/1' -or $a11yText -notmatch '"role"') { throw 'real browser accessibility tree missing' }
    for ($i = 1; $i -le $StressCount; $i++) {
        $offset = 100 + ($i * 4)
        $repeatTree = Call-Mcp $bridge $offset 'ui.inspect_tree' @{max_nodes=32}
        $repeatA11y = Call-Mcp $bridge ($offset + 1) 'ui.accessibility_tree' @{max_nodes=32}
        [void](Call-Mcp $bridge ($offset + 2) 'ui.highlight' @{id='asset-name';border='#00ff00';width=2;radius=2})
        [void](Call-Mcp $bridge ($offset + 3) 'ui.clear_highlight' @{})
        $repeatTreeText = ($repeatTree.result.content | ForEach-Object { $_.text }) -join ''
        $repeatA11yText = ($repeatA11y.result.content | ForEach-Object { $_.text }) -join ''
        if ($repeatTreeText -notmatch '"nodes"' -or $repeatA11yText -notmatch 'tigr-ui-accessibility/1') { throw "browser MCP stress response failed at iteration $i" }
        $browser.Refresh()
        if ($browser.WorkingSet64 -gt $browserPeakBytes) { $browserPeakBytes = $browser.WorkingSet64 }
    }
    $browser.Refresh()
    $browserEndBytes = $browser.WorkingSet64
    $growthMb = [math]::Round(($browserEndBytes - $browserStartBytes) / 1MB, 1)
    $peakMb = [math]::Round($browserPeakBytes / 1MB, 1)
    if ($growthMb -gt $MaxBrowserGrowthMB) { throw "browser MCP stress working-set growth exceeded ${MaxBrowserGrowthMB}MiB ($growthMb MiB)" }
    @{schema='tigr-web-mcp-stress/1';iterations=$StressCount;browser_start_mib=[math]::Round($browserStartBytes / 1MB, 1);browser_end_mib=[math]::Round($browserEndBytes / 1MB, 1);browser_peak_mib=$peakMb;growth_mib=$growthMb} | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $Output 'mcp-browser-stress.json') -Encoding UTF8
    "WEB MCP REAL-BROWSER E2E PASSED (Chrome + Tigr bridge; viewport ${ViewportWidth}x${ViewportHeight}; $StressCount stress iterations; peak ${peakMb}MiB, growth ${growthMb}MiB)"
}
finally {
    if ($browser -and -not $browser.HasExited) { $browser.Kill() }
    if ($bridge -and -not $bridge.HasExited) { $bridge.Kill() }
    if ($http -and -not $http.HasExited) { Stop-Process -Id $http.Id -Force }
    if ($browser) { $browser.Dispose() }
    if ($bridge) { $bridge.Dispose() }
    if ($http) { $http.Dispose() }
}
