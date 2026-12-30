# Bound one native test command from Git Bash on Windows and preserve its exit status.
param([int]$Seconds, [int]$KillAfterSeconds, [string]$Executable)

$ErrorActionPreference = 'Stop'
$start = [Diagnostics.ProcessStartInfo]::new($Executable)
$start.UseShellExecute = $false
foreach ($argument in $args) {
    $start.ArgumentList.Add($argument)
}

$process = [Diagnostics.Process]::Start($start)
try {
    if ($process.WaitForExit($Seconds * 1000)) {
        exit $process.ExitCode
    }

    # A window can close normally. Console commands that are still running after
    # the grace period need a forced process-tree kill.
    try {
        [void]$process.CloseMainWindow()
        if (!$process.WaitForExit($KillAfterSeconds * 1000)) {
            $process.Kill($true)
            [void]$process.WaitForExit(2000)
        }
    } catch [InvalidOperationException] {
        if (!$process.HasExited) { throw }
    }
    exit 124
} finally {
    $process.Dispose()
}
