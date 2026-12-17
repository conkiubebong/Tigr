param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [string]$Output = '.tmp/web-mcp-schema'
)

$ErrorActionPreference = 'Stop'
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$entry = Join-Path $ModuleRoot 'daomaiui\debug\mcp\web_bridge.tg'
$paths = @(
    '--path', $ModuleRoot,
    '--path', (Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_net'),
    '--path', (Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_json'),
    '--path', (Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_sha256'),
    '--path', (Join-Path (Split-Path -Parent $ModuleRoot) 'tigr_base64')
)
$arguments = 'run ' + (($paths + @($entry)) -join ' ')
$info = New-Object Diagnostics.ProcessStartInfo
$info.FileName = $Runner
$info.Arguments = $arguments
$info.UseShellExecute = $false
$info.RedirectStandardInput = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
$process = New-Object Diagnostics.Process
$process.StartInfo = $info
[void]$process.Start()
$process.StandardInput.WriteLine('{"jsonrpc":"2.0","id":1,"method":"tools/list"}')
$process.StandardInput.WriteLine('{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ui.click","arguments":{}}}')
$process.StandardInput.Close()
$stdout = $process.StandardOutput.ReadToEnd()
$stderr = $process.StandardError.ReadToEnd()
$process.WaitForExit()
if ($process.ExitCode -ne 0) { throw "schema probe failed: $stderr$stdout" }
if ($stdout -notmatch '"name":"ui\.scenario".*"maxItems":256') { throw 'tools/list did not publish bounded scenario schema' }
if ($stdout -notmatch '"name":"ui\.drag".*"minimum":1.*"maximum":32') { throw 'tools/list did not publish bounded drag schema' }
if ($stdout -notmatch '"id":2.*"code":-32602.*invalid arguments for ui\.click') { throw 'invalid click arguments were not rejected before bridge dispatch' }
Set-Content -LiteralPath (Join-Path $Output 'response.jsonl') -Value $stdout -Encoding utf8
'web MCP schema gate passed: typed discovery and invalid-argument rejection'
