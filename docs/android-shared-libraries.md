# Android shared libraries

DaoMai builds Android executables and ELF shared libraries for these targets.

| `--target` | Android ABI | ELF | C calling convention |
| --- | --- | --- | --- |
| `android-arm64` | `arm64-v8a` | ELF64, `EM_AARCH64` | AAPCS64 |
| `android-armv7` | `armeabi-v7a` | ELF32, `EM_ARM` | AAPCS32 softfp |
| `android-x86_64` | `x86_64` | ELF64, `EM_X86_64` | SysV AMD64 |

Use the exact `--target` value from the first column. Android has no target
aliases. The ABI labels are used for packaging and device checks. DaoMai
release archives for Android cover ARM64 and ARMv7. `android-x86_64` is an
output target only. See [native targets](../specs/native-targets.md).

## Build

Pass a source file to build an executable. For a `.so`, select a library from
a project manifest with `--lib`. Use `--lib=NAME` to select a named library.
`--locked` checks the project's lockfile. Use library selection and `--locked`
in project mode.

```sh
daomai build app.tg --target android-arm64 --release -o app
daomai build --manifest-path compiler/tests/android_shared_lib_probe/tigr.toml \
  --locked --lib --target=android-armv7 --release -o libtigr_probe.so
```

Declare exported functions with `@callback("C")`. Use `u32` for ARMv7
`uintptr_t` arguments so addresses with bit 31 set stay positive when widened.
Use fixed-width types at the C boundary, such as `u8` and `uint8_t` for a
0/1 value. The [ARMv7 callback fixture](../compiler/tests/android_armv7_shared_callback)
and [ARM64 callback fixture](../compiler/tests/android_arm64_shared_callback)
exercise `qsort` round trips, export address identity, and stack arguments.

## Verify the library

From the repository root, set `$daomai` to the exact compiler used for the
build. Record its version and hash, the source revision, and the library hashes.

```powershell
$daomai = '.\work\daomai.exe'
git rev-parse HEAD
& $daomai --version
Get-FileHash -Algorithm SHA256 -Path $daomai
.\compiler\tests\check_android_shared_libraries.ps1 -Daomai $daomai -Root . -OutputDirectory .\work\android-libs -Release
Get-FileHash -Algorithm SHA256 -Path .\work\android-libs\*.so
```

Both the verifier and packager accept `-Release` to build with `--strict --release`.

The matrix checks ELF class, machine, `ET_DYN`, dynamic tables, lifecycle hooks
and the expected exports. For ARM64 and x86_64 shared libraries it also checks
16 KiB `PT_LOAD` alignment, offset and virtual-address congruence, and separate
file and virtual pages for the executable and writable segments.
See [Android's ELF page-size guidance](https://developer.android.com/guide/practices/page-sizes).

For packaged libraries, use the
[shared-library packager](../compiler/tests/package_android_shared_libraries.ps1).
Verify `sha256sum -c SHA256SUMS` from the extracted root before running the loader
against the exact extracted `.so`.

For a device check, build [the NDK loader](../compiler/tests/android_shared_load_probe.c)
for the device ABI with `-ldl`. Set `$adb`, `$serial`, `$loader` and `$library`
to the ADB executable, device serial, loader and exact library.

```powershell
.\compiler\tests\check_android_shared_device.ps1 -Adb $adb -Serial $serial -Loader $loader -Library $library
```

The loader checks `dlopen`, `dlsym`, signed i8/i16 endpoints, checked i32 addition,
and u32 arguments in registers and on the stack. The device script checks exit 70
and the diagnostic for both signed i32 overflow directions. Run the loader's
`i8-overflow` and `i16-overflow` modes separately to check their exit status.

With the stock loader, `--check-overflow` also verifies exit 70 and the expected diagnostic for signed i8, i16 and both directions of i32 overflow. Omit this option for a custom loader that only implements the positive smoke test.

On Linux or WSL, use a Bionic root with the matching linker and libraries. Set
the ABI argument to `arm64-v8a`, `armeabi-v7a`, or `x86_64`. ARMv7 requires
`unshare` with user and PID namespaces enabled.

```sh
bash compiler/tests/check_android_shared_qemu.sh --check-overflow arm64-v8a "$bionic_root" "$loader" "$library"
```

### ARM video transforms

Build the Tigr probe and an external C caller with the Android NDK. From the
repository root, for ARM64 on a Linux build host with the NDK tools on PATH:

```sh
fixture=compiler/tests/android_video_transforms
daomai build --manifest-path "$fixture/tigr.toml" --lib --frozen --target=android-arm64 --strict --release -o libvideo_transforms.so
aarch64-linux-android24-clang "$fixture/probe.c" -O2 -ldl -o video-probe
```

For ARMv7 use `--target=android-armv7` and `armv7a-linux-androideabi24-clang`.
Copy both outputs to a directory on a matching device, make the caller executable
and run `./video-probe ./libvideo_transforms.so`. It prints
`ANDROID-VIDEO-TRANSFORMS OK` after checking signed DC coefficients, inverse
clipping, independent row strides, untouched padding and quantization.
For Bionic under QEMU pass that marker as the fifth argument to
`check_android_shared_qemu.sh`.

| Recorded `.so` smoke coverage | ARM64 | ARMv7 | x86_64 |
| --- | --- | --- | --- |
| Booted Android | Physical device, API 36 | Physical device, API 36 | Android emulator, API 35 |
| QEMU user mode | Bionic loader | Bionic loader | Bionic loader |

Record the ABI, Android API or Bionic image, page size, and exact artifact
hashes for each run. Read the device page size with
`adb -s SERIAL shell getconf PAGE_SIZE` or from the loader with
`sysconf(_SC_PAGESIZE)`. ELF structure checks verify 16 KiB layout.
Runtime coverage applies to the page size and Android API observed during
the loader run.

For the packaged DaoMai CLI, run the
[Android release gate](../compiler/packaging/android_release_gate.sh) separately
for both ARM targets. Pass the archive directory, version, full source commit
and expected device API along with the serial and target. Use the version
without a leading `v`.

```sh
bash compiler/packaging/android_release_gate.sh "$serial" "$dist" "$version" android-arm64 "$source_commit" "$api"
```
