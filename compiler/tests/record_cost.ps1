# compiler/tests/record_cost.ps1  (ONO-0434, plan layer L10)
#
# Records what the self-hosted compiler costs, and appends one JSON line to cost_history.jsonl:
#   - stage-2 compile time: the native compiler compiling tigrc.tg, median of -Runs (default 5)
#   - compiler size in bytes (and SHA-256)
#   - peak working set of the compiler while it compiles itself (largest of the runs)
# plus the commit, whether the tree was dirty, the date and the number of sources. It prints the change
# against the previous line and flags (FLAG) every change above 20 %. It never fails the gate: the exit
# code is 0 unless the measurement itself cannot be made (exit 99). A flagged change must be explained
# in the merge commit (plan, layer L10). Timing noise on a busy machine can flag a change that is not
# real: look at `seconds_all` in the history line before explaining anything.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File record_cost.ps1 [-Compiler <tigrc.exe>] [-Runs 5] [-NoAppend]
#
# Last lines: `COST ...` and `SUMMARY flags=<n> seconds=<median> bytes=<n> peak_bytes=<n>`.
# No speed claim against Rust may rest on this file (ADR-0003); the kernel suite does that.

param([string]$Compiler = "", [int]$Runs = 5, [switch]$NoAppend, [double]$Threshold = 20.0, [string]$History = "")
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$paths = Get-RepoPaths $PSScriptRoot
if ($Compiler -eq "") { $Compiler = Join-Path $paths.Fixed "tigrc2.exe" }
if (-not (Test-Path $Compiler)) { Write-Host "COST-FAIL compiler not found: $Compiler"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
if ($History -eq "") { $History = Join-Path $PSScriptRoot "cost_history.jsonl" }
$git = Find-Git
$state = Get-GitState $git $paths.Repo
$scratch = Join-Path $paths.Repo ".scratch\cost"
New-Item -ItemType Directory -Force $scratch | Out-Null

$source = Join-Path $paths.SelfHosting "tigrc.tg"
$pathArgs = @()
foreach ($m in (Get-ModulePaths $paths)) { $pathArgs += @("--path", (Quote-Arg $m)) }
$out = Join-Path $scratch "tigrc_cost.exe"
$times = @(); $peak = 0L
for ($i = 0; $i -lt $Runs; $i++) {
    if (Test-Path $out) { Remove-Item $out -Force }
    $r = Invoke-Proc -Exe $Compiler -Arguments (@((Quote-Arg $source), "-o", (Quote-Arg $out)) + $pathArgs) -WorkingDirectory $scratch -TimeoutSeconds 300
    if ($r.Code -ne 0 -or -not (Test-Path $out)) { Write-Host "COST-FAIL the compiler failed, exit=$($r.Code): $($r.Text)"; exit 99 }
    $times += $r.Seconds
    if ($r.PeakWorkingSet -gt $peak) { $peak = $r.PeakWorkingSet }
}
$sorted = @($times | Sort-Object)
$median = $sorted[[int][Math]::Floor($sorted.Count / 2)]
if ($sorted.Count % 2 -eq 0) { $median = ($sorted[$sorted.Count / 2 - 1] + $sorted[$sorted.Count / 2]) / 2 }
$bytes = (Get-Item $Compiler).Length
$sources = @(Get-ChildItem (Join-Path $paths.SelfHosting "native") -Filter "win_*.tg").Count + 6

$entry = [ordered]@{
    date = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    commit = $state.Commit
    dirty = $state.Dirty
    compiler_bytes = $bytes
    compiler_sha256 = (Get-Sha256 $Compiler)
    stage2_seconds_median = [Math]::Round($median, 3)
    seconds_all = @($times | ForEach-Object { [Math]::Round($_, 3) })
    peak_working_set_bytes = $peak
    runs = $Runs
    output_identical_to_compiler = ((Get-Sha256 $out) -eq (Get-Sha256 $Compiler))
}

# The previous line, if any.
$previous = $null
if (Test-Path $History) {
    $lines = @(Get-Content $History -Encoding UTF8 | Where-Object { $_.Trim() -ne "" })
    if ($lines.Count -gt 0) { $previous = $lines[$lines.Count - 1] | ConvertFrom-Json }
}
$flags = 0
function Show-Change([string]$label, [double]$now, [double]$before, [string]$unit) {
    if ($before -le 0) { return }
    $pct = ($now - $before) * 100.0 / $before
    $mark = ""
    if ([Math]::Abs($pct) -gt $Threshold) { $mark = "  FLAG: change above $Threshold %"; $script:flags++ }
    Write-Host ("  {0,-22} {1,14:N3} {4} (before {2:N3}, {3:+0.0;-0.0;0.0} %){5}" -f $label, $now, $before, $pct, $unit, $mark)
}
Write-Host ("COST commit {0}{1}: stage 2 median {2:N3} s of {3} runs, compiler {4} bytes, peak working set {5} bytes" -f $state.Commit, $(if ($state.Dirty) { " (dirty)" } else { "" }), $median, $Runs, $bytes, $peak)
if ($null -ne $previous) {
    Write-Host "change against the previous line (commit $($previous.commit), $($previous.date)):"
    Show-Change "stage 2 seconds" $median ([double]$previous.stage2_seconds_median) "s"
    Show-Change "compiler bytes" ([double]$bytes) ([double]$previous.compiler_bytes) "bytes"
    Show-Change "peak working set" ([double]$peak) ([double]$previous.peak_working_set_bytes) "bytes"
} else {
    Write-Host "no previous line: this is the first record"
}
if (-not $NoAppend) {
    $json = $entry | ConvertTo-Json -Compress
    [IO.File]::AppendAllText($History, $json + "`n", (New-Object Text.UTF8Encoding($false)))
    Write-Host "appended to $History"
}
Write-Host ("SUMMARY flags={0} seconds={1:N3} bytes={2} peak_bytes={3}" -f $flags, $median, $bytes, $peak)
exit 0
