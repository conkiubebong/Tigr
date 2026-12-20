param(
    [Parameter(Mandatory = $true)][string]$Daomai,
    [Parameter(Mandatory = $true)][string]$Root,
    [Parameter(Mandatory = $true)][string]$OutputDirectory
)

$ErrorActionPreference = "Stop"
$manifest = Join-Path $Root "compiler\tests\android_shared_lib_probe\tigr.toml"
$checker64 = Join-Path $Root "compiler\tests\check_android_shared_elf.ps1"
$checker32 = Join-Path $Root "compiler\tests\check_android_shared_elf32.ps1"
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

function Build-Probe([string]$target) {
    $output = Join-Path $OutputDirectory ($target + ".so")
    & $Daomai build --manifest-path $manifest --locked --lib --target $target -o $output --quiet
    if($LASTEXITCODE -ne 0) { throw "shared probe build failed for $target" }
    return $output
}

$arm64 = Build-Probe "android-arm64"
& $checker64 -Path $arm64 -ExpectedExport @("sum_six", "adjust", "adjust16", "check_u32_slots")
$armv7 = Build-Probe "android-armv7"
& $checker32 -Path $armv7 -ExpectedExport @("sum_six", "adjust", "adjust16", "check_u32_slots")
$x86 = Build-Probe "android-x86_64"
& $checker64 -Path $x86 -ExpectedMachine 62 -ExpectedMachineName "EM_X86_64" -ExpectedExport @("sum_six", "adjust", "adjust16", "check_u32_slots")
Write-Output "ANDROID-SHARED-MATRIX OK arm64,armv7,x86_64"
