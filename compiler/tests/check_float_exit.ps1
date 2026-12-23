# Checks float scratch cleanup and uncaught exception reporting under native RC.
param(
    [Parameter(Mandatory = $true)][string]$Compiler
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$compilerRoot = Split-Path $PSScriptRoot -Parent
$out = Join-Path (Split-Path $compilerRoot -Parent) '.scratch/float-exit'
New-Item -ItemType Directory -Force -Path $out | Out-Null

$body = @'
import sys

def run() -> None:
    for i in range(30):
        print(239000.0)
        assert str(-2.5) == "-2.5"
        assert str(1.25e32) == "1.25e+32"
        assert str(-1.25e-32) == "-1.25e-32"
        text: str = str(3.125)
        assert text == "3.125"

run()
'@
$cases = @(
    @{ name = 'normal'; code = 0; tail = '' },
    @{ name = 'sys-exit'; code = 7; tail = 'sys.exit(7)' },
    @{ name = 'uncaught'; code = 1; tail = 'raise ValueError("float exit probe")' },
    @{ name = 'propagated'; code = 1; tail = @'
def fail() -> None:
    raise ValueError("float exit probe")

try:
    fail()
except TypeError:
    print("unexpected handler")
'@ }
)

$passed = 0
# --mem-stats builds use the SSA backend only.
foreach ($backend in @('ssa')) {
    foreach ($case in $cases) {
        $base = Join-Path $out "$backend-$($case.name)"
        $source = "$base.tg"
        $exe = "$base.exe"
        [IO.File]::WriteAllText($source, "$body`n$($case.tail)`n")
        & $Compiler $source "--backend=$backend" --mem-stats --mem-debug --path (Join-Path $compilerRoot 'runtime') -o $exe
        if ($LASTEXITCODE -ne 0) { throw "Could not compile $backend/$($case.name)" }

        try {
            $ErrorActionPreference = 'Continue'
            & $exe 1>"$base.out" 2>"$base.err"
            $code = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = 'Stop'
        }
        $lines = @(Get-Content -LiteralPath "$base.out")
        $err = Get-Content -LiteralPath "$base.err" -Raw
        $stats = [regex]::Match($err, 'mem: alloc=(\d+) free=(\d+) live=0\b')
        if ($code -ne $case.code -or $lines.Count -ne 30 -or @($lines | Where-Object { $_ -ne '239000.0' }).Count -ne 0) {
            throw "$backend/$($case.name) unexpected output or exit $code. $err"
        }
        if (-not $stats.Success -or $stats.Groups[1].Value -ne $stats.Groups[2].Value -or $err -match 'trap:') {
            throw "$backend/$($case.name) unbalanced allocations. $err"
        }
        if ($case.code -eq 1 -and $err -notmatch 'ValueError: float exit probe') {
            throw "$backend/$($case.name) exception message missing. $err"
        }
        $passed++
        Write-Output "PASS $backend/$($case.name) exit=$code live=0"
    }
}
Write-Output "SUMMARY programs=$passed pass=$passed fail=0"
exit 0
