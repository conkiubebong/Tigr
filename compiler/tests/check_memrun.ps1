# compiler/tests/check_memrun.ps1  (ONO-0433)
#
# Acceptance check of `tigrc run --native` (native/win_memrun.tg: the program is compiled to the
# image `tigrc -o` writes, loaded into the compiler's own process and run there; no file written).
#
# For every program of check_native_win.ps1 (same list, same win_args_<name>.txt command lines),
# including the programs that call C (@extern, @callback, mem), trap, or exit non-zero:
#   native = the executable built by the native tigrc (tigrc.exe <program> -o <program>.exe), run
#   memrun = tigrc.exe run --native <program> [arguments]
# and the verdict compares stdout bytes, stderr text and the exit status.
#   PASS  all three equal
#   FAIL  anything else (a run that exceeds -RunTimeoutSeconds is killed and fails)
#
# The native tigrc is the stage-2 compiler of check_selfhost_fixedpoint.ps1 (rebuilt through that
# script, with -NoPrograms -ReuseStage1, when it is missing or older than the compiler's sources).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_memrun.ps1 -Tigr <tigr.exe> [-Only <name>[,<name>]]
#                                                                        [-Compiler <tigrc.exe>] [-RunTimeoutSeconds <n>]
#
# -Workers <n>: programs checked at the same time (default: half the logical processors; 1 = one after the other).
#   The lines are printed in the order of the program list whatever -Workers is. (ONO-0443)
#
# Last line: SUMMARY programs=N pass=N fail=N skip=N.  Exit code: the number of FAIL verdicts.
# Scratch output: repos\tigr\.scratch\memrun-check\ (git-ignored).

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
$newRepos = Join-Path $control ".scratch\new-repos"
$scratch = Join-Path $repo ".scratch\memrun-check"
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
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), $selfHosting, (Join-Path $newRepos "tigr-pe"), (Join-Path $newRepos "tigr-bytesutil"), (Join-Path $newRepos "tigr-sha256"), (Join-Path $newRepos "tigr-checksums"), (Join-Path $repo "vendor/tigr_pe"), (Join-Path $repo "vendor/tigr_bytesutil"), (Join-Path $repo "vendor/tigr_sha256"), (Join-Path $repo "vendor/tigr_checksums"))

function Quote-Arg([string]$s) { return '"' + $s + '"' }

# 1. The native tigrc.
if ($Compiler -eq "") {
    if (-not (Test-Path $Tigr)) { Write-Host "check_memrun: tigr.exe not found: $Tigr"; exit 99 }
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $testsDir "check_selfhost_fixedpoint.ps1") -Tigr $Tigr -NoPrograms -ReuseStage1 | Select-Object -Last 1 | Write-Host
    $Compiler = Join-Path $repo ".scratch\win-native\fixedpoint\tigrc2.exe"
}
if (-not (Test-Path $Compiler)) { Write-Host "check_memrun: native compiler not found: $Compiler"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
$pathArgs = @()
foreach ($p in $modulePaths) { $pathArgs += @("--path", (Quote-Arg $p)) }

# 2. The same program list as check_native_win.ps1; nothing is skipped (no SKIP verdict exists yet).
$names = @(Get-ProgramNames $testsDir $Only)
# Exercise exception cleanup in the in-memory native backend.
$names += @('win_mem9_dict_spread', 'win_mem9_keyword_spread') | Where-Object {
    $Only.Count -eq 0 -or $Only -contains $_
}

$worker = {
    param($ctx, $n)
    $src = Join-Path $ctx.Tests "$n.tg"
    $exe = Join-Path $ctx.OutDir "$n.exe"
    Remove-Stale $exe
    $build = Invoke-Captured $ctx.Compiler (@("build", (Quote-Arg $src), "-o", (Quote-Arg $exe)) + $ctx.PathArgs) (Join-Path $ctx.OutDir "$n.build") $ctx.Scratch $ctx.Timeout
    if ($build.Code -ne 0 -or -not (Test-Path $exe)) {
        return @{ Status = "FAIL"; Line = "FAIL      $n  (the native compiler failed: exit=$($build.Code) $(($build.Text -replace "`r?`n", ' | ')))" }
    }
    $runArgs = @()
    $memArgs = @("run", "--native") + $ctx.PathArgs + @((Quote-Arg $src))
    $argsFile = Join-Path $ctx.Tests "win_args_$n.txt"
    if (Test-Path $argsFile) {
        $line = [IO.File]::ReadAllText($argsFile).Trim()
        $runArgs = @($line)
        $memArgs += @($line)
    }
    $native = Invoke-Captured $exe $runArgs (Join-Path $ctx.OutDir "$n.native") $ctx.Scratch $ctx.Timeout
    $memrun = Invoke-Captured $ctx.Compiler $memArgs (Join-Path $ctx.OutDir "$n.memrun") $ctx.Scratch $ctx.Timeout
    $sameOut = ($native.Hex -eq $memrun.Hex)
    $sameCode = ($native.Code -eq $memrun.Code)
    $sameErr = ($native.Err -eq $memrun.Err)
    if ($sameOut -and $sameCode -and $sameErr) {
        return @{ Status = "PASS"; Line = ("PASS      {0}  exit={1} stdout={2} bytes stderr={3} bytes  (memrun {4:N2} s, native {5:N2} s)" -f $n, $native.Code, $native.Text.Length, $native.Err.Length, $memrun.Seconds, $native.Seconds) }
    }
    return @{ Status = "FAIL"; Line = "FAIL      $n  native exit=$($native.Code) stdout=$(($native.Text -replace "`n", '\n')) stderr=$(($native.Err -replace "`r?`n", '\n')); memrun exit=$($memrun.Code) stdout=$(($memrun.Text -replace "`n", '\n')) stderr=$(($memrun.Err -replace "`r?`n", '\n'))" }
}
$ctx = @{ Tests = $testsDir; OutDir = $outDir; Scratch = $scratch; Compiler = $Compiler; PathArgs = $pathArgs; Timeout = $RunTimeoutSeconds }

$pass = 0; $fail = 0; $skip = 0
$sw = [Diagnostics.Stopwatch]::StartNew()
$results = Invoke-ProgramPool $names $worker.ToString() $ctx $Workers (4 * $RunTimeoutSeconds + 120) (Join-Path $testsDir "check_common.ps1")
foreach ($r in $results) { if ($r.Status -eq "PASS") { $pass++ } else { $fail++ } }
Write-Host ("{0:N1} s in total" -f $sw.Elapsed.TotalSeconds)
Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail skip=$skip"
exit $fail