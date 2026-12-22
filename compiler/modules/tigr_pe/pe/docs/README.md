# tigr_pe documentation

- [Building images](building-images.md): the two-phase builder, imports, data, relocations, options.
- [Inspecting images](inspecting-images.md): verifying and listing the contents of an image.
- [Demos and file output](demos-and-files.md): the demo executables and writing bytes to disk.
- [API reference](api.md): every public name, by import.
- [Troubleshooting](troubleshooting.md): writer error messages and common mistakes.
- [Development](development.md): source layout and running the tests.

Install instructions and a quick start are in the [root README](../../README.md).

An image is a `list[int]` of bytes (0 to 255). The library depends on `tigr_bytesutil`.

## Platforms

Building and inspecting images is tested on Windows x64 and Linux x64. The images target AMD64 PE32+: console/GUI images run on Windows x64; EFI application images require compatible firmware and caller-supplied entry code. Firmware boot is not tested. Other targets have not been verified.

## Scope

The writer makes console, GUI or EFI application images with these sections: `.text`, `.rdata`, `.data` or `.bss`, and `.reloc`. It imports functions by name. It does not assemble or compile code: you pass the instruction bytes. It does not write DLLs, export tables, resources, debug information or imports by ordinal.
