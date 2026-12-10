# compiler/tests/check_interp.ps1  (ONO-0425)
#
# Acceptance check of the interpreter of the self-hosted toolchain (compiler/interp/mir_interp.tg).
#
# For every program of check_native_win.ps1 (same list, same win_args_<name>.txt command lines):
#   native = the executable built by the native tigrc (tigrc.exe <program> -o <program>.exe), run
#   interp = tigrc.exe run <program> [arguments]
# and the verdict compares stdout bytes, stderr text (the `trap: ...` message) and the exit status.
#   PASS  all three equal
#   FAIL  anything else
#
# The native tigrc is the stage-2 compiler of check_selfhost_fixedpoint.ps1 (rebuilt through that
# script, with -NoPrograms -ReuseStage1, when it is missing or older than the compiler's sources).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_interp.ps1 -Tigr <tigr.exe> [-Only <name>[,<name>]]
#                                                                       [-Compiler <tigrc.exe>] [-RunTimeoutSeconds <n>]
#
# -Compiler: use this native tigrc instead of the fixed-point script's output.
# -Workers <n>: programs checked at the same time (default: half the logical processors; 1 = one after the other).
#   The lines are printed in the order of the program list whatever -Workers is. (ONO-0443)
#
# Last line: SUMMARY programs=N pass=N fail=N.  Exit code: the number of FAIL verdicts.
# Scratch output: repos\tigr\.scratch\interp\ (git-ignored).

param(
    [int]$RunTimeoutSeconds = 60,
    [string]$Tigr = "",
    [string[]]$Only = @(),
    [string]$Compiler = "",
    [int]$Workers = 0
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
if (-not (Test-Path $Tigr)) { Write-Host "check_interp: tigr.exe not found: $Tigr"; exit 99 }
$newRepos = Join-Path $control ".scratch\new-repos"
$scratch = Join-Path $repo ".scratch\interp"
$outDir = Join-Path $scratch "out"
New-Item -ItemType Directory -Force $outDir | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
# TDB-2: self_hosting itself (NOT compiler/rt) added so a win_test_*.tg program (tests/) can
# `from rt.tigr_db_btree import ...` (a dotted import, resolved as rt/tigr_db_btree.tg below a
# search folder) across directories. compiler/rt is deliberately not added directly: its
# generically named files (random.tg, json.tg, time.tg, crypto.tg, re.tg, str.tg, fs.tg,
# collections.tg, ...) would otherwise resolve as the matching *built-in* stdlib module for every
# program on this search path (pipeline_v2.tg mod_resolve: a file found by mod_locate always wins
# over mod_is_reserved, even for a reserved name) -- a real regression caught and reverted here.
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), $selfHosting, (Join-Path $newRepos "tigr-pe"), (Join-Path $newRepos "tigr-bytesutil"), (Join-Path $newRepos "tigr-sha256"), (Join-Path $newRepos "tigr-checksums"))
$env:TIGR_PATH = $modulePaths -join ";"

# 1. The native tigrc.
if ($Compiler -eq "") {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $testsDir "check_selfhost_fixedpoint.ps1") -Tigr $Tigr -NoPrograms -ReuseStage1 | Select-Object -Last 1 | Write-Host
    $Compiler = Join-Path $repo ".scratch\win-native\fixedpoint\tigrc2.exe"
}
if (-not (Test-Path $Compiler)) { Write-Host "check_interp: native compiler not found: $Compiler"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
$pathArgs = @()
foreach ($p in $modulePaths) { $pathArgs += @("--path", (Quote-Arg $p)) }

# 2. The same program list as check_native_win.ps1.
$names = Get-ProgramNames $testsDir $Only
# --- ONO-0422: programs that call C. An interpreter written in Tigr cannot call C until it is
# itself built with the foreign function interface, so `tigrc run` stops at their first FFI
# instruction ("unsupported instruction extern_c ..." / "call_c ..." / "call mem.alloc 1") and
# they are not part of this check.
# ONO-0459: the stdmods programs that reach the operating system through rt/time.tg, rt/fs.tg or the clock seed of rt/random.tg.
$stdmodsC = @("win_test_stdmods_fs", "win_test_stdmods_fs_trap_list", "win_test_stdmods_fs_trap_remove", "win_test_stdmods_import", "win_test_stdmods_time", "win_test_stdmods_random_unseeded", "win_test_stdmods_net")
$stdmodsC += @("win_test_floatgaps_mem")  # ONO-0489: mem.alloc / mem.read_f32 ...
$stdmodsC += @("win_test_tigr_db_readonly")  # TDB-2: tigr_db_os.tg's positioned file I/O is @extern (kernel32)
$ffiOnly = @($names | Where-Object { $_ -like "win_test_ffi_*" -or $stdmodsC -contains $_ })
$names = @($names | Where-Object { $ffiOnly -notcontains $_ })
foreach ($s in $ffiOnly) { Write-Host "SKIP      $s  (calls C: @extern / @callback / mem are not interpreted yet)" }
# --- ONO-0416: floats. A program that calls math.sin / cos / exp / log has the instruction `fcall`
# (a function of the C run-time library), which the interpreter does not have: `tigrc run` refuses
# it ("unsupported instruction fcall ..."), and it is not part of this check. (ONO-0429: the rt
# files are found like rt\str.tg, no --path is given for them.)
# (ONO-0465: the win_test_floaterr_* programs as well.)
$libm = @($names | Where-Object { ($_ -like "win_test_float_*" -or $_ -like "win_test_floaterr_*") -and ([IO.File]::ReadAllText((Join-Path $testsDir "$_.tg")) -match 'math\.(sin|cos|exp|log)\(') })
$names = @($names | Where-Object { $libm -notcontains $_ })
foreach ($s in $libm) { Write-Host "SKIP      $s  (calls the C run-time library: fcall is not interpreted)" }
# --- end ONO-0416 ---
# --- end ONO-0422 ---

$worker = {
    param($ctx, $n)
    $src = Join-Path $ctx.Tests "$n.tg"
    $exe = Join-Path $ctx.OutDir "$n.exe"
    Remove-Stale $exe
    $build = Invoke-Captured $ctx.Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $exe)) + $ctx.PathArgs) (Join-Path $ctx.OutDir "$n.build") $ctx.Scratch $ctx.Timeout
    if ($build.Code -ne 0 -or -not (Test-Path $exe)) {
        return @{ Status = "FAIL"; Line = "FAIL      $n  (the native compiler failed: exit=$($build.Code) $(($build.Text -replace "`r?`n", ' | ')))" }
    }
    $runArgs = @()
    $interpArgs = @("run") + $ctx.PathArgs + @((Quote-Arg $src))
    $argsFile = Join-Path $ctx.Tests "win_args_$n.txt"
    if (Test-Path $argsFile) {
        $line = [IO.File]::ReadAllText($argsFile).Trim()
        $runArgs = @($line)
        $interpArgs += @($line)
    }
    $native = Invoke-Captured $exe $runArgs (Join-Path $ctx.OutDir "$n.native") $ctx.Scratch $ctx.Timeout
    $interp = Invoke-Captured $ctx.Compiler $interpArgs (Join-Path $ctx.OutDir "$n.interp") $ctx.Scratch $ctx.Timeout
    $sameOut = ($native.Hex -eq $interp.Hex)
    $sameCode = ($native.Code -eq $interp.Code)
    $sameErr = ($native.Err -eq $interp.Err)
    if ($sameOut -and $sameCode -and $sameErr) {
        return @{ Status = "PASS"; Line = ("PASS      {0}  exit={1} stdout={2} bytes stderr={3} bytes  (interp {4:N2} s, native {5:N2} s)" -f $n, $native.Code, $native.Text.Length, $native.Err.Length, $interp.Seconds, $native.Seconds) }
    }
    return @{ Status = "FAIL"; Line = "FAIL      $n  native exit=$($native.Code) stdout=$(($native.Text -replace "`n", '\n')) stderr=$(($native.Err -replace "`r?`n", '\n')); interp exit=$($interp.Code) stdout=$(($interp.Text -replace "`n", '\n')) stderr=$(($interp.Err -replace "`r?`n", '\n'))" }
}
$ctx = @{ Tests = $testsDir; OutDir = $outDir; Scratch = $scratch; Compiler = $Compiler; PathArgs = $pathArgs; Timeout = $RunTimeoutSeconds }

$pass = 0; $fail = 0
$sw = [Diagnostics.Stopwatch]::StartNew()
$results = Invoke-ProgramPool $names $worker.ToString() $ctx $Workers (4 * $RunTimeoutSeconds + 120) (Join-Path $testsDir "check_common.ps1")
foreach ($r in $results) { if ($r.Status -eq "PASS") { $pass++ } else { $fail++ } }
Write-Host ("{0:N1} s in total" -f $sw.Elapsed.TotalSeconds)
Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail"
exit $fail