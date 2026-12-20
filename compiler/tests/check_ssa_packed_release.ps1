param([Parameter(Mandatory)][string]$Compiler)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$validator = Join-Path $PSScriptRoot 'check_ssa_packed_release.tg'
$scratch = [IO.Directory]::CreateTempSubdirectory('tigr-packed-release-').FullName

function Record-Run([string]$Binary, [string]$Name, [string[]]$RunArgs = @()) {
    $start = [Diagnostics.ProcessStartInfo]::new($Binary)
    $start.WorkingDirectory = $scratch
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($arg in $RunArgs) { $start.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(30000)) {
            $process.Kill()
            throw "Timed out running $Name"
        }
        $base = Join-Path $scratch $Name
        [IO.File]::WriteAllText("$base.out", $stdout.GetAwaiter().GetResult())
        [IO.File]::WriteAllText("$base.err", $stderr.GetAwaiter().GetResult())
        [IO.File]::WriteAllText("$base.status", [string]$process.ExitCode)
    } finally {
        $process.Dispose()
    }
}

try {
    $plan = & $Compiler run --path $PSScriptRoot $validator -- plan
    if ($LASTEXITCODE -ne 0) { throw 'Could not plan packed-file checks' }
    foreach ($row in $plan) {
        $source, $name = $row -split ' '
        $binary = Join-Path $scratch "$name.exe"
        $trace = Join-Path $scratch "$name.trace"
        $options = if ($source -eq 'ssa_packed_release_probe') { @('--mem-stats', '--mem-debug') } else { @() }
        & $Compiler build (Join-Path $PSScriptRoot "$source.tg") --release --backend=ssa --target windows-x64 --no-cache "--ssa-dump=$name" -o $binary @options > $trace
        if ($LASTEXITCODE -ne 0) {
            Get-Content -LiteralPath $trace
            throw "Could not compile $name"
        }
        if ($source -ne 'ssa_packed_release_probe') { Record-Run $binary $name }
        if ($name -eq 'read_arbitrary') {
            foreach ($rounds in '1', '1000') {
                Record-Run $binary "$name-$rounds" @($rounds, 'sample.bin')
            }
        }
    }
    & $Compiler run --path $PSScriptRoot $validator -- verify $scratch $PSScriptRoot windows-x64
    if ($LASTEXITCODE -ne 0) { throw 'Packed-file validation failed' }
} finally {
    Get-ChildItem -LiteralPath $scratch -File | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
    Remove-Item -LiteralPath $scratch
}
