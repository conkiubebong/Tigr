param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [Parameter(Mandatory)][string]$Output
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$root = New-Item -ItemType Directory -Force -Path $Output
$probe = Join-Path $root.FullName 'native_production_probe.tg'
$production = Join-Path $root.FullName 'production.exe'
$debug = Join-Path $root.FullName 'debug.exe'

@'
from dui_ui import Ui
#if feature("ui-debug")
from dui_debug_bridge import DuiDebugBridge
#endif

print("native-production")
'@ | Set-Content -LiteralPath $probe -Encoding ascii

function Invoke-Daomai([string[]]$Arguments) {
    & $Compiler @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "daomai failed ($LASTEXITCODE): $($Arguments -join ' ')" }
}

# Direct entry builds intentionally avoid a manifest.  The debug-only import is
# absent in the production build and therefore must not participate in module
# resolution or the final artifact.
Invoke-Daomai @('build', $probe, '--path', $ModuleRoot, '--no-default-features', '-o', $production, '--no-cache')
if ((& $production) -ne 'native-production') { throw 'production probe output mismatch' }

Invoke-Daomai @('build', $probe, '--path', $ModuleRoot, '--features', 'ui-debug', '-o', $debug, '--no-cache')
if ((& $debug) -ne 'native-production') { throw 'debug probe output mismatch' }

$markers = @('DuiDebugBridge', 'ui.inspect_tree', 'tigr-debug-endpoint', 'DUI_DBG_CAP_')
foreach ($marker in $markers) {
    $hits = & rg.exe -a -F -l -- $marker $production 2>$null
    if ($LASTEXITCODE -eq 0 -and $hits) { throw "production artifact contains debug marker '$marker'" }
}

"native production exclusion: direct production build runs and contains no debug/MCP markers"
