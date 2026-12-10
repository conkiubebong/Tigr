# compiler/tests/bootstrap_from_seed.ps1  (ONO-0434, plan layer L0, item T2)
#
# Bootstraps the self-hosted compiler from a NATIVE seed instead of the Rust-hosted interpreter:
#   seed compiles the current sources  -> A
#   A compiles the sources             -> B
#   B compiles the sources             -> C
# Required: B == C byte for byte (the fixed point, reached from the seed). A may differ from B when the
# seed's code generator differs from the current one; that is reported, not an error.
# Then convergence: B must equal the stage-2 compiler of the ordinary Rust-seeded fixed point
# (check_selfhost_fixedpoint.ps1: repos\tigr\.scratch\win-native\fixedpoint\tigrc2.exe); both SHA-256
# are printed. When the reference is missing, check_selfhost_fixedpoint.ps1 -NoPrograms -ReuseStage1 is
# run first (needs -Tigr). If the seed cannot compile the current sources, the first lines of its
# diagnostic are printed: that construct is one the compiler's sources may not use yet ("the sources
# may only use what the previous release compiles").
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap_from_seed.ps1 -Seed <tigrc.exe> [-Tigr <oracle>] [-Reference <tigrc2.exe>]
#
# Last lines: `BOOTSTRAP-OK ...` or `BOOTSTRAP-FAIL ...`, and `SUMMARY seed_bytes=.. a=.. b=.. c=.. converged=<0|1>`.
# Exit code 0 / 1. Scratch: repos\tigr\.scratch\bootstrap\<seed hash prefix>\.

param([Parameter(Mandatory = $true)][string]$Seed, [string]$Tigr = "", [string]$Reference = "", [int]$TimeoutSeconds = 300)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$paths = Get-RepoPaths $PSScriptRoot
if (-not (Test-Path $Seed)) { Write-Host "BOOTSTRAP-FAIL seed not found: $Seed"; exit 1 }
$Seed = (Resolve-Path $Seed).Path
if ($Reference -eq "") { $Reference = Join-Path $paths.Fixed "tigrc2.exe" }
if ($Tigr -eq "") { $Tigr = Find-Oracle $paths }

$seedHash = Get-Sha256 $Seed
$work = Join-Path $paths.Repo (".scratch\bootstrap\" + $seedHash.Substring(0, 12))
New-Item -ItemType Directory -Force $work | Out-Null
$source = Join-Path $paths.SelfHosting "tigrc.tg"
$pathArgs = @()
foreach ($m in (Get-ModulePaths $paths)) { $pathArgs += @("--path", (Quote-Arg $m)) }

function Fail([string]$message, [string]$summary) {
    Write-Host "BOOTSTRAP-FAIL $message"
    if ($summary) { Write-Host "SUMMARY $summary" }
    exit 1
}
function Compile-With([string]$exe, [string]$output) {
    if (Test-Path $output) { Remove-Item $output -Force }
    return Invoke-Proc -Exe $exe -Arguments (@((Quote-Arg $source), "-o", (Quote-Arg $output)) + $pathArgs) -WorkingDirectory $work -TimeoutSeconds $TimeoutSeconds
}
function Head-Text([string]$text) {
    $lines = @($text -split "`r?`n" | Where-Object { $_.Trim() -ne "" })
    return (($lines | Select-Object -First 4) -join " | ")
}

Write-Host ("seed: {0} ({1} bytes, sha256 {2})" -f $Seed, (Get-Item $Seed).Length, $seedHash)
$exeA = Join-Path $work "A.exe"; $exeB = Join-Path $work "B.exe"; $exeC = Join-Path $work "C.exe"

$r = Compile-With $Seed $exeA
if ($r.Code -ne 0 -or -not (Test-Path $exeA)) { Fail ("the seed cannot compile the current sources (exit=$($r.Code)): " + (Head-Text $r.Text)) "seed_bytes=$((Get-Item $Seed).Length) a=fail" }
Write-Host ("A = seed(sources): {0} bytes in {1:N1} s" -f (Get-Item $exeA).Length, $r.Seconds)
$r = Compile-With $exeA $exeB
if ($r.Code -ne 0 -or -not (Test-Path $exeB)) { Fail ("A cannot compile the sources (exit=$($r.Code)): " + (Head-Text $r.Text)) "a=ok b=fail" }
Write-Host ("B = A(sources):    {0} bytes in {1:N1} s" -f (Get-Item $exeB).Length, $r.Seconds)
$r = Compile-With $exeB $exeC
if ($r.Code -ne 0 -or -not (Test-Path $exeC)) { Fail ("B cannot compile the sources (exit=$($r.Code)): " + (Head-Text $r.Text)) "a=ok b=ok c=fail" }
Write-Host ("C = B(sources):    {0} bytes in {1:N1} s" -f (Get-Item $exeC).Length, $r.Seconds)

$hA = Get-Sha256 $exeA; $hB = Get-Sha256 $exeB; $hC = Get-Sha256 $exeC
$aNote = "A == B"
if ($hA -ne $hB) { $aNote = "A differs from B (" + (Get-FirstDifference $exeA $exeB) + "): the seed's code generator differs from the current one" }
Write-Host "stage A vs B: $aNote"
if ($hB -ne $hC) { Fail ("B and C differ, no fixed point: " + (Get-FirstDifference $exeB $exeC)) "a=ok b=ok c=ok converged=0" }
Write-Host "B == C: fixed point reached from the seed, sha256 $hB"

# Convergence with the Rust-seeded compiler.
if (-not (Test-Path $Reference)) {
    if (-not (Test-Path $Tigr)) { Fail "no reference compiler ($Reference) and no oracle to build it ($Tigr)" "converged=unknown" }
    Write-Host "reference compiler missing: running check_selfhost_fixedpoint.ps1 -NoPrograms -ReuseStage1 ..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "check_selfhost_fixedpoint.ps1") -Tigr $Tigr -NoPrograms -ReuseStage1 | Select-Object -Last 1 | Write-Host
}
if (-not (Test-Path $Reference)) { Fail "reference compiler not found: $Reference" "converged=unknown" }
$hR = Get-Sha256 $Reference
Write-Host "Rust-seeded stage 2: sha256 $hR ($((Get-Item $Reference).Length) bytes)"
Write-Host "seed-bootstrapped B: sha256 $hB ($((Get-Item $exeB).Length) bytes)"
$summary = "seed_bytes=$((Get-Item $Seed).Length) a=$((Get-Item $exeA).Length) b=$((Get-Item $exeB).Length) c=$((Get-Item $exeC).Length) converged="
if ($hB -ne $hR) { Fail ("no convergence: the native-seeded compiler differs from the Rust-seeded one: " + (Get-FirstDifference $Reference $exeB)) ($summary + "0") }
Write-Host ("BOOTSTRAP-OK seed {0} -> A -> B -> C, B == C == Rust-seeded stage 2, {1} bytes, sha256 {2}; {3}" -f (Split-Path $Seed -Leaf), (Get-Item $exeB).Length, $hB, $aNote)
Write-Host ("SUMMARY " + $summary + "1")
exit 0
