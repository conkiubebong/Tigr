# Usage: pwsh -File lib_fault_probe_host.ps1 DAOMAI SCRATCH_DIR [--path DIR]...
$ErrorActionPreference = 'Stop'
$daomai = (Resolve-Path -LiteralPath $args[0]).Path
$scratch = New-Item -ItemType Directory -Path $args[1] -Force
$buildArgs = @($args | Select-Object -Skip 2)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib_fault_probe.tg') -Destination (Join-Path $scratch.FullName 'probe.tg')
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib_fault_probe_host.tg'), (Join-Path $PSScriptRoot 'lib_fault_probe_oracle.tg') -Destination $scratch.FullName
@'
[package]
name = "probe"
version = "0.1.0"

[[lib]]
name = "probe"
path = "probe.tg"
'@ | Set-Content -LiteralPath (Join-Path $scratch.FullName 'tigr.toml') -Encoding utf8

Push-Location $scratch.FullName
try {
    & $daomai build --lib=probe --release @buildArgs
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    & $daomai run --native --no-cache --features windows-probe @buildArgs lib_fault_probe_host.tg -- (Join-Path $scratch.FullName 'probe.windows-x64.dll')
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
