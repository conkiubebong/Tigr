# compiler/tests/check_wasm_demo.ps1
#
# The demonstrations of the WebAssembly target as checks.
#   1. Real-time WebSocket echo under Node: wasm/demo/ws_echo.tg opens a WebSocket to
#      wasm/demo/echo_server.mjs (handshake and frames done by hand), sends a numbered
#      message every 100 ms from a timer and verifies the replies; the run must print the
#      expected lines and take at least 1.9 s (paced by the timers, not a burst).
#   2. The same module in a headless Chrome or Edge, driven over the DevTools protocol:
#      the page prints the same lines. Skipped, with a message, when neither is installed.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_wasm_demo.ps1 [-Daomai <daomai.exe>] [-Node <node.exe>]
# Exit code: the number of failed checks.

param(
    [string]$Daomai = "",
    [string]$Node = "F:\Android_Build\node22\node.exe"
)

$ErrorActionPreference = 'Stop'
$testsDir = $PSScriptRoot
$compilerDir = Split-Path $testsDir -Parent
$repo = Split-Path $compilerDir -Parent
if ($Daomai -eq "") { $Daomai = Join-Path $repo ".scratch\daomai.exe" }
$out = Join-Path $repo ".scratch\wasm-demo"
New-Item -ItemType Directory -Force $out | Out-Null
$failed = 0

$wasm = Join-Path $out "ws_echo.wasm"
& $Daomai build (Join-Path $compilerDir "wasm\demo\ws_echo.tg") --target wasm32 --path (Join-Path $compilerDir "wasm\lib") --path (Join-Path $compilerDir "rt") -o $wasm
if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  ws_echo: the build failed"; exit 1 }

$serverOut = Join-Path $out "server.out"
if (Test-Path $serverOut) { Remove-Item $serverOut -Force }
$server = Start-Process $Node -ArgumentList "`"$(Join-Path $compilerDir 'wasm\demo\echo_server.mjs')`"", "0" -PassThru -NoNewWindow -RedirectStandardOutput $serverOut
try {
    $port = 0
    for ($i = 0; $i -lt 50 -and $port -eq 0; $i++) {
        Start-Sleep -Milliseconds 100
        if ((Test-Path $serverOut) -and ((Get-Content $serverOut -Raw) -match "listening (\d+)")) { $port = [int]$Matches[1] }
    }
    if ($port -eq 0) { Write-Host "FAIL  the echo server did not start"; exit 1 }
    $url = "ws://127.0.0.1:$port/"

    # 1. Node
    $expected = @("open")
    for ($k = 1; $k -le 20; $k++) { $expected += "reply ${k}: message $k" }
    $expected += @("done: 20 good, 0 bad", "paced by timers: yes", "closed")
    $expectedFile = Join-Path $out "expected.txt"
    [IO.File]::WriteAllText($expectedFile, (($expected -join "`n") + "`n"))
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $nodeOut = & $Node (Join-Path $compilerDir "wasm\host\run_node.mjs") $wasm $url
    $code = $LASTEXITCODE
    $watch.Stop()
    $text = (($nodeOut | ForEach-Object { "$_" }) -join "`n") + "`n"
    if ($code -eq 0 -and $text -ceq (($expected -join "`n") + "`n") -and $watch.Elapsed.TotalSeconds -ge 1.9) {
        Write-Host ("PASS  websocket echo under Node: 20 messages, 100 ms apart, {0:N1} s, exit 0" -f $watch.Elapsed.TotalSeconds)
    } else {
        $failed++
        Write-Host ("FAIL  websocket echo under Node: exit {0}, {1:N1} s, output: {2}" -f $code, $watch.Elapsed.TotalSeconds, ($text -replace "`n", " | "))
    }

    # 2. a browser
    $browser = $null
    foreach ($candidate in @("C:\Program Files\Google\Chrome\Application\chrome.exe", "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
                             "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe", "C:\Program Files\Microsoft\Edge\Application\msedge.exe")) {
        if (-not $browser -and (Test-Path $candidate)) { $browser = $candidate }
    }
    if (-not $browser) {
        Write-Host "SKIP  browser demo: neither Chrome nor Edge is installed"
    } else {
        $result = & $Node (Join-Path $testsDir "wasm_browser_check.mjs") $browser $wasm $expectedFile $url
        if ($LASTEXITCODE -eq 0) { Write-Host "PASS  websocket echo in headless $(Split-Path $browser -Leaf): $result" }
        else { $failed++; Write-Host "FAIL  websocket echo in headless $(Split-Path $browser -Leaf): $result" }
    }
    # 3. tigr-task (the cooperative scheduler) driven by host timers
    $taskRepo = "E:\github\tigr-task"
    if (-not (Test-Path $taskRepo)) {
        Write-Host "SKIP  tigr-task demo: $taskRepo does not exist"
    } else {
        $taskWasm = Join-Path $out "task_demo.wasm"
        & $Daomai build (Join-Path $compilerDir "wasm\demo\task_demo.tg") --target wasm32 --path (Join-Path $compilerDir "wasm\lib") --path $taskRepo --path (Join-Path $compilerDir "rt") -o $taskWasm
        if ($LASTEXITCODE -ne 0) { $failed++; Write-Host "FAIL  tigr-task demo: the build failed" }
        else {
            $taskOut = (& $Node (Join-Path $compilerDir "wasm\host\run_node.mjs") $taskWasm | ForEach-Object { "$_" }) -join "`n"
            $taskWant = "tick 1`ntick 2`njob 0`ntick 3`ntick 4`njob 1`ntick 5`njob 2`nreceiver: channel closed`nall tasks done after at least 250 ms: True"
            if ($LASTEXITCODE -eq 0 -and $taskOut -ceq $taskWant) { Write-Host "PASS  tigr-task scheduler driven by host timers: ticks and jobs in real-time order" }
            else { $failed++; Write-Host ("FAIL  tigr-task demo: exit {0}: {1}" -f $LASTEXITCODE, ($taskOut -replace "`n", " | ")) }
        }
    }} finally {
    try { $server.Kill() } catch {}
}
Write-Host ""
Write-Host "SUMMARY failed=$failed"
exit $failed
