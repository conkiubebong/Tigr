# compiler/tests/check_mem.ps1  (ONO-0495, step M2 of MEMORY.md)
#
# Acceptance check of `retain` / `release` / `destroy` and the destruction loop
# (native/win/gc.tg, native/win/codegen/core.tg, native/win/rtlib/core.tg): hand-written MIR
# programs (tests/win_mem_test_*.mir, text, one instruction per line, MIR.md's format;
# no front end involved, since nothing lowers to these instructions before M5) are built
# straight from their MIR text by `win_mir_driver.tg` (`tigr run`, the interpreter),
# then run with `--mem-stats --mem-debug` both at once:
#   - `--mem-debug` (section 7): a trap (exit status 70) means a use-after-free or a
#     destroy of a value with other owners; a program with neither bug runs to exit 0;
#   - `--mem-stats`: the one `mem: alloc=.. free=.. live=N ..` line on stderr must show
#     `live=0` (every allocated block the program made was freed) and the exit code and
#     stdout must be exit 0 and the program's own `print_int` marker line.
#
# win_mem_test_str / _list / _tuple / _closure / _object cover one kind each (str via a
# fresh `call str 1`, a `REFS` list, a masked tuple, a masked closure, two linked class
# objects exercising `class_refs`, `swap_attr` and a shared, retained reference).
# win_mem_test_list100k / _biglist are MEMORY.md section 7's linked-list stress shapes
# (100,000 / 10,000,000 nodes dropped by one `destroy` of the head): the destruction
# loop must not recurse, so their cost must not grow with depth, only with node count.
#
# ONO-0504 (M5): win_mem5_*.tg are real `.tg` sources (not hand-written MIR), built
# through the real front end (own_compile, win_mem5_driver.tg) with --mem-stats
# --mem-debug, the same way and under the same pass/fail rule as the win_mem_test_*.mir
# programs above: they exercise the lowerer's own drop-point emission (DK_OLD/DK_RET/
# DK_END/DK_DEL/DK_VALUE for unique, non-observable lists and objects), which the M2
# fixtures above cannot (nothing lowered to `retain`/`release`/`destroy` before M5).
#
# MEM-M8: win_mem8_*.tg likewise, for the counts of shared lists and objects (the binding
# protocol, retains at the keeping places, REFS lists, class_refs, loops owning their list):
# each value with several owners must survive until its last owner gives up its count.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_mem.ps1 -Tigr <tigr.exe> [-Only <name>[,<name>]]
#                                                                      [-RunTimeoutSeconds <n>]
#
# Last line: SUMMARY programs=N pass=N fail=N. Exit code: the number of FAIL verdicts.
# Scratch output: repos\tigr\.scratch\mem-check\ (git-ignored).

param(
    [string]$Tigr = "",
    [string[]]$Only = @(),
    [int]$RunTimeoutSeconds = 120
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-pe\tigr.exe" }
if (-not (Test-Path $Tigr)) { Write-Host "check_mem: tigr.exe not found: $Tigr"; exit 99 }
$scratch = Join-Path $repo ".scratch\mem-check"
New-Item -ItemType Directory -Force $scratch | Out-Null
$paths = Get-RepoPaths $testsDir
$moduleRoots = Get-ModulePaths $paths
$env:TIGR_PATH = $moduleRoots -join ";"

function Driver-Args([string]$driverSource) {
    $args = @("run") + @(Get-InterpreterFlag $Tigr)
    foreach ($path in $moduleRoots) { $args += @("--path", $path) }
    $args += $driverSource
    return $args
}

function Quote-Arg([string]$s) { return '"' + $s + '"' }
$modulePaths = @('compiler', 'compiler/native', 
    'compiler/runtime', 'compiler/modules/tigr_pe', 'compiler/modules/tigr_bytesutil',
    'compiler/modules/tigr_sha256', 'compiler/modules/tigr_checksums') | ForEach-Object {
        '--path'
        Quote-Arg (Join-Path $repo $_)
    }

$names = @(Get-ChildItem $testsDir -Filter "win_mem_test_*.mir" | Sort-Object Name | ForEach-Object { $_.BaseName })
if ($Only.Count -gt 0) { $names = @($names | Where-Object { $Only -contains $_ }) }
if ($names.Count -eq 0 -and $Only.Count -eq 0) { Write-Host "check_mem: no win_mem_test_*.mir programs found"; exit 99 }

# mem_known_exceptions.txt (MEM-M9 ownership fix, sh/mem9-ownership-fix@10b775f2): a program listed
# here, by name with a '#' reason, is allowed a non-zero `live=` count without failing the gate -
# same allowlist convention as rt_no_caller.txt in check_ownership.ps1. Reported as KNOWN, not PASS
# or FAIL, and excluded from the fail count / exit code, so a real NEW regression on any other
# program still fails the gate loudly.
$knownExceptionsFile = Join-Path $testsDir "mem_known_exceptions.txt"
$knownExceptions = @()
if (Test-Path $knownExceptionsFile) { $knownExceptions = @([IO.File]::ReadAllLines($knownExceptionsFile) | ForEach-Object { ($_ -split '#')[0].Trim() } | Where-Object { $_ -ne '' } | Sort-Object -Unique) }
$known = 0

# One driver invocation builds every program (the interpreter's own startup cost is not
# worth paying once per program): a job file of `<src>|<out>|mem_stats,mem_debug` lines.
$jobLines = @()
foreach ($n in $names) {
    $src = Join-Path $testsDir "$n.mir"
    $out = Join-Path $scratch "$n.exe"
    Remove-Stale $out
    $jobLines += ("$src|$out|mem_stats,mem_debug")
}
$driver = @{ Code = 0; Text = ""; Err = "" }
if ($names.Count -gt 0) {
    [IO.File]::WriteAllLines((Join-Path $scratch "win_mir.job"), $jobLines)
    $driver = Invoke-Captured $Tigr (Driver-Args (Join-Path $testsDir "win_mir_driver.tg")) (Join-Path $scratch "driver") $scratch (8 * $RunTimeoutSeconds + 120)
    if ($driver.Code -ne 0 -or $driver.Text -notmatch "win-mir: DONE ") {
        Write-Host "check_mem: the driver itself failed: exit=$($driver.Code)"
        Write-Host (Short $driver.Text)
        Write-Host (Short $driver.Err)
        exit 99
    }
}

$memLine = '^mem: alloc=(\d+) free=(\d+) live=(-?\d+) peak=(\d+) bytes=(\d+)$'
$pass = 0; $fail = 0
$results = @()
foreach ($n in $names) {
    $exe = Join-Path $scratch "$n.exe"
    $problems = @()
    if (-not (Test-Path $exe)) {
        $buildLine = @($driver.Text -split "`r?`n" | Where-Object { $_ -match [regex]::Escape("$n.exe") }) | Select-Object -Last 1
        $problems += "not built: $(Short $buildLine)"
    } else {
        $runDir = Join-Path $scratch ("run\" + $n)
        New-Item -ItemType Directory -Force $runDir | Out-Null
        $r = Invoke-Captured $exe @() (Join-Path $scratch "$n.run") $runDir $RunTimeoutSeconds
        if ($r.Code -ne 0) {
            $problems += "exit=$($r.Code) (70 = a --mem-debug trap: use-after-free or destroy with other owners) stderr=$(Short $r.Err)"
        }
        $errText = $r.Err -replace "`r`n", "`n"
        $m = [regex]::Match($errText, $memLine, [Text.RegularExpressions.RegexOptions]::Multiline)
        if (-not $m.Success) {
            $problems += "no mem: line: $(Short $errText)"
        } elseif ($m.Groups[3].Value -ne "0") {
            $problems += "live=$($m.Groups[3].Value), expected 0 (alloc=$($m.Groups[1].Value) free=$($m.Groups[2].Value))"
        }
    }
    if ($problems.Count -eq 0) {
        $pass++
        $results += "PASS      $n"
    } elseif ($knownExceptions -contains $n) {
        $known++
        $results += "KNOWN     $n  " + ($problems -join "; ")
    } else {
        $fail++
        $results += "FAIL      $n  " + ($problems -join "; ")
    }
}

# --- ONO-0504 (M5): win_mem5_*.tg, built through the real front end -------------------
# MEM-M8: win_mem8_*.tg (shared lists and objects counted) go through the same driver and rule.
# MEM-M9: win_mem9_*.tg (str / bytes counted, the naive protocol) likewise, and
# win_mem10..13_*.tg (imported globals, runtime statics, temporary fields, list.clear).
$names5 = @(@(Get-ChildItem $testsDir -Filter "win_mem5_*.tg") + @(Get-ChildItem $testsDir -Filter "win_mem8_*.tg") + @(Get-ChildItem $testsDir -Filter "win_mem9_*.tg") + @(Get-ChildItem $testsDir -Filter "win_mem1[0-9]_*.tg") | Where-Object { $_.BaseName -ne "win_mem5_driver" } | Sort-Object Name | ForEach-Object { $_.BaseName })
if ($Only.Count -gt 0) { $names5 = @($names5 | Where-Object { $Only -contains $_ }) }
$jobs5 = @(foreach ($n in $names5) {
    @{ Name = $n; Source = "$n.tg"; Release = $false }
    if ($n -in @('win_mem8_named_exception', 'win_mem8_temp_list_index', 'win_mem8_temp_list_pop', 'win_mem8_temp_list_reads', 'win_mem9_temp_dict_index', 'win_mem9_temp_string_index', 'win_mem9_list_binary_ownership', 'win_mem9_nullable_source',
        'win_mem9_keyword_spread', 'win_mem9_dict_spread', 'win_mem9_dict_bool_values')) {
        # Test release code generation with heap reuse as well as the diagnostic allocator.
        @{ Name = "$n-heap-reuse"; Source = "$n.tg"; Release = $true }
    }
})
if ($names5.Count -gt 0) {
    $jobLines5 = @()
    foreach ($job in $jobs5) {
        $src = Join-Path $testsDir $job.Source
        $out = Join-Path $scratch ($job.Name + '.exe')
        Remove-Stale $out
        if ($job.Release) {
            $build = @('build', (Quote-Arg $src), '--release', '--mem-stats', '--no-cache', '-o', (Quote-Arg $out)) + $modulePaths
            $job.Build = Invoke-Captured $Tigr $build (Join-Path $scratch ($job.Name + '.build')) $scratch $RunTimeoutSeconds
        } else {
            $jobLines5 += ("$src|$out|mem_stats,mem_debug")
        }
    }
    [IO.File]::WriteAllLines((Join-Path $scratch "win_mem5.job"), $jobLines5)
    $driver5 = Invoke-Captured $Tigr (Driver-Args (Join-Path $testsDir "win_mem5_driver.tg")) (Join-Path $scratch "driver5") $scratch (8 * $RunTimeoutSeconds + 120)
    if ($driver5.Code -ne 0 -or $driver5.Text -notmatch "win-mem5: DONE ") {
        Write-Host "check_mem: the M5 driver itself failed: exit=$($driver5.Code)"
        Write-Host (Short $driver5.Text)
        Write-Host (Short $driver5.Err)
        exit 99
    }
    foreach ($job in $jobs5) {
        $n = $job.Name
        $exe = Join-Path $scratch "$n.exe"
        $problems = @()
        if ($job.Release -and $job.Build.Code -ne 0) {
            $problems += "release build failed: $(Short $job.Build.Err)"
        } elseif (-not (Test-Path $exe)) {
            $buildLine = @($driver5.Text -split "`r?`n" | Where-Object { $_ -match [regex]::Escape("$n.exe") }) | Select-Object -Last 1
            $problems += "not built: $(Short $buildLine)"
        } else {
            $runDir = Join-Path $scratch ("run\" + $n)
            New-Item -ItemType Directory -Force $runDir | Out-Null
            $r = Invoke-Captured $exe @() (Join-Path $scratch "$n.run") $runDir $RunTimeoutSeconds
            if ($r.Code -ne 0) {
                $problems += "exit=$($r.Code) (70 = a --mem-debug trap: use-after-free or destroy with other owners) stderr=$(Short $r.Err)"
            }
            $errText = $r.Err -replace "`r`n", "`n"
            $m = [regex]::Match($errText, $memLine, [Text.RegularExpressions.RegexOptions]::Multiline)
            if (-not $m.Success) {
                $problems += "no mem: line: $(Short $errText)"
            } elseif ($m.Groups[3].Value -ne "0") {
                $problems += "live=$($m.Groups[3].Value), expected 0 (alloc=$($m.Groups[1].Value) free=$($m.Groups[2].Value))"
            }
        }
        if ($problems.Count -eq 0) {
            $pass++
            $results += "PASS      $n"
        } elseif ($knownExceptions -contains $n) {
            $known++
            $results += "KNOWN     $n  " + ($problems -join "; ")
        } else {
            $fail++
            $results += "FAIL      $n  " + ($problems -join "; ")
        }
    }
}
$totalPrograms = $names.Count + $jobs5.Count
# --- end ONO-0504 ---

$results | ForEach-Object { Write-Host $_ }
Write-Host "SUMMARY programs=$totalPrograms pass=$pass fail=$fail known=$known"
exit $fail
