param(
    [Parameter(Mandatory = $true)][string]$Daomai,
    [Parameter(Mandatory = $true)][string]$ManifestPath,
    [Parameter(Mandatory = $true)][string]$OutputDirectory
)

$ErrorActionPreference = "Stop"
$targets = @(
    @{ Name = "android-arm64"; Abi = "arm64-v8a" },
    @{ Name = "android-armv7"; Abi = "armeabi-v7a" },
    @{ Name = "android-x86_64"; Abi = "x86_64" }
)
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$artifacts = @()
foreach($entry in $targets) {
    $abiDirectory = Join-Path $OutputDirectory $entry.Abi
    New-Item -ItemType Directory -Force -Path $abiDirectory | Out-Null
    $artifact = Join-Path $abiDirectory "libtigr_probe.so"
    & $Daomai build --manifest-path $ManifestPath --lib --target $entry.Name -o $artifact --quiet
    if($LASTEXITCODE -ne 0) { throw "Android shared-library build failed for $($entry.Name)" }
    $artifacts += $artifact
}

$hashLines = @()
foreach($artifact in $artifacts) {
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $artifact).Hash.ToLowerInvariant()
    $abi = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($artifact))
    $relative = ($abi + "/" + [IO.Path]::GetFileName($artifact)).Replace('\', '/')
    $hashLines += ($hash + "  " + $relative)
}
[IO.File]::WriteAllLines((Join-Path $OutputDirectory "SHA256SUMS"), $hashLines)
Write-Output ("ANDROID-SHARED-PACKAGE OK artifacts=" + $artifacts.Count + " checksums=SHA256SUMS")
