# A `try` whose unwind paths leave clause names unbound: run it on Windows
# under the diagnostic allocator and build it for both Android ARM targets.
param(
    [Parameter(Mandatory=$true)][string]$Compiler,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$source = Join-Path $PSScriptRoot 'exception_unwind_names.tg'
$exe = Join-Path $OutputDirectory 'windows.exe'
& $Compiler build $source --release --no-cache --mem-debug -o $exe *> "$exe.build.log"
if ($LASTEXITCODE -ne 0) { throw "Build failed: windows-x64 (see $exe.build.log)" }
$stdout = & $exe
if ($LASTEXITCODE -ne 0 -or "$($stdout | Select-Object -Last 1)" -cne '1') { throw "Run failed: windows-x64 status=$LASTEXITCODE" }
Write-Output 'PASS windows-x64 run'
foreach ($target in 'android-arm64', 'android-armv7') {
    $stem = Join-Path $OutputDirectory $target
    & $Compiler build $source --target $target --release --no-cache -o $stem *> "$stem.build.log"
    if ($LASTEXITCODE -ne 0) { throw "Build failed: $target (see $stem.build.log)" }
    Write-Output "PASS $target build"
}
exit 0