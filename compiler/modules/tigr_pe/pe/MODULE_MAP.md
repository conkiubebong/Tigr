# Module map

Generated from the current .tg source tree for **tigr_pe**.

- Distribution/import identifiers: `pe, pe_demos, pe_fileio, pe_inspect, pe_writer`

## Capabilities

Install with `daomai install tigr_pe`. Imports: `pe`, `pe_demos`, `pe_fileio`, `pe_inspect`, `pe_writer`. Depends on `tigr_bytesutil`. See the [documentation](docs/README.md) and the [quick start](../README.md#quick-start). Paths below are relative to the repository root.

| Task | Public API | Source owner |
| --- | --- | --- |
| Emit PE32+ images with sections, DLL imports and DIR64 relocations | `PeImage`, `pe_add_import`, `pe_layout`, `pe_add_reloc64`, `pe_emit` | `pe/images/pe_writer.tg` |
| Emit and verify AMD64 EFI application PE32+/COFF images | `PE_SUBSYSTEM_EFI_APPLICATION`, `pe_new`, `pe_emit`, `pe_verify` | `pe/images/pe_writer.tg`, `pe/images/pe_inspect.tg` |
| Inspect image headers, sections, import tables and relocations | `pe_verify`, `pe_headers_ok`, `pe_list_sections`, `pe_list_imports`, `pe_count_relocs` | `pe/images/pe_inspect.tg` |
| Generate demo executable images and write their bytes to disk | `pe_demo_exit42`, `pe_demo_hello`, `pe_write_binary` | `pe/samples/pe_demos.tg`, `pe/storage/pe_fileio.tg` |

Build and inspect images on Windows x64 and Linux x64. The emitted images target Windows x64 PE32+ and use caller-supplied machine code.

EFI subsystem support comes from Tigr compiler `compiler/modules/tigr_pe` at
`32481eb5e164461ff0fa6c092b148e6ef3b51c03`, MIT OR Apache-2.0; see
`LICENSE-UPSTREAM`. The port adds no separate COFF object-file API.
Existing root compatibility exports are preserved; subsystem 10 is also
exported through `pe` and `pe_writer`. EFI boot has not been verified.

## Source ownership

`PeImageNames` in `pe/images/pe_writer.tg` owns import-name lists and error
text for `PeImage`. It is a layout base; consumers continue to construct
`PeImage` or call `pe_new` through the existing entry points. The focused
owner regression is `tests/test_pe_lifetime.tg` (excluded from the source ZIP).

- `pe/samples/pe_demos.tg`
- `pe/storage/pe_fileio.tg`
- `pe/images/pe_inspect.tg`
- `pe/images/pe_writer.tg`

- `pe/__init__.tg`
- `pe_writer.tg`
- `pe_inspect.tg`
- `pe_fileio.tg`
- `pe_demos.tg`

## Public API

- `pe/samples/pe_demos.tg` — `pe_demo_data()`
- `pe/samples/pe_demos.tg` — `pe_demo_exit_code(exit_code: int, subsystem: int, dynamic_base: bool, dos_stub: bool)`
- `pe/samples/pe_demos.tg` — `pe_demo_exit42()`
- `pe/samples/pe_demos.tg` — `pe_demo_finish(pe: PeImage, code: list[int], name: str)`
- `pe/samples/pe_demos.tg` — `pe_demo_gui_fixed()`
- `pe/samples/pe_demos.tg` — `pe_demo_hello()`
- `pe/samples/pe_demos.tg` — `pe_demo_multi_dll()`
- `pe/samples/pe_demos.tg` — `pe_demo_no_import()`
- `pe/samples/pe_demos.tg` — `pe_demo_reloc()`
- `pe/storage/pe_fileio.tg` — `pe_file_equals(path: str, content: list[int])`
- `pe/storage/pe_fileio.tg` — `pe_hex_text(content: list[int])`
- `pe/storage/pe_fileio.tg` — `pe_write_binary(path: str, content: list[int])`
- `pe/images/pe_inspect.tg` — `pe_count_relocs(image: list[int])`
- `pe/images/pe_inspect.tg` — `pe_dir_rva(image: list[int], index: int)`
- `pe/images/pe_inspect.tg` — `pe_dir_size(image: list[int], index: int)`
- `pe/images/pe_inspect.tg` — `pe_entry_rva(image: list[int])`
- `pe/images/pe_inspect.tg` — `pe_headers_ok(image: list[int])`
- `pe/images/pe_inspect.tg` — `pe_hex(v: int)`
- `pe/images/pe_inspect.tg` — `pe_list_imports(image: list[int])`
- `pe/images/pe_inspect.tg` — `pe_list_sections(image: list[int])`
- `pe/images/pe_inspect.tg` — `pe_read_name(image: list[int], rva: int)`
- `pe/images/pe_inspect.tg` — `pe_rva_in_image(image: list[int], rva: int, size: int)`
- `pe/images/pe_inspect.tg` — `pe_rva_to_offset(image: list[int], rva: int, size: int)`
- `pe/images/pe_inspect.tg` — `pe_section_count(image: list[int])`
- `pe/images/pe_inspect.tg` — `pe_section_header_offset(image: list[int], index: int)`
- `pe/images/pe_inspect.tg` — `pe_section_name(image: list[int], index: int)`
- `pe/images/pe_inspect.tg` — `pe_u64le_at(image: list[int], i: int)`
- `pe/images/pe_inspect.tg` — `pe_verify_tables(image: list[int], bad: list[str])`
- `pe/images/pe_inspect.tg` — `pe_verify(image: list[int])`
- `pe/images/pe_writer.tg` — `pe_add_bss(pe: PeImage, size: int, alignment: int)`
- `pe/images/pe_writer.tg` — `pe_add_data(pe: PeImage, content: list[int], alignment: int)`
- `pe/images/pe_writer.tg` — `pe_add_import(pe: PeImage, dll: str, name: str)`
- `pe/images/pe_writer.tg` — `pe_add_rdata_ascii(pe: PeImage, text: str)`
- `pe/images/pe_writer.tg` — `pe_add_rdata(pe: PeImage, content: list[int], alignment: int)`
- `pe/images/pe_writer.tg` — `pe_add_reloc64(pe: PeImage, slot_rva: int)`
- `pe/images/pe_writer.tg` — `pe_align(value: int, alignment: int)`
- `pe/images/pe_writer.tg` — `pe_append_ascii(out: list[int], s: str)`
- `pe/images/pe_writer.tg` — `pe_append_i32le(v: int, out: list[int])`
- `pe/images/pe_writer.tg` — `pe_append_section_header(out: list[int], name: str, vsize: int, rva: int, raw_size: int, raw_ptr: int, flags: int)`
- `pe/images/pe_writer.tg` — `pe_append_u16le(v: int, out: list[int])`
- `pe/images/pe_writer.tg` — `pe_append_u64le(v: int, out: list[int])`
- `pe/images/pe_writer.tg` — `pe_append_zeros(out: list[int], count: int)`
- `pe/images/pe_writer.tg` — `pe_bss_rva(pe: PeImage, offset: int)`
- `pe/images/pe_writer.tg` — `pe_checksum(image: list[int])`
- `pe/images/pe_writer.tg` — `pe_code_hex(code: list[int], hex_text: str)`
- `pe/images/pe_writer.tg` — `pe_code_rel32(code: list[int], text_rva: int, target_rva: int, trailing: int)`
- `pe/images/pe_writer.tg` — `pe_data_rva(pe: PeImage, offset: int)`
- `pe/images/pe_writer.tg` — `pe_emit(pe: PeImage, code: list[int], entry_offset: int)`
- `pe/images/pe_writer.tg` — `pe_encode_relocs(sorted_rvas: list[int])`
- `pe/images/pe_writer.tg` — `pe_fail(pe: PeImage, message: str)`
- `pe/images/pe_writer.tg` — `pe_iat_rva(pe: PeImage, import_index: int)`
- `pe/images/pe_writer.tg` — `pe_is_plain_name(s: str)`
- `pe/images/pe_writer.tg` — `pe_layout(pe: PeImage, code_capacity: int)`
- `pe/images/pe_writer.tg` — `pe_new(subsystem: int)`
- `pe/images/pe_writer.tg` — `pe_pad_to(out: list[int], length: int)`
- `pe/images/pe_writer.tg` — `pe_patch_data_u64(pe: PeImage, offset: int, value: int)`
- `pe/images/pe_writer.tg` — `pe_rdata_rva(pe: PeImage, offset: int)`
- `pe/images/pe_writer.tg` — `pe_text_rva(pe: PeImage)`
- `pe/images/pe_writer.tg` — `pe_va(pe: PeImage, rva: int)`

## Package entry points

- `pe` → `pe/__init__.tg`
- `pe_writer` → `pe_writer.tg`
- `pe_inspect` → `pe_inspect.tg`
- `pe_fileio` → `pe_fileio.tg`
- `pe_demos` → `pe_demos.tg`

## Dependencies

- `pe/samples/pe_demos.tg` → `byteints`
- `pe/samples/pe_demos.tg` → `pe_writer`
- `pe/storage/pe_fileio.tg` → `fs`
- `pe/storage/pe_fileio.tg` → `hexcodec`
- `pe/images/pe_inspect.tg` → `byteints`
- `pe/images/pe_inspect.tg` → `pe_writer`
- `pe/images/pe_writer.tg` → `byteints`
- `pe/images/pe_writer.tg` → `hexcodec`
- `pe_writer.tg` → `byteints`
- `pe_writer.tg` → `hexcodec`
- `pe_writer.tg` → `pe.images.pe_writer`
- `pe_inspect.tg` → `byteints`
- `pe_inspect.tg` → `pe_writer`
- `pe_inspect.tg` → `pe.images.pe_inspect`
- `pe_fileio.tg` → `hexcodec`
- `pe_fileio.tg` → `pe.storage.pe_fileio`
- `pe_demos.tg` → `pe_writer`
- `pe_demos.tg` → `byteints`
- `pe_demos.tg` → `pe.samples.pe_demos`
- `pe/__init__.tg` → `pe.images.pe_writer`
- `pe/__init__.tg` → `pe.images.pe_inspect`
