# Check Windows common-heap allocation profiling with real heap calls.
param(
    [Parameter(Mandatory = $true)][string]$Compiler
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('tigr-alloc-profile-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$source = Join-Path $scratch 'profile.tg'

$program = @'
import mem
import sys

class Cell:
    value: int

    def __init__(self, value: int) -> None:
        self.value = value

def count_cell(value: int) -> int:
    cell: Cell = Cell(value)
    return cell.value

@callback("C")
def worker(total: int) -> int:
    for index in range(2000):
        mem.atomic_add(total, count_cell(index))
    return 0

def parallel() -> None:
    total: int = mem.alloc(8)
    mem.atomic_store(total, 0)
    first: int = mem.thread_create(callback_address(worker), total)
    second: int = mem.thread_create(callback_address(worker), total)
    assert first != 0 and second != 0
    worker(total)
    mem.thread_join(first)
    mem.thread_join(second)
    assert mem.atomic_load(total) == 5997000
    mem.free(total)

def fill() -> None:
    cells: list[Cell] = []
    # Hold more objects than the 2^20 pointer slots.
    for index in range(1048577):
        cells.append(Cell(index))
    assert len(cells) == 1048577
    sys.exit(3)

'@

function Build-Probe([string]$Name, [string]$Entry, [string[]]$Options) {
    [IO.File]::WriteAllText($source, "$program`n$Entry`n")
    $binary = Join-Path $scratch "$Name.exe"
    $build = & $Compiler build $source --target=windows-x64 --no-cache @Options -o $binary
    if ($LASTEXITCODE -ne 0) { throw "$Name build failed: $build" }
    return $binary
}

function Invoke-Probe([string]$Binary, [string]$Mode, [int]$ExitCode) {
    $stderr = Join-Path $scratch 'report.txt'
    # Windows PowerShell 5.1 turns a redirected `2>` line into a terminating
    # error and rewrites the text, so let the process write the file itself.
    $process = Start-Process -FilePath $Binary -NoNewWindow -Wait -PassThru -RedirectStandardError $stderr
    if ($process.ExitCode -ne $ExitCode) {
        throw "$Mode exit was $($process.ExitCode), expected $ExitCode"
    }
    Get-Content -LiteralPath $stderr
}

function Test-IncrementalProfile([string]$First, [string]$Second) {
    # Each sequence starts empty, then reuses one output and its sidecar.
    $binary = Join-Path $scratch "incremental-$First.exe"
    foreach ($option in $First, $First, $Second, $Second, $First) {
        $build = & $Compiler build $source --target=windows-x64 --incremental $option -o $binary
        if ($LASTEXITCODE -ne 0) { throw "$option incremental build failed: $build" }
        $lines = @(Invoke-Probe $binary $option 0)
        if ($lines[0] -cne 'mem: alloc=1 free=1 live=0 peak=32 bytes=32') {
            throw "Unexpected incremental counters for ${option}: $lines"
        }
        if ($option -eq '--profile-alloc') {
            $rows = @($lines | Where-Object { $_ -like 'mem: site *' })
            if ($lines -cnotcontains $complete -or $rows.Count -ne 1 -or
                $rows[0] -cnotmatch '^mem: site id=[1-9][0-9]* alloc=1 free=1 bytes=32 freed=32$') {
                throw "Unexpected incremental allocation profile: $lines"
            }
        } elseif ($lines.Count -ne 1) {
            throw "Plain incremental memstats produced a profile: $lines"
        }
    }
}

try {
    $singleCell = 'assert count_cell(3) == 3'
    $profile = Build-Probe 'parallel' 'parallel()' @('--profile-alloc')
    $debugProfile = Build-Probe 'quarantine' $singleCell @('--profile-alloc', '--mem-debug')
    $capacity = Build-Probe 'capacity' 'fill()' @('--profile-alloc')
    $trap = Build-Probe 'trap' 'assert count_cell(3) == 4' @('--profile-alloc')
    $stats = Build-Probe 'stats' $singleCell @('--mem-stats')
    $complete = 'mem: profile scope=windows-common-heap id=return-rva free=physical status=complete'

    # The only profiled block is Cell. The separate raw mem.alloc for the
    # atomic counter contributes to aggregate memstats outside these rows.
    for ($run = 0; $run -lt 3; $run++) {
        $lines = @(Invoke-Probe $profile 'parallel' 0)
        $rows = @($lines | Where-Object { $_ -like 'mem: site *' })
        if ($lines -cnotcontains $complete -or $rows.Count -ne 1 -or
            $rows[0] -cnotmatch '^mem: site id=[1-9][0-9]* alloc=6000 free=6000 bytes=192000 freed=192000$') {
            throw "Unexpected concurrent profile: $lines"
        }
    }

    $lines = @(Invoke-Probe $debugProfile 'quarantine' 0)
    $rows = @($lines | Where-Object { $_ -like 'mem: site *' })
    if ($lines -cnotcontains $complete -or $rows.Count -ne 1 -or
        $rows[0] -cnotmatch '^mem: site id=[1-9][0-9]* alloc=1 free=0 bytes=32 freed=0$') {
        throw "Quarantined storage was not counted as physically live: $lines"
    }

    $lines = @(Invoke-Probe $capacity 'capacity' 3)
    if ($lines -cnotcontains 'mem: profile scope=windows-common-heap status=incomplete code=1' -or
        @($lines | Where-Object { $_ -like 'mem: site *' }).Count -ne 0) {
        throw "Pointer-map exhaustion produced a partial report: $lines"
    }

    $lines = @(Invoke-Probe $trap 'trap' 70)
    if (@($lines | Where-Object { $_ -like 'mem: *' }).Count -ne 0) {
        throw "Trap produced a memory report: $lines"
    }
    $lines = @(Invoke-Probe $stats 'stats' 0)
    if ($lines.Count -ne 1 -or $lines[0] -cnotmatch '^mem: alloc=1 free=1 live=0 peak=32 bytes=32$') {
        throw "Plain memstats output changed: $lines"
    }
    # Use the same single-cell entry as the clean stats probe.
    [IO.File]::WriteAllText($source, "$program`n$singleCell`n")
    Test-IncrementalProfile '--mem-stats' '--profile-alloc'
    Test-IncrementalProfile '--profile-alloc' '--mem-stats'
    Write-Output 'Windows allocation profile: OK'
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force
}
