param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [string]$Output = '.tmp/web-mcp-native',
    [int]$Count = 20
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
if ($Count -lt 1 -or $Count -gt 1000) { throw 'Count must be between 1 and 1000' }
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$help = (& $Runner bridge-mcp-web --help 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or $help -notmatch 'WebSocket-to-MCP' -or $help -notmatch 'ORIGIN') {
    throw 'bridge-mcp-web help contract is incomplete'
}
$clientSource = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests\web_mcp_native_client.tg'
$client = Join-Path $Output 'web-mcp-native-client.exe'
$clientArgs = @(Get-WebModuleArgs @((Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_net')))
& $Runner build $clientSource -o $client @clientArgs
if ($LASTEXITCODE -ne 0) { throw "native MCP client build failed ($LASTEXITCODE)" }

$port = '18811'
$token = 'native-token'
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
$clientInfo = New-Object Diagnostics.ProcessStartInfo
$clientInfo.FileName = $client
$clientInfo.UseShellExecute = $false
$clientInfo.RedirectStandardOutput = $true
$clientInfo.RedirectStandardError = $true
$clientInfo.Arguments = "$port $token $Count"
$clientProcess = New-Object Diagnostics.Process
$clientProcess.StartInfo = $clientInfo
[void]$clientProcess.Start()
try {
    for ($i = 1; $i -le $Count; $i++) {
        $tool = if (($i % 2) -eq 0) { 'ui.accessibility_tree' } else { 'ui.inspect_tree' }
        $server.StandardInput.WriteLine('{"jsonrpc":"2.0","id":"native-' + $i + '","method":"tools/call","params":{"name":"' + $tool + '","arguments":{"max_nodes":32}}}')
    }
    $server.StandardInput.Flush()
    $server.StandardInput.Close()
    if (-not $clientProcess.WaitForExit(30000)) { throw 'native MCP client timed out' }
    $clientResult = $clientProcess.StandardOutput.ReadToEnd() + $clientProcess.StandardError.ReadToEnd()
    if ($clientProcess.ExitCode -ne 0) { throw "native MCP client failed: $clientResult" }
    $serverOutput = $outputTask.Result
    $replyCount = @($serverOutput -split "`r?`n" | Where-Object { $_ -match '"result"' }).Count
    if ($replyCount -ne $Count) {
        throw "native MCP server replies incomplete: $replyCount/$Count"
    }
    $clientResult
    "web native MCP gate passed without Node ($Count commands)"
}
finally {
    if ($clientProcess -and -not $clientProcess.HasExited) { $clientProcess.Kill() }
    if ($clientProcess) { $clientProcess.Dispose() }
    if ($server -and -not $server.HasExited) { $server.Kill() }
    if ($server) { $server.Dispose() }
}
