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

The [release downloads](https://github.com/conkiubebong/Tigr/releases) identify the platforms on which each DaoMai distribution runs.
