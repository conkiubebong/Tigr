# Focused P0 regression for interpreter Machine session lifecycle.
# Runs hand-written MIR repeatedly in one process and checks both per-run live
# counters and peak RSS.  It does not create or remove a fixed scratch folder:
# the focused run writes no files, so a shared/pre-existing scratch directory is
# deliberately left untouched.

param(
    [string]$Tigr = "",
    [int]$Runs = 100,
    [int]$RunTimeoutSeconds = 180
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-pe\tigr.exe" }
if (-not (Test-Path -LiteralPath $Tigr)) { Write-Host "multi-run: tigr.exe not found: $Tigr"; exit 99 }
if ($Runs -lt 1) { Write-Host "multi-run: Runs must be positive"; exit 99 }

$driver = Join-Path $testsDir "mir_interp_multi_run_driver.tg"
$fixture = Join-Path $testsDir "mir_interp_multi_run.mir"
$moduleRoots = @(
    (Join-Path $selfHosting "pipeline"),
    (Join-Path $selfHosting "native"),
    (Join-Path $selfHosting "interp"),
    $selfHosting,
    (Join-Path $selfHosting "wasm"),
    (Join-Path $repo "cli"),
    (Join-Path $control ".scratch\new-repos\tigr-pe"),
    (Join-Path $control ".scratch\new-repos\tigr-bytesutil"),
    (Join-Path $control ".scratch\new-repos\tigr-sha256"),
    (Join-Path $control ".scratch\new-repos\tigr-checksums")
)
$args = @("run") + @(Get-InterpreterFlag $Tigr)
foreach ($root in $moduleRoots) { $args += @("--path", $root) }
$args += @($driver, $fixture, ('' + $Runs))
$result = Invoke-Proc $Tigr $args $repo $RunTimeoutSeconds

$memLines = @($result.Text -split "`r?`n" | Where-Object { $_ -match '^mem: alloc=' })
$badLive = @($memLines | Where-Object { $_ -notmatch ' live=0 ' })
$passLine = @($result.Text -split "`r?`n" | Where-Object { $_ -match '^multi-run: PASS runs=' })
if ($result.Code -ne 0 -or $passLine.Count -ne 1 -or $memLines.Count -ne $Runs -or $badLive.Count -ne 0) {
    Write-Host "multi-run: FAIL exit=$($result.Code) mem_lines=$($memLines.Count) bad_live=$($badLive.Count) peak_rss=$($result.PeakWorkingSet)"
    Write-Host $result.Text
    exit 1
}
Write-Host "multi-run: PASS runs=$Runs live=0 peak_rss=$($result.PeakWorkingSet)"
exit 0
