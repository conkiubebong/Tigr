# Troubleshooting

The writer records the first error in `pe.error` and drops later ones. Once it is set, `pe_emit` returns an empty list. Always check `pe.error == ""`.

| `pe.error` | Cause |
|---|---|
| `pe_add_import after pe_layout` (also `pe_add_rdata`, `pe_add_rdata_ascii`, `pe_add_data`, `pe_add_bss`) | declare imports and data before `pe_layout` |
| `an import DLL or function name is empty or not printable ASCII` | the name is empty, longer than 255, or has spaces or non-ASCII characters |
| `pe_layout called twice` | build a new `PeImage` for a new layout |
| `the code capacity must be at least 1 byte` | pass a positive capacity |
| `the subsystem must be GUI (2), console (3), or EFI application (10)` | wrong value given to `pe_new` |
| `the image base is not a 64 KiB multiple in the user address range` | change `image_base` |
| `a commit size exceeds its reserve size` | check the stack and heap fields |
| `the image is larger than 1 GiB` | reduce the code capacity or data |
| `pe_iat_rva: not laid out yet, or no such import` | call after `pe_layout` with an index from `pe_add_import` |
| `pe_rdata_rva`, `pe_data_rva` or `pe_bss_rva: not laid out yet, or offset out of range` | call after `pe_layout` with an offset from the matching add function |
| `pe_patch_data_u64: offset out of range` | the 8 bytes are not inside the added data |
| `pe_emit before pe_layout` | call `pe_layout` first |
| `the code is empty or larger than the capacity given to pe_layout` | raise the capacity (it is rounded up to a 4 KiB page) |
| `the entry offset is outside the code` | the entry offset is an index into `code` |
| `a base relocation slot is outside .rdata/.data` | relocate only slots in data sections |

A message that starts with `internal:` indicates a bug in the writer.

## The executable does not behave

`pe_verify` checks the file structure, not your machine code. Check the Windows x64 calling convention: the stack aligned to 16 bytes at each call, 32 bytes of shadow space, and arguments in RCX, RDX, R8, R9. The comment at the top of `pe/samples/pe_demos.tg` summarises it.
