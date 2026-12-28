# Cross-build the Android FFI and runtime probes for arm64 and armv7 and, when a device is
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

# The DT_NEEDED names of a little-endian ELF32 or ELF64 image.
function Get-Needed([string]$path) {
    $b = [IO.File]::ReadAllBytes($path)
    $wide = $b[4] -eq 2
    function Read-Word([int]$at) { if ($wide) { [BitConverter]::ToInt64($b, $at) } else { [BitConverter]::ToUInt32($b, $at) } }
    if ($wide) { $phoff = [BitConverter]::ToInt64($b, 32); $size = 56; $count = [BitConverter]::ToUInt16($b, 56) }
    else { $phoff = [BitConverter]::ToUInt32($b, 28); $size = 32; $count = [BitConverter]::ToUInt16($b, 44) }
    $loads = @(); $dynamic = $null
    for ($i = 0; $i -lt $count; $i++) {
        $p = [int]($phoff + $i * $size)
        $type = [BitConverter]::ToUInt32($b, $p)
        if ($wide) { $offset = Read-Word ($p + 8); $address = Read-Word ($p + 16); $length = Read-Word ($p + 32) }
        else { $offset = Read-Word ($p + 4); $address = Read-Word ($p + 8); $length = Read-Word ($p + 16) }
        if ($type -eq 1) { $loads += , @($offset, $address, $length) }
        if ($type -eq 2) { $dynamic = @($offset, $address, $length) }
    }
    function Get-Offset($address) {
        foreach ($l in $loads) { if ($address -ge $l[1] -and $address -lt $l[1] + $l[2]) { return $address - $l[1] + $l[0] } }
        throw "unmapped address $address"
    }
    # A shared library keeps its dynamic table in a segment the file maps.
    $at = [int](Get-Offset $dynamic[1]); $step = if ($wide) { 8 } else { 4 }
    $names = @(); $strings = 0
    while ($true) {
        $tag = Read-Word $at; $value = Read-Word ($at + $step); $at += 2 * $step
        if ($tag -eq 0) { break }
        if ($tag -eq 1) { $names += $value }
        if ($tag -eq 5) { $strings = [int](Get-Offset $value) }
    }
    foreach ($n in $names) {
        $start = [int]($strings + $n); $end = $start
        while ($b[$end] -ne 0) { $end++ }
        [Text.Encoding]::ASCII.GetString($b, $start, $end - $start)
    }
}
$probes = @("str_nul", "c_types", "math_time", "system_libs", "dict_refs", "str_repeat")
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

# A library Android does not ship must not build for either ABI.
$unknown = Join-Path $PSScriptRoot "android_unknown_library_reject.tg"
foreach ($target in "android-arm64", "android-armv7") {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $message = (& $Daomai build $unknown --target $target --no-cache -o (Join-Path $OutputDirectory "reject") 2>&1) -join "`n"
    $code = $LASTEXITCODE
    $ErrorActionPreference = $previous
    if ($code -ne 0 -and $message -match "system library") { Write-Output "PASS unknown_library_reject $target" }
    else { Write-Output "FAIL unknown_library_reject ${target}:`n$message"; $failed++ }
}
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
            if ($probe -eq "system_libs") {
                $names = [string[]]@(Get-Needed $image); [Array]::Sort($names, [StringComparer]::Ordinal); $needed = $names -join ","
                if ($needed -cne "libEGL.so,libandroid.so,libc.so,liblog.so,libm.so,libmediandk.so") {
                    Write-Output "FAIL DT_NEEDED ${target}: $needed"; $failed++
                }
            }
            if ($Serial -eq "") { Write-Output "BUILT $probe $target (not run: no -Serial)"; continue }
            & $Adb -s $Serial push $image "$remote/$probe-$target" | Out-Null
            $actual = (& $Adb -s $Serial shell "cd $remote && chmod 755 $probe-$target && ./$probe-$target") -join "`n"
            if ($actual -eq $expected) { Write-Output "PASS $probe $target" }
            else { Write-Output "FAIL $probe ${target}:`n$actual"; $failed++ }
        }
    }
    # Indirect calls, and the C entry thunk of a library export they call.
    $expected = (Get-Content (Join-Path $PSScriptRoot "android_indirect_probe.expected.txt")) -join "`n"
    foreach ($target in "android-arm64", "android-armv7") {
        $abi = $target.Substring(8)
        $image = Join-Path $OutputDirectory "indirect-$target"
        $library = Join-Path $OutputDirectory "libindirect-$target.so"
        $manifest = Join-Path $PSScriptRoot "android_${abi}_shared_callback\tigr.toml"
        & $Daomai build --manifest-path $manifest --lib --target $target --release --no-cache -o $library --quiet
        if ($LASTEXITCODE -ne 0) { Write-Output "FAIL indirect $target library build"; $failed++; continue }
        & $Daomai build (Join-Path $PSScriptRoot "android_indirect_probe.tg") --target $target --release --no-cache -o $image --quiet
        if ($LASTEXITCODE -ne 0) { Write-Output "FAIL indirect $target build"; $failed++; continue }
        if ($Serial -eq "") { Write-Output "BUILT indirect $target (not run: no -Serial)"; continue }
        & $Adb -s $Serial push $image "$remote/indirect-$target" | Out-Null
        & $Adb -s $Serial push $library "$remote/libindirect-$target.so" | Out-Null
        $actual = (& $Adb -s $Serial shell "cd $remote && chmod 755 indirect-$target && ./indirect-$target ./libindirect-$target.so 2>&1") -join "`n"
        if ($actual -ceq $expected) { Write-Output "PASS indirect $target" }
        else { Write-Output "FAIL indirect ${target}:`n$actual"; $failed++ }
    }
    # Fields past slot 64 are released: the program keeps 20000 objects' worth of
    # strings (over 600 MB) resident when one is not.
    foreach ($target in "android-arm64", "android-armv7") {
        $image = Join-Path $OutputDirectory "wide_fields-$target"
        & $Daomai build (Join-Path $PSScriptRoot "wasm_test_wide_fields.tg") --target $target --release --no-cache -o $image --quiet
        if ($LASTEXITCODE -ne 0) { Write-Output "FAIL wide_fields $target build"; $failed++; continue }
        if ($Serial -eq "") { Write-Output "BUILT wide_fields $target (not run: no -Serial)"; continue }
        & $Adb -s $Serial push $image "$remote/wide_fields-$target" | Out-Null
        $actual = (& $Adb -s $Serial shell "cd $remote && chmod 755 wide_fields-$target && /system/bin/time -v ./wide_fields-$target 2>&1") -join "`n"
        if ($actual -match "(?m)^395560$" -and $actual -match "Max RSS \(KiB\): (\d+)" -and [long]$Matches[1] -lt 65536) { Write-Output "PASS wide_fields $target" }
        else { Write-Output "FAIL wide_fields ${target}:`n$actual"; $failed++ }
    }
} finally {
    if ($Serial -ne "") { & $Adb -s $Serial shell "rm -rf $remote" }
}
if ($failed -ne 0) { exit 1 }