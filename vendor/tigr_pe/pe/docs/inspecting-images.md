# Inspecting images

`pe_inspect` reads the bytes of a finished image. It does not use `PeImage`.

```tigr
from pe_demos import pe_demo_hello
from pe_inspect import pe_verify, pe_list_sections, pe_list_imports
from pe_inspect import pe_count_relocs, pe_entry_rva, pe_hex

def main() -> None:
    image = pe_demo_hello()
    problems: list[str] = pe_verify(image)
    for p in problems:
        print(p)
    sections: list[str] = pe_list_sections(image)
    for s in sections:
        print(s)
    imports: list[str] = pe_list_imports(image)
    for i in imports:
        print(i)                            # KERNEL32.dll!ExitProcess ...
    print(pe_count_relocs(image))           # 0
    print(pe_hex(pe_entry_rva(image)))      # 0x1000

main()
```

## Verification

`pe_verify` returns one message per rule the image breaks; an empty list means all checks passed. It covers the headers, section table, entry point, checksum, import tables and base relocations.

The rules describe images like the ones `pe_writer` produces. For example, it reports a DLL, a section that is both writable and executable, or a wrong or missing checksum. An executable from another toolchain may run fine and still be reported. A passing check does not prove the program's code is correct.

## Listing

- `pe_list_sections` gives one line per section: name, RVA, virtual size, file offset, raw size and flags.
- `pe_list_imports` gives `DLL!Function` strings in table order. It stops silently at a malformed table; use `pe_verify` to find out why.
- `pe_count_relocs` counts DIR64 entries and returns -1 when the table is malformed.

## Lower-level readers

`pe_headers_ok`, `pe_list_sections`, `pe_list_imports`, `pe_count_relocs` and `pe_verify` check the headers themselves before reading further. The other readers, such as `pe_section_name` or `pe_dir_rva`, do not check bounds: call `pe_headers_ok` first and only use them when it returns `True`.
