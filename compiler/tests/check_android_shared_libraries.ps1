param(
    [Parameter(Mandatory = $true)][string]$Daomai,
    [Parameter(Mandatory = $true)][string]$Root,
    [Parameter(Mandatory = $true)][string]$OutputDirectory,
    [switch]$Release
)

$ErrorActionPreference = "Stop"
$buildFlags = @()
if ($Release) { $buildFlags = @("--strict", "--release") }
$manifest = Join-Path $Root "compiler\tests\android_shared_lib_probe\tigr.toml"
$checker64 = Join-Path $Root "compiler\tests\check_android_shared_elf.ps1"
$checker32 = Join-Path $Root "compiler\tests\check_android_shared_elf32.ps1"
$exports = @("sum_six", "checked_add32", "adjust", "adjust16", "check_u32_slots", "packed_writeback")
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

function Build-Probe([string]$target) {
    $output = Join-Path $OutputDirectory ($target + ".so")
    & $Daomai build --manifest-path $manifest --locked --lib --target $target @buildFlags -o $output --quiet
    if($LASTEXITCODE -ne 0) { throw "shared probe build failed for $target" }
    return $output
}

$arm64 = Build-Probe "android-arm64"
& $checker64 -Path $arm64 -ExpectedExport $exports
$armv7 = Build-Probe "android-armv7"
& $checker32 -Path $armv7 -ExpectedExport $exports
$x86 = Build-Probe "android-x86_64"
& $checker64 -Path $x86 -ExpectedMachine 62 -ExpectedMachineName "EM_X86_64" -ExpectedExport $exports
Write-Output "ANDROID-SHARED-MATRIX OK arm64,armv7,x86_64"
