# Bound one native test command from Git Bash on Windows and preserve its exit status.
# A child may take "--" or a flag named "-Seconds". Bind only our first three
# positions and forward the rest verbatim, outside PowerShell parameter binding.
if ($args.Count -lt 3) {
    throw 'Usage: invoke_windows_test_timeout.ps1 SECONDS KILL_AFTER_SECONDS EXECUTABLE [ARG ...]'
}
[int]$Seconds = $args[0]
[int]$KillAfterSeconds = $args[1]
[string]$Executable = $args[2]

$ErrorActionPreference = 'Stop'
$start = [Diagnostics.ProcessStartInfo]::new($Executable)
$start.UseShellExecute = $false
for ($i = 3; $i -lt $args.Count; $i++) {
    $start.ArgumentList.Add($args[$i])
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
