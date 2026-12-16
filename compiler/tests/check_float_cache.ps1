param(
    [Parameter(Mandatory=$true)][string]$Compiler,
    [int]$Small = 500,
    [int]$Large = 1000,
    [int]$MaxLiveDelta = 8
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$out = Join-Path $root '.scratch\float-cache-check'
New-Item -ItemType Directory -Force $out | Out-Null
$src = Join-Path $PSScriptRoot 'win_test_float_cache_bound.tg'
$exe = Join-Path $out 'float-cache.exe'
$paths = @('--path', (Join-Path $root 'pipeline'), '--path', (Join-Path $root 'native'),
    '--path', (Join-Path $root 'interp'), '--path', $root)
& $Compiler $src -o $exe --mem-stats @paths 2>$null
if ($LASTEXITCODE -ne 0) { throw "float cache fixture did not compile" }

function Invoke-Phase([int]$n) {
    $errPath = Join-Path $out ("phase-" + $n + ".err")
    $outPath = Join-Path $out ("phase-" + $n + ".out")
    $oldErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $exe $n 1>$outPath 2>$errPath
    $ErrorActionPreference = $oldErrorAction
    $code = $LASTEXITCODE
    $err = Get-Content $errPath -Raw -ErrorAction SilentlyContinue
    if ($code -ne 0) { throw "float cache phase $n failed: $err" }
    $m = [regex]::Match($err, 'mem: alloc=(\d+) free=(\d+) live=(-?\d+) peak=(\d+) bytes=(\d+)')
    if (-not $m.Success) { throw "float cache phase $n has no mem-stats line: $err" }
    return [pscustomobject]@{ n=$n; alloc=[int]$m.Groups[1].Value; free=[int]$m.Groups[2].Value; live=[int]$m.Groups[3].Value; peak=[int]$m.Groups[4].Value; bytes=[int]$m.Groups[5].Value }
}

$a = Invoke-Phase $Small
$b = Invoke-Phase $Large
$delta = $b.live - $a.live
Write-Output ("small={0} live={1} alloc={2} large={3} live={4} alloc={5} live_delta={6}" -f $a.n,$a.live,$a.alloc,$b.n,$b.live,$b.alloc,$delta)
if ($delta -gt $MaxLiveDelta) { throw "live allocation grew with workload: delta=$delta" }
Write-Output 'FLOAT-CACHE-BOUND-OK'
