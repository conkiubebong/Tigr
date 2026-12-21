# Demos and file output

## Demo executables

Each function in `pe_demos` returns the bytes of a complete executable. If the writer reports an error, the function prints it and returns an empty list.

| Function | What the executable does | Exit code |
|---|---|---|
| `pe_demo_exit42` | console program calling `ExitProcess` | 42 |
| `pe_demo_gui_fixed` | GUI subsystem, fixed base, no DOS stub | 7 |
| `pe_demo_hello` | prints a line with `GetStdHandle` and `WriteFile` | 0 |
| `pe_demo_multi_dll` | imports from three DLLs | screen width plus 5 |
| `pe_demo_data` | reads and writes `.data` and zero-filled memory | 130 |
| `pe_demo_reloc` | prints a string through a relocated pointer | 0 if ASLR moved the image, 1 if not, 3 if the pointer is wrong |
| `pe_demo_no_import` | no imports, returns from the entry point | 9 |

`pe_demo_exit_code(exit_code, subsystem, dynamic_base, dos_stub)` builds the `ExitProcess` program with your own values.

## Writing files

`pe_write_binary(path, bytes)` writes the file, reads it back and returns `True` only when the content matches. It also writes `path + ".hex"`, the same bytes as hex text. The target directory must already exist; otherwise the program stops with a `cannot open file` trap.

```tigr
from pe_writer import PE_SUBSYSTEM_CONSOLE
from pe_demos import pe_demo_exit_code
from pe_fileio import pe_write_binary, pe_file_equals

def main() -> None:
    image = pe_demo_exit_code(5, PE_SUBSYSTEM_CONSOLE, True, True)
    print(pe_write_binary("exit5.exe", image))    # True
    print(pe_file_equals("exit5.exe", image))     # True

main()
```

On Windows x64, `exit5.exe` then exits with code 5.
