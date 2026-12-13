# Native targets

`daomai run entry.tg` executes source on the host. `daomai build entry.tg --target TARGET -o OUTPUT` produces a native binary for the named target. If the target is omitted, DaoMai selects the host target. The same entry file can be supplied for different targets. Any target-specific libraries or operations used by the program must be available for the selected target.

`daomai target list` reports the output targets of the installed compiler. The 0.1.0 compiler lists these target identifiers.

| Target | CPU | Binary format |
| --- | --- | --- |
| `windows-x64` | x86-64 | PE32+ |
| `linux-x64` | x86-64 | ELF64 |
| `macos-x64` | Intel x86-64 | Mach-O 64-bit |
| `macos-arm64` | Apple Silicon ARM64 | Mach-O 64-bit |
| `android-arm64` | ARM64 | ELF64 |
| `android-armv7` | ARMv7 | ELF32 |

The development compiler also lists `wasm32` (WebAssembly module, `.wasm`), a target for browsers and Node.js rather than for a native host: `daomai build entry.tg --target wasm32 -o app.wasm`. A program a page cannot run (files, C libraries, sockets) is refused at compile time with a message that names the construct. The host interface and the event model are in [compiler/wasm/README_WASM.md](../compiler/wasm/README_WASM.md).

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
