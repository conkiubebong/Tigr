param(
    [Parameter(Mandatory = $true)] [string] $Adb,
    [Parameter(Mandatory = $true)] [string] $Serial,
    [Parameter(Mandatory = $true)] [string] $Loader,
    [Parameter(Mandatory = $true)] [string] $Library,
    [string] $RemoteDirectory = "/data/local/tmp/tigr-shared"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $Adb)) { throw "adb not found: $Adb" }
if (-not (Test-Path -LiteralPath $Loader)) { throw "loader not found: $Loader" }
if (-not (Test-Path -LiteralPath $Library)) { throw "library not found: $Library" }

function Invoke-Adb([string[]] $Arguments) {
    $output = & $Adb -s $Serial @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "adb failed ($LASTEXITCODE): $($Arguments -join ' ')`n$output"
    }
    return @($output)
}

$loaderName = Split-Path -Leaf $Loader
$libraryName = Split-Path -Leaf $Library
Invoke-Adb @("shell", "mkdir", "-p", $RemoteDirectory) | Out-Null
Invoke-Adb @("push", $Loader, "$RemoteDirectory/$loaderName") | Out-Null
Invoke-Adb @("push", $Library, "$RemoteDirectory/$libraryName") | Out-Null
Invoke-Adb @("shell", "chmod", "755", "$RemoteDirectory/$loaderName") | Out-Null
$result = Invoke-Adb @("shell", "$RemoteDirectory/$loaderName", "$RemoteDirectory/$libraryName")
$text = ($result -join "`n").Trim()
if ($text -notmatch "ANDROID-SHARED-DLOPEN OK sum_six=21 adjust=42") {
    throw "shared-library smoke test failed:`n$text"
}
Write-Output $text
