# Cross-build the Android FFI probes for arm64 and armv7 and, when a device is
# named, run them there. Every probe `android_<name>_probe.tg` listed below prints
# the lines of `android_<name>_probe.expected.txt`. The script writes only one new
# folder under /data/local/tmp and removes it.
#
#   powershell -File check_android_ffi_device.ps1 -Daomai <daomai.exe> -OutputDirectory <dir>
#       [-Serial <adb serial>] [-Adb <adb.exe>]

param(
    [Parameter(Mandatory = $true)][string]$Daomai,
    [Parameter(Mandatory = $true)][string]$OutputDirectory,
    [string]$Serial = "",
    [string]$Adb = "adb"
)

$ErrorActionPreference = "Stop"
$probes = @("str_nul", "c_types", "math_time")
$failed = 0
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

# ARMv7 has a 32-bit C data model: an ambiguous `int` must not build.
$reject = Join-Path $PSScriptRoot "android_armv7_int_extern_reject.tg"
$previous = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$message = (& $Daomai build $reject --target android-armv7 --no-cache -o (Join-Path $OutputDirectory "reject") 2>&1) -join "`n"
$code = $LASTEXITCODE
$ErrorActionPreference = $previous
if ($code -ne 0 -and $message -match "C ``long long``") { Write-Output "PASS int_extern_reject android-armv7" }
else { Write-Output "FAIL int_extern_reject android-armv7:`n$message"; $failed++ }
$remote = "/data/local/tmp/tigr-ffi-" + [guid]::NewGuid().ToString("N").Substring(0, 12)
if ($Serial -ne "") {
    & $Adb -s $Serial shell "mkdir $remote"
    if ($LASTEXITCODE -ne 0) { throw "cannot create $remote" }
}
try {
    foreach ($probe in $probes) {
        $source = Join-Path $PSScriptRoot "android_${probe}_probe.tg"
        $expected = (Get-Content (Join-Path $PSScriptRoot "android_${probe}_probe.expected.txt")) -join "`n"
        foreach ($target in "android-arm64", "android-armv7") {
            $image = Join-Path $OutputDirectory "$probe-$target"
            & $Daomai build $source --target $target --release --no-cache -o $image --quiet
            if ($LASTEXITCODE -ne 0) { Write-Output "FAIL $probe $target build"; $failed++; continue }
            if ($Serial -eq "") { Write-Output "BUILT $probe $target (not run: no -Serial)"; continue }
            & $Adb -s $Serial push $image "$remote/$probe-$target" | Out-Null
            $actual = (& $Adb -s $Serial shell "cd $remote && chmod 755 $probe-$target && ./$probe-$target") -join "`n"
            if ($actual -eq $expected) { Write-Output "PASS $probe $target" }
            else { Write-Output "FAIL $probe ${target}:`n$actual"; $failed++ }
        }
    }
} finally {
    if ($Serial -ne "") { & $Adb -s $Serial shell "rm -rf $remote" }
}
if ($failed -ne 0) { exit 1 }