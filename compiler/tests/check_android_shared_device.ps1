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

function Invoke-Adb([string[]] $Arguments, [int] $ExpectedExit = 0) {
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $Adb -s $Serial @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorAction
    }
    if ($exitCode -ne $ExpectedExit) {
        throw "adb returned $exitCode (expected $ExpectedExit) for $($Arguments -join ' ')`n$output"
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
if ($text -notmatch "ANDROID-SHARED-DLOPEN OK sum_six=21 adjust=42" -or
    $text -notmatch "ANDROID-I32-CHECKED-ADD OK") {
    throw "shared-library smoke test failed:`n$text"
}
Write-Output $text
foreach ($mode in @("i32-overflow-positive", "i32-overflow-negative")) {
    $overflow = Invoke-Adb @("shell", "$RemoteDirectory/$loaderName", "$RemoteDirectory/$libraryName", $mode) 70
    $diagnostic = ($overflow -join "`n").Trim()
    if ($diagnostic -cne "trap: integer overflow in '+'") {
        throw "$mode produced an unexpected diagnostic`n$diagnostic"
    }
    Write-Output "$mode OK (exit 70)"
}
