# compiler/tests/clean-orphan-gate-procs.ps1
#
# Many background agents run compiler/tests/check_all.ps1 -Gate round (and the check_*.ps1
# scripts it launches) at once, each in its own worktree. When a gate launch is killed/times out/
# reported "failed" by its harness, its PowerShell/python/tigr.exe children sometimes survive as
# orphans holding log files open. The next gate run in the same or another worktree then fails to
# clear its log directory with "Cannot remove item ... because it is being used by another process".
#
# This script only REPORTS orphan candidates by default. It never kills anything unless invoked
# with -Kill, and even then it only ever kills by exact PID (never by process name), and only when
# the process's CommandLine path contains ".scratch\" or "check_all\" -- a guard against ever
# touching a live worktree's legitimate in-flight run or something unrelated.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File compiler\tests\clean-orphan-gate-procs.ps1
#       dry run: lists candidates, marks which look orphaned, kills nothing.
#   powershell ... -File compiler\tests\clean-orphan-gate-procs.ps1 -Kill
#       kills only the PIDs identified as orphans AND whose CommandLine path matches the safety guard.
#
# ASCII only (Windows PowerShell 5.1 reads a BOM-less script as ANSI); build non-ASCII text from
# [char] codes if ever needed.
param(
    [switch]$Kill
)
$ErrorActionPreference = 'Stop'

# --- 1. Enumerate gate-related candidates -----------------------------------------------------
# A gate-related process is a PowerShell instance whose CommandLine names one of the check_*.ps1
# scripts, or a tigr.exe (or python) invoked from a path under .scratch\check_all or .scratch\wt-*.
$gateScriptPattern = '(check_all|check_fuzz|check_cost|check_[A-Za-z0-9_]+)\.ps1'
$gatePathPattern = '\.scratch\\(check_all|wt-[^\\]+)\\'

function Test-GateRelated([string]$commandLine) {
    if ([string]::IsNullOrEmpty($commandLine)) { return $false }
    if ($commandLine -match $gateScriptPattern) { return $true }
    if ($commandLine -match 'tigr\.exe' -and $commandLine -match $gatePathPattern) { return $true }
    if ($commandLine -match '(?i)python(\.exe)?' -and $commandLine -match $gatePathPattern) { return $true }
    return $false
}

$allProcs = Get-CimInstance Win32_Process
$procsById = @{}
foreach ($p in $allProcs) { $procsById[[int]$p.ProcessId] = $p }

$candidates = @()
foreach ($p in $allProcs) {
    if (Test-GateRelated $p.CommandLine) { $candidates += $p }
}

if ($candidates.Count -eq 0) {
    Write-Host "no gate-related processes found."
    exit 0
}

# --- 2. Classify orphans ------------------------------------------------------------------------
# A process is an orphan if:
#   (a) its ParentProcessId no longer exists at all, or
#   (b) its parent exists but is *itself* a gate-related process that is (recursively) an orphan
#       (a dead check_all.ps1 whose check_fuzz.ps1 child is still alive is still an orphan chain).
# A gate-related process whose parent is alive and NOT gate-related, or whose parent is a live,
# healthy gate-related process, is left alone: it may be someone else's legitimate in-flight run.
$candidateIds = @{}
foreach ($c in $candidates) { $candidateIds[[int]$c.ProcessId] = $true }

function Test-Orphan([int]$pid_, [System.Collections.Generic.HashSet[int]]$seen) {
    if (-not $seen.Add($pid_)) { return $false }  # cycle guard; should not happen on Windows
    $proc = $procsById[$pid_]
    if ($null -eq $proc) { return $false }  # caller already checked parent existence
    $ppid = [int]$proc.ParentProcessId
    if ($ppid -eq 0 -or -not $procsById.ContainsKey($ppid)) { return $true }  # dead/nonexistent parent
    if ($candidateIds.ContainsKey($ppid)) {
        return Test-Orphan $ppid $seen
    }
    return $false
}

$report = @()
foreach ($c in $candidates) {
    $pid_ = [int]$c.ProcessId
    $ppid = [int]$c.ParentProcessId
    $parentAlive = $procsById.ContainsKey($ppid)
    $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    $isOrphan = Test-Orphan $pid_ $seen
    $report += [PSCustomObject]@{
        Pid           = $pid_
        ParentPid     = $ppid
        ParentAlive   = $parentAlive
        IsOrphan      = $isOrphan
        CommandLine   = $c.CommandLine
    }
}

Write-Host "=== gate-related processes (candidates: $($report.Count)) ==="
foreach ($r in $report) {
    $tag = if ($r.IsOrphan) { "ORPHAN" } else { "live" }
    Write-Host ""
    Write-Host "[$tag] PID=$($r.Pid)  ParentPID=$($r.ParentPid) (alive=$($r.ParentAlive))"
    Write-Host "    $($r.CommandLine)"
}

$orphans = @($report | Where-Object { $_.IsOrphan })
Write-Host ""
Write-Host "=== summary: $($orphans.Count) orphan(s) of $($report.Count) candidate(s) ==="

if (-not $Kill) {
    Write-Host ""
    Write-Host "dry run (no -Kill given): nothing was terminated."
    exit 0
}

# --- 3. Kill, only by exact PID, only orphans, only when the path matches the safety guard -----
if ($orphans.Count -eq 0) {
    Write-Host "no orphans to kill."
    exit 0
}

Write-Host ""
Write-Host "=== -Kill given: terminating orphan PIDs that pass the safety guard ==="
foreach ($r in $orphans) {
    $safe = ($r.CommandLine -match [regex]::Escape('.scratch\') -or $r.CommandLine -match [regex]::Escape('check_all\'))
    if (-not $safe) {
        Write-Host "SKIP PID=$($r.Pid): CommandLine path does not contain '.scratch\' or 'check_all\' -- refusing to touch it."
        Write-Host "    $($r.CommandLine)"
        continue
    }
    try {
        Stop-Process -Id $r.Pid -Force -ErrorAction Stop -Confirm:$false
        Write-Host "KILLED PID=$($r.Pid)"
    } catch {
        Write-Host "could not kill PID=$($r.Pid): $($_.Exception.Message)"
    }
}
