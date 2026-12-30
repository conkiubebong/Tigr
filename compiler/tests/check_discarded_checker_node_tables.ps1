# Windows host launcher. The Tigr gate owns all fixture and comparator logic.
# Default: pwsh -File check_discarded_checker_node_tables.ps1 -Compiler DAOMAI
# Historical: add -HistoricalBefore BEFORE -HistoricalAfter AFTER -HistoricalCompiler DAOMAI_OLD
param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string]$HistoricalBefore,
    [string]$HistoricalAfter,
    [string]$HistoricalCompiler
)

$ErrorActionPreference = 'Stop'
if (!$IsWindows) {
    throw 'The requested-live counter gate requires native Windows.'
}
$history = @($HistoricalBefore, $HistoricalAfter, $HistoricalCompiler | Where-Object { $_ })
if ($history.Count -ne 0 -and $history.Count -ne 3) {
    throw 'Supply HistoricalBefore, HistoricalAfter, and HistoricalCompiler together.'
}
$root = (Resolve-Path -LiteralPath "$PSScriptRoot/../..").Path
$compilerPath = (Resolve-Path -LiteralPath $Compiler).Path
$currentPaths = @(
    'cli', 'compiler', 'compiler/native', 'compiler/runtime',
    'compiler/modules/tigr_pe', 'compiler/modules/tigr_bytesutil',
    'compiler/modules/tigr_sha256', 'compiler/modules/tigr_checksums'
)
$legacyPaths = @('compiler', 'compiler/pipeline', 'compiler/rt')

function Invoke-GateProcess($Image, $WorkingDirectory, [string[]]$Arguments, $Receipt = '') {
    $start = [Diagnostics.ProcessStartInfo]::new($Image)
    $start.WorkingDirectory = $WorkingDirectory
    $start.UseShellExecute = $false
    foreach ($argument in $Arguments) {
        $start.ArgumentList.Add($argument)
    }
    $start.RedirectStandardOutput = $Receipt -ne ''
    $start.RedirectStandardError = $Receipt -ne ''
    $process = [Diagnostics.Process]::Start($start)
    try {
        if ($Receipt) {
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
        }
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            if ($Receipt) {
                [Console]::Error.Write($stdout.Result)
                [Console]::Error.Write($stderr.Result)
            }
            exit $process.ExitCode
        }
        if ($Receipt) {
            [IO.File]::WriteAllText("$Receipt.out", $stdout.Result)
            [IO.File]::WriteAllText("$Receipt.mem", $stderr.Result)
        }
    } finally {
        $process.Dispose()
    }
}

function Build-Probe($Image, $WorkingDirectory, $Source, $Output, [string[]]$Paths, [switch]$Table) {
    $arguments = @('build', $Source, '--strict', '--release', '--no-cache', '-o', $Output)
    if ($Table) {
        $arguments += '--mem-stats-table'
    }
    foreach ($path in $Paths) {
        $arguments += @('--path', $path)
    }
    Invoke-GateProcess $Image $WorkingDirectory $arguments
}

$mode = 'current'
$snapshots = @(@{Label = 'current'; Root = $root})
$testRoot = $PSScriptRoot
$probePaths = $currentPaths
$probeCompiler = $compilerPath
if ($history.Count -eq 3) {
    $mode = 'historical'
    $before = (Resolve-Path -LiteralPath $HistoricalBefore).Path
    $after = (Resolve-Path -LiteralPath $HistoricalAfter).Path
    $snapshots = @(@{Label = 'before'; Root = $before}, @{Label = 'after'; Root = $after})
    $testRoot = Join-Path $before 'compiler/tests'
    $probePaths = $legacyPaths
    $probeCompiler = (Resolve-Path -LiteralPath $HistoricalCompiler).Path
}

$scratch = Join-Path $root '.scratch'
$scratchInfo = New-Item -ItemType Directory -Path $scratch -Force
if ($scratchInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'The checkout scratch directory must be a local directory.'
}
$scratch = (Resolve-Path -LiteralPath $scratch).Path
$workName = 'checker-retirement-' + [Guid]::NewGuid().ToString('N')
$work = (New-Item -ItemType Directory -Path (Join-Path $scratch $workName)).FullName
try {
    $fixtures = [IO.Directory]::CreateDirectory("$work/fixtures").FullName
    $gate = "$work/gate.exe"
    Build-Probe $compilerPath $root "$PSScriptRoot/check_discarded_checker_node_tables.tg" $gate $currentPaths
    Invoke-GateProcess $gate $root @("setup-$mode", $fixtures)
    foreach ($snapshot in $snapshots) {
        $label = $snapshot.Label
        $binary = "$work/$label.exe"
        Build-Probe $probeCompiler $snapshot.Root "$fixtures/probe.tg" $binary $probePaths -Table
        foreach ($case in 'control', 'recheck', 'error', 'mir') {
            $source = switch ($case) {
                control { "$testRoot/win_test_modules.tg" }
                error { "$fixtures/error.tg" }
                default { "$testRoot/win_test_coll_dicts.tg" }
            }
            $counts = if ($case -in 'control', 'recheck') { @(1, 11) } else { @(1) }
            $output = if ($case -eq 'mir') { "$fixtures/$label.mir" } else { '-' }
            foreach ($count in $counts) {
                Invoke-GateProcess $binary $snapshot.Root @($source.Replace('\', '/'), "$count", $case, $output) "$fixtures/$label-$case-$count"
            }
        }
    }
    Invoke-GateProcess $gate $root @("check-$mode", $fixtures)
} finally {
    $resolved = (Resolve-Path -LiteralPath $work).Path
    $workInfo = Get-Item -LiteralPath $resolved
    if ($resolved -cne (Join-Path $scratch $workName) -or
            ($workInfo.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'The checker-retirement cleanup path changed.'
    }
    foreach ($directory in @((Join-Path $resolved 'fixtures'), $resolved)) {
        if (![IO.Directory]::Exists($directory)) {
            continue
        }
        $info = Get-Item -LiteralPath $directory
        if ($info.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'The checker-retirement cleanup encountered a reparse point.'
        }
        foreach ($file in [IO.Directory]::EnumerateFiles($directory)) {
            [IO.File]::Delete($file)
        }
        [IO.Directory]::Delete($directory)
    }
}
