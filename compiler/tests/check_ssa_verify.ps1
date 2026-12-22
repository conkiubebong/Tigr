# compiler/tests/check_ssa_verify.ps1  (SSA-01)
#
# Checks the SSA verifier and analyses (native/ssa/verify.tg, native/ssa/analysis.tg).
#
# Part 1, unit tests: ssa_verify_test.tg (hand-built functions: the acceptance scenarios of
#   01_SSA_ANALYSIS.md section A, 300 random block graphs against brute force, rejected
#   functions) is run twice: compiled by the native compiler (-Compiler) and interpreted by
#   the oracle (`tigr run`, -Tigr). Both must end in `failed=0` and print the same text.
# Part 2, real SSA: ssa_verify_real.tg, compiled by -Compiler, takes the compiler itself
#   (main.tg, the canonical compiler entrypoint) and every test program of the layers (check_common.ps1 Get-ProgramNames)
#   through the SSA back end's builder and passes and verifies each body after each stage.
#   One process per program (the driver is not meant to compile several programs in one
#   process: the front end keeps state between compilations).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_ssa_verify.ps1 [-Tigr <tigr.exe>]
#       [-Compiler <tigrc.exe>] [-Only <name>[,<name>]] [-NoSelf] [-RunTimeoutSeconds <n>]
#
# -Compiler default: <repo>\.scratch\win-native\fixedpoint\tigrc2.exe (check_selfhost_fixedpoint.ps1).
# -NoSelf: leave out the compiler entrypoint (about half a minute).
# Last line: `SUMMARY programs=N pass=N fail=N functions=N built=N bad=N unit=PASS|FAIL`; exit code = fail
# (+1 when the unit tests fail). Scratch output: <repo>\.scratch\ssa_verify\.

param(
    [string]$Tigr = "",
    [string]$Compiler = "",
    [string[]]$Only = @(),
    [switch]$NoSelf,
    [int]$RunTimeoutSeconds = 300
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$paths = Get-RepoPaths $PSScriptRoot
if ($Tigr -eq "") { $Tigr = Find-Oracle $paths }
if ($Compiler -eq "") { $Compiler = Join-Path $paths.Fixed "tigrc2.exe" }
if (-not (Test-Path $Compiler)) { Write-Host "check_ssa_verify: native compiler not found: $Compiler (run check_selfhost_fixedpoint.ps1 first, or give -Compiler)"; exit 99 }
if (-not (Test-Path $Tigr)) { Write-Host "check_ssa_verify: oracle tigr.exe not found: $Tigr (give -Tigr)"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
$Tigr = (Resolve-Path $Tigr).Path
$scratch = Join-Path $paths.Repo ".scratch\ssa_verify"
if (Test-Path $scratch) { Remove-Item $scratch -Recurse -Force }
New-Item -ItemType Directory -Force $scratch | Out-Null
$modules = Get-ModulePaths $paths
$pathArgs = @()
foreach ($p in $modules) { $pathArgs += @("--path", (Quote-Arg $p)) }
$failures = 0

# ---------------------------------------------------------------- part 1: unit tests
$unit = "FAIL"
$testSrc = Join-Path $paths.Tests "ssa_verify_test.tg"
$testExe = Join-Path $scratch "ssa_verify_test.exe"
$b = Invoke-Captured $Compiler (@((Quote-Arg $testSrc), "-o", (Quote-Arg $testExe)) + $pathArgs) (Join-Path $scratch "unit.build") $scratch $RunTimeoutSeconds
if ($b.Code -ne 0 -or -not (Test-Path $testExe)) {
    Write-Host "FAIL      unit tests: build failed: exit=$($b.Code) $(Short ($b.Text + $b.Err))"
} else {
    $rn = Invoke-Captured $testExe @() (Join-Path $scratch "unit.native") $scratch $RunTimeoutSeconds
    $savedPath = $env:TIGR_PATH
    $env:TIGR_PATH = ($modules -join ";")
    $ri = Invoke-Captured $Tigr (@("run") + $pathArgs + @((Quote-Arg $testSrc))) (Join-Path $scratch "unit.interp") $scratch $RunTimeoutSeconds
    $env:TIGR_PATH = $savedPath
    $last = @($rn.Text -split "`r?`n" | Where-Object { $_ -match "^ssa-verify-test: " }) | Select-Object -Last 1
    foreach ($line in @($rn.Text -split "`r?`n" | Where-Object { $_ -match "^FAIL " })) { Write-Host "    $line" }
    if ($rn.Code -eq 0 -and $last -match "failed=0$" -and $rn.Text -eq $ri.Text -and $ri.Code -eq 0) {
        $unit = "PASS"
        Write-Host "PASS      unit tests: $last (native == interpreted)"
    } elseif ($rn.Text -ne $ri.Text) {
        Write-Host "FAIL      unit tests: native and interpreted output differ (native exit=$($rn.Code): $last; interpreted exit=$($ri.Code): $(Short $ri.Err))"
    } else {
        Write-Host "FAIL      unit tests: exit=$($rn.Code) $last"
    }
}
if ($unit -ne "PASS") { $failures++ }

# ---------------------------------------------------------------- part 2: real SSA
$realSrc = Join-Path $paths.Tests "ssa_verify_real.tg"
$realExe = Join-Path $scratch "ssa_verify_real.exe"
$b2 = Invoke-Captured $Compiler (@((Quote-Arg $realSrc), "-o", (Quote-Arg $realExe)) + $pathArgs) (Join-Path $scratch "real.build") $scratch $RunTimeoutSeconds
$programs = @()
if (-not $NoSelf -and ($Only.Count -eq 0 -or $Only -contains "tigrc")) { $programs += @{ Name = "tigrc"; Source = (Join-Path $paths.SelfHosting "main.tg") } }
foreach ($n in (Get-ProgramNames $paths.Tests $Only)) { $programs += @{ Name = $n; Source = (Join-Path $paths.Tests "$n.tg") } }
$pass = 0; $fail = 0; $fns = 0; $built = 0; $bad = 0
if ($b2.Code -ne 0 -or -not (Test-Path $realExe)) {
    Write-Host "FAIL      real SSA driver: build failed: exit=$($b2.Code) $(Short ($b2.Text + $b2.Err))"
    $fail = $programs.Count
} else {
    foreach ($prog in $programs) {
        $dir = Join-Path $scratch ("real\" + $prog.Name)
        New-Item -ItemType Directory -Force $dir | Out-Null
        $job = @($modules | ForEach-Object { "path $_" }) + @($prog.Source)
        [IO.File]::WriteAllText((Join-Path $dir "ssa_verify_real.job"), ($job -join "`n"), (New-Object Text.UTF8Encoding($false)))
        $r = Invoke-Captured $realExe @() (Join-Path $dir "run") $dir $RunTimeoutSeconds
        $head = @($r.Text -split "`r?`n" | Where-Object { $_ -match "^ssa-verify-real: " }) | Select-Object -First 1
        $sum = @($r.Text -split "`r?`n" | Where-Object { $_ -match "^SUMMARY " }) | Select-Object -Last 1
        $info = @($r.Text -split "`r?`n" | Where-Object { $_ -match "^  final SSA: " }) | Select-Object -First 1
        $ok = ($r.Code -eq 0 -and $sum -match " bad=0 fail=0$")
        if ($sum -match "functions=(\d+) built=(\d+) bad=(\d+)") { $fns += [int]$Matches[1]; $built += [int]$Matches[2]; $bad += [int]$Matches[3] }
        $what = ($head -replace "^ssa-verify-real: .* functions=", "functions=") + ($info -replace "^  final SSA:", ";")
        if ($ok) { $pass++; Write-Host "PASS      $($prog.Name)  $what" }
        else {
            $fail++
            Write-Host "FAIL      $($prog.Name)  exit=$($r.Code) $what"
            foreach ($line in @($r.Text -split "`r?`n" | Where-Object { $_ -match "^  error |ERROR" } | Select-Object -First 10)) { Write-Host "    $line" }
            if ($r.Err -ne "") { Write-Host "    stderr: $(Short $r.Err)" }
        }
    }
}
$failures += $fail
Write-Host "SUMMARY programs=$($programs.Count) pass=$pass fail=$fail functions=$fns built=$built bad=$bad unit=$unit"
exit $failures
