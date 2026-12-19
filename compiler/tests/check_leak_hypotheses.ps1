# Regression gate for ownership shapes that are not covered by the MIR/M5-M9 suites.
# The probe has a small fixed runtime baseline (currently two live blocks).  A real
# leak is an increase in live blocks as N grows, not merely a non-zero cache baseline.

param(
    [Parameter(Mandatory=$true)][string]$Compiler,
    [int[]]$Counts = @(1, 10, 100, 500, 1000),
    [int]$MaxLiveDelta = 0,
    [int]$TimeoutSeconds = 120,
    [switch]$KeepScratch
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'check_common.ps1')
Initialize-Tmp

$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $PSScriptRoot 'leak_hypothesis_probes.tg'
$scratchName = 'leak-hypotheses-' + [guid]::NewGuid().ToString('N')
$scratch = Join-Path (Join-Path $root '.scratch') $scratchName
New-Item -ItemType Directory -Path $scratch | Out-Null
try {

if (-not (Test-Path -LiteralPath $Compiler)) { throw "compiler not found: $Compiler" }
if (-not (Test-Path -LiteralPath $source)) { throw "probe not found: $source" }
if ($Counts.Count -lt 2) { throw 'at least two workload counts are required' }

$rows = @()
foreach ($n in $Counts) {
    if ($n -lt 1) { throw "invalid workload count: $n" }
    $tag = "n-$n"
    $src = Join-Path $scratch ("leak-hypotheses-$n.tg")
    $exe = Join-Path $scratch ("leak-hypotheses-$n.exe")
    $text = [IO.File]::ReadAllText($source)
    $text = $text -replace 'N: int = 500', ("N: int = " + $n)
    [IO.File]::WriteAllText($src, $text)
    Remove-Stale $exe

    $buildArgs = @('build', (Quote-Arg $src), '--mem-stats', '--mem-debug', '--no-cache', '-o', (Quote-Arg $exe))
    $build = Invoke-Captured $Compiler $buildArgs (Join-Path $scratch "$tag-build") $scratch $TimeoutSeconds
    if ($build.Code -ne 0 -or -not (Test-Path -LiteralPath $exe)) {
        throw "$tag build failed: $($build.Text)"
    }

    $run = Invoke-Captured $exe @() (Join-Path $scratch "$tag-run") $scratch $TimeoutSeconds
    if ($run.Code -ne 0) { throw "$tag run failed: $($run.Text) $($run.Err)" }
    $match = [regex]::Match($run.Err, 'mem: alloc=(\d+) free=(\d+) live=(-?\d+) peak=(\d+) bytes=(\d+)')
    if (-not $match.Success) { throw "$tag has no mem-stats line: $($run.Text) $($run.Err)" }
    $rows += [pscustomobject]@{
        N = $n
        Alloc = [int64]$match.Groups[1].Value
        Free = [int64]$match.Groups[2].Value
        Live = [int64]$match.Groups[3].Value
        Peak = [int64]$match.Groups[4].Value
        Bytes = [int64]$match.Groups[5].Value
    }
}

$first = $rows[0]
$last = $rows[$rows.Count - 1]
$delta = $last.Live - $first.Live
$rows | ForEach-Object { Write-Output ("N={0} alloc={1} free={2} live={3} peak={4} bytes={5}" -f $_.N,$_.Alloc,$_.Free,$_.Live,$_.Peak,$_.Bytes) }
Write-Output ("LIVE-DELTA first={0} last={1} delta={2} max={3}" -f $first.Live,$last.Live,$delta,$MaxLiveDelta)
if ($delta -gt $MaxLiveDelta) { throw "ownership hypothesis grew with workload: live delta=$delta" }
Write-Output 'LEAK-HYPOTHESES-BOUND-OK'
}
finally {
    if ($KeepScratch) {
        Write-Output "SCRATCH $scratch"
    } elseif (Test-Path -LiteralPath $scratch) {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
