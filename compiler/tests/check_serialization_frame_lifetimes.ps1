# Exercise ownership-sensitive serializer and cross-target frame objects on Windows.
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
foreach ($dir in @('cli', 'compiler', 'compiler/native',
    'compiler/modules/tigr_pe', 'compiler/modules/tigr_bytesutil',
    'compiler/modules/tigr_sha256', 'compiler/modules/tigr_checksums')) {
    $paths += @('--path', (Join-Path $repo $dir))
}
foreach ($fixture in @('json_serialization_lifetime', 'armv7_frame_owner', 'arm64_frame_lifetime')) {
    $stem = Join-Path $OutputDirectory $fixture
    & $Compiler build (Join-Path $PSScriptRoot "$fixture.tg") @paths --strict --release --no-cache --mem-stats --mem-debug -o "$stem.exe" *> "$stem.build.log"
    if ($LASTEXITCODE -ne 0) {
        Get-Content -LiteralPath "$stem.build.log" | Write-Output
        throw "Build failed: $fixture"
    }
    $modes = if ($fixture -eq 'json_serialization_lifetime') { @('encode', 'events') }
        elseif ($fixture -eq 'armv7_frame_owner') { @('ctor', 'populated') }
        else { @('empty', 'populated', 'returned-alias', 'limited') }
    foreach ($mode in $modes) {
        $marker = if ($fixture -eq 'json_serialization_lifetime') { 'JSON serialization lifetime: OK' }
            elseif ($fixture -eq 'armv7_frame_owner') { 'ARMv7 frame owner: OK' }
            else { "ARM64 frame ${mode}: OK" }
        foreach ($count in 1, 10, 50, 100) {
            $arguments = if ($fixture -eq 'json_serialization_lifetime') { @($count, $mode) } else { @($mode, $count) }
            & "$stem.exe" @arguments > "$stem-$mode-$count.out" 2> "$stem-$mode-$count.err"
            $status = $LASTEXITCODE
            $last = Get-Content -LiteralPath "$stem-$mode-$count.out" -Tail 1
            $stderr = [IO.File]::ReadAllText("$stem-$mode-$count.err")
            if ($status -ne 0 -or $last -cne $marker -or
                $stderr -notmatch 'mem: alloc=(\d+) free=(\d+) live=0 ' -or $Matches[1] -ne $Matches[2]) {
                throw "Lifetime failed: $fixture mode=$mode count=$count status=$status"
            }
            Write-Output "PASS $fixture mode=$mode count=$count live=0"
        }
    }
}
exit 0
