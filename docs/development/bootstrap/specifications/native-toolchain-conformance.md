# G3 Conformance Plan (ONO-0106)

Revision 1 — 2026-11-29

This document lists all 206 planned G3 conformance test cases.  Each entry gives the test ID,
category, and expected outcome.  The corresponding Rust test functions live in
`crates/tigr_cli/tests/g3_conformance.rs`.

---

## Categories

| Prefix  | Scope                                     | Count |
| ------- | ----------------------------------------- | ----- |
| STD-IO  | `tigr.io` file I/O, Path, error codes    | 32    |
| STD-OS  | `tigr.os` env vars, process, dir ops     | 20    |
| STD-COL | `tigr.collections` HashMap/Vec/BTreeMap  | 42    |
| FFI     | `@extern("C")` declarations and C calls   | 25    |
| CROSS   | `--target x86_64-unknown-linux-gnu` ELF64 | 15    |
| NAT     | Native differential (eval == native)      | 72    |
| **Total** |                                         | **206** |

---

## STD-IO (32 cases)

| ID           | Description                                                     | Expected outcome         |
| ------------ | --------------------------------------------------------------- | ------------------------ |
| STD-IO-01    | eval open "w" + write_str + read_text roundtrip                 | read == written text     |
| STD-IO-02    | rt open "w" + write_buf + read_text roundtrip                   | read == written text     |
| STD-IO-03    | eval read_text on UTF-8 file                                    | content matches          |
| STD-IO-04    | rt read_text on existing file                                   | content matches          |
| STD-IO-05    | eval write_text overwrites existing file                        | second write visible     |
| STD-IO-06    | rt write_text overwrites existing file                          | second write visible     |
| STD-IO-07    | eval exists returns true for created file                       | true                     |
| STD-IO-08    | eval exists returns false for absent path                       | false                    |
| STD-IO-09    | rt exists returns true for created file                         | true                     |
| STD-IO-10    | rt exists returns false for absent path                         | false                    |
| STD-IO-11    | eval listdir contains all created file names                    | names present            |
| STD-IO-12    | rt listdir contains all created file names                      | names present            |
| STD-IO-13    | eval open missing file returns E1150                            | E1150                    |
| STD-IO-14    | eval read_text on missing file returns E1150                    | E1150                    |
| STD-IO-15    | eval listdir on missing dir returns E1150                       | E1150                    |
| STD-IO-16    | eval listdir on a file (not dir) returns E1153                  | E1153                    |
| STD-IO-17    | eval open "a" (append) does not truncate existing file          | both lines present       |
| STD-IO-18    | rt open "a" mode produces appended content                      | both lines present       |
| STD-IO-19    | eval write_text creates new file when absent                    | file created             |
| STD-IO-20    | rt write_text creates new file when absent                      | file created             |
| STD-IO-21    | eval open "r" mode + read_to_string returns content             | content matches          |
| STD-IO-22    | rt open "r" mode + read_buf returns content                     | content matches          |
| STD-IO-23    | eval exists is false after file removal                         | false                    |
| STD-IO-24    | eval listdir returns at least 3 entries for 3 files             | count >= 3               |
| STD-IO-25    | eval write then append then read yields combined content        | both parts present       |
| STD-IO-26    | eval write_text with empty string creates empty file            | empty content            |
| STD-IO-27    | rt write_text with empty string creates empty file              | empty content            |
| STD-IO-28    | eval read_text on empty file returns empty string               | ""                       |
| STD-IO-29    | eval write_text with unicode content roundtrips correctly       | unicode preserved        |
| STD-IO-30    | rt C-ABI exists returns 0 for absent path                       | 0                        |
| STD-IO-31    | rt C-ABI exists returns 1 for existing path                     | 1                        |
| STD-IO-32    | eval multiple files in same dir; listdir has each name          | each name present        |

---

## STD-OS (20 cases)

| ID           | Description                                                     | Expected outcome         |
| ------------ | --------------------------------------------------------------- | ------------------------ |
| STD-OS-01    | eval getcwd returns non-empty string                            | non-empty                |
| STD-OS-02    | rt getcwd returns non-empty string                              | non-empty                |
| STD-OS-03    | eval getcwd result is an existing directory                     | is_dir() == true         |
| STD-OS-04    | rt getcwd result is an existing directory                       | is_dir() == true         |
| STD-OS-05    | eval env_var("PATH") or ("Path") is Some and non-empty          | Some(non-empty)          |
| STD-OS-06    | rt env_var("PATH") or ("Path") is Some                          | Some                     |
| STD-OS-07    | eval env_var of nonexistent name returns None                   | None                     |
| STD-OS-08    | rt env_var of nonexistent name returns None                     | None                     |
| STD-OS-09    | eval args() returns at least one element                        | len >= 1                 |
| STD-OS-10    | eval getcwd is an absolute path                                 | starts with / or drive   |
| STD-OS-11    | eval env_var("TIGR_G3_CONF_TEST_A") after set returns value    | value matches            |
| STD-OS-12    | eval env_var known variable (TEMP or TMP) is Some               | Some                     |
| STD-OS-13    | rt env_var known variable returns Some                          | Some                     |
| STD-OS-14    | eval env_var twice returns consistent result                    | same value both times    |
| STD-OS-15    | rt env_var twice returns consistent result                      | same value both times    |
| STD-OS-16    | eval getcwd twice returns consistent result                     | same string              |
| STD-OS-17    | rt getcwd twice returns consistent result                       | same string              |
| STD-OS-18    | eval env_var value is UTF-8 string                              | valid UTF-8              |
| STD-OS-19    | eval args() first element is non-empty                          | non-empty                |
| STD-OS-20    | eval env_var("__TIGR_NO_SUCH_VAR_XYZ_99") is None              | None                     |

---

## STD-COL (42 cases)

### HashMap (14 cases)

| ID           | Description                                                     | Expected outcome         |
| ------------ | --------------------------------------------------------------- | ------------------------ |
| STD-COL-01   | eval HashMap empty on creation                                  | is_empty() && len()==0   |
| STD-COL-02   | eval HashMap insert and retrieve                                | get == inserted value    |
| STD-COL-03   | eval HashMap missing key is None                                | None                     |
| STD-COL-04   | eval HashMap contains existing key                              | true                     |
| STD-COL-05   | eval HashMap does not contain absent key                        | false                    |
| STD-COL-06   | eval HashMap delete existing returns true                       | true, len decreases      |
| STD-COL-07   | eval HashMap delete missing returns false                       | false                    |
| STD-COL-08   | eval HashMap overwrite keeps len stable                         | len unchanged, new val   |
| STD-COL-09   | eval HashMap string values                                      | Str value retrieved      |
| STD-COL-10   | eval HashMap bool values                                        | Bool value retrieved     |
| STD-COL-11   | eval HashMap float values                                       | Float value retrieved    |
| STD-COL-12   | eval HashMap None values                                        | None value retrieved     |
| STD-COL-13   | eval HashMap sorted_keys returns all keys sorted               | sorted slice             |
| STD-COL-14   | eval HashMap iter visits all entries                            | all entries visited      |

### Vec (14 cases)

| ID           | Description                                                     | Expected outcome         |
| ------------ | --------------------------------------------------------------- | ------------------------ |
| STD-COL-15   | eval Vec empty on creation                                      | is_empty() && len()==0   |
| STD-COL-16   | eval Vec append increases len                                   | len == appended count    |
| STD-COL-17   | eval Vec get first element                                      | element at index 0       |
| STD-COL-18   | eval Vec get out-of-bounds is None                              | None                     |
| STD-COL-19   | eval Vec pop returns last element                               | last value               |
| STD-COL-20   | eval Vec pop empty returns None                                 | None                     |
| STD-COL-21   | eval Vec set in-bounds updates element                          | new value at index       |
| STD-COL-22   | eval Vec set out-of-bounds returns false                        | false                    |
| STD-COL-23   | eval Vec get_py with positive index                             | same as get              |
| STD-COL-24   | eval Vec get_py with negative index counts from end             | last element             |
| STD-COL-25   | eval Vec iter in declaration order                              | order preserved          |
| STD-COL-26   | eval Vec pop all elements empties vec                           | is_empty() after all pop |
| STD-COL-27   | eval Vec mixed types (Int, Str, Bool, None)                     | each retrieved correctly |
| STD-COL-28   | eval Vec len after multiple appends and pops                    | correct count            |

### BTreeMap (14 cases)

| ID           | Description                                                     | Expected outcome         |
| ------------ | --------------------------------------------------------------- | ------------------------ |
| STD-COL-29   | eval BTreeMap empty on creation                                 | is_empty() && len()==0   |
| STD-COL-30   | eval BTreeMap insert and retrieve                               | get == inserted value    |
| STD-COL-31   | eval BTreeMap missing key is None                               | None                     |
| STD-COL-32   | eval BTreeMap contains existing key                             | true                     |
| STD-COL-33   | eval BTreeMap iter is in ascending lexicographic key order      | sorted order             |
| STD-COL-34   | eval BTreeMap delete existing returns Some(val)                 | Some(value)              |
| STD-COL-35   | eval BTreeMap delete missing returns None                       | None                     |
| STD-COL-36   | eval BTreeMap len counts correctly after inserts                | correct count            |
| STD-COL-37   | eval BTreeMap is_empty after deleting all entries               | true                     |
| STD-COL-38   | eval BTreeMap overwrite existing key returns old value          | old value                |
| STD-COL-39   | eval BTreeMap iter keys in "apple" < "banana" < "cherry" order | alpha sorted             |
| STD-COL-40   | rt HashMap insert, get, remove                                  | correct operations       |
| STD-COL-41   | rt Vec push, pop, len                                           | correct operations       |
| STD-COL-42   | rt BTreeMap insert, get, sorted iter                            | sorted order             |

---

## FFI (25 cases)

| ID       | Description                                                          | Expected outcome |
| -------- | -------------------------------------------------------------------- | ---------------- |
| FFI-01   | check: basic `@extern("C")` def with typed param and return          | exit 0           |
| FFI-02   | check: extern called with matching argument types                    | exit 0           |
| FFI-03   | check: extern with multiple typed params (int, float, bool)          | exit 0           |
| FFI-04   | check: extern with `-> None` void return                             | exit 0           |
| FFI-05   | check: extern with zero params                                       | exit 0           |
| FFI-06   | check: missing param annotation → E0393                              | E0393            |
| FFI-07   | check: missing return annotation → E0393                             | E0393            |
| FFI-08   | check: type mismatch at call site (str arg for int param) → error    | non-zero         |
| FFI-09   | check: too few arguments at call site → error                        | non-zero         |
| FFI-10   | check: too many arguments at call site → error                       | non-zero         |
| FFI-11   | check: extern with `i32` param type annotation                       | exit 0           |
| FFI-12   | check: extern with `float` param type annotation                     | exit 0           |
| FFI-13   | check: extern with `bool` param type annotation                      | exit 0           |
| FFI-14   | check: extern assigned to variable (return value used)               | exit 0           |
| FFI-15   | check: extern called inside a function body                          | exit 0           |
| FFI-16   | check: extern called with a variable argument                        | exit 0           |
| FFI-17   | check: extern return value used in arithmetic expression             | exit 0           |
| FFI-18   | check: multiple extern defs in same module                           | exit 0           |
| FFI-19   | check: extern called in conditional branch                           | exit 0           |
| FFI-20   | check: extern with float return type                                 | exit 0           |
| FFI-21   | check: extern with bool return type                                  | exit 0           |
| FFI-22   | check: extern with i32 return type                                   | exit 0           |
| FFI-23   | check: extern with 5 typed params                                    | exit 0           |
| FFI-24   | check: extern called twice at module level                           | exit 0           |
| FFI-25   | Windows: build uncalled extern with --linker own → exit 0            | exit 0 (win)     |

---

## CROSS (15 cases)

All cases compile with `--target x86_64-unknown-linux-gnu` and read the output file header.

| ID        | Description                                                     | Expected outcome                |
| --------- | --------------------------------------------------------------- | ------------------------------- |
| CROSS-01  | hello world program produces an output file                     | file exists                     |
| CROSS-02  | output starts with ELF magic \x7fELF                            | bytes [0..4] == b"\x7fELF"      |
| CROSS-03  | ELFCLASS64 (class byte == 2)                                    | byte[4] == 2                    |
| CROSS-04  | ELFDATA2LSB (data byte == 1)                                    | byte[5] == 1                    |
| CROSS-05  | ET_EXEC (e_type == 2)                                           | u16 at offset 16 == 2           |
| CROSS-06  | EM_X86_64 (e_machine == 0x3E)                                   | u16 at offset 18 == 0x3E        |
| CROSS-07  | print-string program produces valid ELF64                       | all header checks pass          |
| CROSS-08  | print-int program produces valid ELF64                          | all header checks pass          |
| CROSS-09  | arithmetic program produces valid ELF64                         | all header checks pass          |
| CROSS-10  | variable assignment program produces valid ELF64                | all header checks pass          |
| CROSS-11  | conditional program produces valid ELF64                        | all header checks pass          |
| CROSS-12  | while loop program produces valid ELF64                         | all header checks pass          |
| CROSS-13  | function definition program produces valid ELF64                | all header checks pass          |
| CROSS-14  | recursive function program produces valid ELF64                 | all header checks pass          |
| CROSS-15  | multi-print program produces valid ELF64                        | all header checks pass          |

---

## NAT (72 cases)

All cases run `tigr dev eval` and assert exact stdout / exit 0.
On Windows a parallel `tigr run` is compared byte-for-byte with eval.

| ID      | Program description                             | Expected stdout      |
| ------- | ----------------------------------------------- | -------------------- |
| NAT-01  | print("hello")                                  | "hello\n"            |
| NAT-02  | print(1 + 1)                                    | "2\n"                |
| NAT-03  | print(10 - 3)                                   | "7\n"                |
| NAT-04  | print(3 * 4)                                    | "12\n"               |
| NAT-05  | print(10 // 3)                                  | "3\n"                |
| NAT-06  | print(10 % 3)                                   | "1\n"                |
| NAT-07  | print(True)                                     | "True\n"             |
| NAT-08  | print(False)                                    | "False\n"            |
| NAT-09  | print(not True)                                 | "False\n"            |
| NAT-10  | print(not False)                                | "True\n"             |
| NAT-11  | x = 5; print(x)                                 | "5\n"                |
| NAT-12  | x = "world"; print(x)                           | "world\n"            |
| NAT-13  | if True: print("yes") else: print("no")         | "yes\n"              |
| NAT-14  | if False: print("yes") else: print("no")        | "no\n"               |
| NAT-15  | for i in range(3): print(i)                     | "0\n1\n2\n"          |
| NAT-16  | n = 1; while n < 4: print(n); n = n + 1         | "1\n2\n3\n"          |
| NAT-17  | def f(): return 42; print(f())                  | "42\n"               |
| NAT-18  | def add(a,b): return a+b; print(add(3,4))       | "7\n"                |
| NAT-19  | print(1 < 2)                                    | "True\n"             |
| NAT-20  | print(2 < 1)                                    | "False\n"            |
| NAT-21  | print(1 == 1)                                   | "True\n"             |
| NAT-22  | print(1 != 2)                                   | "True\n"             |
| NAT-23  | print(3 >= 3)                                   | "True\n"             |
| NAT-24  | print(3 <= 4)                                   | "True\n"             |
| NAT-25  | print(len("hello"))                             | "5\n"                |
| NAT-26  | print(str(42))                                  | "42\n"               |
| NAT-27  | print(int("7"))                                 | "7\n"                |
| NAT-28  | print(float("3.5"))                             | "3.5\n"              |
| NAT-29  | print(abs(-10))                                 | "10\n"               |
| NAT-30  | print(max(3, 7))                                | "7\n"                |
| NAT-31  | print(min(3, 7))                                | "3\n"                |
| NAT-32  | print(2 ** 8)                                   | "256\n"              |
| NAT-33  | nested if-else                                  | correct branch       |
| NAT-34  | nested function calls                           | correct result       |
| NAT-35  | factorial via recursion                         | "120\n"              |
| NAT-36  | fibonacci via recursion                         | "8\n"                |
| NAT-37  | print(True and True)                            | "True\n"             |
| NAT-38  | print(True and False)                           | "False\n"            |
| NAT-39  | print(False or True)                            | "True\n"             |
| NAT-40  | print(False or False)                           | "False\n"            |
| NAT-41  | multiple statements; last print                 | last value           |
| NAT-42  | variable reassignment                           | new value            |
| NAT-43  | print(1 + 2 + 3 + 4)                            | "10\n"               |
| NAT-44  | print((2 + 3) * 4)                              | "20\n"               |
| NAT-45  | loop with accumulator                           | accumulated sum      |
| NAT-46  | def with default variable in scope              | correct val          |
| NAT-47  | print("a" + "b")                               | "ab\n"               |
| NAT-48  | string repeated len check                      | "12\n"               |
| NAT-49  | negative number print                           | "-5\n"               |
| NAT-50  | zero print                                      | "0\n"                |
| NAT-51  | bool cast: bool(1)                              | "True\n"             |
| NAT-52  | bool cast: bool(0)                              | "False\n"            |
| NAT-53  | int cast: int(True)                             | "1\n"                |
| NAT-54  | int cast: int(False)                            | "0\n"                |
| NAT-55  | print multiple values on one line               | space-separated      |
| NAT-56  | early return in function                        | returned val         |
| NAT-57  | function returning None prints None             | "None\n"             |
| NAT-58  | while with break                                | "done\n"             |
| NAT-59  | while with continue                             | skipped odd values   |
| NAT-60  | nested loops                                    | grid output          |
| NAT-61  | pass statement in body                          | no output            |
| NAT-62  | empty string len                                | "0\n"                |
| NAT-63  | large integer arithmetic                        | "999999999\n"        |
| NAT-64  | chained comparison operators                    | "True\n"             |
| NAT-65  | print with sep argument                         | comma-separated      |
| NAT-66  | print with end argument                         | no trailing newline  |
| NAT-67  | f-string basic                                  | formatted string     |
| NAT-68  | def with multiple return paths                  | correct path chosen  |
| NAT-69  | None value passed and checked                   | "None\n"             |
| NAT-70  | integer modulo edge cases                       | correct remainders   |
| NAT-71  | boolean short-circuit and                       | "False\n"            |
| NAT-72  | print range sum                                 | "10\n"               |

---

## Spec note: E0953 registry range

The [bootstrap CLI specification](cli-diagnostics.md) does not yet include the E0950-E0969 error
code range.  The lead should add a table row for that range; this document records the need.

---

*End of G3 conformance plan.*
