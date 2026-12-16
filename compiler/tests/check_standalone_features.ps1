param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$root = New-Item -ItemType Directory -Path $Output
@'
#if feature("ui-debug")
from debug_only import marker
#endif

#if feature("ui-debug")
print(marker())
#else
print("production")
#endif
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'main.tg') -Encoding ascii
@'
def marker() -> str:
    return "debug"
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'debug_only.tg') -Encoding ascii

$production = Join-Path $root.FullName 'production.exe'
$debug = Join-Path $root.FullName 'debug.exe'

& $Compiler build (Join-Path $root.FullName 'main.tg') --path $root.FullName -o $production --no-cache
if ($LASTEXITCODE -ne 0) { throw "standalone production build failed ($LASTEXITCODE)" }
if ((& $production) -ne 'production') { throw 'standalone production output mismatch' }

& $Compiler build (Join-Path $root.FullName 'main.tg') --path $root.FullName --features ui-debug -o $debug --no-cache
if ($LASTEXITCODE -ne 0) { throw "standalone debug build failed ($LASTEXITCODE)" }
if ((& $debug) -ne 'debug') { throw 'standalone debug output mismatch' }

Write-Output 'STANDALONE_FEATURES CHECK PASSED'
