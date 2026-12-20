# Verify that a focused field selector keeps both snapshots and rejects missing stores.
param([Parameter(Mandatory = $true)][string]$Compiler)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$source = Join-Path $PSScriptRoot 'win_trace_site_filter.tg'
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('tigr-win-trace-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    $buildArgs = @('build', $source, '--target', 'windows-x64', '--strict', '--release', '--no-cache', '--backend=ssa')
    $probe = Join-Path $scratch 'trace.exe'
    $buildLog = @(& $Compiler @buildArgs --trace-ownership-site 'main@Holder.value' -o $probe 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "Valid field selector failed: $buildLog" }
    $lines = @(& $probe 2>&1 | ForEach-Object { $_.ToString() })
    if ($LASTEXITCODE -ne 0 -or $lines -cnotcontains 'selected') { throw "Trace fixture failed: $lines" }
    $old = @($lines | Where-Object { $_ -cmatch '^trace: ev=5 ' })
    $new = @($lines | Where-Object { $_ -cmatch '^trace: ev=6 ' })
    $summary = @($lines | Where-Object { $_ -cmatch '^trace: dropped=0 capacity=[0-9]+ collisions=0 ' })
    if ($old.Count -ne 1 -or $new.Count -ne 1 -or $summary.Count -ne 1) {
        throw "Expected one old and one new snapshot without trace loss: $lines"
    }
    $missing = Join-Path $scratch 'missing.exe'
    $rejected = @(& $Compiler @buildArgs --trace-ownership-site 'main@Holder.absent' -o $missing 2>&1)
    if ($LASTEXITCODE -eq 0 -or (Test-Path -LiteralPath $missing) -or
        ($rejected -join "`n") -cnotmatch 'no SSA swap_attr for ownership trace field Holder\.absent in main') {
        throw "Missing field selector was not rejected: $rejected"
    }
    Write-Output 'SUMMARY cases=2 pass=2 fail=0'
} finally {
    foreach ($name in 'trace.exe', 'missing.exe') {
        $file = Join-Path $scratch $name
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    Remove-Item -LiteralPath $scratch
}
