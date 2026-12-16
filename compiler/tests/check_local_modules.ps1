param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$root = New-Item -ItemType Directory -Path $Output
$module = New-Item -ItemType Directory -Path (Join-Path $root.FullName 'module/daomaiui')
@'
def start() -> str:
    return "local-start"

def stop() -> str:
    return "local-stop"
'@ | Set-Content -LiteralPath (Join-Path $module.FullName 'mcp.tg') -Encoding ascii
@'
from daomaiui.mcp import start, stop
print(start() + ":" + stop())
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'app.tg') -Encoding ascii
@'
from module.daomaiui.mcp import start, stop
print(start() + ":" + stop())
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'namespace.tg') -Encoding ascii

$direct = & $Compiler run (Join-Path $root.FullName 'app.tg')
if ($LASTEXITCODE -ne 0 -or $direct -ne 'local-start:local-stop') {
    throw "local module import failed: $direct"
}
$namespace = & $Compiler run (Join-Path $root.FullName 'namespace.tg')
if ($LASTEXITCODE -ne 0 -or $namespace -ne 'local-start:local-stop') {
    throw "module namespace import failed: $namespace"
}
'LOCAL_MODULE_ROOT CHECK PASSED'
