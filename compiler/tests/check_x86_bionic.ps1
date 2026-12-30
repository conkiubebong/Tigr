# Run the Android x86 (Bionic) images of the unfinished i686 backend without an
# Android system: in WSL the interpreter path is swapped for glibc's i386 loader
# (both names are 18 bytes) and small libc.so/libdl.so shims forward to glibc.
# This exercises the ELF, the cdecl calls and the shared library; it is not a
# substitute for a run on Android. WSL needs 32-bit glibc, as and ld.
#
#   powershell -ExecutionPolicy Bypass -File compiler\tests\check_x86_bionic.ps1 -Daomai <daomai.exe> -Work <empty dir>
param(
    [string]$Daomai = "daomai",
    [Parameter(Mandatory = $true)][string]$Work
)
$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$tests = $PSScriptRoot
New-Item -ItemType Directory -Force $Work | Out-Null
$Work = (Resolve-Path $Work).Path

$folders = "compiler", "compiler/native", "compiler/pipeline", "compiler/interp", "compiler/runtime",
    "compiler/modules/tigr_pe", "compiler/modules/tigr_bytesutil", "compiler/modules/tigr_sha256"
$paths = @()
foreach ($folder in $folders) { $paths += "--path"; $paths += (Join-Path $root $folder) }
$driver = Join-Path $Work "x86_driver.exe"
& $Daomai build (Join-Path $tests "x86_driver.tg") @paths -o $driver
if ($LASTEXITCODE -ne 0) { throw "cannot build x86_driver" }

$latin = [Text.Encoding]::GetEncoding(28591)
function Build-Image([string]$source, [string]$name, [string[]]$options) {
    $image = Join-Path $Work $name
    & $driver "--path=$(Join-Path $root 'compiler')" @options (Join-Path $tests $source) $image android
    if ($LASTEXITCODE -ne 0) { throw "cannot build $source" }
    $text = $latin.GetString([IO.File]::ReadAllBytes($image)).Replace("/system/bin/linker", "/lib/ld-linux.so.2")
    [IO.File]::WriteAllBytes($image, $latin.GetBytes($text))
}
Build-Image "android_armv7_shared_callback\lib.tg" "libcallback.so" @("--library")
Build-Image "android_indirect_probe.tg" "indirect" @()
Build-Image "x86_shared_loader.tg" "loader" @()
Build-Image "armv7_android_ffi_probe.tg" "ffi" @()

$shim = @'
.text
.globl __errno
.type __errno,@function
__errno:
    pushl %ebx
    call 1f
1:  popl %ebx
    addl $_GLOBAL_OFFSET_TABLE_+[.-1b], %ebx
    call __errno_location@PLT
    popl %ebx
    ret
'@
$script = @'
cd "$1"
as --32 shim.s -o shim.o
ld -m elf_i386 -shared -soname libc.so shim.o /lib32/libc.so.6 -o libc.so
ld -m elf_i386 -shared -soname libdl.so /lib32/libc.so.6 -o libdl.so
export LD_LIBRARY_PATH=. LD_BIND_NOW=1
timeout 20 ./indirect ./libcallback.so >indirect.out 2>&1
[ $? = 70 ] && echo PASS indirect-status || echo FAIL indirect-status
cmp -s indirect.out indirect.expected && echo PASS indirect-output || { echo FAIL indirect-output; cat indirect.out; }
timeout 20 ./loader ./libcallback.so >loader.out 2>&1
[ $? = 0 ] && cmp -s loader.out loader.expected && echo PASS shared-library || { echo FAIL shared-library; cat loader.out; }
timeout 20 ./ffi >ffi.out 2>&1
[ $? = 0 ] && cmp -s ffi.out ffi.expected && echo PASS ffi || { echo FAIL ffi; cat ffi.out; }
'@
function Write-Unix([string]$name, [string]$text) {
    [IO.File]::WriteAllText((Join-Path $Work $name), ($text.Replace("`r`n", "`n").TrimEnd("`n") + "`n"))
}
Write-Unix "shim.s" $shim
Write-Unix "run.sh" $script
Write-Unix "indirect.expected" ([IO.File]::ReadAllText((Join-Path $tests "android_indirect_probe.expected.txt")))
$pass = "-2147483648`n-12`n-12`n0`n8`n2147483647`n-17`n0`n"
Write-Unix "loader.expected" ($pass + $pass + "loaded twice")
Write-Unix "ffi.expected" "4294967338`n-1"
$unix = "/mnt/" + $Work.Substring(0, 1).ToLower() + $Work.Substring(2).Replace("\", "/")
$results = @(wsl -e bash "$unix/run.sh" "$unix")
$results
if ($LASTEXITCODE -ne 0 -or @($results | Where-Object { $_ -like "PASS *" }).Count -ne 4 -or
    @($results | Where-Object { $_ -like "FAIL *" }).Count -ne 0) { exit 1 }
