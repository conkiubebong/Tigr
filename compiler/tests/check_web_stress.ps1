param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [string]$Output = '.tmp/web-runtime-stress',
    [int]$TimeoutSeconds = 15,
    [int]$MaxWorkingSetMB = 512
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$moduleArgs = @(Get-WebModuleArgs @($ModuleRoot))
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$source = Get-WebFixturePath $ModuleRoot 'test_web_stress.tg'
$binary = Join-Path $Output 'web-runtime-stress.exe'
& $Runner build $source -o $binary @moduleArgs --no-cache
if ($LASTEXITCODE -ne 0) { throw "web runtime stress build failed ($LASTEXITCODE)" }
$watch = [Diagnostics.Stopwatch]::StartNew()
$process = Start-Process -FilePath $binary -PassThru -Wait:$false -WindowStyle Hidden
$peakBytes = 0
try {
    while (-not $process.HasExited) {
        $process.Refresh()
        if ($process.WorkingSet64 -gt $peakBytes) { $peakBytes = $process.WorkingSet64 }
        if ($watch.Elapsed.TotalSeconds -gt $TimeoutSeconds) {
            $process.Kill()
            throw "web runtime stress exceeded ${TimeoutSeconds}s"
        }
        Start-Sleep -Milliseconds 25
    }
    $process.WaitForExit()
    $watch.Stop()
    if ($process.ExitCode -ne 0) { throw "web runtime stress failed ($($process.ExitCode))" }
    $peakMb = [math]::Round($peakBytes / 1MB, 1)
    if ($peakMb -gt $MaxWorkingSetMB) { throw "web runtime stress exceeded ${MaxWorkingSetMB}MiB working-set budget ($peakMb MiB)" }
    "web runtime stress passed in $([math]::Round($watch.Elapsed.TotalSeconds, 3))s; peak working set ${peakMb}MiB"
}
finally {
    if ($process -and -not $process.HasExited) { $process.Kill() }
}
