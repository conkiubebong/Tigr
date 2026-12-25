# Focused Windows source/native parity and allocation gate for same-container churn.
param(
    [Parameter(Mandatory=$true)][string]$Compiler,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$source = Join-Path $PSScriptRoot 'win_mem9_displaced_strings.tg'
$marker = 'displaced strings: OK'
$rows = @()
foreach ($count in 1, 10, 100) {
    $stem = Join-Path $OutputDirectory "source-$count"
    & $Compiler run --interpret --strict $source -- $count all > "$stem.out" 2> "$stem.err"
    if ($LASTEXITCODE -ne 0 -or (Get-Content "$stem.out" -Raw).Trim() -cne $marker) {
        throw "Source semantics failed: count=$count"
    }
}
foreach ($optimization in 'default', 'off') {
    $stem = Join-Path $OutputDirectory $optimization
    $options = @()
    if ($optimization -eq 'off') { $options = @('--config', 'profile.release.optimize=false') }
    & $Compiler build $source --strict --release --no-cache --mem-stats --mem-debug @options -o "$stem.exe" *> "$stem.build.log"
    if ($LASTEXITCODE -ne 0) { throw "Build failed: $optimization" }
    foreach ($mode in 'list', 'string', 'word') {
        foreach ($count in 1, 10, 100) {
            $run = "$stem-$mode-$count"
            & "$stem.exe" $count $mode > "$run.out" 2> "$run.err"
            $status = $LASTEXITCODE
            $memory = [regex]::Match([IO.File]::ReadAllText("$run.err"), 'mem: alloc=(\d+) free=(\d+) live=(\d+) ')
            if ($status -ne 0 -or (Get-Content "$run.out" -Raw).Trim() -cne $marker -or
                -not $memory.Success -or $memory.Groups[3].Value -ne '0' -or
                $memory.Groups[1].Value -ne $memory.Groups[2].Value) {
                throw "Lifetime failed: optimization=$optimization mode=$mode count=$count status=$status"
            }
            $rows += [pscustomobject]@{ Optimization=$optimization; Mode=$mode; Count=$count
                Alloc=$memory.Groups[1].Value; Free=$memory.Groups[2].Value; Live=0; Exit=$status }
            Write-Output "PASS $optimization $mode count=$count live=0"
        }
    }
}
$rows | Export-Csv -NoTypeInformation -LiteralPath (Join-Path $OutputDirectory 'measurements.csv')
Write-Output 'displaced strings gate: 3 source + 18 native PASS'
