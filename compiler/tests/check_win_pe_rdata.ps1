# Checks .rdata retirement on successful emission and ordinary build errors.
param(
    [Parameter(Mandatory = $true)][string]$Compiler
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('tigr-pe-rdata-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$probe = Join-Path $scratch 'probe.exe'
$paths = @(
    'compiler', 'compiler/native', 'compiler/runtime',
    'compiler/modules/tigr_pe', 'compiler/modules/tigr_bytesutil'
)
$buildArgs = @(
    'build', (Join-Path $PSScriptRoot 'win_pe_rdata_probe.tg'),
    '--strict', '--release', '--mem-stats', '--no-cache', '-o', $probe
)
foreach ($path in $paths) {
    $buildArgs += @('--path', (Join-Path $repo $path))
}

try {
    & $Compiler @buildArgs
    if ($LASTEXITCODE -ne 0) { throw "Could not compile the PE retirement probe" }

    foreach ($mode in 'console', 'scan', 'exports', 'codegen') {
        $peaks = foreach ($runs in 1, 20) {
            $output = & $probe $runs $mode 2>&1
            $exit = $LASTEXITCODE
            $report = $output -join "`n"
            $stats = [regex]::Match($report, 'mem: alloc=\d+ free=\d+ live=\d+ peak=(\d+)')
            if ($exit -ne 0 -or $report -notmatch "OK $mode" -or !$stats.Success) {
                throw "Unexpected $mode result (exit ${exit}): $report"
            }
            [long]$stats.Groups[1].Value
        }
        $growth = $peaks[1] - $peaks[0]
        # Retaining .rdata alone costs 131,072 bytes on each of the 19
        # additional builds. Leave headroom for other backend allocations.
        if ($growth -gt 19 * 65536) {
            throw "$mode retained too much PE storage: peak grew by $growth bytes"
        }
        Write-Output "PASS $mode (peak growth $growth bytes over 19 builds)"
    }
} finally {
    if (Test-Path -LiteralPath $probe) { Remove-Item -LiteralPath $probe }
    Remove-Item -LiteralPath $scratch
}
