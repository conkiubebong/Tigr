# compiler/tests/check_ssa.ps1  (ONO-0431)
#
# Acceptance check of the SSA back end of the self-hosted compiler (`tigrc --backend=ssa`,
# compiler/native/ssa_*.tg and x64_*.tg).
#
# Part 1, the programs. For every program of check_native_win.ps1 (same list, same
# win_args_<name>.txt command lines):
#   stack = the executable built by `tigrc <program>`                 (the default back end)
#   ssa   = the executable built by `tigrc <program> --backend=ssa`
# both are run, and stdout bytes, stderr text (the `trap: ...` message) and the exit status
# must be equal.
#   PASS  all three equal        FAIL  anything else (a compile error or a time-out included)
# Each verdict says how many functions of the program the SSA back end compiled and how many it
# left to the stack back end (`--backend-stats`); the summary adds them up and lists the reasons.
#
# Part 2, with -SelfCompile: the compiler under its own new back end.
#   A  = the native tigrc given with -Compiler (default: the stage-2 compiler of
#        check_selfhost_fixedpoint.ps1), built by the stack back end
#   S1 = A  tigrc.tg --backend=ssa      the compiler, compiled by the SSA back end
#   S2 = S1 tigrc.tg --backend=ssa      ... which compiles the compiler
#   S3 = S2 tigrc.tg --backend=ssa      ... and that result compiles it again
#   D  = S1 tigrc.tg                    the SSA-built compiler using the stack back end
# Required: S2 == S3 byte for byte (the fixed point under the new back end; S1 == S2 is
# reported and expected, because A and S1 are the same compiler), D == A byte for byte, and for
# every test program the image S1 writes equals the image A writes, with the default back end
# and with --backend=ssa.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_ssa.ps1 [-Compiler <tigrc.exe>] [-Only <name>[,<name>]]
#                                                  [-SelfCompile] [-NoPrograms] [-RunTimeoutSeconds <n>]
#                                                  [-SsaOptions <option>[,<option>]]
#
# -SsaOptions adds options to every `--backend=ssa` command line, e.g. --ssa-no-inline (list
# reads and stores through the run-time routines). (ONO-0437: --ssa-checked-int is accepted and
# ignored; int overflow traps under both back ends since ONO-0424.)
#
# -Workers <n>: programs checked at the same time in part 1 (default: half the logical processors; 1 = one after the
#   other). The lines are printed in the order of the program list whatever -Workers is. (ONO-0443)
#
# Last lines: `SUMMARY programs=N pass=N fail=N; functions ssa=N stack=N; top-ssa=N top-stack=N`
# (top-*: programs whose module-level code each back end compiled, ONO-0441) and, with -SelfCompile,
# `SSA-SELFCOMPILE-OK ...` or `SSA-SELFCOMPILE-FAIL ...`. Exit code: the number of failures.
# Scratch output: repos\tigr\.scratch\ssa\ (git-ignored); -ScratchName <name> uses .scratch\<name>\ instead,
# so that runs with different -SsaOptions can go side by side (ONO-0441).

param(
    [int]$RunTimeoutSeconds = 60,
    [string[]]$Only = @(),
    [string]$Compiler = "",
    [switch]$SelfCompile,
    [switch]$NoPrograms,
    [string[]]$SsaOptions = @(),
    [int]$Workers = 0,
    [string]$ScratchName = "ssa"   # ONO-0441: another folder under .scratch, so that several runs can go at once
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
if ($Workers -lt 1) { $Workers = if ($Workers -eq 0) { Get-DefaultWorkers } else { 1 } }
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$SsaOptions = @($SsaOptions | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$ssaArgs = @("--backend=ssa") + $SsaOptions
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
$newRepos = Join-Path $control ".scratch\new-repos"
$scratch = Join-Path $repo (".scratch\" + $ScratchName)
$outDir = Join-Path $scratch "out"
New-Item -ItemType Directory -Force $outDir | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
if ($Compiler -eq "") { $Compiler = Join-Path $repo ".scratch\win-native\fixedpoint\tigrc2.exe" }
if (-not (Test-Path $Compiler)) { Write-Host "check_ssa: native compiler not found: $Compiler (run check_selfhost_fixedpoint.ps1 first, or give -Compiler)"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
# TDB-2: self_hosting itself (NOT compiler/rt) added so a win_test_*.tg program (tests/) can
# `from rt.tigr_db_btree import ...` (a dotted import, resolved as rt/tigr_db_btree.tg below a
# search folder) across directories. compiler/rt is deliberately not added directly: its
# generically named files (random.tg, json.tg, time.tg, crypto.tg, re.tg, str.tg, fs.tg,
# collections.tg, ...) would otherwise resolve as the matching *built-in* stdlib module for every
# program on this search path (pipeline_v2.tg mod_resolve: a file found by mod_locate always wins
# over mod_is_reserved, even for a reserved name) -- a real regression caught and reverted here.
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), $selfHosting, (Join-Path $newRepos "tigr-pe"), (Join-Path $newRepos "tigr-bytesutil"), (Join-Path $newRepos "tigr-sha256"), (Join-Path $newRepos "tigr-checksums"))
# Prefer the staged test repos, but keep the suite runnable from a clean checkout
# when the staged copies have not been materialized yet. These are the same
# locked module sources used by the router native build.
foreach ($fallback in @('tigr_bytesutil', 'tigr_sha256', 'tigr_checksums')) {
    $fallbackPath = Join-Path (Split-Path $repo -Parent) $fallback
    if (Test-Path $fallbackPath) { $modulePaths += $fallbackPath }
}

$pathArgs = @()
foreach ($p in $modulePaths) { $pathArgs += @("--path", (Quote-Arg $p)) }

function Get-Sha([string]$path) { return (Get-FileHash $path -Algorithm SHA256).Hash.ToLower() }

$names = Get-ProgramNames $testsDir $Only

$failures = 0

# ---------------------------------------------------------------- part 1: the programs
if (-not $NoPrograms) {
    $worker = {
        param($ctx, $n)
        $src = Join-Path $ctx.Tests "$n.tg"
        $exeStack = Join-Path $ctx.OutDir "$n.stack.exe"
        $exeSsa = Join-Path $ctx.OutDir "$n.ssa.exe"
        foreach ($stale in @($exeStack, $exeSsa)) { Remove-Stale $stale }
        $b1 = Invoke-Captured $ctx.Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $exeStack)) + $ctx.PathArgs) (Join-Path $ctx.OutDir "$n.build-stack") $ctx.Scratch $ctx.Timeout
        $b2 = Invoke-Captured $ctx.Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $exeSsa), "--backend-stats") + $ctx.SsaArgs + $ctx.PathArgs) (Join-Path $ctx.OutDir "$n.build-ssa") $ctx.Scratch $ctx.Timeout
        if ($b1.Code -ne 0 -or -not (Test-Path $exeStack)) {
            return @{ Status = "FAIL"; Line = "FAIL      $n  (the default back end failed: exit=$($b1.Code) $(Short $b1.Text))" }
        }
        if ($b2.Code -ne 0 -or -not (Test-Path $exeSsa)) {
            return @{ Status = "FAIL"; Line = "FAIL      $n  (--backend=ssa failed: exit=$($b2.Code) $(Short ($b2.Text + $b2.Err)))" }
        }
        $s = 0; $k = 0; $top = ""
        $reasons = @{}
        foreach ($line in ($b2.Text -split "`r?`n")) {
            if ($line -match "^backend: (\d+) of (\d+) function") {
                $s = [int]$Matches[1]; $k = [int]$Matches[2] - $s
                if ($line -match "module-level code by the SSA back end") { $top = "ssa" } else { $top = "stack" }
            }
            elseif ($line -match "^backend: stack: (.*): (.*)$") {
                $why = $Matches[2]
                if ($why -match "^(call) (\S+)$") { $why = "call " + ($Matches[2] -replace "\..*$", ".*") }
                if ($reasons.ContainsKey($why)) { $reasons[$why]++ } else { $reasons[$why] = 1 }
            }
        }
        $runArgs = @()
        $argsFile = Join-Path $ctx.Tests "win_args_$n.txt"
        if (Test-Path $argsFile) { $runArgs = @([IO.File]::ReadAllText($argsFile).Trim()) }
        $r1 = Invoke-Captured $exeStack $runArgs (Join-Path $ctx.OutDir "$n.run-stack") $ctx.Scratch $ctx.Timeout
        $r2 = Invoke-Captured $exeSsa $runArgs (Join-Path $ctx.OutDir "$n.run-ssa") $ctx.Scratch $ctx.Timeout
        # ONO-0466: the fault handler of ONO-0439 prints where in the image the fault was; the two
        # back ends lay out the code differently, so only that number is left out of the comparison.
        $where = "(fatal: [^\r\n]* at )0x[0-9a-fA-F]+( \(offset in the program image\))"
        $err1 = $r1.Err -replace $where, '$1<offset>$2'
        $err2 = $r2.Err -replace $where, '$1<offset>$2'
        if (($r1.Hex -eq $r2.Hex) -and ($r1.Code -eq $r2.Code) -and ($err1 -eq $err2) -and ($r1.Code -ne -999)) {
            return @{ Status = "PASS"; FnSsa = $s; FnStack = $k; Top = $top; Reasons = $reasons; Line = ("PASS      {0}  exit={1} stdout={2} bytes stderr={3} bytes; functions ssa={4} stack={5}" -f $n, $r2.Code, $r2.Text.Length, $r2.Err.Length, $s, $k) }
        }
        return @{ Status = "FAIL"; FnSsa = $s; FnStack = $k; Top = $top; Reasons = $reasons; Line = "FAIL      $n  ssa exit=$($r2.Code) stdout=$(Short $r2.Text) stderr=$(Short $r2.Err); stack exit=$($r1.Code) stdout=$(Short $r1.Text) stderr=$(Short $r1.Err)" }
    }
    $ctx = @{ Tests = $testsDir; OutDir = $outDir; Scratch = $scratch; Compiler = $Compiler; PathArgs = $pathArgs; SsaArgs = $ssaArgs; Timeout = $RunTimeoutSeconds }
    $pass = 0; $fail = 0; $fnSsa = 0; $fnStack = 0; $topSsa = 0; $topStack = 0
    $reasons = @{}
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $results = Invoke-ProgramPool $names $worker.ToString() $ctx $Workers (4 * $RunTimeoutSeconds + 120) (Join-Path $testsDir "check_common.ps1")
    foreach ($r in $results) {
        if ($r.Status -eq "PASS") { $pass++ } else { $fail++ }
        # the sequential script counted the functions of every program that got as far as running
        if ($r.ContainsKey("FnSsa")) {
            $fnSsa += $r.FnSsa; $fnStack += $r.FnStack
            if ($r.Top -eq "ssa") { $topSsa++ } elseif ($r.Top -eq "stack") { $topStack++ }
            foreach ($why in $r.Reasons.Keys) { if ($reasons.ContainsKey($why)) { $reasons[$why] += $r.Reasons[$why] } else { $reasons[$why] = $r.Reasons[$why] } }
        }
    }
    Write-Host ("{0:N1} s in total" -f $sw.Elapsed.TotalSeconds)
    foreach ($why in ($reasons.Keys | Sort-Object)) { Write-Host ("left to the stack back end: {0,4} function(s): {1}" -f $reasons[$why], $why) }
    Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail; functions ssa=$fnSsa stack=$fnStack; top-ssa=$topSsa top-stack=$topStack"
    $failures += $fail
}

# ------------------------------------------------- part 2: the compiler under the SSA back end
if ($SelfCompile) {
    $source = Join-Path $selfHosting "tigrc.tg"
    $work = Join-Path $scratch "selfcompile"
    New-Item -ItemType Directory -Force $work | Out-Null
    $problem = ""
    $times = @{}

    function Build-Compiler([string]$with, [string]$output, [string[]]$extra, [string]$tag) {
        Remove-Stale $output
        $r = Invoke-Captured $with (@((Quote-Arg $source), "-o", (Quote-Arg $output)) + $extra + $pathArgs) (Join-Path $work $tag) $work 600
        $script:times[$tag] = $r.Seconds
        if ($r.Code -ne 0 -or -not (Test-Path $output)) { return "$tag failed: exit=$($r.Code) $(Short ($r.Text + $r.Err))" }
        return ""
    }

    $s1 = Join-Path $work "tigrc_ssa1.exe"; $s2 = Join-Path $work "tigrc_ssa2.exe"; $s3 = Join-Path $work "tigrc_ssa3.exe"
    $d = Join-Path $work "tigrc_ssa_default.exe"
    $problem = Build-Compiler $Compiler $s1 (@("--backend-stats") + $ssaArgs) "S1"
    $stats = ""
    if ($problem -eq "") {
        $statLines = @([IO.File]::ReadAllText((Join-Path $work "S1.out")) -split "`r?`n")
        $stats = @($statLines | Where-Object { $_ -match "^backend: \d+ of" }) | Select-Object -First 1
        Write-Host "S1: $stats"
        foreach ($line in @($statLines | Where-Object { $_ -match "^backend: stack: " })) { Write-Host "    $line" }
        $problem = Build-Compiler $s1 $s2 $ssaArgs "S2"
    }
    if ($problem -eq "") { $problem = Build-Compiler $s2 $s3 $ssaArgs "S3" }
    if ($problem -eq "") { $problem = Build-Compiler $s1 $d @() "D" }
    if ($problem -eq "") {
        Write-Host ("A  = {0}  {1} bytes" -f $Compiler, (Get-Item $Compiler).Length)
        Write-Host ("S1 = A  --backend=ssa: {0} bytes in {1:N1} s" -f (Get-Item $s1).Length, $times["S1"])
        Write-Host ("S2 = S1 --backend=ssa: {0} bytes in {1:N1} s" -f (Get-Item $s2).Length, $times["S2"])
        Write-Host ("S3 = S2 --backend=ssa: {0} bytes in {1:N1} s" -f (Get-Item $s3).Length, $times["S3"])
        Write-Host ("D  = S1 (default):     {0} bytes in {1:N1} s" -f (Get-Item $d).Length, $times["D"])
        if ((Get-Sha $s2) -ne (Get-Sha $s3)) { $problem = "S2 and S3 differ (no fixed point under the SSA back end)" }
        elseif ((Get-Sha $s1) -ne (Get-Sha $s2)) { $problem = "S2 == S3, but S1 differs: the SSA-built compiler does not behave like the stack-built one" }
        elseif ((Get-Sha $d) -ne (Get-Sha $Compiler)) { $problem = "the SSA-built compiler does not reproduce the stack-built compiler with the default back end" }
    }
    $same = 0; $different = 0
    if ($problem -eq "") {
        $libArgs = @("--path", (Quote-Arg (Join-Path $newRepos "tigr-bytesutil")))
        foreach ($n in $names) {
            $src = Join-Path $testsDir "$n.tg"
            $ok = $true
            foreach ($mode in @("stack", "ssa")) {
                $extra = @()
                if ($mode -eq "ssa") { $extra = $ssaArgs }
                $imgA = Join-Path $work "$n.A.$mode.exe"; $imgS = Join-Path $work "$n.S1.$mode.exe"
                foreach ($stale in @($imgA, $imgS)) { Remove-Stale $stale }
                $ra = Invoke-Captured $Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $imgA)) + $extra + $libArgs) (Join-Path $work "$n.A.$mode") $work $RunTimeoutSeconds
                $rs = Invoke-Captured $s1 (@((Quote-Arg $src), "-o", (Quote-Arg $imgS)) + $extra + $libArgs) (Join-Path $work "$n.S1.$mode") $work $RunTimeoutSeconds
                if ($ra.Code -ne $rs.Code -or $ra.Text -ne $rs.Text) { $ok = $false }
                elseif ((Test-Path $imgA) -ne (Test-Path $imgS)) { $ok = $false }
                elseif ((Test-Path $imgA) -and ((Get-Sha $imgA) -ne (Get-Sha $imgS))) { $ok = $false }
            }
            if ($ok) { $same++ } else { $different++; Write-Host "DIFFERENT $n  (the SSA-built compiler and the stack-built compiler disagree on this program)" }
        }
        if ($different -gt 0) { $problem = "$different test program(s) compiled differently by the SSA-built compiler" }
    }
    if ($problem -eq "") {
        Write-Host ("SSA-SELFCOMPILE-OK S1 == S2 == S3: {0} bytes, sha256 {1}; D == A ({2} bytes); {3}; test programs identical={4} different=0 (each with both back ends); S1 {5:N1} s, S2 {6:N1} s, S3 {7:N1} s, D {8:N1} s" -f (Get-Item $s2).Length, (Get-Sha $s2), (Get-Item $d).Length, ($stats -replace "^backend: ", ""), $same, $times["S1"], $times["S2"], $times["S3"], $times["D"])
    } else {
        Write-Host "SSA-SELFCOMPILE-FAIL $problem"
        $failures++
    }
}
exit $failures
