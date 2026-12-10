# compiler/tests/check_fuzz.ps1  (ONO-0436, plan layer L8 robustness gate)
#
# A short fixed-seed fuzz campaign against the native compiler. It fails when a finding appears that is
# not listed in fuzz\findings\known.txt: "no new class of failure". Known findings are the open bugs of
# the compiler; fixing one makes it disappear from the run, and its line can then be removed from known.txt.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_fuzz.ps1 -Compiler <tigrc.exe>
#       [-Tigr <oracle tigr.exe>] [-Count 2000] [-Seed 1] [-Workers 8] [-Python <python.exe>]
#
# Seed 1 is the seed of the recorded campaign, so the default run is a prefix of it and must find nothing new;
# another seed explores new inputs and may report findings that still need triage.
# Inputs: -Count mutation inputs, Count/4 grammar programs, and the stress shapes with sizes whose source is
# below 300 KB (7 points per shape).  Time: about 5 minutes for the default count with 8 workers (the stress shapes are most of it).
# Last line: `SUMMARY inputs=<n> findings=<n> known=<n> new=<n> harness_errors=<n>`.
# Exit code: 0 = pass, 1 = a new finding (or a harness error), 99 = setup problem.
# Scratch: repos\tigr\.scratch\fuzz\gate (cleared at the start). ASCII only.

param(
    [string]$Compiler = "",
    [string]$Tigr = "",
    [int]$Count = 2000,
    [int]$Seed = 1,
    [int]$Workers = 8,
    [string]$Python = ""
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$paths = Get-RepoPaths $PSScriptRoot
if ($Compiler -eq "") { $Compiler = Join-Path $paths.Fixed "tigrc2.exe" }
if ($Tigr -eq "") { $Tigr = Find-Oracle $paths }
if ($Python -eq "") {
    $Python = "F:\Android_Build\python_3.11\python.exe"
    if (-not (Test-Path $Python)) { $cmd = Get-Command python -ErrorAction SilentlyContinue; if ($cmd) { $Python = $cmd.Source } }
}
foreach ($f in @($Compiler, $Tigr, $Python)) {
    if (-not (Test-Path $f)) { Write-Host "FUZZ-FAIL not found: $f"; Write-Host "SUMMARY inputs=0 findings=0 known=0 new=0 harness_errors=1"; exit 99 }
}
$fuzzDir = Join-Path $PSScriptRoot "fuzz"
$known = Join-Path $fuzzDir "findings\known.txt"
if (-not (Test-Path $known)) { Write-Host "FUZZ-FAIL no known.txt at $known"; exit 99 }
$out = Join-Path $paths.Repo ".scratch\fuzz\gate"
if (Test-Path $out) { Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Force $out | Out-Null
# The compiler under test crashes on some inputs; a crashed process can stay unreaped and keep its
# image locked, so fuzz a private copy and never the fixed-point executable itself.
$private = Join-Path $out ("tigrc_fuzz_" + $PID + ".exe")
Copy-Item -LiteralPath $Compiler -Destination $private -Force
$Compiler = $private

$gc =[Math]::Max(1, [int]($Count / 4))
$py = @("-I", "-X", "utf8", (Join-Path $fuzzDir "fuzz.py"), "run", "--kind", "all", "--tigrc", $Compiler, "--tigr", $Tigr,
        "--python", $Python, "--workers", "$Workers", "--seed", "$Seed", "--count", "$Count", "--gcount", "$gc",
        "--scount", "7", "--max-src", "300000", "--known", $known, "--no-reduce", "--out", $out)
$log = Join-Path $out "gate.log"
& $Python @py 2>&1 | Tee-Object -FilePath $log | ForEach-Object { Write-Host $_ }
$code = $LASTEXITCODE
$sum = Select-String -Path $log -Pattern '^SUMMARY ' | Select-Object -Last 1
if ($code -eq 0) { Write-Host "FUZZ-OK no finding outside known.txt (seed $Seed, $Count mutation inputs)" }
else { Write-Host "FUZZ-FAIL new finding(s): reproducers under $out\raw ; add them to findings\known.txt only after triage" }
if ($sum) { Write-Host $sum.Line } else { Write-Host "SUMMARY inputs=0 findings=0 known=0 new=0 harness_errors=1" }
exit $code
