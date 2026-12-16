param(
    [Parameter(Mandatory)][string]$Compiler
)
$ErrorActionPreference = 'Stop'
$json = & $Compiler mcp --json 2>&1
if ($LASTEXITCODE -ne 0) { throw "daomai mcp --json failed ($LASTEXITCODE): $json" }
$cap = ($json -join "`n") | ConvertFrom-Json
if (-not $cap.mcp) { throw 'MCP capability is not enabled' }
if ($cap.transport -ne 'stdio') { throw "unexpected MCP transport: $($cap.transport)" }
if ($cap.feature -ne 'mcp') { throw "unexpected MCP feature: $($cap.feature)" }
if ($cap.implies.Count -ne 1 -or $cap.implies[0] -ne 'ui-debug') { throw 'mcp must imply ui-debug' }
if (-not $cap.ui_inspector -or $cap.server -ne 'daomaiui.debug.mcp') { throw 'missing DaomaiUI MCP inspector capability' }
Write-Output 'MCP_CAPABILITY CHECK PASSED'
