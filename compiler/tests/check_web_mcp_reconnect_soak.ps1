param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [string]$Output = '.tmp/web-mcp-reconnect-soak',
    [int]$Cycles = 10,
    [int]$PerConnection = 20,
    [int]$MaxGrowthMiB = 32
)

$ErrorActionPreference = 'Stop'
if ($Cycles -lt 1 -or $Cycles -gt 1000) { throw 'Cycles must be between 1 and 1000' }
if ($PerConnection -lt 1 -or $PerConnection -gt 1000) { throw 'PerConnection must be between 1 and 1000' }
if ($MaxGrowthMiB -lt 1) { throw 'MaxGrowthMiB must be positive' }
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null

$clientSource = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests\web_mcp_native_client.tg'
$client = Join-Path $Output 'web-mcp-native-client.exe'
& $Runner build $clientSource -o $client --path (Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_net') 2>&1
if ($LASTEXITCODE -ne 0) { throw "native MCP client build failed ($LASTEXITCODE)" }

$port = '18812'
$token = 'reconnect-token'
$origin = 'http://localhost:3000'
$serverInfo = New-Object Diagnostics.ProcessStartInfo
$serverInfo.FileName = $Runner
$serverInfo.UseShellExecute = $false
$serverInfo.RedirectStandardInput = $true
$serverInfo.RedirectStandardOutput = $true
$serverInfo.RedirectStandardError = $true
$serverInfo.Arguments = "bridge-mcp-web $port $token $origin"
$server = New-Object Diagnostics.Process
$server.StartInfo = $serverInfo
[void]$server.Start()
$outputTask = $server.StandardOutput.ReadToEndAsync()
$baseline = [int64]$server.WorkingSet64
$peak = $baseline
$total = 0
try {
    for ($cycle = 1; $cycle -le $Cycles; $cycle++) {
        $clientInfo = New-Object Diagnostics.ProcessStartInfo
        $clientInfo.FileName = $client
        $clientInfo.UseShellExecute = $false
        $clientInfo.RedirectStandardOutput = $true
        $clientInfo.RedirectStandardError = $true
        $clientInfo.Arguments = "$port $token $PerConnection"
        $clientProcess = New-Object Diagnostics.Process
        $clientProcess.StartInfo = $clientInfo
        [void]$clientProcess.Start()
        for ($i = 1; $i -le $PerConnection; $i++) {
            $tool = if (($i % 2) -eq 0) { 'ui.accessibility_tree' } else { 'ui.inspect_tree' }
            $server.StandardInput.WriteLine('{"jsonrpc":"2.0","id":"soak-' + $cycle + '-' + $i + '","method":"tools/call","params":{"name":"' + $tool + '","arguments":{"max_nodes":32}}}')
        }
        $server.StandardInput.Flush()
        if (-not $clientProcess.WaitForExit(30000)) { throw "reconnect client timed out at cycle $cycle" }
        $clientResult = $clientProcess.StandardOutput.ReadToEnd() + $clientProcess.StandardError.ReadToEnd()
        if ($clientProcess.ExitCode -ne 0) { throw "reconnect client failed at cycle $cycle`: $clientResult" }
        $clientProcess.Dispose()
        $clientProcess = $null
        $total += $PerConnection
        if ($server.WorkingSet64 -gt $peak) { $peak = $server.WorkingSet64 }
    }
    $server.StandardInput.Close()
    $serverOutput = $outputTask.Result
    $replyCount = @($serverOutput -split "`r?`n" | Where-Object { $_ -match '"result"' }).Count
    if ($replyCount -ne $total) { throw "native MCP soak replies incomplete: $replyCount/$total" }
    $growth = [math]::Round(($server.WorkingSet64 - $baseline) / 1MB, 2)
    $peakGrowth = [math]::Round(($peak - $baseline) / 1MB, 2)
    if ($growth -gt $MaxGrowthMiB) { throw "native MCP working-set growth ${growth}MiB exceeds ${MaxGrowthMiB}MiB" }
    "WEB MCP RECONNECT SOAK PASSED (cycles=$Cycles commands=$total growth=${growth}MiB peak_growth=${peakGrowth}MiB)"
}
finally {
    if ($clientProcess -and -not $clientProcess.HasExited) { try { $clientProcess.Kill() } catch {} }
    if ($clientProcess) { $clientProcess.Dispose() }
    if ($server -and -not $server.HasExited) { try { $server.Kill() } catch {} }
    if ($server) { $server.Dispose() }
}
