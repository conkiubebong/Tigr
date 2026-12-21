# Check temporary list cleanup and preserve the borrowed-parameter rejection.
param(
    [Parameter(Mandatory=$true)][string]$Compiler,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$paths = @()
foreach ($dir in @('cli', 'compiler', 'compiler/pipeline', 'compiler/native',
    'compiler/interp', 'compiler/wasm', 'vendor/tigr_pe', 'vendor/tigr_bytesutil',
    'vendor/tigr_sha256', 'vendor/tigr_checksums')) {
    $paths += @('--path', (Join-Path $repo $dir))
}

foreach ($name in @('borrowed_temp_arguments', 'borrowed_temp_arguments_shared')) {
    $stem = Join-Path $OutputDirectory $name
    $build = @('build', (Join-Path $PSScriptRoot "$name.tg"), '--release',
        '--no-cache', '--mem-stats', '--mem-debug', '--own-notes', '--own-diff',
        '--emit-mir', "$stem.mir", '--emit-drops', "$stem.drops", '-o', "$stem.exe") + $paths
    # Explicit aliases use the classifier's counted protocol. The copying
    # fixture must also pass strict ownership without relying on sharing.
    if ($name -eq 'borrowed_temp_arguments') { $build += @('--strict') }
    & $Compiler @build *> "$stem.build.log"
    if ($LASTEXITCODE -ne 0) { throw "Build failed: $name (see $stem.build.log)" }
    foreach ($count in 1, 10, 50, 100) {
        $stdout = & "$stem.exe" $count 2> "$stem-$count.err"
        $status = $LASTEXITCODE
        $stderr = [IO.File]::ReadAllText("$stem-$count.err")
        $stdout | Set-Content -LiteralPath "$stem-$count.out"
        $marker = if ($name -eq 'borrowed_temp_arguments') {
            'Borrowed temporary arguments: OK'
        } else { 'Shared temporary arguments: OK' }
        if ($status -ne 0 -or "$stdout" -cne $marker) {
            throw "Runtime failed: $name count=$count status=$status"
        }
        if ($stderr -notmatch 'mem: alloc=(\d+) free=(\d+) live=0 ' -or
            $Matches[1] -ne $Matches[2]) {
            throw "Unbalanced memory: $name count=$count $stderr"
        }
        Write-Output "PASS $name count=$count live=0"
    }
}

# __init__ may consume its own list argument, but a wrapper cannot move its
# borrowed parameter into that constructor. Keep the existing exact rejection.
$negative = Join-Path $PSScriptRoot 'own_test_ctor_param_borrowed_arg.tg'
$negativeLog = Join-Path $OutputDirectory 'borrowed-store-rejected.log'
& $Compiler build $negative --strict --release --no-cache -o (Join-Path $OutputDirectory 'rejected.exe') @paths *> $negativeLog
$status = $LASTEXITCODE
$diagnostics = [IO.File]::ReadAllText($negativeLog)
if ($status -ne 1 -or $diagnostics -notmatch ':9: E0403:') {
    throw "Expected E0403 at line 9 (see $negativeLog)"
}
Write-Output 'PASS borrowed store rejected E0403@9'
Write-Output 'SUMMARY runtime=8/8 diagnostic=1/1'
exit 0
