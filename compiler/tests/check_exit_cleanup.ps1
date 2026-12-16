# Checks runtime and global cleanup across the native exit paths.
param(
    [Parameter(Mandatory = $true)][string]$Compiler
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$compilerRoot = Split-Path $PSScriptRoot -Parent
$out = Join-Path (Split-Path $compilerRoot -Parent) '.scratch/exit-cleanup'
New-Item -ItemType Directory -Force -Path $out | Out-Null

$body = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'exit_cleanup_30.tg'))
$cases = @(
    @{ name = 'normal'; code = 0; tail = '' },
    @{ name = 'sys-exit'; code = 7; tail = 'sys.exit(7)' },
    @{ name = 'uncaught-global'; code = 1; message = 'exit probe 42'; tail = 'raise saved' },
    @{ name = 'uncaught-literal'; code = 1; message = 'literal exit probe'; tail = 'raise ValueError("literal exit probe")' },
    @{ name = 'uncaught-dynamic'; code = 1; message = 'dynamic exit probe 42'; tail = 'raise ValueError("dynamic exit probe " + str(42))' },
    @{ name = 'propagated-literal'; code = 1; message = 'literal exit probe'; tail = @'
def fail() -> None:
    raise ValueError("literal exit probe")

try:
    fail()
except TypeError:
    print("unexpected handler")
'@ },
    @{ name = 'propagated-dynamic'; code = 1; message = 'dynamic exit probe 42'; tail = @'
def fail_dynamic() -> None:
    message: str = "dynamic exit probe " + str(42)
    raise ValueError(message)

try:
    fail_dynamic()
except ValueError:
    raise
'@ },
    @{ name = 'caught-nested'; code = 0; tail = @'
class LoopStorage:
    values: list[int]

    def __init__(self) -> None:
        self.values = [101, 103]


def fail_nested() -> None:
    raise ValueError("nested unwind probe")


def propagate_nested(call: bool) -> None:
    local: LoopStorage = LoopStorage()
    for i in range(2):
        if i == 1:
            if call:
                fail_nested()
            raise ValueError("direct nested unwind probe")
    assert local.values[0] == 101


def catch_nested(call: bool) -> None:
    retained: LoopStorage = LoopStorage()
    try:
        propagate_nested(call)
    except ValueError:
        assert retained.values[1] == 103


for n in range(1000):
    catch_nested(n % 2 == 0)
'@ },
    @{ name = 'propagated-global'; code = 1; message = 'exit probe 42'; tail = @'
def fail() -> None:
    raise saved

fail()
'@ }
)

$passed = 0
foreach ($backend in @('ssa', 'stack')) {
    foreach ($case in $cases) {
        $base = Join-Path $out "$backend-$($case.name)"
        $source = "$base.tg"
        $exe = "$base.exe"
        [IO.File]::WriteAllText($source, "$body`n$($case.tail)`n")
        & $Compiler $source "--backend=$backend" --mem-stats --mem-debug --no-cache --path (Join-Path $compilerRoot 'rt') -o $exe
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
        if ($case.message -and $err -notmatch [regex]::Escape("ValueError: $($case.message)")) {
            throw "$backend/$($case.name) exception message missing. $err"
        }
        $passed++
        Write-Output "PASS $backend/$($case.name) exit=$code $($stats.Value)"
    }
}
Write-Output "SUMMARY programs=$passed pass=$passed fail=0"
exit 0
