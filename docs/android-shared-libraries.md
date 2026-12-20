# Android shared libraries

The native compiler can emit Tigr libraries as Android ELF shared objects with
`--lib`:

```text
daomai build --manifest-path project/tigr.toml --lib --target android-arm64 -o libproject.so
daomai build --manifest-path project/tigr.toml --lib --target android-armv7 -o libproject.so
daomai build --manifest-path project/tigr.toml --lib --target android-x86_64 -o libproject.so
```

The supported ABI metadata is:

| Target | Android ABI | ELF | Calling convention | Loader |
| --- | --- | --- | --- | --- |
| `android-arm64` | `arm64-v8a` | ELF64 `EM_AARCH64` | AAPCS64 | `/system/bin/linker64` |
| `android-armv7` | `armeabi-v7a` | ELF32 `EM_ARM` | AAPCS32 soft-float | `/system/bin/linker` |
| `android-x86_64` | `x86_64` | ELF64 `EM_X86_64` | SysV AMD64 | `/system/bin/linker64` |

Functions exposed to native Android code must be declared with
`@callback("C")`. The ARMv7 emitter adapts C 32-bit scalar arguments to the
compiler's internal 64-bit integer-pair convention. The output contains Bionic
`DT_NEEDED`, dynamic symbol/relocation tables, `DT_INIT`/`DT_FINI`, and the
section metadata required by the Android linker.

The repository's structural checks are:

```text
powershell -File compiler/tests/check_android_shared_libraries.ps1 `
  -Daomai work/daomai.exe -Root . -OutputDirectory work/android-libs
powershell -File compiler/tests/package_android_shared_libraries.ps1 `
  -Daomai work/daomai.exe `
  -ManifestPath compiler/tests/android_shared_lib_probe/tigr.toml `
  -OutputDirectory work/android-package `
  -ArchivePath work/tigr-android-shared-libraries.zip
powershell -File compiler/tests/check_android_shared_elf.ps1 ...
powershell -File compiler/tests/check_android_shared_elf32.ps1 ...
```

The optional archive preserves the ABI directories and `SHA256SUMS`; its own
digest is written to the adjacent `.sha256` file for release attachment.

For a device smoke test, build the NDK loader
`compiler/tests/android_shared_load_probe.c` for the device ABI, push it and
the `.so` with `adb`, then invoke the loader. The probe resolves `sum_six`,
`adjust`, and `adjust16` with `dlsym` and checks signed i8 and i16 endpoints.
Pass `i8-overflow` or `i16-overflow` after the library path to test the
corresponding range trap, which exits with status 70. The repository has
completed this runtime smoke test for `arm64-v8a` and `armeabi-v7a` on a physical Android device, and for
`x86_64` on an Android API 35 x86_64 emulator. The repeatable device step is
`compiler/tests/check_android_shared_device.ps1`, which pushes the NDK loader
and library and checks the `dlopen`/`dlsym` result.

On Linux or WSL, the same NDK probe can run against Bionic using
`compiler/tests/check_android_shared_qemu.sh`. Stage a scratch root with the
matching Bionic linker and libraries. For a built AOSP `com.android.runtime`
APEX, copy `bin/linker` and `bin/linker64` into `system/bin` and copy
`lib/bionic/*.so` and `lib64/bionic/*.so` into `system/lib` and
`system/lib64`, respectively. Use runtime files from the same build.

```bash
bash compiler/tests/check_android_shared_qemu.sh arm64-v8a "$root" "$loader64" "$library64"
bash compiler/tests/check_android_shared_qemu.sh armeabi-v7a "$root" "$loader32" "$library32"
bash compiler/tests/check_android_shared_qemu.sh x86_64 "$root_x86_64" "$loader_x86_64" "$library_x86_64"
```

ARMv7 requires `unshare` with user and PID namespaces enabled. The fresh PID
namespace keeps process IDs within the range supported by 32-bit Bionic
mutexes. Each invocation has a 15-second timeout. A pass covers the Bionic
loader and exported calls under QEMU user mode. Use the device smoke test to
verify the runtime on a booted Android system.

Android `x86` (32-bit) is not registered: this compiler has no x86 32-bit
machine-code backend, so it must not be advertised as supported until one is
implemented and device-tested.
