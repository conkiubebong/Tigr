param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$root = New-Item -ItemType Directory -Path $Output
@'
[package]
name = "conditional-feature-probe"
version = "0.1.0"
tigr = "0.3"

[features]
ui-debug = []
mcp = ["ui-debug"]

[[bin]]
name = "probe"
path = "main.tg"
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'tigr.toml') -Encoding ascii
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

function Invoke-Daomai([string[]]$Arguments) {
    & $Compiler @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "daomai failed ($LASTEXITCODE): $($Arguments -join ' ')" }
}

$production = Join-Path $root.FullName 'production.exe'
$debug = Join-Path $root.FullName 'debug.exe'
$mcp = Join-Path $root.FullName 'mcp.exe'

# The guarded module deliberately does not exist for this build.  A successful
# production build is therefore evidence that the inactive import was removed
# before module resolution, rather than merely ignored at runtime.
Invoke-Daomai @('build', '--manifest-path', (Join-Path $root.FullName 'tigr.toml'), '--no-default-features', '-o', $production, '--no-cache')
$prodOutput = & $production
if ($prodOutput -ne 'production') { throw "production output was '$prodOutput'" }

# Make the debug-only dependency available only for the feature build.  This
# proves the same source can resolve and execute the guarded import when the
# ui-debug feature is explicitly selected.
@'
def marker() -> str:
    return "debug-import"
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'debug_only.tg') -Encoding ascii
Invoke-Daomai @('build', '--manifest-path', (Join-Path $root.FullName 'tigr.toml'), '--features', 'ui-debug', '-o', $debug, '--no-cache')
$debugOutput = & $debug
if ($debugOutput -ne 'debug-import') { throw "debug output was '$debugOutput'" }
Invoke-Daomai @('build', '--manifest-path', (Join-Path $root.FullName 'tigr.toml'), '--features', 'mcp', '-o', $mcp, '--no-cache')
$mcpOutput = & $mcp
if ($mcpOutput -ne 'debug-import') { throw "mcp alias output was '$mcpOutput'" }
"conditional compilation: production skips absent guarded module; ui-debug and mcp builds resolve and run it"
