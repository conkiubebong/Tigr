# API reference

Each heading is a public import name.

## `pe`

`from pe import ...` gives what you need to build and check an image. Each name is the same as in `pe_writer` or `pe_inspect`, described below.

- Builder: `PeImage`, `pe_new`, `PE_SUBSYSTEM_CONSOLE`, `PE_SUBSYSTEM_GUI`, `PE_SUBSYSTEM_EFI_APPLICATION`
- Inputs: `pe_add_import`, `pe_add_rdata`, `pe_add_rdata_ascii`, `pe_add_data`, `pe_add_bss`
- Layout and addresses: `pe_layout`, `pe_text_rva`, `pe_iat_rva`, `pe_rdata_rva`, `pe_data_rva`, `pe_bss_rva`, `pe_va`
- Relocations and patching: `pe_add_reloc64`, `pe_patch_data_u64`
- Code bytes and output: `pe_code_hex`, `pe_code_rel32`, `pe_emit`
- Checking: `pe_verify`

The other inspection functions, the demos and file output are in `pe_inspect`, `pe_demos` and `pe_fileio`.

## `pe_writer`

`pe_writer.PeImage` stores image options, sections, imports, relocations and the builder's error state. Create it with `pe_new`, select `PE_SUBSYSTEM_CONSOLE`, `PE_SUBSYSTEM_GUI` or `PE_SUBSYSTEM_EFI_APPLICATION`, add imports and data, call `pe_layout`, then pass the instruction bytes and entry offset to `pe_emit`. See [Building images](building-images.md).

It also exports the constants `PE_SUBSYSTEM_GUI`, `PE_SUBSYSTEM_EFI_APPLICATION`, `PE_SUBSYSTEM_CONSOLE`, `PE_SECTION_ALIGNMENT`, `PE_FILE_ALIGNMENT`, `PE_DEFAULT_IMAGE_BASE`, `PE_OPTIONAL_HEADER_SIZE`, `PE_MAX_IMAGE_SIZE`, `PE_SCN_TEXT`, `PE_SCN_RDATA`, `PE_SCN_DATA`, `PE_SCN_BSS`, `PE_SCN_RELOC`, `PE_DLL_HIGH_ENTROPY_VA`, `PE_DLL_DYNAMIC_BASE` and `PE_DLL_NX_COMPAT`.

- `pe_align(value: int, alignment: int) -> int` — Round a value up to an alignment.
- `pe_append_u16le(v: int, out: list[int]) -> None` — Append a 16-bit little-endian value.
- `pe_append_u64le(v: int, out: list[int]) -> None` — Append a 64-bit little-endian value.
- `pe_append_zeros(out: list[int], count: int) -> None` — Append the requested number of zero bytes.
- `pe_pad_to(out: list[int], length: int) -> None` — Pad the buffer with zeros to a minimum length.
- `pe_append_ascii(out: list[int], s: str) -> None` — Append ASCII bytes.
- `pe_is_plain_name(s: str) -> bool` — Check whether a name is compatible with the writer.
- `pe_fail(pe: PeImage, message: str) -> None` — Record a writer error.
- `pe_code_hex(code: list[int], hex_text: str) -> None` — Append instruction bytes from hexadecimal text.
- `pe_append_i32le(v: int, out: list[int]) -> None` — Append a signed 32-bit little-endian value.
- `pe_code_rel32(code: list[int], text_rva: int, target_rva: int, trailing: int) -> None` — Append a relative 32-bit displacement.
- `pe_new(subsystem: int) -> PeImage` — Create a PE32+ image builder.
- `pe_add_import(pe: PeImage, dll: str, name: str) -> int` — Register a DLL and symbol for the import table.
- `pe_add_rdata(pe: PeImage, content: list[int], alignment: int) -> int` — Add aligned read-only bytes.
- `pe_add_rdata_ascii(pe: PeImage, text: str) -> int` — Add the characters of a string to read-only data, without a terminator.
- `pe_add_data(pe: PeImage, content: list[int], alignment: int) -> int` — Add aligned initialized writable bytes.
- `pe_add_bss(pe: PeImage, size: int, alignment: int) -> int` — Reserve aligned zero-initialized writable storage.
- `pe_layout(pe: PeImage, code_capacity: int) -> None` — Assign sections and reserve code capacity.
- `pe_text_rva(pe: PeImage) -> int` — Get the code section RVA.
- `pe_iat_rva(pe: PeImage, import_index: int) -> int` — Resolve an import index to its IAT slot RVA.
- `pe_rdata_rva(pe: PeImage, offset: int) -> int` — Resolve a read-only data offset to an RVA.
- `pe_data_rva(pe: PeImage, offset: int) -> int` — Resolve an initialized data offset to an RVA.
- `pe_bss_rva(pe: PeImage, offset: int) -> int` — Resolve a zero-filled data offset to an RVA.
- `pe_va(pe: PeImage, rva: int) -> int` — Convert an RVA to a preferred virtual address.
- `pe_add_reloc64(pe: PeImage, slot_rva: int) -> None` — Register a slot for a DIR64 relocation.
- `pe_patch_data_u64(pe: PeImage, offset: int, value: int) -> None` — Write a 64-bit value to initialized data.
- `pe_encode_relocs(sorted_rvas: list[int]) -> list[int]` — Encode sorted relocation RVAs into PE blocks.
- `pe_checksum(image: list[int]) -> int` — Compute the PE checksum.
- `pe_append_section_header(out: list[int], name: str, vsize: int, rva: int, raw_size: int, raw_ptr: int, flags: int) -> None` — Append a section table record.
- `pe_emit(pe: PeImage, code: list[int], entry_offset: int) -> list[int]` — Serialize the image with the supplied code and entry offset.

## `pe_inspect`

See [Inspecting images](inspecting-images.md).

- `pe_hex(v: int) -> str` — Format a number in hexadecimal.
- `pe_u64le_at(image: list[int], i: int) -> int` — Read a little-endian 64-bit value at a file offset.
- `pe_headers_ok(image: list[int]) -> bool` — Check PE header structure.
- `pe_section_count(image: list[int]) -> int` — Read the number of sections.
- `pe_section_header_offset(image: list[int], index: int) -> int` — Find the file offset of a section header.
- `pe_section_name(image: list[int], index: int) -> str` — Read the name of a section.
- `pe_rva_to_offset(image: list[int], rva: int, size: int) -> int` — Translate an RVA range to a file offset.
- `pe_rva_in_image(image: list[int], rva: int, size: int) -> bool` — Check whether an RVA range lies within the image.
- `pe_read_name(image: list[int], rva: int) -> str` — Read a name at an RVA.
- `pe_dir_rva(image: list[int], index: int) -> int` — Read the RVA of a data directory.
- `pe_dir_size(image: list[int], index: int) -> int` — Read the size of a data directory.
- `pe_entry_rva(image: list[int]) -> int` — Read the entry point RVA.
- `pe_list_sections(image: list[int]) -> list[str]` — List one line per section: name, addresses, sizes and flags.
- `pe_list_imports(image: list[int]) -> list[str]` — List imported DLLs and symbols.
- `pe_count_relocs(image: list[int]) -> int` — Count base relocations.
- `pe_verify(image: list[int]) -> list[str]` — Return diagnostics for an image.
- `pe_verify_tables(image: list[int], bad: list[str]) -> None` — Append table validation errors to the caller’s list.

## `pe_demos`

See [Demos and file output](demos-and-files.md). It also exports the strings `PE_DEMO_HELLO_TEXT` and `PE_DEMO_RELOC_TEXT`.

- `pe_demo_finish(pe: PeImage, code: list[int], name: str) -> list[int]` — Finish a demo image using the supplied code.
- `pe_demo_exit_code(exit_code: int, subsystem: int, dynamic_base: bool, dos_stub: bool) -> list[int]` — Build a demo that exits with the given code and image options.
- `pe_demo_exit42() -> list[int]` — Build a console image that exits with code 42.
- `pe_demo_gui_fixed() -> list[int]` — Build a fixed-base GUI-subsystem image.
- `pe_demo_hello() -> list[int]` — Build a console image that prints a message.
- `pe_demo_multi_dll() -> list[int]` — Build an image importing functions from three DLLs.
- `pe_demo_data() -> list[int]` — Build an image with initialized and zero-filled data.
- `pe_demo_reloc() -> list[int]` — Build an image with a 64-bit base relocation.
- `pe_demo_no_import() -> list[int]` — Build an image with no imported DLLs.

## `pe_fileio`

See [Writing files](demos-and-files.md#writing-files).

- `pe_hex_text(content: list[int]) -> str` — Encode image bytes as hexadecimal text.
- `pe_file_equals(path: str, content: list[int]) -> bool` — Compare a file against the supplied bytes.
- `pe_write_binary(path: str, content: list[int]) -> bool` — Write image bytes to disk.
