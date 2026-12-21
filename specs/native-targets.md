# Native targets

`daomai run entry.tg` executes source on the host. Use `daomai build entry.tg`
with `--target TARGET` or `--target=TARGET` to select an output target.
DaoMai uses the configured `build.target` or the host target when the flag is
omitted.

```sh
daomai target list
daomai build entry.tg --target android-armv7 -o app
```

| Target | Architecture or ABI | Format | DaoMai host |
| --- | --- | --- | --- |
| `windows-x64` | x86-64 | PE32+ | Yes |
| `linux-x64` | x86-64 | ELF64 | Yes |
| `macos-x64` | Intel x86-64 | Mach-O 64-bit | Yes |
| `macos-arm64` | Apple Silicon ARM64 | Mach-O 64-bit | Yes |
| `android-arm64` | AArch64, `arm64-v8a` | ELF64 | Yes |
| `android-armv7` | ARMv7, `armeabi-v7a` | ELF32 | Yes |
| `android-x86_64` | x86-64, `x86_64` | ELF64 | Cross-build only |
| `uefi-x64` | x86-64 UEFI | PE32+ EFI | Cross-build only |
| `wasm32` | WebAssembly 32-bit | `.wasm` | Cross-build only |

The legacy `windows`, `linux`, and `web` aliases still resolve. Android uses
the exact `android-*` names listed above. ABI labels such as `arm64-v8a` and
`armeabi-v7a`, and names such as `arm`, `armv7`, and bare `android`, are rejected.
[Android shared libraries](../docs/android-shared-libraries.md) covers
manifest builds, ABI checks, and runtime verification.

For browsers and Node.js, use `daomai build entry.tg --target wasm32 -o app.wasm`.
The compiler reports unsupported browser operations during the build. See the
[Wasm host interface](../compiler/wasm/README_WASM.md).

## UEFI x64 development target

`daomai build --target uefi-x64 --release entry.tg -o BOOTX64.EFI` creates an
import-free PE32+ EFI application for x86-64 firmware. The alias
`x86_64-unknown-uefi` selects the same target. The loader is UEFI firmware.

The entry is `def efi_main(image: int, system_table: int) -> int`. The two
arguments carry the firmware image handle and system-table address. The return
value carries the EFI status. This target provides scalar integer code,
branches, loops, internal calls, raw scalar memory operations and indirect
`@extern("C", indirect=True)` calls with the x64 UEFI calling convention.
It rejects OS imports, managed heap operations, and executable module-level
statements. Arithmetic and raw null-address traps issue an invalid instruction.
The executing firmware supplies the stack.

Boot a fallback application from `EFI/BOOT/BOOTX64.EFI` on a FAT volume.
The [firmware probe](../compiler/tests/uefi_x64_probe.tg) verifies arithmetic
and calls the UEFI shutdown service. Use
`python3 compiler/tests/check_uefi_x64.py BOOTX64.EFI` with QEMU and OVMF to
verify the resulting EFI image.

The [release downloads](https://github.com/conkiubebong/Tigr/releases) identify the platforms on which each DaoMai distribution runs.
