# compiler/tests/check_memstats.ps1  (ONO-0467, step M0 of MEMORY.md)
#
# Acceptance check of `tigrc --mem-stats` (native/win/memstats.tg). For every program of
# check_native_win.ps1 (same list, same win_args_<name>.txt command lines):
#   plain = tigrc.exe <program> -o plain.exe                 (no option)
#   stats = tigrc.exe <program> -o stats.exe --mem-stats     run twice
# Verdict PASS when
#   - stdout bytes and the exit status of stats equal those of plain;
#   - the stderr of stats is the stderr of plain followed by exactly one line
#       mem: alloc=N free=N live=N peak=B bytes=B
#     or, for a trap (exit status 70) or a hardware fault, equal to the stderr of plain;
#   - the two runs of stats write the same stderr (the counters are deterministic).
# Then, for the programs win_test_memstats_* only (when they are in the list):
#   - win_test_memstats_objects built with --mem-stats-table reports
#     `mem: class MemPoint alloc=1000 bytes=40000` (ONO-0494: 32 bytes of object + its 8-byte count word)
#     and a `mem: kind object` line. A zero-count `mem: kind unknown` bucket is
#     emitted as a stable histogram row and is not an unclassified allocation;
#     only an unknown bucket with alloc > 0 is a failure.
#   - win_test_memstats_exit ends with status 3 and win_test_memstats_uncaught with 1, both
#     with the mem line (checked by the rule above, and here that the line is there);
#   - `tigrc run --native --mem-stats <program>` writes the same stderr as the stats image.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_memstats.ps1 -Tigr <tigr.exe> [-Only <name>[,<name>]]
#                                                                          [-Compiler <tigrc.exe>] [-RunTimeoutSeconds <n>] [-Workers <n>]
#
# -CompilerArgs <a>[,<b>] (ONO-0481): options for every build, e.g. --backend=ssa (with -ScratchName <dir>
# to keep the default run's output); `tigrc run --native` gets none (it always uses the SSA back end).
#
# Last line: SUMMARY programs=N pass=N fail=N.  Exit code: the number of FAIL verdicts.
# Scratch output: repos\tigr\.scratch\memstats-check\ (git-ignored).

param(
    [int]$RunTimeoutSeconds = 60,
    [string]$Tigr = "",
    [string[]]$Only = @(),
    [string]$Compiler = "",
    [int]$Workers = 0,
    [string[]]$CompilerArgs = @(),           # ONO-0481: e.g. --backend=ssa, added to every build (not to tigrc run --native)
    [string]$ScratchName = "memstats-check"  # ONO-0481
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
if ($Workers -lt 1) { $Workers = if ($Workers -eq 0) { Get-DefaultWorkers } else { 1 } }
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-pe\tigr.exe" }
$newRepos = Join-Path $control ".scratch\new-repos"
$scratch = Join-Path $repo (".scratch\" + $ScratchName)
$outDir = Join-Path $scratch "out"
New-Item -ItemType Directory -Force $outDir | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
# TDB-2: self_hosting itself (NOT compiler/runtime) added so a win_test_*.tg program (tests/) can
# `from rt.tigr_db_btree import ...` (a dotted import, resolved as runtime/tigr_db_btree.tg below a
# search folder) across directories. compiler/runtime is deliberately not added directly: its
# generically named files (random.tg, json.tg, time.tg, crypto.tg, re.tg, str.tg, fs.tg,
# collections.tg, ...) would otherwise resolve as the matching *built-in* stdlib module for every
# program on this search path (loader/core.tg mod_resolve: a file found by mod_locate always wins
# over mod_is_reserved, even for a reserved name) -- a real regression caught and reverted here.
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), $selfHosting, (Join-Path $newRepos "tigr-pe"), (Join-Path $newRepos "tigr-bytesutil"), (Join-Path $newRepos "tigr-sha256"), (Join-Path $newRepos "tigr-checksums"), (Join-Path $repo "compiler\modules\tigr_pe"), (Join-Path $repo "compiler\modules\tigr_bytesutil"), (Join-Path $repo "compiler\modules\tigr_sha256"), (Join-Path $repo "compiler\modules\tigr_checksums"))

function Quote-Arg([string]$s) { return '"' + $s + '"' }

# 1. The native tigrc.
if ($Compiler -eq "") {
    if (-not (Test-Path $Tigr)) { Write-Host "check_memstats: tigr.exe not found: $Tigr"; exit 99 }
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $testsDir "check_selfhost_fixedpoint.ps1") -Tigr $Tigr -NoPrograms -ReuseStage1 | Select-Object -Last 1 | Write-Host
    $Compiler = Join-Path $repo ".scratch\win-native\fixedpoint\tigrc2.exe"
}
if (-not (Test-Path $Compiler)) { Write-Host "check_memstats: native compiler not found: $Compiler"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
$pathArgs = @()
foreach ($p in $modulePaths) { $pathArgs += @("--path", (Quote-Arg $p)) }

# 2. The program list of check_native_win.ps1.
$names = Get-ProgramNames $testsDir $Only

$worker = {
    param($ctx, $n)
    $memLine = '^mem: alloc=\d+ free=\d+ live=-?\d+ peak=\d+ bytes=\d+$'
    $src = Join-Path $ctx.Tests "$n.tg"
    $plainExe = Join-Path $ctx.OutDir "$n.plain.exe"
    $statsExe = Join-Path $ctx.OutDir "$n.stats.exe"
    Remove-Stale $plainExe
    Remove-Stale $statsExe
    $b1 = Invoke-Captured $ctx.Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $plainExe)) + $ctx.PathArgs + $ctx.CompilerArgs) (Join-Path $ctx.OutDir "$n.b1") $ctx.Scratch $ctx.Timeout
    if ($b1.Code -ne 0 -or -not (Test-Path $plainExe)) {
        return @{ Status = "FAIL"; Line = "FAIL      $n  (the plain build failed: exit=$($b1.Code) $(($b1.Text -replace "`r?`n", ' | ')))" }
    }
    $b2 = Invoke-Captured $ctx.Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $statsExe), "--mem-stats") + $ctx.PathArgs + $ctx.CompilerArgs) (Join-Path $ctx.OutDir "$n.b2") $ctx.Scratch $ctx.Timeout
    if ($b2.Code -ne 0 -or -not (Test-Path $statsExe)) {
        return @{ Status = "FAIL"; Line = "FAIL      $n  (the --mem-stats build failed: exit=$($b2.Code) $(($b2.Text -replace "`r?`n", ' | ')))" }
    }
    $runArgs = @()
    $argsFile = Join-Path $ctx.Tests "win_args_$n.txt"
    if (Test-Path $argsFile) { $runArgs = @([IO.File]::ReadAllText($argsFile).Trim()) }
    # ONO-0480: each program runs in a folder of its own: a program that lists its current folder
    # (win_test_stdmods_fs) must not see the files of the programs running beside it, or its
    # allocation counts differ between the two runs.
    $runDir = Join-Path $ctx.Scratch ("run\" + $n)
    New-Item -ItemType Directory -Force $runDir | Out-Null
    $plain = Invoke-Captured $plainExe $runArgs (Join-Path $ctx.OutDir "$n.plain") $runDir $ctx.Timeout
    $s1 = Invoke-Captured $statsExe $runArgs (Join-Path $ctx.OutDir "$n.s1") $runDir $ctx.Timeout
    $s2 = Invoke-Captured $statsExe $runArgs (Join-Path $ctx.OutDir "$n.s2") $runDir $ctx.Timeout
    $problems = @()
    if ($plain.Hex -ne $s1.Hex) { $problems += "stdout differs" }
    if ($plain.Code -ne $s1.Code) { $problems += "exit $($plain.Code) -> $($s1.Code)" }
    if ($s1.Err -ne $s2.Err) { $problems += "stderr differs between two runs: $(($s1.Err -replace "`r?`n", '\n')) / $(($s2.Err -replace "`r?`n", '\n'))" }
    $pErr = $plain.Err -replace "`r`n", "`n"
    $sErr = $s1.Err -replace "`r`n", "`n"
    $line = ""
    if ($plain.Code -eq 70) {
        if ($sErr -ne $pErr) { $problems += "a trap wrote a report: $($sErr -replace "`n", '\n')" }
    } elseif ($plain.Code -lt 0 -or $plain.Code -gt 255) {
        # A hardware fault: its message holds an offset in the image, which differs; no report.
        if ($sErr -match '(?m)^mem: ') { $problems += "a fault wrote a report: $($sErr -replace "`n", '\n')" }
    } elseif (-not $sErr.StartsWith($pErr)) {
        $problems += "stderr of the plain image is not a prefix"
    } else {
        $line = $sErr.Substring($pErr.Length).TrimEnd("`n")
        if ($line -notmatch $memLine) { $problems += "no single mem line: '$($line -replace "`n", '\n')'" }
    }
    if ($n -like "win_test_memstats_*") {
        $memArgs = @("run", "--native", "--mem-stats") + $ctx.PathArgs + @((Quote-Arg $src)) + $runArgs
        $mr = Invoke-Captured $ctx.Compiler $memArgs (Join-Path $ctx.OutDir "$n.memrun") $runDir $ctx.Timeout
        if (($mr.Err -replace "`r`n", "`n") -ne $sErr -or $mr.Code -ne $s1.Code) { $problems += "run --native --mem-stats differs: exit=$($mr.Code) stderr=$(($mr.Err -replace "`r?`n", '\n'))" }
        if ($n -eq "win_test_memstats_exit" -and $s1.Code -ne 3) { $problems += "exit status $($s1.Code), expected 3" }
        if ($n -eq "win_test_memstats_uncaught" -and $s1.Code -ne 1) { $problems += "exit status $($s1.Code), expected 1" }
        if ($n -eq "win_test_memstats_bytearray_lifetime" -and $line -notmatch '^mem: alloc=[1-9]\d* free=\d+ live=0 ') {
            $problems += "bytearray scopes did not free every allocation: $line"
        }
        if ($n -eq "win_test_memstats_temp_receiver" -and $line -notmatch '^mem: alloc=[1-9]\d* free=\d+ live=0 ') {
            $problems += "a method call on a fresh object kept it alive: $line"
        }
        if ($n -eq "win_test_memstats_file_paths") {
            if ($line -match ' alloc=(\d+) free=\d+ live=(\d+) peak=') {
                # The repeated Win32 filename conversions must leave only startup allocations live.
                if ([int]$Matches[1] -lt 4096 -or [int]$Matches[2] -gt 64) {
                    $problems += "unbalanced path buffers: $line"
                }
            }
        }
        if ($n -eq "win_test_memstats_objects") {
            $tableExe = Join-Path $ctx.OutDir "$n.table.exe"
            Remove-Stale $tableExe
            $b3 = Invoke-Captured $ctx.Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $tableExe), "--mem-stats-table") + $ctx.PathArgs + $ctx.CompilerArgs) (Join-Path $ctx.OutDir "$n.b3") $ctx.Scratch $ctx.Timeout
            $t = Invoke-Captured $tableExe $runArgs (Join-Path $ctx.OutDir "$n.t") $runDir $ctx.Timeout
            $tErr = $t.Err -replace "`r`n", "`n"
            if ($tErr -notmatch '(?m)^mem: class (\S*[:~])?MemPoint alloc=1000 bytes=40000$') { $problems += "no 'mem: class MemPoint alloc=1000 bytes=40000' line" }
            if ($tErr -notmatch '(?m)^mem: kind object alloc=') { $problems += "no 'mem: kind object' line" }
            if ($tErr -match '(?m)^mem: kind unknown alloc=(\d+)') {
                if ([int]$Matches[1] -gt 0) { $problems += "a 'mem: kind unknown' line (an allocation site without its kind; ONO-0481)" }
            }
            if (-not $tErr.StartsWith($sErr)) { $problems += "the table does not start with the summary line" }
        }
    }
    if ($problems.Count -eq 0) {
        return @{ Status = "PASS"; Line = ("PASS      {0}  exit={1}  {2}" -f $n, $s1.Code, $line) }
    }
    return @{ Status = "FAIL"; Line = "FAIL      $n  " + ($problems -join "; ") }
}
$ctx = @{ Tests = $testsDir; OutDir = $outDir; Scratch = $scratch; Compiler = $Compiler; PathArgs = $pathArgs; CompilerArgs = @($CompilerArgs | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" }); Timeout = $RunTimeoutSeconds }

$pass = 0; $fail = 0
$sw = [Diagnostics.Stopwatch]::StartNew()
$results = Invoke-ProgramPool $names $worker.ToString() $ctx $Workers (8 * $RunTimeoutSeconds + 120) (Join-Path $testsDir "check_common.ps1")
foreach ($r in $results) { if ($r.Status -eq "PASS") { $pass++ } else { $fail++ } }
Write-Host ("{0:N1} s in total" -f $sw.Elapsed.TotalSeconds)
Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail"
exit $fail
