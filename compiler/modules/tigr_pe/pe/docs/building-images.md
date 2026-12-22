# Building images

## EFI applications

Pass `PE_SUBSYSTEM_EFI_APPLICATION` (10) to `pe_new` to emit an AMD64
PE32+/COFF EFI application. The constant is exported by both `pe` and
`pe_writer`. The builder and verifier retain the compiler vendor's EFI
behavior, including optional DOS stubs, fixed-base output and DIR64
relocations. All other subsystem values except GUI (2) and console (3)
remain rejected.

Supply firmware-compatible x64 entry code yourself. Do not use Windows
DLL-import demos as firmware programs. Structural and byte-parity tests
cover EFI output; booting on firmware is outside the verified scope.

The builder is available from the main `pe` import (see the [API reference](api.md#pe)). `pe_writer` exports the same names and some lower-level ones.

## Two phases

Machine code needs addresses that the writer chooses, so you lay out first and emit afterwards:

1. Create a `PeImage` with `pe_new`, then declare DLL imports and data.
2. Call `pe_layout` with an upper bound of the code size. This fixes every RVA.
3. Assemble your code using those RVAs, then call `pe_emit`.
4. Check `pe.error`. It is `""` on success.

This program builds an executable that calls `ExitProcess(3)`:

```tigr
from pe import PE_SUBSYSTEM_CONSOLE, pe_new, pe_add_import, pe_layout
from pe import pe_text_rva, pe_iat_rva, pe_code_hex, pe_code_rel32, pe_emit, pe_verify
from pe_fileio import pe_write_binary

def main() -> None:
    pe = pe_new(PE_SUBSYSTEM_CONSOLE)
    exit_process = pe_add_import(pe, "KERNEL32.dll", "ExitProcess")
    pe_layout(pe, 32)

    text = pe_text_rva(pe)
    code: list[int] = []
    pe_code_hex(code, "48 83 ec 28")       # sub  rsp, 0x28
    pe_code_hex(code, "b9 03 00 00 00")    # mov  ecx, 3
    pe_code_hex(code, "ff 15")             # call qword ptr [rip+disp32]
    pe_code_rel32(code, text, pe_iat_rva(pe, exit_process), 0)
    pe_code_hex(code, "cc")                # int3, never reached

    image = pe_emit(pe, code, 0)           # 0 = entry point offset in code
    if pe.error != "":
        print(pe.error)
        return
    print(len(pe_verify(image)))           # 0 problems
    print(pe_write_binary("exit3.exe", image))

main()
```

## Writing the code bytes

- `pe_code_hex(code, "48 83 ec 28")` appends bytes written as lowercase hex. Spaces are ignored.
- `pe_code_rel32(code, text_rva, target_rva, trailing)` appends the 32-bit displacement of a RIP-relative operand. Call it with `code` holding the instruction up to the displacement. `trailing` is the number of immediate bytes that follow the displacement in the same instruction, usually 0.
- `pe_iat_rva(pe, index)` is the import address table slot of an import, the operand of `call qword ptr [rip+disp32]`.

## Imports

`pe_add_import(pe, dll, name)` returns an index. DLLs keep first-use order and functions keep declaration order inside their DLL. Adding the same pair twice returns the first index. Names must be 1 to 255 printable ASCII characters without spaces.

## Data

| Function | Section | Address after layout |
|---|---|---|
| `pe_add_rdata(pe, bytes, alignment)` | read-only `.rdata` | `pe_rdata_rva(pe, offset)` |
| `pe_add_rdata_ascii(pe, text)` | `.rdata`, no terminator added | `pe_rdata_rva(pe, offset)` |
| `pe_add_data(pe, bytes, alignment)` | initialised read/write `.data` | `pe_data_rva(pe, offset)` |
| `pe_add_bss(pe, size, alignment)` | zero-filled, takes no file space | `pe_bss_rva(pe, offset)` |

Each add function returns the offset to pass to the matching RVA function. All of them must be called before `pe_layout`.

If there is zero-filled space but no initialised data, the writer names the section `.bss`; otherwise the zero-filled bytes follow the data inside `.data`.

## Absolute addresses and relocations

To store a 64-bit address in `.data`, reserve 8 bytes, lay out, write `pe_va(pe, rva)` into them with `pe_patch_data_u64`, and register the slot with `pe_add_reloc64` so the loader can adjust it:

```tigr
from pe import PE_SUBSYSTEM_CONSOLE, pe_new, pe_add_rdata_ascii, pe_add_data
from pe import pe_layout, pe_rdata_rva, pe_data_rva, pe_va
from pe import pe_patch_data_u64, pe_add_reloc64, pe_code_hex, pe_emit
from pe_inspect import pe_count_relocs

def main() -> None:
    pe = pe_new(PE_SUBSYSTEM_CONSOLE)
    message = pe_add_rdata_ascii(pe, "hello")
    zeros: list[int] = [0, 0, 0, 0, 0, 0, 0, 0]
    slot = pe_add_data(pe, zeros, 8)
    pe_layout(pe, 16)

    pe_patch_data_u64(pe, slot, pe_va(pe, pe_rdata_rva(pe, message)))
    pe_add_reloc64(pe, pe_data_rva(pe, slot))

    code: list[int] = []
    pe_code_hex(code, "31 c0 c3")          # xor eax, eax; ret
    image = pe_emit(pe, code, 0)
    if pe.error != "":
        print(pe.error)
        return
    print(pe_count_relocs(image))          # 1

main()
```

A relocation slot must be inside `.rdata` or `.data`. With `dynamic_base` off, `pe_add_reloc64` does nothing.

## Options

Set these fields on the `PeImage` after `pe_new` and before `pe_layout`:

| Field | Default | Meaning |
|---|---|---|
| `subsystem` | argument of `pe_new` | `PE_SUBSYSTEM_CONSOLE` (3) or `PE_SUBSYSTEM_GUI` (2) |
| `image_base` | `0x140000000` | preferred load address, a multiple of 64 KiB |
| `dynamic_base` | `True` | allow ASLR and write `.reloc`; `False` gives a fixed-base image |
| `dos_stub` | `True` | include the "cannot be run in DOS mode" stub |
| `stack_reserve` | `0x200000` | stack reserve size |
| `stack_commit` | `0x1000` | stack commit size |
| `heap_reserve` | `0x100000` | heap reserve size |
| `heap_commit` | `0x1000` | heap commit size |

The timestamp in the file header is always 0, and the PE checksum is filled in by `pe_emit`.

More complete programs, including console output through `WriteFile`, are in `pe/samples/pe_demos.tg`; see [Demos and file output](demos-and-files.md).
