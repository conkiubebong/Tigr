# Windows x64 back end in Tigr (ONO-0389, ONO-0391, ONO-0409)

**Pipeline naming:** `compiler/pipeline/pipeline.tg` is the compiler
facade. Older notes below use `pipeline_v2.tg`, the name of the front end when it
was one file; it is now split across `lexer/`, `parser/`, `loader/`, `typeck/`,
`ownership/`, `mir/` and `pipeline/`.

The zero-Rust code path on Windows: a `.tg` source file becomes a
runnable PE32+ `.exe` using only code written in Tigr.

```
source.tg and the modules it imports (from M import a, b)
  -> front end in Tigr      compiler/pipeline/pipeline.tg
                            ModuleLoader -> Lexer -> Parser -> TypeChecker -> MirLowerer
  -> typed MIR              one text line per stack-machine instruction (compiler/MIR.md)
  -> win_codegen.tg         x86-64 code, Windows x64 ABI          (this directory)
     win_runtime.tg         runtime routines as machine code      (this directory)
     win_x64.tg             the instruction encoder / assembler   (this directory)
  -> win_pe.tg              imports, .rdata strings, globals, layout
  -> pe_writer.tg           PE32+ image bytes (ONO-0386, .scratch/new-repos/tigr-pe)
  -> the .exe on disk       fs.write_bytes
```

No Cranelift, no `ir_bridge.rs`, no Rust linker, no object files, no C
runtime. The generated executables contain nothing but code emitted by the
files above and import fourteen kernel32 functions: `ExitProcess`,
`GetStdHandle`, `WriteFile`, `GetProcessHeap`, `HeapAlloc`, `HeapFree`,
`GetCommandLineW`, `WideCharToMultiByte`, `MultiByteToWideChar`,
`CreateFileW`, `ReadFile`, `CloseHandle`, `GetFileSizeEx`,
`GetFileAttributesW`.

The chain is one program, `compiler/tigrc.tg`, a command-line compiler.
It runs under the interpreter (`tigr run`, still the Rust binary) and as
native code. Since ONO-0409 it reaches a fixed point with real files: the
compiler built by the interpreter, the compiler built by that compiler and
the compiler built by that one are the same file, byte for byte (see
"Fixed point").

## tigrc

```
tigrc <input.tg> -o <output.exe> [--path <dir>]... [--emit-mir <file>]
```

- `<input.tg>` is the main file of the program. `from M import a, b` loads
  `M.tg` from the folder of the importing file, then from each `--path`
  folder in order.
- `-o` names the executable. `--emit-mir` also writes the MIR as text (one
  instruction per line).
- Errors are printed as `file:line: message`, followed by
  `tigrc: N error(s), nothing written`. Exit status: 0 = written, 1 =
  errors in the program or a file that cannot be read, 2 = wrong usage.
- A failure of the compiler itself at run time (a file that cannot be
  written, for instance) prints `trap: ...` and exits with status 70.

```powershell
# interpreted (program arguments follow `--`; TIGR_PATH lets the interpreter find tigrc's own modules)
tigr run repos\tigr\compiler\tigrc.tg -- hello.tg -o hello.exe
# native, once a tigrc.exe exists (check_selfhost_fixedpoint.ps1 leaves one at .scratch\win-native\fixedpoint\tigrc2.exe)
tigrc2.exe hello.tg -o hello.exe --path libs
```

The search folders come from `--path` only. `TIGR_PATH` is not read: a
program run by the checked evaluator cannot read environment variables
(`tests/repro_win_getenv.tg`), and the compiler must behave the same
interpreted and native.

### Programs made of several files

- `from M import a, b` is the only import form for source modules
  (`import sys` and `import fs` name built-in modules). `from M import *`
  is a syntax error. `import M` of a source module loads nothing: the
  statement is accepted, and a use of `M.name` is then a compile error.
- A module is loaded once, however many files import it; a circular import
  is a compile error at the import that closes the cycle.
- The program has one namespace. Of an imported file only the functions and
  classes that the program uses (reachable by name from the main file, from
  module-level statements and from other used definitions) are compiled, so
  a file may contain definitions outside the supported subset as long as
  nothing uses them. All module-level statements are kept and run in
  dependency order, imported file before importing file, the main file
  last.
- Two files that define the same top-level name among what is compiled are
  a compile error naming both files. An imported name that the module does
  not define is a compile error. Visibility is not enforced beyond that: a
  compiled definition is reachable from every file of the program.
- Types are inferred over the merged program (parameters without
  annotations get their types from call sites in other files). Messages
  carry the file and line of the original source.

## Files

| File | Purpose |
|---|---|
| `../MIR.md` | the instruction set, its types and the rules a consumer may rely on: the contract between the front end and the back ends |
| `tigrc.tg` | the compiler's entry program: command line, `compile_program`, `win_build_image`, `fs.write_bytes` |
| `pipeline/pipeline.tg` | the canonical front end. `compile_program(path, paths) -> Compilation` (MIR, errors, number of files), in `pipeline/driver.tg`, is the entry for programs in files; `ModuleLoader` (`loader/core.tg`) loads and merges the modules |
| `native/win/x64.tg` | `X64Asm`: encoder methods for the ~40 instruction forms used, integer labels, rel32 fixups, RIP-relative operands |
| `native/win/rtlib/core.tg` | `TargetEnv` (RVAs + routine labels, renamed from `WinEnv` in LINUXSSA-02 so a Linux instance can share the same class/signatures) and the runtime: fail, write, print_int, print_str, print_bool, int_to_str, alloc, free; str concat/index/slice/eq/cmp/repeat/ord/chr/contains; list new/append/get/set/pop/slice/contains; dict new/find/get/set/contains; files (open, read_text, read_bytes, write_text, write_bytes, exists), `sys.exit`, the command line; the process entry point |
| `native/win/codegen/core.tg` | `win_scan` (first pass over the MIR) and `win_cg_program` (code for the module level and every function) |
| `native/win/pe.tg` | `win_build_image(lines, result) -> list[int]`: the bytes of the `.exe` |
| `tests/win_native_driver.tg` | the batch driver for the check: reads `win_native.job`, compiles each listed program to an `.exe` or to MIR text in one interpreter run (the same `compile_program` + `win_build_image` as `tigrc`) |
| `tests/check_native_win.ps1` | the acceptance check (native vs. Rust-path reference vs. `tigr run`); with `-Compiler <tigrc.exe>` every program is also compiled by that native compiler and the two images must be the same file |
| `tests/check_selfhost_fixedpoint.ps1` | the fixed point with real files, then `check_native_win.ps1 -Compiler tigrc2.exe` |
| `tests/win_test_*.tg` | the test programs; `win_expected_<name>.txt` / `.exit` hold the expected stdout / exit code where `tigr run` cannot be the oracle, `win_args_<name>.txt` the command line a program is run with; `win_mod_*.tg` are modules imported by `win_test_modules.tg` |
| `tests/repro_win_*.tg` | minimal repros of the compiler gaps met |

## How to run

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File repos\tigr\compiler\tests\check_native_win.ps1
# options: -Tigr <path to tigr.exe>   -Only test_basic,win_test_calls   -Compiler <tigrc.exe>   -SelfHost   -RunTimeoutSeconds 60
powershell -NoProfile -ExecutionPolicy Bypass -File repos\tigr\compiler\tests\check_selfhost_fixedpoint.ps1
# options: -Tigr <path to tigr.exe>   -NoPrograms   -ReuseStage1
```

`check_native_win.ps1` sets `TMP`/`TEMP` (to `F:\tigr-target\tmp` when it
exists) and `TIGR_PATH`, compiles every program in one interpreter run,
builds the reference executables with `tigr dev self-host-compile`, runs
everything and prints one verdict per program and a `SUMMARY:` line. With
`-Compiler` it also prints `IMAGES: identical=N different=M`; a different
image is a `FAIL`. All output goes to `repos\tigr\.scratch\win-native\`
(git-ignored). `-SelfHost` runs `check_selfhost_fixedpoint.ps1 -NoPrograms`
afterwards.

`check_selfhost_fixedpoint.ps1` runs the three stages described under
"Fixed point", then the program check with the stage-2 compiler, and ends
with one line, `FIXEDPOINT-OK ...` or `FIXEDPOINT-FAIL <first difference>`
(exit code 0 / 1). Output: `repos\tigr\.scratch\win-native\fixedpoint\`.

The batch driver reads `win_native.job` from the current directory, one
job per line:

- `<source>|<output>`: `<output>` ending in `.exe` is the executable;
  ending in `.mir` it is the MIR as text, nothing else is built.
- `--path <dir>` adds a module search folder for the jobs after it.
- An error fails the job; every message is printed as `file:line: message`.

It exists because starting the interpreter once per program would cost more
than the compilations: the 35 programs compile in 2 to 4 s in one run.

## The front end's side (ONO-0391)

The back end consumes the **MIR instruction list** (`Mir.instrs`, a
`list[str]`) directly, not the "Cranelift IR JSON" text: the JSON is only a
wrapper around the same strings. `compile_program` runs `ModuleLoader`,
`TypeChecker` and `MirLowerer` and skips `Codegen` and `format_result`.

`pipeline.tg` now has a type-inference pass between parser and lowerer
(`TypeInfo`, `TypeChecker`), and the lowerer selects every instruction from
the inferred types. `../MIR.md` describes the type system and the
instruction set; in short:

- Types: `int`, `bool`, `str`, `None`, `list[T]`, `dict[str, V]`, classes
  (nullable), the imported modules `sys` / `fs`.
- Inferred for every expression, local, global, parameter, function
  result, field and list/dict element, from annotations where they exist
  and from use where they do not (whole-module passes to a fixed point).
- An expression or variable whose type cannot be determined, and every
  mismatch, is a compile error with `file:line`; there is no integer
  fallback. The back end therefore never inspects a value to find out what
  an operation means: no run-time type dispatch, no tagged integers.
- Method calls are resolved statically to `call Class.method`; `break` /
  `continue` are resolved to jumps; `and` / `or` short-circuit.

## Generated code

The MIR is a stack machine and the code keeps that shape: every value is
one 64-bit word on the hardware stack; `iadd` is `pop rcx; pop rax; add
rax, rcx; push rax`. The depth of the operand stack is tracked statically;
every path to a label must arrive with the same depth (the first one to
reach the label fixes it), which is what the short-circuit forms inside
expressions need.

Windows x64 ABI, for user functions and runtime routines alike:

- A function is `push rbp; mov rbp, rsp; sub rsp, 16*k`; locals are
  `[rbp - 8*(i+1)]`. The first four parameters arrive in rcx, rdx, r8, r9
  and are stored to their home slots (the caller's shadow space), so
  parameter `i` is `[rbp + 16 + 8*i]` whether it came in a register or on
  the stack.
- A call reserves `max(argc, 4)` slots, plus 8 bytes of padding when
  needed so that rsp is 16-byte aligned at the `call` for any
  operand-stack depth; copies the arguments from the operand stack into
  rcx, rdx, r8, r9 and the slots above the 32-byte shadow space; and
  afterwards releases the area together with the consumed operands
  (`win_cg_call`).
- Generated code uses only rax, rcx, rdx, r8, r9, rbp, rsp. Runtime
  routines that need rbx, rsi, rdi, r12-r14 save and restore them in a
  fixed frame (`win_rt_enter` / `win_rt_leave`).
- The entry point stores the process heap and the stdout handle in two
  zero-filled globals, calls the module-level code and calls
  `ExitProcess(0)`.

Values:

| Kind | Representation |
|---|---|
| int, bool, None | the 64-bit number itself (False = None = 0) |
| str | pointer to `[1][byte length][bytes]`; literals live in `.rdata` |
| list | pointer to `[2][length][capacity][pointer to 8-byte slots]` |
| dict | pointer to `[3][length][capacity][pointer to 16-byte (key, value) entries]`, linear scan, string keys, insertion order |
| object | pointer to `[4][class id][one slot per field name of the program]` |

The first word of a heap value is a kind tag that nothing reads any more
(it was used by the run-time dispatch that ONO-0391 removed); it is kept
because it costs one word and helps when looking at memory.

Names: a name stored at module level is a global (an 8-byte slot in the
zero-filled data, addressed RIP-relative); inside a function every stored
name is a local, any other name is a parameter or a global.

Calls: `call F N` is a direct call. `call C.M N` is a direct call of the
function `C.M` with the receiver as the first argument. `call C N` for a
class allocates the object and calls `C.__init__` with it. There are no
dispatch stubs.

Runtime errors print `trap: ...` to stderr and exit with status 70 (index
out of range, missing dict key, division by zero, `ord` / `chr` outside
their domain, a negative shift count, a `<<` whose result does not fit, a
file that cannot be opened / read / written, a byte outside 0..255 given
to `fs.write_bytes`); heap exhaustion exits with 71. (ONO-0419: division by
zero, a negative shift count and `ord` / `chr` outside their domain are now
exceptions, exit status 1: see the last section.)

Files and the command line (ONO-0409): paths are UTF-8 strings, converted
to UTF-16 for `CreateFileW` / `GetFileAttributesW`, so non-ASCII paths
work. `fs.read_text` returns the bytes of the file unchanged (no decoding,
no newline translation); `fs.write_bytes` writes exactly the given bytes.
`sys.argv` is `GetCommandLineW` converted to UTF-8 and split by the rules
of the Microsoft C runtime (quotes, `\"`, runs of backslashes before a
quote, `""` inside quotes), which is what the interpreter's `sys.argv`
follows too; element 0 is the program as it was typed.

Output is deterministic: the PE writer uses a zero timestamp and nothing
here depends on time, addresses or iteration order.

### Reused from the Linux back end (origin/work, read-only)

Adapted ideas, no copied code: the stack-machine lowering with a static
depth counter; integer-literal parsing and the line-oriented instruction
dispatch (`x64_emit_body`); the `[data, length, capacity]` collection
header with doubling growth; dicts as 16-byte entries with a linear scan;
backwards decimal formatting; exit statuses 70/71; the constructor
protocol (`Class` -> allocate -> `Class.__init__`). Not reusable: its byte
templates and its assembled runtime blob are System V ABI + Linux
syscalls, and it reads a different instruction dialect (`sconst64` with
base64 text) produced by that branch's pipeline. Deliberate differences:
instructions are produced by an encoder with labels instead of
hand-assembled byte lists; field access uses per-name slots instead of
three hard-wired attribute offsets; integer arithmetic wraps like the Rust
path instead of trapping.

## What is supported

Every instruction of `../MIR.md`: `iconst bconst none sconst load store
pop iadd isub imul ifloordiv imod ineg iand ior ixor inot ishl ishr cmp_eq
cmp_ne cmp_lt cmp_le cmp_gt cmp_ge bool_not str_concat str_repeat str_len
str_index str_slice str_slice_from str_eq str_ne str_lt str_le str_gt
str_ge str_contains str_ord str_chr print_str print_bool list_new list_len
list_index list_set list_append list_pop list_clear list_slice
list_slice_from list_contains list_contains_str new_dict dict_len dict_get
dict_set dict_contains get_attr set_attr class_def call sys_argv label
jump branch_false branch_true return func_begin func_end`, and the calls
`print`, `str`, `fs.exists`, `fs.read_text`, `fs.read_bytes`,
`fs.write_text`, `fs.write_bytes`, `sys.exit`.

In source terms: integer arithmetic (`+ - * // %`, unary minus, Python
floor division and modulo); bit operators on ints (`& | ^ ~ << >>`, on two
bools `& | ^` give a bool) with Python's precedence; integer literals in
decimal, `0x`, `0b`, `0o`, with `_` between digits, up to
9223372036854775807; augmented assignments `+= -= *= //= %= &= |= ^= <<=
>>=`; comparisons of ints, bools, strings (`== != < <= > >=`, byte-wise)
and objects / `None` (identity); `and` / `or` / `not` with short-circuit
evaluation; `if`/`elif`/`else`, `while`, `for` over a list or a string,
`break`/`continue` (in `for` too); functions with any number of
parameters, default values for trailing parameters (int, str, bool
literals or `None`; functions, methods and constructors), recursion,
module-level variables read from functions; strings: literals, `+`,
`* int`, `len`, indexing (negative too), `s[a:b]`, `s[a:]`, `s[:b]`, `in`
/ `not in`, `ord`, `chr`, `str(int)`, `str(bool)`; `int(bool)`,
`int(int)`; lists: literals, `append`, `pop`, `clear`, `len`, indexing,
element assignment, slices, `in` / `not in`; dicts with string keys:
literals, lookup, insertion, overwrite, `len`, `in` / `not in`; classes
with fields, `__init__`, methods, class-typed fields and parameters,
`None` for "no object", attribute assignment and augmented assignment;
`print` of an int, a str or a bool; `sys.argv`, `sys.exit(code)`,
`fs.exists`, `fs.read_text`, `fs.read_bytes`, `fs.write_text`,
`fs.write_bytes`; programs made of several files (`from M import a, b`).

Fixed-width integers: `u32` and `u64` with the checked constructors,
`int(x)`, `& | ^ ~`, `wrapping_shl` / `wrapping_shr`, `==` / `!=` and order
on `u32`; the exact list and what is rejected is item 1 of "What is not
supported".

Shift rules on `int` (the same as the interpreter's):
`a << n` stops the program when the result does not fit an int (`1 << 63`
does not, `-1 << 63` does; zero stays zero for any count); `a >> n` rounds
toward minus infinity and gives 0 or -1 for a count of 64 or more; a
negative count stops the program: a `ValueError` (exit status 1 when nobody
catches it), in native code as in the interpreter since ONO-0419.

## Results

`check_native_win.ps1` verdicts: `PASS` = stdout bytes and exit code equal
to the Rust-path executable; `DIFF-REF` = different from the Rust path but
equal to `tigr run` (or to `win_expected_<name>.txt` / `.exit` where the
evaluator cannot be the oracle); `FAIL` = anything else.

Run of 2026-12-02 (Windows 10 x64 19045), after ONO-0409: `SUMMARY:
programs=35 pass=8 diff-ref=27 fail=0`; with `-Compiler tigrc2.exe` also
`IMAGES: identical=35 different=0`.

| Program | Verdict | Native stdout / exit | Rust path |
|---|---|---|---|
| `test_basic` | PASS | `42` / 0 | same |
| `test_control_flow` | PASS | `5 120` / 0 | same |
| `test_nested` (FizzBuzz) | PASS | 15 lines / 0 | same |
| `test_strings` | PASS | `Hello Tigr!` `11` `H` / 0 | same |
| `test_lists` | PASS | `5 1 5 5` / 0 | same |
| `test_classes` | DIFF-REF | `3` / 0 | `0` (attribute access is a stub returning 0) |
| `test_dicts` | PASS | `Tigr` `0.2` `true` / 0 | same |
| `win_test_calls` | DIFF-REF | `6765 654321 21 222223 61 -7 2 -2 27000000000` | `fib(20)` -> 0, nested call -> 6, `%` truncates |
| `win_test_dicts2` | DIFF-REF | `one 5 5 20 20 99 100` | `len(dict)` wrong, `xs[1] = 20` lost |
| `win_test_loops` | PASS | `31 4 25 73` / 0 | same (was DIFF-REF before the typed front end) |
| `win_test_objects` | DIFF-REF | `7 200 35 15 21 3 3 30` | crashes (0xC0000005) |
| `win_test_strings2` | DIFF-REF | 11 lines | crashes |
| `win_test_trap` | PASS | `2` then exit 70 | same |
| `win_test_strops` | DIFF-REF | 23 lines: `+`, `*`, the six comparisons, `ord`, `chr`, `str` | crashes |
| `win_test_floordiv` | DIFF-REF | 24 lines: `//` and `%` on all sign combinations, hex and 64-bit literals | `%` truncates |
| `win_test_in` | DIFF-REF | 19 lines: `in` / `not in` on list[int], list[str], str, dict | prints `0` |
| `win_test_slices` | DIFF-REF | 20 lines: str and list slices, omitted and negative bounds | crashes |
| `win_test_forloops` | DIFF-REF | 7 lines: `continue` / `break` in `for` and `while`, nested | one line wrong |
| `win_test_typed` | DIFF-REF | 27 lines: a small tokenizer with classes, list fields, nullable objects, inferred locals | does not compile (Cranelift verifier error) |
| `win_test_beyond` | DIFF-REF (expected file) | 13 lines: `str * int`, `for` over objects, slice temporaries, element binding, nested field store | crashes |
| `win_test_trap_key` | DIFF-REF | `31` then `trap: key not found`, exit 70 | no trap |
| `win_test_trap_div` | DIFF-REF | `3` then `ZeroDivisionError: integer division or modulo by zero`, exit 1, as `tigr run` (ONO-0419; before: `trap: division by zero`, exit 70, against an expected file) | dies with status 0xC000001D |
| `win_test_argv` | DIFF-REF | 14 lines: seven arguments with quotes, backslashes and spaces, split as the interpreter splits them | crashes |
| `win_test_files` | DIFF-REF | 18 lines, exit 7: write_bytes / read_bytes round trip, write_text / read_text, exists, `sys.exit(7)` | crashes |
| `win_test_modules` | DIFF-REF | 10 lines: a program of three files, module-level code in dependency order, an unused function that would not type-check | does not compile |
| `win_test_trap_file` | DIFF-REF | `1` then `trap: cannot open file: ...`, exit 70 | crashes |
| `win_test_bitops` | DIFF-REF | 56 lines: literals in four bases, `& \| ^ ~ << >>` on all sign combinations, precedence, bool operands, the augmented forms, a rotate, a parity loop, an FNV-1a checksum | never ends (killed by the check) |
| `win_test_trap_shl` | DIFF-REF | two lines, then `trap: integer overflow in '<<'`, exit 70 | no trap |
| `win_test_trap_shift` | DIFF-REF | `16` then `ValueError: negative shift count`, exit 1, as `tigr run` (ONO-0419; before: `trap: negative shift count`, exit 70, against an expected file) | no trap |
| `win_test_defaults` | DIFF-REF | 16 lines: default arguments of functions and constructors, `str(bool)`, `int(bool)`, `int(int)` | crashes |
| `win_test_defaults2` | DIFF-REF (expected file) | 7 lines: default arguments of methods (`tigr run` rejects them) | crashes |
| `win_test_clear` | DIFF-REF (expected file) | 8 lines: `list.clear()` on locals and fields, reuse after clearing (`tigr run` rejects it) | crashes |
| `win_test_sized` | DIFF-REF | 34 lines: `u32` / `u64`, checked constructors, `& \| ^ ~`, wrapping shifts, comparisons, and the six `u32` / `u64` functions of `byteints.tg` imported unchanged | does not compile |
| `win_test_trap_u32` | DIFF-REF | `4294967295` then `trap: integer out of range in u32()`, exit 70 | no trap |
| `win_test_trap_toint` | DIFF-REF | one line, then `trap: integer out of range in int()`, exit 70 | no trap |

All seven original self-hosting tests produce the right output; six are
byte-identical to the Rust path, and `test_classes` is not because the
Rust path prints `0` where three increments of a counter give `3`
(`tigr run` rejects that file, so `win_expected_test_classes.txt` holds
the expected `3`). For the other DIFF-REF programs the tie-breaker is the
evaluator: the native output equals `tigr run` byte for byte, except where
an expected-output file is named in the table.

History: ONO-0389 (untyped MIR) `programs=13 pass=7 diff-ref=6 fail=0`;
ONO-0391 (typed MIR) `programs=22 pass=8 diff-ref=14 fail=0`; ONO-0409
`programs=35 pass=8 diff-ref=27 fail=0`. No program ever lost its verdict.

Sizes and times (interpreter = the debug build at `.scratch\bin-pe\tigr.exe`;
figures of one machine, for orientation only):

- the 35 test images are 9,216 to 16,896 bytes; `print("hello")` is 8,704
  bytes, of which about 5.7 KB is the runtime;
- all 35 programs, source to `.exe`, in one interpreter run: 2 to 4 s; one by one through `tigrc2.exe`: 6 s;
- the native compiler builds a test program in about 20 ms and itself in
  about 0.6 s;
- the same input gives a byte-identical `.exe` on every run and from every
  stage of the compiler.

## Fixed point (ONO-0409)

`check_selfhost_fixedpoint.ps1` does, with real files and nothing embedded:

```
stage 1   tigr run tigrc.tg -- tigrc.tg -o tigrc1.exe --path ...   the interpreter runs the compiler
stage 2   tigrc1.exe tigrc.tg -o tigrc2.exe --path ...             the compiler compiles itself
stage 3   tigrc2.exe tigrc.tg -o tigrc3.exe --path ...             and once more
then      check_native_win.ps1 -Compiler tigrc2.exe                every test program through tigrc2.exe
```

It requires `tigrc2.exe` and `tigrc3.exe` to be the same file byte for byte,
reports whether `tigrc1.exe` is that file too (it fails if not), requires
every test program to keep its verdict when compiled by `tigrc2.exe`, and
requires each of those images to be byte-identical to the one the
interpreted compiler writes.

Run of 2026-12-02:

```
FIXEDPOINT-OK stage1 == stage2 == stage3: 291328 bytes, sha256 3a746e26772c96addf39f07aaeb6060e6b120eda42643f14f2a7da0167112671; stage 1 175.7 s, stage 2 3.6 s, stage 3 1.1 s; sources 9 files, 8034 lines; programs=35 pass=8 diff-ref=27 fail=0, images identical=35 different=0 (native compiler against the interpreted compiler)
```

- The program: `tigrc.tg` and the eight files it imports from
  (`pipeline.tg`, `win_codegen.tg`, `win_runtime.tg`, `win_x64.tg`,
  `win_pe.tg`, `pe_writer.tg`, `byteints.tg`, `hexcodec.tg`): 8,034 lines,
  300 KB of source, found through `from ... import` and four `--path`
  folders. Its MIR is 32,575 instructions in 312 functions and 21 classes.
- `tigrc.exe` is 291,328 bytes. Stage 1 takes about three minutes (the
  interpreter indexes a string in time proportional to its length, so its
  lexing is quadratic in the file size); stages 2 and 3 take 0.6 s each
  (1.1 s as the script measures them, process start included; the first
  run of a new executable can take a few seconds more) with a peak working set of 243 MB, since nothing is freed.
- Stage 1 == stage 2 == stage 3 held at every step of ONO-0409: before the
  language additions (270,336 bytes), with bit operators, default arguments
  and `list.clear()` (284,672 bytes) and with the fixed-width types
  (291,328 bytes).

What this shows: the compiler's output does not depend on whether the
compiler runs in the Rust-hosted interpreter or as native code produced by
itself, for its own 8,000 lines and for all 35 test programs. What it does
not show: that the two agree on programs outside the tests; the known
differences are listed below (integer overflow, string model).

### A fast loop while changing the compiler

Stage 1 costs three minutes; a native `tigrc.exe` from any earlier fixed
point rebuilds the compiler in under a second, as long as the compiler's
own sources stay inside what that older compiler accepts (a new language
feature may be implemented, but not yet used by the compiler itself):

```powershell
$P = "--path","<repo>\compiler\pipeline","--path","<repo>\compiler\native","--path","<control>\.scratch\new-repos\tigr-pe","--path","<control>\.scratch\new-repos\tigr-bytesutil"
old.exe  <repo>\compiler\tigrc.tg -o new1.exe @P    # old compiler, new sources: behaves like the new compiler
new1.exe <repo>\compiler\tigrc.tg -o new2.exe @P    # the new compiler built by itself
new2.exe <repo>\compiler\tigrc.tg -o new3.exe @P    # new2 == new3, and == stage 1 of the interpreter
new2.exe test.tg -o test.exe                            # about 20 ms
```

Measured: starting from the 270,336-byte compiler of the first fixed
point, 0.8 s per step, and `new2.exe` is the 291,328-byte file above. This
does not replace `check_selfhost_fixedpoint.ps1`: only the interpreter
applies the Rust-hosted compiler's own checks (ownership, E0390) to the
compiler's sources. Run it once before handing work over;
`check_native_win.ps1 -Only <names>` (seconds) covers single programs in
between.

### Earlier measurement with embedded sources (ONO-0391, superseded)

Before native file I/O existed, the same question was answered with the
input embedded as a string constant and the image printed as hex: the
front end compiled by itself
reproduced its own MIR (14,741 instructions) byte for byte in 12.6 s, and
a 241,664-byte compiler built from 6,532 lines reproduced itself in 5.2 s.
The stand-in programs of that measurement assumed a one-file front end and
have been removed.

## What is not supported, and what remains (in order)

Done by ONO-0409 and no longer on this list: native file and command-line
I/O, module merging, the fixed point as a routine check, bit operators,
default arguments, `list.clear()`, and a first part of the fixed-width
integers.

1. **Fixed-width integers beyond the first part.** Accepted now: the types
   `u32` and `u64` (annotations, inferred locals, parameters, results,
   fields, list elements); `u32(x)` / `u64(x)` of an `int`, `u32` or `u64`
   (checked: `trap: integer out of range in u32()`); `int(x)` (checked for a
   `u64` above the largest `int`); `& | ^ ~` and `&= |= ^=` on two values of
   one type; `x.wrapping_shl(n)` / `x.wrapping_shr(n)` (count taken modulo
   the width, logical right shift); `==` / `!=`; `< <= > >=` on `u32`. That
   is everything `tigr-bytesutil/byteints.tg` uses, and the file compiles
   unchanged (`tests/win_test_sized.tg`). Rejected with a message, never
   miscompiled: `u8`, `u16`, `i8`..`i64`, `usize`; `+ - * // % **` and
   `<< >>` on fixed-width values (they trap on overflow within the width);
   `wrapping_add/sub/mul/neg`, `saturating_*`, `checked_*` (need
   `Optional`), `overflowing_*` (need tuples), `wrapping_into`,
   `cast_signed/unsigned`; an integer literal in an annotated slot
   (`k: u32 = 200`); order on `u64` (needs unsigned comparisons in the MIR);
   `print` / `str` of a fixed-width value (the Rust-hosted compiler rejects
   these too: convert with `int(...)`). The rules are in
   `docs/type-system-g2.md`, section 2; what the hash and cipher libraries
   need next is `wrapping_add` / `wrapping_mul` on `u32` / `u64` and `u8`.
2. **Integer overflow.** `+ - *` and unary minus on `int` wrap in native
   code and trap under the interpreter (`trap: integer overflow`, status
   70), as `MIR.md` has said since ONO-0391 ("wrapping arithmetic"); the
   new `<<` does trap. Making `iadd` / `isub` / `imul` / `ineg` trap changes
   the meaning of existing instructions for every back end, so it needs a
   decision. `INT_MIN // -1` faults.
3. **Strings are byte strings in native code** (`len`, indexing, slices
   and `ord` count bytes; `chr` accepts 0..127), code-point strings under
   the interpreter. ASCII-only programs behave identically. The back end's
   own `win_append_utf8` encodes `ord(c)` as a code point, which is right
   under the interpreter and would double-encode a non-ASCII string
   literal when the compiler itself runs natively; none of the compiler's
   own literals or test programs is non-ASCII, so the fixed point does not
   see it. Paths and file contents pass through unchanged. Needs a decision
   on the string model, then one of the two sides changes.
4. **Language subset of the type checker.** Reported as compile errors,
   never miscompiled: floats and `/`; `**`; tuples; f-strings; keyword
   arguments and default values that are not literals; nested functions
   and lambdas; `global`; exceptions (`raise`, `try`); inheritance; dict
   keys other than `str`; string and dict methods (of the list methods
   `append`, `pop`, `clear` exist); `in` on a list of objects, lists or
   dicts; `int(str)`; modules other than `sys` (`argv`, `exit`) and `fs`.
   Two leniencies to remove: `import M` of a source module is accepted and
   loads nothing (only `from M import names` loads a file), and a character
   the lexer does not know (`@`, `!` alone, ...) is skipped without a
   message. The line of a message about a whole `def` or `class` is the
   last line of its body.
5. **Modules.** One program-wide namespace: no qualified names, no
   per-module visibility, no `import M as N`. Enough for the compiler's own
   sources and for libraries written in the `prefix_name` style; two
   libraries that both define `clamp` cannot be linked into one program.
6. **Run time.** Memory is never freed except the old backing store of a
   growing list or dict (the compiler compiling itself peaks at a few
   hundred MB); an object has one slot per field name of the whole program
   instead of per class (the type checker knows the class at every
   `get_attr` / `set_attr`, so a per-class layout is a contained change in
   `class_def` handling); a field or method access on `None` is not checked
   (access violation); output is unbuffered (`WriteFile` per `print`); a whole file is
   read or written in one piece; no `.pdata` / unwind data.
7. **The Rust path** (`tigr dev self-host-compile`, `ir_bridge.rs`, not
   edited here) does not know the typed instructions added by ONO-0391 and
   ONO-0409 (lists in `../MIR.md`); programs that use them compile there to
   wrong code. The programs that were `PASS` before still are.

## Compiler gaps met while writing this

| Gap | Repro | Workaround |
|---|---|---|
| `obj.field = []` outside `__init__` is rejected (E0651) although the field type is declared | `tests/repro_win_empty_list_field.tg` | assign an annotated empty local |
| `tigr run file.tg args` rejects the arguments (`E0901 unknown flag`); they must follow `--` (`tigr run file.tg -- args`), and then `sys.argv[0]` is the script path as typed | `tests/repro_win_no_argv.tg` (the earlier form of this finding) | the checks use the `--` form |
| No usable environment under the checked evaluator: `os.getenv(...)` bound to a local stops in MIR verification (internal compiler error), other spellings are E0390 | `tests/repro_win_getenv.tg` | search folders come from `--path` options; `TIGR_PATH` is not read by `tigrc` |
| `list.clear()` is rejected (E0390 "not supported yet (planned for G2)") | `tests/repro_win_list_clear.tg` | the self-hosted compiler accepts it; code that must also run under `tigr run` assigns a new list |
| A default value on a method parameter is rejected (E0390 "planned for G2"); functions and `__init__` accept defaults | `tests/repro_win_method_default.tg` | the self-hosted compiler accepts it; the compiler's own sources do not use it |
| `print` / `str` of a fixed-width value is rejected (E0390 "planned for G2") | (message only) | `print(int(x))` |
| The ownership checker only looks at functions that the program reaches, so `tigr dev eval file.tg` passing does not show that every function of the file is accepted: an E0390 in `module_defines` appeared only once `tigrc.tg` imported and called it | (pattern) | run the real entry program, not only `dev eval` of the module |
| `__name__` is `"__main__"` in every module, also in an imported one | (observed) | `pipeline/pipeline.tg`'s `main()` looks at `sys.argv[0]` to tell whether the file is the program |
| Importing a module runs its module-level code, and `pipeline/pipeline.tg` ends with `main()` | (by design) | `main()` checks the path of the program and returns when the module is only imported |
| No byte-exact file write in the interpreter this was developed with (`fs.write_bytes`: E0390 "not supported yet") | `.scratch/new-repos/tigr-pe/repro/gap_no_binary_write.tg` | was: hex text and `certutil -decodehex`. The stage-0 interpreter used now has `fs.write_bytes`, and the driver uses it |
| Internal compiler error on a store through two field accesses whose middle object comes from a list element | `tests/repro_win_nested_field_store.tg` | bind the inner object to a local first (not possible for class-typed list elements, see next row) |
| Ownership rules reject forms the native path handles: binding or moving a class-typed list element (E0650), `for` over a list of objects (E0390), a list slice used as a temporary (E0406), `str * int` (E0390) | `tests/win_test_beyond.tg` (the whole file; expected output in `win_expected_win_test_beyond.txt`) | index-based access (`xs[i].field`) in code that must also run under `tigr run`, e.g. `pipeline.tg` itself |
| "An owned field is borrowed here while code that could free it runs" (E0390) for a call on a field nested in the arguments of another call on the same field (`self.info.f(self.info.g(x))`) | (pattern; 14 occurrences while writing the type checker) | bind the inner result to a local |
| Interpreter cost model: `s[i]` takes time proportional to the length of `s`, wherever `i` is (2.4 ms per index on a 524 KB string in the debug build), so a lexer is quadratic in the file size; and building a text one character at a time with `+` drove the working set to 6 GB while lexing a 245 KB string literal (the intermediate strings are not released) | (measured: 20,000 x `s[i]` on a 524,288-character string takes 48 s at position 0, 150,000 and 300,000 alike) | the lexer collects literal text in runs; the driver builds the MIR text and the hex text in blocks; the self-compilation check simply takes minutes. Native code does not have the problem (`str_index` is O(1)) |

Things that worked and were worth knowing: methods that mutate list fields
of `self`; a class instance passed down several calls and mutated; module
constants imported with `from m import A, B`; Python-style `%` and `//` on
negative ints (used for two's-complement immediates); passing a list field
(`a.code`, `mir.instrs`) as an argument.

## ONO-0417: tuples, keyword arguments and small forms

Supported now (instructions and shapes in `../MIR.md`, section "Added by ONO-0417"):

- Tuples `tuple[T1, ..., Tn]`: annotations, displays with and without parentheses,
  `(a,)`, constant indexing `t[K]`, `len`, `==` / `!=` (element-wise, nested tuples too),
  as variables, parameters, results (multiple return values), fields, list elements and
  dict values; unpacking `a, b = t`, swapping `a, b = b, a`, nested `(a, b), c = ...`,
  into names, fields and elements; `divmod(a, b)`.
- `for` with a tuple target over a list of tuples, `enumerate(xs)`, `enumerate(xs, start)`
  (over a list or a str) and `zip(a, b, ...)` (lists or strs; stops at the shortest);
  `enumerate` / `zip` only as the iterable of a `for`, as in the Rust-hosted compiler.
- Keyword arguments for functions, methods and constructors (any order, mixed with
  positional ones, evaluated in source order); default values that are any expression,
  evaluated at each call that leaves them out (the Rust-hosted compiler's rule).
- `x if c else y`, chained comparisons `a < b <= c` (middle operands evaluated once),
  `is` / `is not` between objects or `None`, `global`, `pass`, `while ... else`,
  `for ... else`, multiple assignment `a = b = 0`, augmented assignment on names, fields,
  list and dict elements (a target containing a call is evaluated once), `del name`.

Representation: a tuple is a heap block `[5][n][elements]` (one word per element),
immutable, so assignment shares it. `tigrc run` (`interp/mir_interp.tg`) implements
`tuple_new` / `tuple_get` (a tuple is an arena list that is never changed) and decodes
`store_global NAME` to its global store.

Rejected with `file:line: message`: `()`; a tuple index that is not an integer literal
in range (also `t[-1]`, which the Rust-hosted compiler rejects as well); `<` / `<=` /
`>` / `>=` on tuples; `print` / `str` of a tuple; `in` on a list of tuples; unpacking
into the wrong number of targets or unpacking a non-tuple; `enumerate` / `zip` outside a
`for` or over anything but a list or a str, `enumerate(zip(...))`; keyword arguments to
built-ins and to list / module methods; unknown / repeated / missing keyword arguments,
a positional argument after a keyword one; `global X` without a module-level `X` or for a
parameter; `del` of anything but a variable; `is` on ints, strs, bools; a default value
that names a local variable of the calling function; starred targets and `*args` /
`**kwargs`.

Tests: `tests/win_test_tuple_basic.tg`, `win_test_tuple_iter.tg`,
`win_test_kwargs_basic.tg`, `win_test_forms_basic.tg` (compared with `tigr run`);
`win_test_tuple_ext.tg`, `win_test_tuple_trap.tg`, `win_test_kwargs_ext.tg`,
`win_test_forms_ext.tg` (expected-output files: the Rust-hosted compiler rejects tuple
fields, tuple `==`, nested unpacking, `for` over a list of tuples with a tuple target,
`divmod`, `enumerate` with a start or over a str, method keyword arguments and defaults,
`while` / `for` `else`, `is` between objects, `d[k] op= v`).

Gaps: a `from M import a` of a name that `M` binds only through tuple unpacking or a
multiple assignment at its top level is not found (`top_level_name` looks at the first
plain target); `del` does not make a later read an error; a tuple is never freed (like
every heap value here).


## ONO-0425: the interpreter (`tigrc run`)

```
tigrc run [--path <dir>]... <input.tg> [arguments]
```

Lexes, parses, checks and lowers the program with the front end, then executes the MIR directly:
no executable is written. `sys.argv` is `<input.tg>` followed by the arguments (split by the
command-line rules of the native runtime, like an executable's). stdout bytes, `trap: ...` on
stderr and the exit status are those of the native executable of the same program
(`tests/check_interp.ps1` compares all three for every program of `check_native_win.ps1`).

- Source: `interp/mir_interp.tg` (the value representation, the execution model and the three
  steps to add an instruction are described at its top). Folder `interp/` must be on the module
  path (`--path`) when compiling `tigrc.tg`; `check_selfhost_fixedpoint.ps1` does that.
- Operations with a defined behaviour are executed with the host's own operation, so wrapping,
  floor division, shifts, string / list / dict operations and every trap come out identical.
- An instruction that the interpreter does not know ends the run before anything executes:
  `tigrc run: unsupported instruction <instruction>`, status 1.
- Not modelled: garbage collection (arenas only grow), dereferencing `None` (a trap `index out
  of range` instead of a crash). Runaway recursion stops at the 100,000th nested call with
  `trap: stack overflow`, status 70, as in native code (ONO-0439).
- `interp/bench/bench_*.tg`: three loop-heavy programs used to time `tigrc run`, `tigr run` and a native build.

## ONO-0422: the foreign function interface (`@extern`, `@callback`, `mem`)

The language of `docs/ffi.md`, for the types this compiler has. Code:
`native/win/ffi/core.tg` (new: imports, the call sequence, `mem`, callback entry
thunks), marked hooks in `win_codegen.tg` / `win_pe.tg`, and two marked blocks
in `pipeline.tg` (decorator syntax; checks and lowering, the `ffi_*`
functions). MIR: `MIR.md`, "Added by ONO-0422".

### What is accepted

| Source | Notes |
|---|---|
| `@name`, `@name(args, key=value)`, `@a.b` before `def` / `class` | parsed (`N_DECORATOR`, `N_DECOLIST`; the group hangs on field `c` of the `def` / `class` node). Only `@extern` and `@callback` mean something: every other decorator, on a function, method or class, is the error ``unknown decorator `@name` `` (ONO-0420 replaces `ffi_check_class_decorators` for the class decorators it adds) |
| `@extern("C")` | a kernel32 function of the Rust-hosted compiler's fixed list (`FFI_KERNEL32_NAMES`), else the E0904 error at the `def` |
| `@extern("C", dll="any.dll")` | any symbol of any DLL: one more entry of the PE import table (`pe_add_import`). `kernel32.dll` in any spelling joins the runtime's own `KERNEL32.dll` table; another DLL keeps the spelling of its first declaration |
| `@extern("C", indirect=True)` | the first parameter (an `int`) is the code address: function pointers from `GetProcAddress`, vtable slots of COM objects, the address of a `@callback`. Address 0 is a run-time error |
| parameter and result types | `int`, `u64` (64 bits), `u32` (zero-extended result), `bool` (C's one-byte bool), `None` result; `str` parameter = two C arguments (address of the bytes, byte length); `list[int]` / `list[u64]` parameter = the address of element 0 (null for a list without elements), and an `int` address is accepted in its place |
| any number of arguments | four in `rcx rdx r8 r9`, the rest on the stack above the 32 bytes of shadow space, `rsp` 16-byte aligned at the call whatever is on the operand stack |
| `@callback("C")` + `callback_address(f)` | a top-level function with `int` / `u32` / `u64` parameters and an `int` / `u32` / `u64` / `None` result. It stays an ordinary function for Tigr callers |
| `import mem` | `read_` / `write_` + `u8 u16 u32 u64 i8 i16 i32 i64`, `copy`, `fill`, `alloc`, `free`, `address_of(list[int] or list[u64])`, with the run-time errors of the Rust-hosted runtime (null address, negative length or size, exhausted heap, an address the heap refuses to free): its message on stderr, status 70 |

### What is rejected (a compile error with file and line)

- `float` parameters and results and `mem.read_f32/f64`, `mem.write_f32/f64` (ONO-0416).
- `i32 u16 i16 u8 i8` as types, `bytearray`, and lists of elements narrower
  than 8 bytes as buffers (`list[u8]`, `list[u16]`, `list[u32]`, `list[i32]`):
  the lists of this back end have 8-byte slots (ONO-0424). The back end
  already has those widths for results and callback parameters
  (`win_ffi_extend`); the front end needs one line per type in `ffi_abi_of`.
- An `@extern` parameter without annotation or with a default value, a missing
  result annotation, a `str` or list result, `@extern` / `@callback` on a
  method or together with another decorator, a malformed decorator
  (`@extern("stdcall")`, `dll=` together with `indirect=True`, an unknown
  keyword), a wrong number or type of arguments, `callback_address` of
  anything but the name of a `@callback` function, an `@extern` function used
  as a value.

### Generated code

```
call_c NAME N RET            sub rsp, area             ; 8 * max(N, 4), +8 when the stack would be misaligned
                             mov rcx/rdx/r8/r9, [rsp + ..]  ; words 1..4 from the operand stack
                             mov rax, [..] ; mov [rsp + 8*j], rax   ; words 5.. into the outgoing area
                             call [rip + IAT slot of NAME]
                             <rax cut to RET>          ; mov eax, eax / movzx / movsx / test al, al + setne
                             add rsp, area + 8 * N ; push rax
call_c_indirect NAME N RET   the same with `mov rax, [code operand] ; test rax, rax ; jz trap ; call rax`
callback thunk of F          push rbp ; mov rbp, rsp ; push rbx, rsi, rdi, r12, r13, r14, r15
                             sub rsp, 8 * max(params, 4) (+8) ; <narrow parameters extended, stack
                             parameters copied down> ; call F ; lea rsp, [rbp - 56] ; pops ; ret
mem.read_W / mem.write_W     inline: pop, null test, one load or store of the width
mem.alloc / free / copy / fill   four routines after the runtime, emitted only when used
```

Generated functions already follow the Win64 convention among themselves, so
the thunk only adds what a C caller needs: every callee-saved general
register kept, the parameters brought to the 64-bit form generated code
expects, the stack aligned. The runtime's state is in the image (`g_heap`,
`g_stdout`), so there is nothing to set up on entry.

### Tests

`tests/win_test_ffi_*.tg`. `@extern` and `mem` do not run under `tigr run`, so
each has `win_expected_<name>.txt` (and `.exit` = 70 for the run-time
errors): the stdout and status of the executable the Rust-hosted
`tigr build <file> -o x.exe` makes from the same file, run twice to check
that nothing printed changes between runs. The programs print only run-stable
values (comparisons instead of handles, counters and tick counts).

| Program | What it covers |
|---|---|
| `ffi_kernel32` | imports with and without `dll=`; `GetCurrentProcessId`, `GetTickCount64`, `QueryPerformanceCounter` / `Frequency` (out-pointer as a `mem` block and as a list), `lstrlenA/W`, `SetLastError` / `GetLastError`, `CreateEventW` / `SetEvent` / `ResetEvent` / `WaitForSingleObject` / `CloseHandle`, `Set` / `GetEnvironmentVariableW` with a buffer; `u32`, `u64`, negative `int` and `None` results |
| `ffi_args` | 0 to 9 arguments, calls with 1 to 3 operands waiting and from odd and even frames, calls as arguments of calls; results read as `int` `u32` `u64` `bool` `None`; `u32` `u64` `bool` `str` `list[int]` `list[u64]` arguments, an `int` in place of a list, the empty list |
| `ffi_mem` | every width, signed and unsigned, unaligned, truncating writes, `alloc` (zeroed, aligned, size 0, 200 blocks), `free(0)`, overlapping `copy` in both directions, `fill`, `address_of` |
| `ffi_callback` | `qsort` of ucrtbase.dll with three comparators, `EnumWindows` (counting only), a callback that calls C, allocates, recurses through C five levels deep, returns `None` |
| `ffi_indirect` | `MulDiv` and `lstrlenA` through `GetProcAddress`, two classes behind a hand-built vtable in `mem`, a real COM object (the `IStream` of `CreateStreamOnHGlobal`: Write, Seek, Read, AddRef, Release) |
| `ffi_wndproc` | `RegisterClassExW` from a `mem` block, a message-only window (never visible) created with the twelve arguments of `CreateWindowExW`, `SendMessageW` (also from inside the procedure), `PostMessageW` / `PeekMessageW` / `DispatchMessageW`, `DestroyWindow` |
| `ffi_winsock` | `WSAStartup`, `socket`, `getsockopt`, `ioctlsocket`, `bind` to 127.0.0.1 port 0, `getsockname`, `closesocket`, `WSACleanup`, error codes; no listen, connect, send or receive |
| `ffi_modules` | the declarations in an imported module (`win_mod_ffi.tg`), used through its wrappers and directly, plus an import of the main file |
| `ffi_trap_*` (9) | each run-time error, one of them raised inside a callback that `qsort` called |

### Differences from the Rust-hosted compiler, and gaps

- The run-time error messages have the Rust-hosted text but not its second
  line with the source location (this back end has no locations in the MIR).
- An `@extern` declaration is checked at its `def` (the Rust-hosted compiler
  checks it where it is called, and the allow-list at link time), and a
  default value on an `@extern` parameter is rejected (accepted there).
- A library name with a space or a non-ASCII character is rejected (a MIR
  line is split at spaces).
- A program that calls `ExitProcess` itself keeps what it printed before
  (stdout is not buffered here); the Rust-hosted build loses it (its buffer
  is not flushed).
- A list that held elements and is empty again passes a null pointer (there:
  the address of its old block). A list that never held one is null in both.
- A callback is not yet an exception boundary: this compiler has no
  exceptions. The branch that adds them must end the process at the thunk
  (`win_ffi_emit_thunk`) when an exception would leave a callback.
- The thunk does not save `xmm6`-`xmm15`: generated code uses no xmm register.
  The float branch (ONO-0416) must save them once it does, and pass float
  arguments in `xmm0`-`xmm3` by position in `win_ffi_emit_call`.
- No unwind data (`.pdata`) for generated code or thunks, as before: C code
  cannot unwind through a Tigr frame, and a hardware fault below a callback
  ends the process without a report.
- `daomai run` (ONO-0425) interprets `call_c` / `call_c_indirect` for real as
  of ONO-0510 (item 1 of the interp-ffi plan), exactly along the lines sketched
  below: `extern_c` is resolved at decode time through `win_memrun.tg`'s own
  `LoadLibraryA` / `GetProcAddress` (a second `@extern` of the same (dll,
  symbol) pair under a different Tigr name was tried first and found to
  corrupt the resulting PE image, `STATUS_ENTRYPOINT_NOT_FOUND` -- a real bug
  in this back end's import-table construction for a duplicate `extern_c`,
  left unfixed; the name buffers are instead built with `mem.alloc` +
  `mem.write_u8`, which sidesteps it with no new import), and each call site
  is dispatched by argument count (0..9) to one of ten
  `@extern("C", indirect=True)` stub functions declared in `mir_interp.tg`
  itself, every word an `int` and the result cut to RET by the interpreter
  (`interp_ffi_truncate`). Still not interpreted, and still an "unsupported
  instruction" / "C calls are not interpreted" stop exactly as before:
  `c_str_args`, `c_list_addr` (str / list arguments: need copying to a `mem`
  block for the call and back, as sketched here before ONO-0510), `callback_addr`
  (needs a pool of pre-declared `@callback` functions of each arity that
  re-enter the interpreter loop for the MIR function bound to them), `mem.*`
  itself, and float/double arguments or results. `check_interp.ps1` /
  `check_wasm.ps1` still print `SKIP` for `win_test_ffi_*`: every one of those
  programs also exercises at least one of the gaps above.
- Same thread only, as `docs/ffi.md` says: the runtime has no locks.
- Top-level names are global to a program here, so two files of one program
  cannot both declare the same `@extern` function (each of the real libraries
  declares its own `CloseHandle`, `GetLastError`, ...): the existing "defined
  in two files" error. Module namespaces are not part of this task.

### What still stops the real libraries (compiled with `--emit-mir`, not run)

Every `@extern` / `@callback` declaration, `dll=`, `callback_address` and
`mem.*` call of both files is accepted; what remains belongs to other tasks.

- `.scratch/new-repos/tigr-winsock/ws_sock.tg` (20 decorators): the types
  `i32` (42 annotations, 28 conversions), `u8`, `u16` and `bytearray` (24
  annotations, 9 constructions); packed buffer lists and their methods
  (`resize`, `write_i16_le`, `write_u32_le`, `write_u64_le`, `read_u16_le`;
  `list[u32]` for `ioctlsocket`); `str.encode_utf8z()`; the `global`
  statement (4 functions); `time.monotonic()`.
- `.scratch/new-repos/DaomaiUI/dui_win32.tg` (75 decorators, 2 callbacks):
  `i32` (99 annotations, 123 conversions), `u16`, `u8`, `i16`;
  `str.encode_utf16z()` (8) and `list[u16].decode_utf16()` (3); buffer-list
  methods `copy_from`, `fill`, `resize`, `read_u32_le`; packed `list[u32]`
  buffers (`SetDIBitsToDevice`, `GetDIBits`, `WriteFile`); `import fs as name`
  (also in `dui_ttf.tg`). `win_test_ffi_wndproc.tg` and
  `win_test_ffi_winsock.tg` are the core calls of the two layers written with
  `int`, `u32` and `mem`.

## ONO-0418: strings

### Supported now (each checked against `tigr run`)

- Literals: every escape of the reference lexer (`\\ \' \" \n \r \t \a \b \f \v`,
  backslash-newline, `\0`, `\xHH`, `\uHHHH`, `\UHHHHHHHH`), raw strings (`r`/`R`),
  triple-quoted strings (CRLF read as LF), implicit concatenation of adjacent
  literals (also with f-strings).
- f-strings (`f`/`F`, also `rf`/`fr`, where the reference ignores the `r`): any
  expression, `{{`/`}}`, `!r` `!s` `!a` (on a str, `!r` gives the plain text, as the
  reference), objects through `__str__` / `__repr__`.
- Format specs for ints and strs in f-strings, by Python's rules: fill, `< > = ^`,
  `+ - space`, `#`, `0`, width, `,` and `_`, `.precision` for a str, types
  `d n x X o b c` and `s`. The reference compiler rejects every format spec ("planned
  for G2"), so `win_test_fstr_spec` has an expected file with Python's output.
- `text % value` with one int, bool or str (`- 0 + space` flags, width, precision,
  `s d i f F x X o %`), as the reference; `s.format(...)` replaces each `{}`.
- Methods (the reference set): `upper lower strip lstrip rstrip replace startswith
  endswith count find(sub[, start]) rfind split(sep) join format isalpha isalnum
  isascii`. `int(s)`, `int(s, base)` (trap on bad text, status 70), `repr()`,
  `str(None)`, `print(None)`, `ord`/`chr` over the whole code-point range (errors exit
  with status 1, as the reference).

### Rejected with `file:line: message`

Float presentation types (`e f g %`, ONO-0416), the `=` debug specifier, other
methods (`isdigit splitlines zfill ljust center index ...`: the reference does not
have them either), `split()` without separator, `encode_utf8z`/`encode_utf16z`
(lists of u8/u16), `min`/`max` of strings, `%` with a tuple, `*` on strings,
malformed literals and f-strings (bad escape, octal escape, single `}`, empty field).

### Native strings are bytes: differences from `tigr run` for non-ASCII text

`len`, indexes, slices, `find`/`rfind` results count UTF-8 bytes; `upper`/`lower`
change ASCII letters only; `strip` and `int()` remove ASCII white space only;
`isalpha`/`isalnum` count every byte >= 128 as a letter; widths and precisions of
format specs and `%` count characters (lead bytes). ASCII text behaves the same.
`%f` of an int beyond 2**53 prints the exact digits (the reference goes through a
float). `int("+-9223372036854775808")` is an error here (the reference wraps).
A native `tigrc` now copies the bytes of a non-ASCII literal unchanged into the
image (before, each byte was UTF-8 encoded a second time).

### How to add an rt file (run-time support written in Tigr)

1. Create `compiler/runtime/<feature>.tg` with functions only; name them
   `rt_<feature>_<name>`. They may use the whole language the compiler accepts plus
   three primitives allowed only there: `__rt_byte(s, i)`, `__rt_concat(parts)`,
   `__rt_trap(message)` (MIR.md, "Added by ONO-0418").
2. In the type checker, where the construct is typed, call
   `self.require_rt("<feature>")`. It returns False while the file is not loaded yet;
   `compile_program` then loads it (module `__rt_<feature>`) and checks the program
   again, so the second pass finds the functions with `self.info.find_fn(...)`.
3. In the lowerer, emit `call rt_<feature>_<name> N` like any call.
4. The file is found as `rt/<feature>.tg` or `compiler/runtime/<feature>.tg` in the
   folder of the compiler (`sys.argv[0]`: `tigrc.tg` or `tigrc.exe`), in a `--path`
   folder, or in any folder above them. It is merged in full, and the reachability
   pass of `compile_program` drops the functions the program does not reach.
5. Do not make the compiler's own sources need an rt file (they must still compile
   with an older native `tigrc`).

Sizes: `test_basic.exe` 9,216 -> 9,728 bytes (the larger `ord`/`chr` routines; the
reachability pass removes nothing there); `tigrc.exe` 291,328 -> 346,624 bytes (the new
front-end code; the pass removes 3 unused `X64Asm` methods, less than one 512-byte
file block); `win_test_str_methods.exe` 32,256 bytes without the pass, 22,016 with it.

`eprint(s)` (a str; the reference's `print` to standard error) is supported: MIR
`eprint_str`. The interpreter (`interp/mir_interp.tg`, `tigrc run`) implements
`str_byte`, `str_concat_list`, `str_trap` (through `eprint` and `sys.exit(70)`) and
`eprint_str`, so the compiler's sources now call `eprint`: a native `tigrc` older than
this branch cannot rebuild them (build stage 1 with `tigr run`, or first build once with
`eprint(` replaced by `print(` in `mir_interp.tg`).

## ONO-0420: classes (2026-12-02)

Supported now (output equals CPython where `tigr run` rejects the program):
- single inheritance `class B(A):`, inherited fields and methods (fields of
  the base first in the object), overriding with dynamic dispatch (as Python,
  through `self` and through a variable / parameter / field / list element /
  dict value of the base type), several levels, `super().__init__(...)`,
  `super().m(...)`, `A.m(obj, ...)`, inherited `__init__`, a subclass where the
  base is expected (assignments, arguments, returns, `xs: list[A] = [B(), C()]`;
  two different classes meet at their nearest common base), `isinstance(o, C)`;
- None in a class-typed slot (`nxt: Node = None`, `o == None`); a field access or
  method call on None stops the program (`trap: field or method of None`,
  status 70) instead of an access violation;
- special methods `__str__`, `__repr__` (`print`, `str`, `repr`; default text
  `<C object>`), `__eq__`, `__ne__`, `__lt__`, `__le__`, `__gt__`, `__ge__`
  (with Python's reflection), `__len__`, `__getitem__`, `__setitem__`,
  `__contains__`, `__bool__`; `==` without `__eq__` is identity; `in` on a list
  of objects;
- `@staticmethod` (through the class or an instance), `@classmethod` (`cls(...)`
  builds the defining class), `@property` and `@x.setter` (also `o.x += v`).

Rejected with `file:line: message`: more than one base, an unknown base, a cycle;
decorators on classes and on functions, other decorators on methods; class
variables and other statements in a class body; nested classes; a class
method called through a subclass; an override with a different number of
parameters; arithmetic special methods (`__add__`, ...) and other dunders used
by operators that do not exist on objects; `__del__`.

Gaps: no narrowing after `isinstance` (call the subclass method through a
variable of the subclass type); an overriding method's default arguments are
those of the statically known class; `call_virtual` and `instance_of` are not
implemented in the wasm back end (compile error there), and the wasm back end
does not trap on a field of None. Code size: the null checks and dispatch stubs
make the compiler itself about 6% larger.

`tigrc run` (interp/mir_interp.tg) executes classes too: per-class layout,
inherited `__init__`, `call_virtual` (a table per virtual method indexed by
class id), `instance_of`, and `call_method` (decoded from `call C.m N` of an
instance method: a None receiver traps before the call, as the native prologue
does). A field or method of None stops the run with status 70 and the same
stdout, but the message on stderr is the host's `trap: index out of range`:
the interpreter has no way to write its own text to stderr (`tigr run`, which
must accept the compiler's sources, cannot hold None in a class-typed slot, so
the host's own None trap cannot be reached either). The three
`win_test_class_trap_*` programs therefore differ in check_interp by the
stderr text only, until a stderr primitive exists (e.g. through `@extern`).

## Functions as values, closures and `match` (ONO-0421)

Supported now (MIR: the ONO-0421 section of `../MIR.md`):

- Function values of type `Callable[[A, B], R]` (annotation after
  `from typing import Callable`, or inferred): a top-level function used as a
  value, assigned, passed, returned, stored in a list, a dict value or a field,
  and called through a variable, a field (`obj.handler(x)`), an element
  (`table["add"](1, 2)`) or a call result (`make(3)(4)`). Function types are
  structural and inferred over the whole program; where a function value is
  stored, passed or returned, the slot's type flows back into the lambda or
  function it came from, so `apply(lambda x: x + 1, 3)` types `x`.
- Nested `def` and `lambda` (plain parameters) as closures: they capture the
  variables they read from enclosing functions **by value, when they are made**
  (module-level variables are not captured: read when the closure runs, as in
  Python). Closures outlive the call that made them, may be stored anywhere,
  nest to any depth (a capture passes through the functions in between); a
  nested `def` may call itself. Mutable state is shared through a captured
  list or object (`count[0] += 1`).
- Bound methods: `f = obj.method` is a closure over `obj`.
- `match` / `case` with literal (int, negative int, str, bool), capture, `_`,
  `|` alternatives, guards (`case p if cond`) and class patterns
  `C(field=pattern, ...)` on a subject of class `C`. Captures are assigned
  before the guard. A class pattern whose sub-patterns match everything is
  treated as irrefutable (as by the Rust-hosted compiler); `None` matches no
  class pattern at run time.

Rejected with `file:line: message` (as by the Rust-hosted compiler):
`nonlocal` / `global`; a captured variable assigned again after the closure
is made, or inside a loop that makes it (E0404's rule, the price of
capture-by-value); a capture not assigned before the closure is made (so two
nested defs cannot call each other; mutual recursion needs top-level
functions); lambda defaults / `*` / `**`; `==`, `print`, `str` of a function;
a call with the wrong number of arguments or types; `match` with sequence,
mapping, value (`a.b`), `as`, star patterns, or-patterns that bind names,
positional or nested class patterns, `None` against a class, a literal of
another type than the subject, a case after an irrefutable one, a bool match
that does not cover True and False.

Representation and cost: a function value is a heap object (`fn_make`
allocates `24 + 8 * captures` bytes; a top-level function used as a value
allocates a capture-less object each time it is mentioned) and a call
through it is an indirect `call rax` with the value as hidden first
argument; a call of a top-level function by name is unchanged.

Differences from the documents, stated so the lead can decide:
`docs/patterns-closures-g2.md` / `planning/specs/callables-g2.md` describe
unboxed, per-closure types (no heap environment, capturing closures cannot be
stored in containers or fields: E1103) and a function value whose type is
unique to the function. The native path here boxes every function value and
uses structural types, so it also accepts capturing closures in lists, dicts
and fields and different functions of one signature in one variable. That is
a superset of what the documents and the Rust-hosted compiler accept, never a
different meaning: the Rust-hosted compiler accepts only `name = lambda`
called directly, nested defs called directly (not recursively) and
top-level functions passed / returned / assigned. Programs outside that
subset have expected-output files checked against CPython.

Tests: `win_test_funcval_basic`, `win_test_closure_local`,
`win_test_match_basic`, `win_test_match_calc`, `win_test_funcval_trap`
(oracle `tigr run`); `win_test_closure_escape`, `win_test_funcval_table`
(expected files, equal to CPython's output).

`tigrc run` (ONO-0425 interpreter) executes `fn_make` / `fn_env` / `fn_call`
too: a function value is an entry of the arena `Machine.fns`
(`[function index, captures ..]`); `match` needs no new instruction.
`check_interp.ps1` covers all the tests above.

## ONO-0427: the feature branches together (2026-12-02)

`sh/tuples` (ONO-0417), `sh/strings` (ONO-0418), `sh/classes` (ONO-0420) and
`sh/closures` (ONO-0421) are merged, in that order, on top of the interpreter
(ONO-0425) and the FFI (ONO-0422). The sections above are each branch's own;
where they disagree with this one, this one is the state of the code.

### What changed against the branches

- **Interpreter instruction numbers** are registered by
  [`mi_registry`](../interp/opcode/registry.tg) and dispatched by
  [`mi_exec_g5`](../interp/opcode/dispatch.tg). Each branch used opcodes starting at 83.

  | 83 `tuple_new` | 84 `tuple_get` | 85 `str_byte` | 86 `str_concat_list` |
  |---|---|---|---|
  | 87 `str_trap` | 88 `eprint_str` | 89 `call_method` | 90 `call_virtual` |
  | 91 `instance_of` | 92 `fn_make` | 93 `fn_env` | 94 `fn_call` |

  (`store_global NAME` is decoded to `store_global`, number 5.) The next free
  number is 95; 96 starts a new group `mi_exec_g6`.
- **Decorators have one parser and one representation**: `parse_decorated`
  (ONO-0422) makes an `N_DECOLIST` of `N_DECORATOR` nodes (text = dotted name,
  `a` = -2 when written with parentheses, list1 = arguments, list2 = keywords)
  in field `c` of the `def` / `class`. `decorator_of` (ONO-0420) reads it as
  text. `@extern` / `@callback` are checked by `ffi_check_decorators`,
  `@staticmethod` / `@classmethod` / `@property` / `@x.setter` by
  `declare_method_kind`; any other decorator, a method decorator on a
  function, a decorator on a class or on a nested `def` is a compile error.
- **`get_attr` / `set_attr Owner.field`** everywhere: augmented assignment on a
  field or a property, class patterns of `match`, calls through a field that
  holds a function.
- **Interpreter and None**: `tigrc run` prints `trap: field or method of None`
  on stderr (through `eprint`) and exits 70, like the native program, so the
  three `win_test_class_trap_*` programs no longer differ in
  `check_interp.ps1` (this replaces the note in the ONO-0420 section). A call
  through a function value that is None (a field never assigned) is the same
  trap, natively and in the interpreter.
- **Reachability** (`prune_unreachable`, ONO-0418) knows every way the MIR names
  a function or class: `call`, `call_virtual C.m` (every method `m`), the
  inherited `__init__` of a constructed class, `callback_addr` / `callback_c`,
  `fn_make`, `instance_of`, `get_attr` / `set_attr Owner.f`, and the base named
  by a kept `class_def`.

### The features together

- Keyword arguments and default values (ONO-0417) in `super().m(...)`,
  `C.m(...)`, static and class methods, inherited and overridden methods, and
  in calls of closures: a name bound once to a nested `def` or to a lambda is a
  known callee (`area(h=5, w=2)`, `area(3)` with defaults; the default values of
  a nested `def` must be literals). In a call through any other function value
  (`ops["sub"](b=2, a=10)`, `obj.handler(new=1, old=0)`, `make()(x=1)`) the
  keywords are accepted when every function that can be that value names its
  parameters alike: every closure, and every function or bound method the
  program uses as a value, whose type fits the type of the callee. Otherwise it
  is a compile error naming two of them.
- f-strings, `str.format`, `print`, `str`, `repr` (ONO-0418) call `__str__` /
  `__repr__` (ONO-0420), inherited or overridden (dynamic dispatch), also
  inside lambdas and in case bodies.
- Tuples (ONO-0417) of objects and of function values; tuple fields; a tuple
  `==` calls the `__eq__` of object elements; closures capture tuples; a
  capture assigned again through a tuple target, `a = b = v`, a `for` tuple
  target or a loop `else` is the E0404 error of ONO-0421.
- `x if c else y` (ONO-0417) in lambda bodies and `match` guards; a lambda as a
  branch of it; `global` (ONO-0417) inside a nested `def`.
- Bound methods (ONO-0421) of inherited methods; the adapter of an overridden
  method dispatches (`call_virtual`). A `@property` is read, not bound.
- `match` class patterns (ONO-0421) on a subject of a base class: `case
  Sub(...)` tests `instance_of Sub`; a pattern of the subject's class or of one
  of its bases matches every object. Field patterns reach inherited fields.
- Function types: a parameter type that is a class is invariant (as list
  elements are, ONO-0420); the result type may widen to a base class.

### Rejected for now (compile errors with file and line)

- keyword arguments through a function value when the functions that can be
  the value name their parameters differently, or when none is known;
- default values in a call through a function value that is not a known callee;
- a decorator on a nested `def`; a non-literal default of a nested `def`;
- an `@extern` function used as a value; a static method, class method or
  property setter used as a value (`obj.m` without a call); `super()` inside a
  closure; `nonlocal`;
- `print` / `str` / f-string / `==` of a function value, a tuple `==` whose
  elements are function values;
- a class pattern whose class is unrelated to the subject's class; a case
  after `case Base():` on a `Base` subject (None would reach it in Python: the
  rule of ONO-0421 is kept).

Kept differences from CPython, each documented by its branch: `!r` / `repr` of
a str gives the plain text (ONO-0418); a default value is evaluated at each
call (ONO-0417); an overriding method is called with the default values and
parameter names of the method the static class of the receiver sees (ONO-0420).

### Tests

`win_test_mix_shapes` (classes x strings x tuples x keyword arguments),
`win_test_mix_calls` (function values and closures x keyword arguments x
tuples x `global` x classes), `win_test_mix_match` (`match` on a class
hierarchy x tuples x f-strings x closures). `tigr run` rejects each of them;
their expected files are what CPython 3.11 prints for the same file.

### For the branches still to merge

- Interpreter numbers continue at 95; register, dispatch group and decoder must
  agree. Node kinds 38..44, 60..61 and 4211..4218 and type kinds 5, 4211..4213
  are taken; `kind >= N_TUPLE and kind <= N_CHAIN` is the range of ONO-0417.
- Fields `a` / `b` / `c` of a node must hold a node index or a negative number:
  the tree walkers (`mark_used`, `walk_closures`, `subtree_lo`) follow every
  value >= 0.
- A new MIR instruction that names a function or a class must be added to
  `mir_reach`, or the pruning pass drops what it names.
- Decorators go through the `N_DECOLIST`; a new decorator is a new branch in
  `ffi_check_decorators` or `declare_method_kind`.
- Arguments of a call are pushed by `lower_call_args` (positional, keyword,
  defaults), fields are read and written as `Owner.field` (`lower_load_attr`,
  `lower_store_attr`).
- A statement form that assigns a variable must be added to `assigns_in` (the
  capture check) and to `collect_stmt`.
- The compiler's sources must stay acceptable to the Rust-hosted checker (bind
  `ast.kid1(...)` to a local before indexing `ast.nodes` with it: E0390), and
  they call `eprint`: a native `tigrc` older than the ONO-0418 merge cannot
  build them (the fixed-point script starts from the interpreted compiler, so
  it is not affected).

## ONO-0433: `tigrc run --native` (compile into memory and run there)

Since 2026-12-25 this is what `daomai run` does on Windows x64; `--interpret`
selects the interpreter, and so do `--timings` and `--mem-debug`. The text below
records the original work, when `run` interpreted.

`tigrc run --native [--path <dir>]... <input.tg> [arguments]` compiles the
program with the normal pipeline to the very image `tigrc <input.tg> -o x.exe`
would write (`win_build_image`, byte for byte), loads that image into the
compiler's own process and calls its entry point. No file is written. Plain
`tigrc run` is still the interpreter, unchanged (ADR-0021 decision 2: the
interpreter stays as the test oracle). Code: `native/win/memrun.tg` (new) and
one marked hook plus one import in `tigrc.tg`.

### How the image is placed and fixed up

The loader parses the PE32+ bytes, like the Windows loader, and refuses what
`pe_writer.tg` never produces (a data directory other than import, base
relocation and IAT; a section both writable and executable):

1. `VirtualAlloc(SizeOfImage)` read/write at an address the system chooses;
   headers and sections copied to their RVAs (zero-filled tails are already 0).
2. **Base dependence: none found.** Every reference of generated code to its
   own image is RIP-relative (`call_rip` / `lea_rip` / `load_rip` /
   `store_rip` / `push_rip` / `pop_rip` of `win_x64.tg`, code labels by
   `lea [rip+label]`); no `mov r64, imm64` holds an address and
   `pe_add_reloc64` is never called (the images already run under ASLR with
   an empty relocation block). So no change to the code generator was needed.
   The loader still applies `IMAGE_REL_BASED_DIR64` entries for
   `base - ImageBase`, so a later back end that declares absolute slots with
   `pe_add_reloc64` keeps working in memory.
3. Imports: `LoadLibraryA` per DLL, `GetProcAddress` per name (or ordinal),
   written into the IAT slots. `KERNEL32!GetCommandLineW` is bound instead to
   a stub (`lea rax, [rip+9]; ret` followed by a UTF-16 command line) in its
   own execute+read page.
4. `VirtualProtect` per section from its characteristics: code
   `PAGE_EXECUTE_READ`, `.rdata` / `.reloc` / headers `PAGE_READONLY`,
   `.data` / `.bss` `PAGE_READWRITE`. Pages are filled while read/write and
   made executable only afterwards: no page is ever writable and executable.
5. `FlushInstructionCache`, then a call of the entry point through an
   `@extern("C", indirect=True)` declaration.

### The program shares the process with the compiler

- **Exit status**: the generated entry ends with `ExitProcess(status)` (0, the
  argument of `sys.exit`, 70 for a trap); that ends the compiler's process
  with the program's status. Nothing is lost: the compiler writes stdout and
  stderr unbuffered (`WriteFile`) and has nothing open at that point.
- **Globals**: the program's runtime globals (`g_heap`, `g_stdout`) and its
  module globals live in its own `.bss` inside the new block, set by its own
  entry code; nothing is shared with the compiler's globals. Both use the
  process heap (`GetProcessHeap`), as two DLLs would.
- **Arguments**: everything after `<input.tg>` is the program's.
  `sys.argv` is `[<input.tg>, arguments...]`, the same as under `tigrc run`
  (the compiler itself finds its `rt/` folder from `sys.argv[0]`). The loader
  re-quotes the arguments (program name in quotes, the rest by the rules
  `win_rt_emit_argv` undoes) into the command line the stub returns.
- **Compiler memory**: the compiler's heap blocks (AST, MIR, the image list)
  are simply not freed; the process ends with the program.
- **Stack**: the program runs on the compiler's main thread, a few frames
  below where its own executable would start (same 2 MiB reserve).
- **Seen by the program, different from its executable**:
  `GetModuleHandleW(NULL)` / `GetModuleFileNameW` name `tigrc.exe`;
  `GetCommandLineA` (not used by the runtime) returns the compiler's command
  line; the compiler's DLLs are already loaded.

### Interpreter change

The compiler's own MIR now contains C calls, and `tigrc run` refused any
program with an instruction it does not know, so `tigrc run tigrc.tg` stopped
working. `mi_decode` (marked block) now skips `extern_c` / `callback_c`
declarations and decodes `call_c`, `call_c_indirect`, `c_str_args`,
`c_list_addr`, `callback_addr` and `call mem.*` to a stop that happens only
when reached: `tigrc run: C calls are not interpreted: <instruction>` on stderr,
status 70. `tigrc run tigrc.tg` again writes a compiler byte-identical to the
fixed point. The `win_test_ffi_*` programs stay skipped in `check_interp.ps1`.

### Checks

- `tests/check_memrun.ps1`: every program of `check_native_win.ps1` (with the
  `win_args_*` command lines), stdout bytes, stderr text and exit status of
  `tigrc run --native` against the executable from `tigrc -o`. Nothing is
  skipped: the FFI programs (other DLLs, callbacks through `qsort`, a COM
  object, a message-only window, winsock), the traps and `win_test_argv` pass.
- `tigrc run --native tigrc.tg <tigrc arguments> -o X.exe` writes an X.exe
  byte-identical to the fixed-point compiler.
- `win_memrun.tg` is part of the compiler's sources (`native\win_*.tg`, picked
  up by `check_selfhost_fixedpoint.ps1` without a change to the script).

### Measured (2026-12-02, this machine, wall seconds, median of 7)

Each column is a whole process run from start to exit, including compiling the
program: `tigrc run` (front end + MIR interpreter), `tigrc run --native` (front
end + back end + in-memory load + run), and `tigrc x.tg -o x.exe` followed by
`x.exe` (two processes, one file written). Compiler: the fixed-point `tigrc2.exe`
of this branch. Kernels: `ik.tg` of ONO-0428 (kernel 1 = integer mixing in
locals, kernel 2 = sieve in a list), copied into `.scratch`.

| Program | `tigrc run` | `tigrc run --native` | build + run exe |
|---|---|---|---|
| hello world (1 line) | 0.232 | 0.224 | 0.367 |
| `win_test_str_methods` | 2.877 | 2.684 | 2.844 |
| `win_test_class_exprtree` | 0.967 | 1.008 | 1.091 |
| `ik 1 3000000` | 5.187 | 0.206 | 0.333 |
| `ik 2 100` | 10.567 | 0.305 | 0.395 |
| `tigrc.tg` compiling itself | 50.617 | 2.967 | 3.052 |

Where the program does little, compiling dominates and the three are close
(`--native` saves the second process start and the file write); where it
computes, `--native` runs at the speed of the executable. The rows are single
measurements of one machine under no other load, not a benchmark report.

### Known limits

- Dynamic code: a process mitigation policy that forbids it (Arbitrary Code
  Guard, `ProhibitDynamicCode`) makes the `VirtualProtect` to execute fail:
  `tigrc run --native: VirtualProtect failed`, status 1 (reasoned, not tested).
  Antivirus software may inspect or block executable private memory; none did
  on the test machine.
- No unwind data (as for the executables): a hardware fault in the program
  ends the compiler's process with the fault's status, like the executable
  (reasoned; no test program faults).
- Windows x64 only.

### What the next steps need from this loader

- **Permissive (Python-like aliasing) semantics**: nothing from the loader;
  they are front-end and runtime matters, and the loader runs whatever image
  the back end makes.
- **Tracebacks with source lines**: a table from code offsets to `file:line`
  produced by the code generator and kept by the compiler (it is still in
  memory: no file format needed), plus `.pdata`/unwind data or a frame-pointer
  walk; the loader would register the table with `RtlAddFunctionTable` for
  the block and install a vectored exception handler that maps a faulting RIP
  minus `base` to a line.
- **A REPL**: loading more than one image into one process: the runtime state
  (`g_heap`, `g_stdout`, module globals) must move out of each image into a
  shared block passed to later images, and the entry must return instead of
  calling `ExitProcess` (an entry variant from `win_rt_emit_entry`); the loader
  already returns the entry address and keeps nothing global.
- **Caching**: the image bytes are already the cache unit; a cache keyed by the
  hash of the sources and the compiler would hand `memrun_load` the stored
  bytes and skip the front end. Relocation is position-independent already.
- **Lazy compilation**: needs stubs in the image that call back into the
  compiler (an `@callback` of tigrc) to compile a function on first call and
  patch its slot; the loader would have to keep a writable (not executable)
  table of function addresses, since code pages stay read+execute.
- **Linux**: a separate loader (`mmap` / `mprotect`, no import table: the
  runtime's system calls would be direct or resolved from libc via `dlsym`),
  for the ELF back end of the `work` branch.

## ONO-0431: the SSA back end, milestone 1 (2026-12-02)

A second back end beside the stack back end described above. It compiles one
function at a time through an SSA IR, a machine IR for x86-64 and a
linear-scan register allocator, still without LLVM, Cranelift, C or an
assembler: the bytes come from `X64Asm` (win_x64.tg) as before. It is **off
by default**. Without `--backend=ssa` the compiler writes exactly what it
wrote before (the 88 test images of `main` 3a7b30c are byte-identical).

### Selecting it, and looking inside

| Option of `tigrc` | Effect |
|---|---|
| `--backend=ssa` | functions are compiled by the SSA back end; a function it cannot handle is compiled by the stack back end |
| `--backend=stack` | the default |
| `--backend-stats` | one line `backend: N of M function(s) compiled by the SSA back end (B bytes of code), K by the stack back end; ...` and one line `backend: stack: <function>: <reason>` per function that fell back |
| `--ssa-dump=<function>` | prints, for that one function (MIR name, e.g. `kernel_mix`, `Parser.parse_stmt`, `Circle.__init__`): the SSA as built, the SSA after the clean-ups, the machine IR, and the machine IR with the allocation (`r7@r9` = virtual register 7 in r9, `r3@[rbp-24]` = in a slot), the frame, and every live interval with its weight |
| `--ssa-no-inline` | `xs[i]` and `xs[i] = v` are calls of the run-time routines, as in the stack back end (to tell a fault of the inline code from one elsewhere) |
| `--ssa-checked-int` | `+`, `-`, `*` and unary `-` on `int` trap on overflow and `INT_MIN // -1` traps (`INT_MIN % -1` is 0): the meaning ONO-0424 gives them. Off in this tree, where the stack back end wraps; see "For the branches still to merge" |
| `--ssa-range=<lo>:<hi>` | only the functions number lo .. hi-1 (program order, from 0) go through the SSA back end: halving this range finds a miscompiled function |

```
tigrc prog.tg -o prog.exe --backend=ssa --backend-stats --ssa-dump=kernel_mix
```

### The pipeline

| File | Step |
|---|---|
| `ssa_ir.tg` | the IR (`SsaFn`), the options and tables of the back end (`SsaBackend`), the dump |
| `ssa_build.tg` | stack MIR -> SSA, by abstract interpretation of the operand stack and the local slots |
| `ssa_opt.tg` | parameter pruning (copy propagation), constant folding, dead-code elimination |
| `x64_mir.tg` | machine IR (`XmFn`) and instruction selection |
| `x64_regalloc.tg` | liveness, live intervals, linear scan |
| `x64_emit.tg` | frame, moves, encoding, cold trap blocks |
| `ssa_driver.tg` | options, the per-function driver, the statistics |

The hooks: `tigrc.tg` (options, report), `win_pe.tg` (`WinBuild.ssa`),
`win_codegen.tg` (`win_cg_ssa_begin`, and one `if not ssa_backend_function(...)`
in front of `win_cg_body`), each marked `ONO-0431`. The SSA files cannot import
win_codegen.tg (it imports them, and import cycles are errors), so the tables
of `WinProgram` they need are copied into `SsaBackend` once per program.

**The IR.** Flat integer arrays, one `SsaFn` per function. A value is the
number of the instruction that defines it. Types are `i64`, `bool`, `ptr`,
`any` (documentation in this milestone: every value is one 64-bit word).
Control flow is a CFG whose blocks have parameters instead of phi
instructions: `jump b(args)`. A conditional `br` has no arguments and both its
successors have one predecessor (an edge block holding the `jump`, and the
fall-through block), so there are no critical edges. `load x` / `store x` of
the MIR produce no instruction: the builder tracks which value each variable
holds. A label block gets a parameter for every variable assigned anywhere in
the function and for every operand-stack slot live across the label; the
pruning pass then removes those that are the same value on every path.

**The clean-ups.** Parameter pruning to a fixed point; folding of constant
operations and comparisons and of `x+0`, `x-0`, `x*1`, `x*0`, `x|0`, `x^0`,
`x&0` (a fold whose result could leave the 64-bit range is not done); a branch
on a constant is resolved in the builder; mark-and-sweep dead-code elimination
in which an argument of a jump is live only if the parameter it feeds is live.
No loop optimisation, no inlining, no range analysis.

**The machine IR and selection.** Virtual registers; an operand is a virtual
register or a constant that fits 32 signed bits (larger constants are
materialised with `mov r, imm64`). A compare whose only use is the branch that
ends its block becomes `cmp` + `jcc`; a branch on a bool becomes
`test r, r` + `jnz`; a block argument list becomes one parallel move at the end
of the predecessor.

**Register conventions.**

| Registers | Use |
|---|---|
| rax rcx rdx r8 r9 r10 | allocatable, destroyed by calls |
| rbx rsi rdi r12 r13 r14 | allocatable, saved in the prologue of a function that uses them (and only those it uses) |
| r11 | the emitter's scratch register, never allocated |
| r15 | reserved for the per-thread run-time context (ADR-0020): never allocated, never written |
| rbp, rsp | frame pointer, stack pointer; rsp does not move after the prologue and is 16-byte aligned at every call |

Fixed uses: arguments 0..3 in rcx, rdx, r8, r9, argument j >= 4 in `[rsp + 8*j]`
(above the 32 bytes of shadow space), the result in rax; `idiv` takes rdx:rax and destroys
both; a variable shift count is in cl; the checked `<<` also uses rax and rdx.
The allocator keeps a value that lives across such an instruction out of the
registers it destroys. Intervals are single ranges without holes and are not
split: a value is in one register or in one frame slot for its whole life.
When no register is free, the value with the smallest weight (uses and
definitions, times 10 per enclosing loop) goes to memory. A parameter that goes
to memory stays in its home slot `[rbp + 16 + 8*i]`. The frame:

```
push rbp ; mov rbp, rsp ; sub rsp, frame
[rbp - 8*(k+1)]   the k-th callee-saved register the function uses
below             one slot per value that lives in memory
[rsp ...]         32 bytes of shadow space and the outgoing stack arguments, if the function calls
```

Both back ends use the same calling convention, value layouts and run-time
routines, so functions compiled by either call each other, and a function
value or a callback may point at either.

### What is compiled, what is left to the stack back end

Compiled: `load`, `store`, `store_global`, `pop`, the constants, `label`,
`jump`, `branch_false`, `branch_true`, `return`; integer arithmetic,
comparisons, bit operations and shifts; `call` of a user function, of a
constructor (with an inherited `__init__`), of `print`, `str`, the `fs.*`
routines and `sys.exit`; `get_attr` / `set_attr`; every `str_*`, `list_*`,
`dict_*` and `tuple_*` instruction main has today; `fn_make`, `fn_env`,
`fn_call`; `u32_from_int`, `u64_from_int`, `u64_to_int`; `instance_of`;
`sys_argv`.

Left to the stack back end, the whole function (reason printed by
`--backend-stats`):

- `call_virtual` (a method call through the dispatch stub);
- the wrapping shifts `u32_wshl`, `u32_wshr`, `u64_wshl`, `u64_wshr`;
- the FFI: `call_c`, `call_c_indirect`, `c_str_args`, `c_list_addr`,
  `callback_addr`, every `call mem.*`;
- **any instruction this back end does not know**, a call of a name it cannot
  resolve, an operand stack it cannot follow. A new MIR instruction therefore
  needs no change here to stay correct: the functions that use it fall back.
- The module-level code is always compiled by the stack back end.

Numbers of 2026-12-02: the 91 test programs have 691 functions, 582 compiled by
the SSA back end (109 left: 38 `call_virtual`, 63 FFI, 8 wrapping shifts); the
compiler itself has 906, of which 905 are compiled here (`mi_trap_u64_to_int`
uses `u64_wshl`).

**Meaning kept.** Every instruction means what win_codegen.tg makes it mean:
the same run-time routines, the same traps with the same messages and status
70 (division by zero, index out of range, negative shift count, overflow in
`<<`, the `u32()` / `u64()` / `int()` range checks, field or method of None),
the same order of evaluation. `+`, `-`, `*` and unary `-` on `int` wrap around
without a check, because that is what the stack back end and MIR.md of this
tree define, and `INT_MIN // -1` is a hardware fault in both back ends.

**Checked arithmetic is implemented and switched off.** With
`--ssa-checked-int` every `add`, `sub`, `imul` and `neg` that comes from
`iadd` / `isub` / `imul` / `ineg` is followed by `jo` to a cold trap block (the
instruction that set the flags is always the arithmetic itself; `lea` is never
used for an addition), such an instruction is kept even when its result is
unused, constant folding never folds an operation whose result leaves the
64-bit range, and a divisor of -1 is handled before `idiv`. This is the
behaviour ONO-0424 (branch `sh/sized`) gives the stack back end. In this tree
the four traps print the one overflow message that exists
(`trap: integer overflow in '<<'`). Checked with the option: the compiler
still reaches its fixed point (S1 == S2 == S3, 605,184 bytes against 586,752
without the checks) and 89 of the 91 test programs behave as under the stack
back end; `win_test_fstr_spec` and `win_test_str_convert` stop with the trap
at the lines that format `-9223372036854775807` and `INT_MIN`: the
int-formatting code of this tree overflows on those values and relies on the
wrap-around (which operation it is was not looked at).

**Inline list operations.** `xs[i]` and `xs[i] = v` are inline code: an
index below zero has the length added, an unsigned compare against the length
branches to the function's cold `trap: index out of range` block, and the
element is read or written through the store pointer (`--ssa-no-inline` calls
the routines instead). `len` of a list, str or dict is one load. Each kind of
run-time error has one cold block at the end of the function.

### Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\check_ssa.ps1 [-Compiler <tigrc.exe>] [-SelfCompile] [-NoPrograms] [-Only <name>,...] [-SsaOptions <option>,...]
```

Part 1 builds every program of `check_native_win.ps1` twice with the same
compiler (default, `--backend=ssa`), runs both and requires the same stdout
bytes, stderr text and exit status. Part 2 (`-SelfCompile`) builds the
compiler with `--backend=ssa` (S1), lets S1 build itself the same way (S2) and
S2 again (S3), and requires S1 == S2 == S3, S1 with the default back end to
reproduce the stack-built compiler byte for byte, and S1 and the stack-built
compiler to write identical images for every test program with either back
end. `-SsaOptions --ssa-no-inline` (or any other option of the back end) repeats
the comparison with that option on every `--backend=ssa` command line (91 of
91 with `--ssa-no-inline`). Run of 2026-12-02:

```
SUMMARY programs=91 pass=91 fail=0; functions ssa=582 stack=109
SSA-SELFCOMPILE-OK S1 == S2 == S3: 586752 bytes, sha256 981cc677e46e1222b3469f7e8e41fb8eb28fab131f554c15800bca524d9c4d7e; D == A (860160 bytes); 905 of 906 function(s) compiled by the SSA back end (525451 bytes of code), 1 by the stack back end; the module-level code always by the stack back end; test programs identical=91 different=0 (each with both back ends); S1 2.0 s, S2 1.2 s, S3 1.3 s, D 1.2 s
```

`win_test_ssa_regs.tg` (register pressure, argument shuffles, rotations at a
loop latch, division and shifts in every operand position, inline list
operations), `win_test_ssa_trap_get.tg` and `win_test_ssa_trap_set.tg` (the
inline bounds checks inside a function) were added to the common test list.

Measurements (three kernels on one thread against the stack back end and a
Rust control, compile time and size of the compiler under both back ends):
`benchmarks/results/self-hosted/2026-12-02-ono-0431-ssa-backend-m1.md` of the
control repository.

### Limits of milestone 1

- Live intervals have no holes and are never split, so a value that is live
  across a call occupies a callee-saved register or a slot for its whole life,
  and a loop-carried variable costs one register move per iteration at the
  latch. Frame slots are not shared between values.
- Loops are not rotated (each iteration takes the compare at the top and a
  jump back), nothing is hoisted out of a loop (a constant above 32 bits is
  materialised where it is used), and there is no strength reduction: `x % 8`
  is an `idiv`.
- Bounds checks, None checks and the list header loads are repeated at every
  access.
- A frame above 4 KB gets no stack probe (the stack back end has none either).
- The back end allocates a fresh `SsaFn` and `XmFn` per function and frees
  nothing, like the rest of the compiler.

### For the branches still to merge

- A new MIR instruction is safe without a change (fallback). A change in the
  **meaning of an instruction this back end already compiles** is not: if
  `call`, `get_attr`, `return`, the list or string instructions, or the
  function prologue of win_codegen.tg gain a step (a pending-exception check
  after a call, a reference count, a different trap), ssa_build.tg must gain it
  too or reject the function. The two cases known today follow.
- **ONO-0424 (`sh/sized`)** makes `iadd`, `isub`, `imul`, `ineg` trap on
  overflow and `INT_MIN // -1` trap. When it is merged: set
  `SsaBackend.checked_int` to 1 in `SsaBackend.__init__` (ssa_ir.tg) and return
  the four messages of win_sized.tg (`e.sx_msgs[0..3]`) for the kinds
  `XE_T_OVF_ADD` .. `XE_T_OVF_DIV` in `xe_trap_message` (x64_emit.tg). Until
  then `--backend=ssa` would wrap where the stack back end traps;
  `check_ssa.ps1` shows it on every overflow test of that branch. The `fx_*`,
  `cmp_u*` and `bytes_*` instructions fall back by themselves.
- **ONO-0419 (`sh/exceptions`)** turns the division, modulo and shift-count
  errors of the stack back end from `win_rt_fail_with` into `win_rt_raise_with`
  (another message, status 1): the cold blocks of x64_emit.tg (`XE_T_DIV`,
  `XE_T_SHIFT`) must do the same, and `check_ssa.ps1` shows the difference on
  `win_test_trap_div` and `win_test_trap_shift` until they do. The `exc_*`
  instructions are separate MIR instructions, so every function that raises,
  catches or checks after a call falls back by itself.
- `win_cg_program` has one more parameter (`ssa: SsaBackend`) and its
  per-function loop one more `if`; `WinBuild` has one more field. A merge that
  rewrites those lines must keep the three marked hooks.
- A new table in `WinProgram` that the meaning of an existing instruction
  depends on must be copied in `win_cg_ssa_begin`.
- New run-time routines must keep the convention the allocator relies on:
  rbx, rsi, rdi, r12, r13, r14 preserved, r15 untouched.
- The fixed-point script lists the compiler's sources by pattern
  (`native\win_*.tg`, `native\ssa_*.tg`, `native\x64_*.tg`).
## ONO-0419: exceptions

`raise`, `try` / `except` / `else` / `finally` and `assert` in the self-hosted
compiler. The scheme, the five new instructions (`exc_throw`, `exc_check`,
`exc_label`, `exc_take`, `exc_match`) and the computation of which functions
can raise are in `../MIR.md`, section "ONO-0419: exceptions". The native back
end and the interpreter (`tigrc run`) implement all five. (ONO-0429: exception
classes are ordinary classes, the built-in ones are `runtime/exc.tg`; `exc_new` is
gone, `eprint_str` is the instruction of ONO-0418.) The oracle is `tigr run`;
where the Rust-hosted
compiler rejects what `planning/specs/error-handling-g2.md` describes, the
document was followed (marked "document" below).

### What is supported

- `raise E(message)`, `raise E()`, `raise E` (the class alone), `raise e` (a
  variable or any expression whose type is an exception class), and a bare
  `raise` inside an `except` clause.
- `try` with any number of `except` clauses, `else` and `finally`, nested to
  any depth, in functions, methods and at the module level: `except E`,
  `except E as e`, `except (A, B)`, `except (A, B) as e`, bare `except:`. A
  clause catches the listed classes and their subclasses.
- `return`, `break` and `continue` that leave a `try` through its `finally`
  (the return value is computed first, then the `finally` bodies run,
  innermost first); an exception raised in a handler or in a `finally` body
  replaces the one on its way.
- The 23 built-in exception classes with the hierarchy of the Rust-hosted
  compiler (`tigr_hir` `BUILTIN_EXCEPTIONS`): `BaseException` > `SystemExit`,
  `KeyboardInterrupt`, `Exception`; `Exception` > `ArithmeticError`
  (`ZeroDivisionError`, `OverflowError`), `AssertionError`, `EOFError`,
  `LookupError` (`IndexError`, `KeyError`), `OSError` (`FileNotFoundError`,
  `PermissionError`), `RuntimeError` (`NotImplementedError`), `StopIteration`,
  `TypeError`, `ValueError` (`UnicodeError`), `AttributeError`, `NameError`.
- User classes: `class MyError(Exception): pass`, and subclasses of user
  exception classes. `str(e)` and `print(e)` give the message.
- (document) The variable of `except E as e` is the exception object, of type
  `E` (for a tuple: the nearest common base class). An exception class may
  declare fields and methods and define `__init__`, which must call
  `super().__init__(...)` once, as a statement of its own; a subclass without
  `__init__` is constructed with the arguments of the `__init__` it inherits.
  An exception can be made, stored, passed and raised later. `try` / `raise`
  work next to module-level lists and objects.
- Run-time errors that are exceptions, catchable, with the interpreter's
  messages: `//` by zero (`ZeroDivisionError: integer division or modulo by
  zero`), `%` by zero (`ZeroDivisionError: integer modulo by zero`), a negative
  count in `<<`, `>>`, `wrapping_shl`, `wrapping_shr` (`ValueError: negative
  shift count`).
- An exception that nobody catches: the `finally` blocks on the way run,
  `<Class>: <message>` (`<Class>` alone for an empty message) goes to stderr,
  the exit status is 1.
- `assert cond` and `assert cond, message`: a failure is a trap, not an
  exception, exactly as in the Rust-hosted compiler: `trap: assertion failed`
  or `trap: assertion failed: <message>` on stderr, exit status 70, no handler
  and no `finally` runs.
- `eprint(s)`: the str and a newline to standard error (a built-in of the
  Rust-hosted compiler too). The interpreter needs it to report an uncaught
  exception, so `interp/mir_interp.tg` calls it: a native `tigrc.exe` built
  before this section cannot compile the compiler's sources any more; run
  `check_selfhost_fixedpoint.ps1` once (stage 1 under `tigr run`) to get one
  that can.

### What changed for existing programs (exit status 70 -> 1)

The interpreter is followed; each change:

| What | Before | Now (= `tigr run`) |
|---|---|---|
| `//` by zero, uncaught | `trap: division by zero`, 70 | `ZeroDivisionError: integer division or modulo by zero`, 1 |
| `%` by zero, uncaught | `trap: division by zero`, 70 | `ZeroDivisionError: integer modulo by zero`, 1 |
| negative count in `<<` `>>` `wrapping_shl` `wrapping_shr`, uncaught | `trap: negative shift count`, 70 | `ValueError: negative shift count`, 1 |
| `ord(s)` with `len(s) != 1` | `trap: unsupported operand type`, 70 | `TypeError: ord() expected a character`, 1 (not catchable, as in the interpreter) |
| `chr(n)` with `n < 0` or `n > 0x10FFFF` | `trap: unsupported operand type`, 70 | `ValueError: chr() arg not in range(0x110000)`, 1 (not catchable, as in the interpreter) |

Files: `tests/win_expected_win_test_trap_div.txt` / `.exit` and
`tests/win_expected_win_test_trap_shift.txt` / `.exit` are gone from the
native check (both programs are compared with `tigr run` now, exit 1); the
four files live on as `tests/wasm_expected_win_test_trap_div.*` and
`tests/wasm_expected_win_test_trap_shift.*`, because the WebAssembly back end
still traps with 70 and `check_wasm.ps1` prefers a `wasm_expected_` file. The
header comments of `win_test_trap_div.tg` and `win_test_trap_shift.tg`, the
two rows of the results table above and two sentences ("Runtime errors ...",
"Shift rules ...") say the new behaviour.

Everything else stays a trap with status 70, as in the interpreter: a list or
str index out of range, `list.pop()` of an empty list, a missing dict key, a
`<<` that does not fit, `u32()` / `u64()` / `int()` out of range, a file that
cannot be opened. (`chr(n)` for 128..0x10FFFF is still the trap of the
byte-string model.) `sys.exit(n)` ends the process at once; no `finally` runs
and `except SystemExit` does not see it, as in the interpreter.

### What is rejected (compile error `file:line: message`)

- `with` (the Rust-hosted compiler does not handle it reliably); `raise ...
  from ...` (deferred there too, E0390).
- A bare `raise` outside an `except` clause (E0604); `return`, `break` or
  `continue` that would leave a `finally` block (E0607); an `except` clause
  that can never run because earlier clauses catch all its classes, a class
  listed twice in one clause (E0603); a bare `except:` that is not last; a
  clause type or a raised value that is not an exception class or instance;
  `try` without `except` and `finally`; `else` without `except`.
- A constructor call with more than one argument or a non-`str` argument for
  a class without `__init__`; a message for a `KeyError` class; raising a
  `SystemExit` or `KeyboardInterrupt` class (all as the Rust-hosted compiler).
- The variable of `except ... as` used after its clause (E0201 there:
  `undefined name`).
- An `__init__` of an exception class that does not call
  `super().__init__(...)` exactly once at the top level of its body.

### Gaps

- (ONO-0429: the inheritance gap of the ONO-0419 branch is closed. Exception
  classes are classes of ONO-0420: inherited fields and methods, overriding,
  `isinstance`, a `Sub` value where a `Base` is declared, a `__str__` of the
  program's own.)
- `e` has no `args`, no `repr`, no `__traceback__`; `OSError` has no `errno`;
  `KeyError` has no key. No traceback is printed for an uncaught exception,
  only the last line of what the interpreter prints.
- Nothing is freed when an exception passes (nothing is freed at all in this
  run time); `../MIR.md` says where drops will go.
- The WebAssembly back end and `ir_bridge.rs` do not know the `exc_*`
  instructions.

### Tests

All compared with `tigr run` (stdout and exit status) unless noted; the Rust
path (`ref`) compiles none of them correctly, so the verdict is `DIFF-REF`.

| Program | What it checks | Exit |
|---|---|---|
| `win_test_exc_forms` | every form of `raise` and `except`, `else`, `finally`, the built-in hierarchy clause by clause, re-raising, nesting (69 lines) | 0 |
| `win_test_exc_finally` | order of `finally` blocks; `return` / `break` / `continue` through one or several; exceptions from handlers and `finally` bodies; unwinding a recursion (78 lines) | 0 |
| `win_test_exc_runtime` | `//`, `%`, `<<`, `>>`, wrapping shifts: caught in the same function, through calls and methods, in the middle of an expression, in augmented assignments, at the module level (53 lines) | 0 |
| `win_test_exc_calls` | exceptions through call levels, methods, recursion, loops with a handler, a function with a handler that is never under a `try` (24 lines) | 0 |
| `win_test_exc_parser` | a calculator (tokenizer, recursive-descent parser, variables) that reports lexical, syntax, name and arithmetic errors through exceptions (17 lines) | 0 |
| `win_test_exc_uncaught_raise` | an uncaught user exception through two `finally` blocks and a handler for another class | 1 |
| `win_test_exc_uncaught_plain` | `raise ValueError` in a program without `try` | 1 |
| `win_test_exc_uncaught_under` | the same failing function called under a `try` and without one | 1 |
| `win_test_exc_uncaught_finally` | an exception raised in a `finally` block replaces the one from the handler | 1 |
| `win_test_exc_uncaught_mod`, `_wshift` | `%` by zero, negative wrapping shift count, uncaught | 1 |
| `win_test_exc_uncaught_ord`, `_chr` | `ord("ab")`, `chr(-5)`: exit 1 although a matching handler surrounds them | 1 |
| `win_test_trap_div`, `win_test_trap_shift` | (existing) `//` by zero and negative shift count, uncaught | 1 |
| `win_test_exc_assert`, `win_test_exc_assert_bare` | assertions that hold; a failing one inside `try` / `except AssertionError` / `finally` | 70 |
| `win_test_exc_fields` | (document; expected file) fields, methods, `__init__` with `super().__init__`, inherited `__init__`, the caught object and its fields, module-level lists | 1 |
| `win_test_exc_eprint` | `eprint` next to `print` (stderr is compared by `check_interp.ps1`) | 0 |

### Where the Rust-hosted compiler and the documents disagree

| Subject | `planning/specs/error-handling-g2.md` | Rust-hosted compiler | Here |
|---|---|---|---|
| missing dict key, `int("x")`, `list.pop()` of an empty list | exceptions (`KeyError`, `ValueError`, `IndexError`) | traps, status 70, not catchable | traps (the oracle decides the output of every test) |
| `assert` | `AssertionError` | trap, status 70 | trap |
| `ord` / `chr` out of domain | exceptions | status 1 with an exception message, but no handler catches them | as the compiler |
| `sys.exit` | `SystemExit`, catchable, `finally` runs | ends the process at once | as the compiler |
| exception classes with fields, methods, `__init__` | allowed (2.3) | E0390: the body must be `pass` | allowed |
| `except E as e` | `e` is the instance | `e` is a `str` usable in `print(e)`, `str(e)`, `raise e` only; a second clause in a nested `try` may not reuse the name | instance, one variable per clause |
| `raise ... from`, `with` | specified | E0390 / unreliable | rejected |
| `try` / `raise` in a program with a module-level list, set or object | no such rule | E0390 | allowed |
| `finally` inside `finally` | no such rule | E0390 | allowed |

## ONO-0423: collections (lists, dicts, range, comprehensions, built-ins)

(Merged by ONO-0429; what changed in the merge is marked.)

Accepted now (native code, `tests/win_test_coll_*.tg`):

- `for` over `range(n)`, `range(a, b)`, `range(a, b, step)` with a negative or
  variable step, without a list; `list(range(...))`, and `range(...)` as the
  argument of `len sum min max sorted reversed any all`.
- Lists: `append insert remove index count reverse sort extend pop pop(i) copy
  clear`; `sort` is a stable merge sort on int, str, bool; `+`, `* int`
  (either side), `+=`, `*=`; `del xs[i]`, `del xs[a:b]`; slices with a step
  and negative indices (lists and str); slice assignment without a step; `==`
  / `!=` (nested); `in` / `not in` for every element type (objects and `None`
  by identity); `print` of lists of int, bool, str and nested lists (str items without quotes, as
  `tigr run` prints them; CPython quotes them).
- Dicts: keys `str`, `int`, `bool`, any value type; `get(k, default)`,
  `get(k)` when the value type is a class (gives `None`), `keys()`,
  `values()`, `pop(k[, default])`, `setdefault`, `update`, `clear`, `copy`,
  `del d[k]`, `for k in d`, `==`; insertion order kept; a repeated key in a
  display keeps the last value.
- Built-ins: `min`/`max` (several arguments or one list; int, bool, str),
  `sum(xs[, start])`, `abs`, `any`, `all`, `sorted`, `reversed`, `len` of str,
  list, dict, `bool(x)`, `list(str)`, `list(xs)`; truth values of int, str,
  list, dict and `None` in conditions and with `not`.
- List comprehensions (conditions, several `for`), dict comprehensions, over
  lists, `range`, str and dicts.
- ONO-0429: `d.items()` is a list of `(key, value)` tuples (ONO-0417): `for k, v in
  d.items()`, `sorted(d.items(), key=...)`, indexing, `len`; `for k, v in pairs` in a
  comprehension unpacks tuples.
- ONO-0429: `key=` of `sorted`, `list.sort`, `min`, `max` takes any function value of one
  parameter (ONO-0421: a def, a lambda, a closure, a variable holding one) whose result is
  int, str or bool; the elements themselves may then be of any type (objects, tuples).
  `reverse=` of `sorted` / `sort` takes a bool; equal elements keep their order in both
  directions, as in Python.

Rejected with `file:line: message`: sets and set comprehensions (no set type
in the language documents); `get(k)` without
a default when the value type cannot hold `None`; `<` etc. on lists; slice assignment or `del` with a step;
`print` of dicts and of lists of objects, tuples or dicts; `range(...)`, `d.keys()`,
`d.values()` as general values (only in the positions listed above); dict
keys other than str/int/bool; `==`, `in`, `index`, `count`, `remove`, `sort` without `key=`,
`min` / `max` without `key=` on lists of tuples or of function values (the routines compare
words; a tuple needs a comparison by content); a built-in such as `len` as the value of
`key=` (write `lambda s: len(s)`); a closure made inside a comprehension that captures the
comprehension's target (E0404: the target is assigned again for the next element).

Run-time errors (exit status 70, message on stderr): index out of range,
missing key (`d[k]`, `del d[k]`, `pop(k)`), `remove`/`index` of an absent
value, `pop` from an empty list or with an index out of range, `min`/`max` of
an empty list, `range` step 0. ONO-0429: these stay traps after the merge with the
exceptions of ONO-0419 (as the index and key errors of the native runtime do): `except
IndexError` / `KeyError` / `ValueError` does not catch them.

Run-time routines live in `../rt/collections.tg`, loaded on demand like `../rt/str.tg`
(`TypeChecker.require_rt("collections")`; see "How to add an rt file"). ONO-0429 removed
the copy of that file inside `pipeline.tg` and `rt/embed_rt.ps1`. How one routine serves
every element type: `../MIR.md`, section ONO-0423.

Disagreements with `tigr run` (the Rust-hosted evaluator) met while writing the
tests:

| `tigr run` | Self-hosted native |
|---|---|
| rejects (E0390/E0290 "planned for G2"): `insert remove extend pop(i) copy`, list `+`/`*`, list `==`, `list()`, int/bool dict keys, every dict method, `d[k] += v`, `del d[k]`, `del xs[a:b]`, slice assignment, str slices with a step, `min`/`max` of str, `any` on `list[int]`, truth value of a list or dict, dict comprehensions, comprehensions over str or dict, `sum(xs, start)` | accepted (expected output from CPython 3.11 in `win_expected_*.txt`) |
| `[2] in [[1], [2]]` is `False` | `True` |
| `print(grid[0])` of a nested list: internal compiler error; `print(d)`: internal error; a slice used as a temporary: E0406 | works / rejected with a message (`print(d)`) |
| `range(..., 0)` ends with `ValueError`, status 1 | trap, status 70 (`win_test_coll_trap_range`) |
| comprehension variables are visible after the comprehension | the same (CPython: they are not) |

Interpreter (`tigrc run`, ONO-0425): every instruction above is implemented in
`interp/mir_interp.tg` (opcodes 99..106 after ONO-0429); its dicts keep the entries in
insertion order (`Machine.dkeys` / `dvals`) with the `"<n>:<key text>"` table as an index,
and the key kind (str or int/bool) is fixed by the first typed operation.

## Fixed-width integers, bytes, byte buffers (ONO-0424)

(Merged by ONO-0429; what changed in the merge is marked.)

- **`int` overflow traps natively** as in `tigr run`: `+ - *`, unary minus and
  `-9223372036854775808 // -1` print `trap: integer overflow in '+'` (`'-'`,
  `'*'`, `'//'`) and end with status 70; `MIN % -1` is 0. Each check is one
  `jo` after the instruction (a `jcc` to a per-message stub that loads the
  message and jumps to the existing trap exit), so the fast path stays branch-not-taken.
- **Fixed-width types** `u8 u16 i8 i16 i32 i64 usize isize` (with `u32 u64`):
  checked `+ - * // % << >>` and unary minus, `wrapping_add/sub/mul/neg/shl/shr`,
  `saturating_add/sub/mul`, `wrapping_into(T)`, `cast_signed()`,
  `cast_unsigned()`, `W(x)` conversions with a range trap, unsigned order of
  `u64` / `usize`, integer literals in typed slots (`k: u32 = 200`,
  `xs: list[u8] = [1, 2]`, `xs.append(7)`, `buf[i] = 9`). Values are kept
  canonical (sign- or zero-extended) in one 64-bit word.
- **`b"..."`** literals (len, index, slice, `+`, `==`, order) and **byte
  buffers**: `bytearray(n)` (a `list[u8]`), `resize`, `fill`, `copy_from`
  (overlap-safe), `read_` / `write_` `{u16,u32,u64,i16,i32,i64}_{le,be}` on any
  list of an integer type.
- New back-end module `win_sized.tg` (messages, the stubs and the routines
  `buf_read` / `buf_write` / `fill` / `copy` / `resize`, emitted once per
  image); `win_codegen.tg`, `win_runtime.tg` and `win_pe.tg` only gained hooks
  (blocks marked `ONO-0424`). Instructions: `../MIR.md`, "Added by ONO-0424".
- Tests: `tests/win_test_int_*.tg` (limits, arithmetic, wrapping / saturating
  families, 16 trap programs) and `tests/win_test_bytes_*.tg` (buffers in both
  byte orders, literals, CRC-32 / FNV-1a / xorshift64 / a little-endian record
  reader-writer, 7 trap programs); every one equals `tigr run` in output and
  exit status. ONO-0429: `tests/win_test_mix2_sized.tg` (fixed-width fields of objects,
  tuples and lists and dicts of fixed-width values, comprehensions, `key=`, function values
  and closures over `u8`, a `bytearray` in an object, `try` / `except` / `finally` around
  it).
- Not done: `Array[T, N]`, `rotate_left/right`, `checked_*` / `overflowing_*`
  (rejected by `tigr run` too; ONO-0429: tuples exist now, `overflowing_*` could return
  one, it is still rejected with a message), `print` / `str` of fixed-width values
  (likewise), packed byte storage (a `bytearray` element is an 8-byte slot; ONO-0422 takes
  its address as the slot pointer at offset 24 of the list header), fixed-width dict keys
  (`dict[u32, V]` is rejected, as in `tigr run`: keys are `str`, `int`, `bool`), `sort` /
  `sorted` / `min` / `max` of `u64` / `usize` lists without `key=` (the routines of
  `runtime/collections.tg` compare signed words, which is the order of every other fixed-width
  type; ONO-0429 accepts those).
- Differences from `tigr run`: byte-buffer trap messages are fixed texts
  without the offset / length numbers; a negative shift count of a fixed-width shift
  (`fx_shl` .. `fx_wshr`) ends with 70 (the interpreter raises an exception, status 1).
  ONO-0429: on `int` (and the `u32` / `u64` wrapping shifts of ONO-0409) a negative
  count is the `ValueError` and a zero divisor of `//` / `%` the `ZeroDivisionError` of
  ONO-0419; on a fixed-width type both are traps (status 70), which `except` does not
  catch.
- `tigrc run` (`interp/mir_interp.tg`, opcodes 107..138 after ONO-0429) executes all of
  these instructions, with 64-bit wrapping / unsigned helpers that never overflow a host
  `int` (host `int` arithmetic traps now; `u64_wshl` no longer multiplies). ONO-0429: every
  trap is written with `eprint` (ONO-0418) from the message table of `win_sized.tg`
  (`mi_fx_fail`), so stderr and the exit status equal the native executable's for all of
  them (the branch had nine traps with a nearby message). A `bytes_const` is made into a
  host string with `chr()`, one character per UTF-8 sequence (`chr()` covers
  all code points natively on main now), so bytes 80..FF work too (`tests/win_test_bytes_high.tg`); a
  constant that is not UTF-8 cannot come from a literal and would stop `tigrc run` with
  "unsupported instruction".

## ONO-0416: floating point (`float`, `math`)

(Merged by ONO-0429; what changed in the merge is marked.)

`float` is an IEEE-754 binary64; a value is its 64 bits in an ordinary value
slot. Code: marked blocks `ONO-0416` in `pipeline/core.tg` (lexer,
parser, loader, checker `float_*`, lowerer `float_*`, `flit_*`), in
`native/win/x64.tg` (SSE2 encodings), `win_codegen.tg` (`win_cg_float`),
`win_runtime.tg` / `win_pe.tg` (`WinFloat`: the message and the imports), in
`interp/mir_interp.tg`, and the run-time support written in Tigr,
`compiler/runtime/float*.tg`. MIR: `MIR.md`, "Added by ONO-0416".

### What is accepted

| Source | Notes |
|---|---|
| literals `1.5` `.5` `5.` `1e-3` `1E+6` `1_000.0` `1e400` | converted by the compiler in integer arithmetic (`flit_parse_dec`), correctly rounded; too large is `inf`, too small `0.0` |
| `float` in annotations, inferred floats | variables, parameters (with defaults), results, fields, `list[float]` (nested too), `dict[str, float]` |
| `+ - *`, unary `-` `+`, `/` | `/` always gives a float (`7 / 2` is `3.5`, correctly rounded for any two ints); a zero divisor is a run-time error |
| `//` `%` | floored, the sign of the divisor, exact remainder; ints keep their own instructions |
| `**`, `**=`, `/=` | `float ** float`; `int ** int` is an int (overflow and a negative exponent held in a variable are run-time errors; a negative literal exponent gives a float); right-associative, binds tighter than unary minus |
| comparisons | float with float, and int with float exactly (no conversion: `2**53 + 1 > 9007199254740992.0`) |
| int where a float is expected | an operand next to a float, a `float` variable, parameter, field, result, list element or dict value; `bool` counts as int |
| `float(x)` of int, bool, str, float; `int(x)`; `str(x)` `print(x)`; `bool(x)` | text is the shortest that reads back, in Python's layout (`1e+16`, `1.5e-07`, `inf`, `nan`, `-0.0`) |
| `round(x)` (an int, ties to even), `round(x, n)` (a float), `abs`, `min` / `max` of two or more | ints as well. `round(x, n)` is the Rust-hosted definition, `x * 10.0 ** n` rounded to a whole number and divided again, in float arithmetic: `round(2.675, 2)` is `2.68` and `round(-0.4, 0)` is `0.0` (Python: `2.67`, `-0.0`), and n above 308 is the run-time error of `**` |
| `x in xs`, `x not in xs` for a `list[float]` | |
| `import math` | `pi e tau inf nan`; `sqrt fabs floor ceil trunc pow`; `sin cos exp log` (also `log(x, base)`) |

### What is rejected (a compile error with file and line)

- A float as a condition (`if x:`, `while x:`, `not x`): `a condition needs a value with a truth value, found float`. Write `x != 0.0`.
- `min` / `max` of an int and a float together; `round(x, 1.0)`; `&` `|` `^` `<<` `>>` `~` with a float; a float as an index, a `dict` key, a `range` bound.
- A function without parameter annotations called with an int in one place and a float in another (parameters have one type here).
- Other `math` functions (`tan`, `atan2`, `log2`, `isnan`, ...), `divmod`, `sum`, float methods (`is_integer`), complex literals, hexadecimal float literals.
- `float` across the C boundary (`@extern` parameters and results, `mem.read_f64`): still the ONO-0422 errors.
- ONO-0429, with the other features: a format spec on a float in an f-string (`{x:.2f}`, `{x:8}`; without a
  spec the field is the text of `str(x)`), `%` formatting of a float, `print` / `==` / `sum` / `sorted` / `sort` /
  `min` / `max` (without `key=`) / `index` / `count` / `remove` of a `list[float]` (`x in xs` works; `sorted` /
  `min` / `max` with `key=` work, the key being an int or a str), `print` of a tuple, a float as a dict key, an
  int passed by keyword to a `float` parameter or as an element of a tuple literal going where a
  `tuple[float, ...]` is expected (write `2.0`). Each is a compile error with file and line.
- Works with the other features (ONO-0429, `tests/win_test_mix2_floats.tg`): floats in f-strings, in tuples
  (built, unpacked, indexed, compared with `==` / `!=`), as fields of objects, in lists / dicts /
  comprehensions / `d.items()`, through function values, lambdas and closures, around `try` / `except` /
  `finally`, and `float(int(x))` / `u8(int(x))` to and from the fixed-width types.

### Generated code

```
fconst BITS     push imm32 / mov rax, imm64 ; push rax
fadd fsub fmul  pop rcx ; pop rax ; movq xmm0, rax ; movq xmm1, rcx ; addsd / subsd / mulsd xmm0, xmm1 ; movq rax, xmm0 ; push rax
fdiv            the same with divsd, after: mov rdx, rcx ; shl rdx, 1 ; jne ok ; <trap: float division by zero> ; ok:
fcmp_*          ... cmpsd xmm0, xmm1, predicate (eq 0, lt 1, le 2, neq 4; gt and ge with the operands exchanged) ; movq rax, xmm ; and rax, 1 ; push rax
fneg / fabs     pop rax ; xor with 1 << 63  /  shl rax, 1 ; shr rax, 1 ; push rax
itof            pop rax ; cvtsi2sd xmm0, rax ; movq rax, xmm0 ; push rax
fcall NAME      pop rax ; movq xmm0, rax ; sub rsp, 32 (40 when misaligned) ; call [rip + IAT slot of NAME] ; add rsp, .. ; movq rax, xmm0 ; push rax

```

Nothing lives in an xmm register between two instructions, so calls, the
allocator and callbacks need no float state saved. `ucrtbase.dll` is imported
only by a program that has `fcall`; an image without floats is byte for byte
what it was.

Everything else is Tigr code compiled with the program (`rt/float*.tg`, about
1,500 lines): shortest printing and correctly rounded parsing on small
bignums, `**` as a port of musl's `pow` (its tables as hex text, built on
first use), exact `fmod`, `round`, `int / int`. The compiler itself uses no
floats: literals are converted by `flit_*`, a generated copy of
`runtime/float_big.tg` + `runtime/float_parse.tg` inside `pipeline.tg` (that file may
not import other source files: `tigr dev self-host-compile` evaluates it
alone). Keep the copy in step when the two modules change.

ONO-0429: the support files are rt files of ONO-0418 (`require_rt`, found like `runtime/str.tg`; the check
scripts give no `--path` for them; the reachability pass prunes them; details in `../MIR.md`). The
support modules are small files on purpose: the
Rust-hosted interpreter lexes a file in time quadratic in its size, and
`tigr run tigrc.tg` reads them for every float program it compiles.

### The interpreter

`tigrc run` executes float programs with the same output, messages and exit
status as the executable. `fadd fsub fmul fdiv itof fcmp_*` are computed in
`mir_interp.tg` in integer arithmetic on the bits (round to nearest even,
subnormals, signed zeros, infinities, the NaN bits of SSE2), because the
compiler's sources use no floats. `fcall` (`math.sin / cos / log`) is interpreted
by a build with the feature `interp-libm` (every Windows image of the compiler),
which calls the host's own function; other hosts refuse such a program
(`unsupported instruction fcall sin`, status 1).

### Tests

`tests/win_test_float_*.tg`, compared with `tigr run` of the Rust-hosted
compiler. Where it cannot run the program there is `win_expected_<name>.txt`:
for `floor` and `parse` the output of the same file under Python 3 (they use
`math.floor` / `ceil` of negative and non-literal values, `math.nan` and
`float(str)`, which the Rust-hosted checker refuses), for
`trap_div`, `trap_int`, `trap_parse` the text before the run-time error, with
`.exit` = 70 (the Rust-hosted interpreter raises an exception there: status 1).

| Program | What it covers |
|---|---|
| `float_arith` | the four operations, `//` `%` `**` on floats, signs of zero, overflow to `inf`, `nan`, subnormals, rounding edges, augmented assignments |
| `float_exact` | 1,500 pseudo-random operand pairs (subnormals, few-bit and neighbouring numbers, infinities) through `+ - * /` and the comparisons, 600 ints through `float()`; every result taken apart into sign, exponent and mantissa and summed, so one wrong bit changes the output. The check of the interpreter's integer-only arithmetic against SSE2 |
| `float_text` | printing: shortest digits, the switch to exponent form at 1e16 and 1e-5, hard literals (halfway cases, the smallest and largest numbers, long digit strings) |
| `float_parse` | `float(str)`: forms, blanks, `_`, `inf` / `nan`, halfway cases, round trips |
| `float_round` | `round(x)`, `round(x, n)` for positive and negative n, ties, extreme values |
| `float_floor` | `math.floor` / `ceil` / `trunc` of negative and non-literal values, `math.nan` |
| `float_mixed` | int with float in every operator, `int / int` above 2^53, `int ** int`, exact comparisons, conversions, ints stored into float variables, fields, parameters, lists |
| `float_collections` | floats in lists (nested too), dicts and objects, passed around and changed in place |
| `float_math` | the `math` module |
| `float_nbody` | the n-body benchmark (energy before and after, intermediate positions) |
| `float_mandelbrot` | a Mandelbrot picture with the iteration count and a float sum per row |
| `float_stats` | mean, variance, quartiles, histogram, least squares, moving average, Kahan summation |
| `float_trap_*` (6) | division by zero, `int()` of NaN, `float("x")`, a complex `**`, int `**` overflow, `round(x, 309)` |

### Differences from the Rust-hosted compiler, and gaps

- It refuses `float(str)`, `math.nan`, and `math.floor` / `ceil` of anything
  but a non-negative literal; all work here, with Python's results. (`round`
  came with the release build of 2026-12-02, `.scratch\bin-sh2`; the build
  before it refused `round` too.)
- Its exceptions (ZeroDivisionError, ValueError: status 1 and a traceback) are
  run-time errors here: `trap: <the same message>` and status 70 (ONO-0429: still, also
  with the exceptions of ONO-0419: `except` does not catch them). Its own
  traps (`int(inf)`, a complex or overflowing `**`, a negative int exponent,
  int overflow in `**`) are the same text and status in both.
- Storing an int into a `dict[str, float]` prints `2` there and `2.0` here
  (here the value is converted, as for a list); a literal `math.floor(1e30)`
  saturates there and is a run-time error here.
- `[[1.5, 2], [3, 4]]` without annotation is a `list[list[float]]` here and
  an error there.
- `sin cos exp log` are the C library's in both (ucrtbase here): equal in the
  tests, not guaranteed to the last bit on another library version.
  Everything else is bit-identical by construction (`sqrt` is `x ** 0.5` in
  both).
- A user module named like a file a support file imports (`float_big.tg`, ...) clashes
  with it in a program that uses floats (module names are global to a program).
- ONO-0429: a program without floats loads `runtime/float.tg` only for `/`, `**` or `round`
  (the type checker asks for it where the operation is found), no longer for `abs`,
  `min`, `max` of ints.

## ONO-0429: the feature branches merged (`sh/integration2`)

Main (3a7b30c) with `sh/exceptions` (ONO-0419), `sh/collections` (ONO-0423),
`sh/sized` (ONO-0424) and `sh/floats` (ONO-0416), merged in this order, each
with the four checks green. The numbering after the merge (node kinds, type
ids, interpreter opcodes) and the rules the merged compiler keeps are in
`../MIR.md`, "Added by ONO-0429". The sections of the branches above were kept
and marked where the merge changed them.

### What each merge changed in the branch

- **Exceptions.** Node kinds 45..50, opcodes 95..98. The exception classes are
  ordinary classes in `runtime/exc.tg` (the class machinery of ONO-0420: fields,
  methods, `isinstance`, hierarchies of the program's own exception classes);
  the classes of rt files are placed before the program's.
- **Collections.** Node kinds 51..54 (`del` is the `N_DEL` of ONO-0417),
  opcodes 99..106. The routines are `runtime/collections.tg`, loaded with
  `require_rt`; the copy embedded in `pipeline.tg`, `coll_link_runtime`,
  `rt/embed_rt.ps1`, the instruction `trap` and `__rt_fail` are gone.
  `d.items()` is a list of tuples, comprehensions unpack (`for k, v in ...`),
  `key=` of `sorted` / `sort` / `min` / `max` takes any function value (def,
  lambda, closure, bound method) and `reverse=` a bool.
- **Fixed-width integers.** `N_BYTES` is 55, the type ids are 5..15 with
  `T_FIRST_COMPOUND` 16, opcodes 107..138. `int` overflow traps natively, so
  `runtime/str.tg` (`rt_str_digits`) no longer computes a product it does not use
  for a negative number. The ten traps the interpreter reported with another
  text are written with `eprint` from the message table of `win_sized.tg`;
  `bytes_const` with bytes above 7F is interpreted. A zero divisor of `//` /
  `%` on `int` is the `ZeroDivisionError` of ONO-0419.
- **Floats.** `N_FLOAT` is 56, `TK_FLOAT` 6, opcodes 139..151. The support
  files `rt/float*.tg` are rt files asked for with `require_rt`
  (`TypeChecker.float_use`); the branch's loader (`rt_load`, `rt_needs`), its
  pruning pass (`rt_prune`), the instruction `trap` and `__float_trap` are gone,
  and the check scripts pass no `--path` for the folder. `abs` / `min` / `max`
  of ints stay with ONO-0423; `float_call` takes the calls with a float
  argument, `float()` and `round()`. `round(x, n)` is the branch tip's (the
  Rust-hosted definition).

### Tests of the features together

`tests/win_test_mix2_exc_classes.tg`, `win_test_mix2_coll_keys.tg`,
`win_test_mix2_floats.tg` (expected output: CPython 3.11) and
`win_test_mix2_sized.tg` (worked out by hand: CPython has no fixed-width
types). The Rust-hosted compiler rejects all four (`typing.Callable`, exception
classes with a body, `key=`), so each has a `win_expected_*.txt`.

### Rejected for now, with `file:line: message`

- Sets; `print` of a dict, of a tuple, of a list of objects, tuples or floats.
- `==` / `in` / `index` / `count` / `remove` / `sort` / `sorted` / `min` / `max`
  without `key=` on lists of tuples or of function values; the same (except
  `in`) and `sum` on a `list[float]`; `sort` / `sorted` / `min` / `max` without
  `key=` on `u64` / `usize` lists; a built-in (`len`) as `key=`.
- A closure in a comprehension that captures the comprehension's target
  (E0404, as for a loop variable); `range()` / `d.keys()` / `d.values()` as
  values (they are iterated or passed to `list()` / `sorted()`).
- Fixed-width types: a dict key (`dict[u32, V]`, as in `tigr run`), `print` /
  `str` / an f-string field, `checked_*` / `overflowing_*`, an integer literal
  as the argument of a fixed-width parameter (write `u8(200)`).
- Floats: a format spec in an f-string (`{x:.2f}`), `%` formatting, a float as
  a condition or a dict key, an int passed by keyword to a `float` parameter or
  inside a tuple literal where `tuple[float, ...]` is expected.

### Not merged: `sh/modules` (ONO-0426)

Its change is a rewrite of the lexer's and the parser's statement level (the
strict front end) and of `ModuleLoader` (`ModuleNames`, 479 lines) against a
single-file front end that was 3,500 lines (later 14,500, since split into packages); 27 of its 50 hunks no longer apply (5
lexer, 14 parser, 6 loader, 2 checker), and what it does needs decisions, not
only placement:

- It renames every top-level name of an imported module to `<module>.<name>`
  and lets the MIR carry names with dots (`call m.f`, `class_def m.C`, methods
  `m.C.f`). Since ONO-0420 / ONO-0427 a dot in a MIR name means `Class.method`
  or `Owner.field` (`mir_reach`, `call_virtual`, the back end's method tables,
  `mir_before_dot`): the qualified names need another separator or those
  places need to split at the last dot.
- Its loader replaces `ModuleLoader.merge` (the leaving-out pass, the rt files
  and their order, `from typing import Callable`), all of which changed here.
- Its strict front end rejects as "not supported yet" most of what main and
  the four branches added (decorators, ternary, tuples, keyword arguments,
  f-strings, try / raise / assert / with, lambda, nested def, match,
  comprehensions, `**`, `is`, chained comparisons, inheritance, dunders, float
  literals, string prefixes): `tests/win_strict_cases.txt` (83 cases) has to be
  gone through case by case, keeping the lexer errors and the import errors.
- The import forms of main (`from m import a`) and its tests must keep working
  while the per-module namespaces come in.

### For the work that follows

- **Ownership checker.** The compiler's sources pass the Rust-hosted checker
  (`tests/check_ownership.ps1`, 130 cases). The idioms the merge had to keep:
  bind `ast.kid1(...)` to a local before indexing with it (E0390), no bare
  `x.field = []` outside `__init__` (E0651), no `self.dictfield[key] = v`
  (E0290).
- **Where the front end is.** It is no longer one file: the checker is in
  `typeck/`, the lowerer (`MirLowerer`) in `mir/lowering/`, and the float literal
  conversion (`flit_*`, `lexer/float_literals.tg`) is a generated copy of
  `runtime/float_big.tg` + `runtime/float_parse.tg`.
- **A new back end** has to implement, besides the instructions of `../MIR.md`:
  checked `int` arithmetic (ONO-0424), the unwinding of ONO-0419 (`exc_throw` /
  `exc_check` after calls), and nothing else for floats than the 13
  instructions and `fcall`: the rest is rt code. An rt file's module-level
  statements run before the program's.

## ONO-0437

`sh/integration3` is main (cbd3fff: the SSA back end of ONO-0431, `tigrc run
--native` of ONO-0433, the test infrastructure of ONO-0434) with
`sh/integration2` (2f74d3a, ONO-0429) merged into it, and the SSA back end
brought to the language the merge made. `sh/modules` (ONO-0426) is still not
merged; the section ONO-0429 above says what it needs.

### What was reconciled

- **The merge.** Two files conflicted: the import block of `win_codegen.tg`
  (both sides kept: the SSA modules and the SSE2 opcodes of the floats) and
  this file (main's sections first, then the branch's). `check_interp.ps1`
  merged by itself and has both skips (programs that call C, programs with
  `fcall`). The interpreter block of ONO-0433 finds its opcodes by name
  (`reg["iconst"]`, `reg["str_trap"]`), so the renumbering of ONO-0429 does
  not touch it; `tigrc run --native` compiles the compiler to the bytes of the
  fixed point.
- **Checked `int` arithmetic is the SSA back end's only behaviour.** `+` `-`
  `*` and unary `-` are followed by `jo` to a cold block of the function that
  prints the stack back end's text (`trap: integer overflow in '+'` ... `'-'`
  `'*'` `'//'`, `e.sx_msgs[0..3]`; unary minus says `'-'`) and ends with
  status 70. `INT_MIN // -1` traps with the `'//'` text and `INT_MIN % -1` is
  0. The four operations count as having an effect (`ssa_has_effect`): a result
  nobody uses still traps, so dead-code elimination keeps them, and a constant
  operation that would overflow is not folded. `SsaBackend.checked_int`,
  `SsaFn.checked` and `XmFn.checked` are gone; `--ssa-checked-int` is accepted
  and does nothing.
- **Errors that are exceptions end with status 1.** A zero divisor of `//`
  (`ZeroDivisionError: integer division or modulo by zero`) and of `%`
  (`... integer modulo by zero`, a trap kind of its own, `XE_T_MOD`) and a
  negative shift count (`ValueError: negative shift count`) leave through
  `e.l_fail1` (`xe_trap_is_exception`), the other cold blocks through
  `e.l_fail` (status 70).
- **The constant folder trapped on its own arithmetic**: it computed `~a` as
  `0 - a - 1`, which overflows in the compiler for `a = INT_MIN` now that the
  compiler's arithmetic is checked (`tigrc --backend=ssa` ended with `trap:
  integer overflow in '-'`); it is `(0 - 1) - a`.
- **Instructions of ONO-0429 the SSA back end compiles**: the dict instructions
  `dict_get_int` `dict_set_int` `dict_contains_int` `dict_del` `dict_del_int`
  `dict_key_at` `dict_value_at` `dict_clear` (`ssa_b_coll`: calls of the
  run-time routines the stack back end calls; they keep the callee-saved
  registers). Everything else of ONO-0429 is left to the stack back end, per
  function, see below.
- **Errors of the fixed-width types and of `range`** (found by the corpus, not
  by the SSA work): a zero divisor of `//` / `%`, a negative shift count
  (`<<` `>>` `wrapping_shl` `wrapping_shr`) and `range(a, b, 0)` are exceptions
  in the Rust-hosted compiler; they were traps here. `../MIR.md`, "Added by
  ONO-0437", has the table; what ONO-0424 and ONO-0429 say about them above is
  replaced by it.

### What falls back to the stack back end, and why

A function is compiled by the SSA back end only when every instruction of it
is one the builder knows; otherwise the whole function is compiled by the
stack back end (`--backend-stats` names the first such instruction). The
module-level code is always the stack back end's.

| Left to the stack back end | Why |
|---|---|
| a function with any `exc_*` instruction (`exc_throw`, `exc_check`, `exc_label`, `exc_take`, `exc_match`): it raises, or calls something that can raise where it matters, or has `try` | The builder takes code after a `jump` / `return` as dead until the next label; a handler is entered through `exc_label` from every `exc_check` before it, with the pending exception in the global slot and the operand stack cut back. Compiling that needs the handler as a block with its own entry state; until then the function is refused before anything is built (a scan of the body for `exc_`), not instruction by instruction |
| floats: `fconst`, `fadd` `fsub` `fmul` `fdiv` `fneg` `fabs`, `itof`, `fcmp_*`, `fcall` | no XMM registers in the SSA back end's machine code or register allocator |
| fixed-width integers: `fx_*`, `cmp_u*`, `u32_*` / `u64_*` wrapping shifts, `bytes_const`, `buf_*` | each needs its width's masks, its own overflow tests and trap texts; none is on the compiler's hot paths (one function of the compiler, `mi_trap_u64_to_int`) |
| `call_virtual` | the method-table call of ONO-0420 was never in milestone 1 |
| the C boundary: `call_c`, `call_c_indirect`, `callback_addr`, `c_list_addr`, `c_str_args`, `call mem.*` | as in ONO-0431 |

Where the cover of an instruction was in doubt the function falls back: a
wrong program is worse than a slow one.

### How much goes through the SSA back end

| | before (main, ONO-0431) | merged, SSA back end untouched | now |
|---|---|---|---|
| test programs under `check_ssa.ps1` | 91, all pass | 180, 4 fail | 191, all pass |
| their functions: SSA / stack | 582 / 109 (84 %) | 1272 / 511 (71 %) | 1330 / 502 (73 %) |
| the compiler: SSA / all | 914 / 923 | 1242 / 1251 (today's sources) | 1242 / 1251 |
| the compiler built by `--backend=ssa` | 600,576 bytes | 818,176 bytes, `int` wraps in SSA functions | 843,776 bytes (the stack back end's: 1,217,024) |

The numbers of main are the lead's (ONO-0431); the others were measured here
(`check_ssa.ps1`, `check_ssa.ps1 -SelfCompile`). The compiler's own sources
use none of the instructions that fall back, except in the 9 functions named
below, so its share did not change; the overflow tests add 25,600 bytes (3.1
%) to it. The share of the test programs fell because most of the programs
that came with the merge are tests of exceptions, floats and the fixed-width
types. First
unsupported instruction of the 502 functions: floats 203 (`fconst` 105),
exceptions 156 (`exc_check` 70, `exc_throw` 58, `exc_match` 23, `exc_label`
5), the C boundary 63, `call_virtual` 40, fixed-width 40. The 9 functions of
the compiler: `mi_trap_u64_to_int` (`u64_wshl`) and eight of `win_memrun.tg`
(the C boundary).

Tests added: `tests/win_test_ssa_ovf_sub.tg`, `_mul`, `_neg`, `_divmin`,
`_unused` (an overflow whose result is not used), `_fold` (an overflow between
constants), `win_test_ssa_dict_int.tg`, `win_test_exc_sized.tg` and
`win_test_exc_uncaught_fxdiv.tg` / `_fxmod` / `_fxshift`.

### The corpus

Default back end, against the baseline of main: SAME 586 -> 880,
TIGRC-REJECTS 762 -> 478, WRONG-OUTPUT 23 -> 13, CRASH 31 -> 31 (the same
programs), TIGRC-ACCEPTS-ORACLE-REJECTS 66 -> 80, REJECTED-BOTH 465 -> 451; no
program that was SAME changed. The new WRONG-OUTPUT and accepts-bad programs
are listed by cause, with reproducers, in `tests/corpus/repro/README.md`.

With `TIGRC_EXTRA_ARGS=--backend=ssa` every verdict is the same except five
programs that are CRASH with the stack back end and SAME with the SSA back
end: `stress:deep/plain_tg/manylocals_5000`, `stress:deep/tg/manylocals_5000`,
`stress:deep/plain_tg/recdepth_fat_15000`, `stress:deep/tg/recdepth_fat_15000`
and `stress:deep/probe/so1`. They belong to causes 7 / 8 (stack exhaustion,
stack reserve) and 9 (a frame with thousands of locals) of
`tests/corpus/repro/README.md`; that the SSA back end's smaller frames let
them fit is the likely reason, it was not looked into further. The causes are
not fixed: the other 26 CRASH programs crash with both back ends.

### Measurements

`benchmarks/kernels/run_bench.ps1 -TigrcArgs "--backend=ssa"`, 15 measured
runs after 3 warm-up runs, Tigr / Rust profile B (`opt-level=3`, overflow
checks, `panic=abort`); above 1, Rust is faster. Three runs: the lead's on
main (2026-12-02), and two of this task in one session, one after the other:
main's compiler (874,496 bytes; `int` wraps in SSA functions) and this
branch's (1,217,024 bytes; `int` checked). Nothing was pinned; the spread of
the 15 runs (max - min over the median) was 3 to 41 %, so the minimum of the
Tigr side is given too.

| Kernel | main, lead | main, this session | now | Tigr ms min: main -> now |
|---|---|---|---|---|
| k01_mix | 0.96 | 0.94 | 1.08 | 55.5 -> 64.9 (+17 %) |
| k02_sum_list | 2.14 | 2.05 | 2.45 | 96.8 -> 113.6 (+17 %) |
| k03_matmul | 2.67 | 2.60 | 3.03 | 91.1 -> 102.8 (+13 %) |
| k04_gcd | 1.69 | 1.78 | 1.81 | 272.8 -> 271.6 (0 %) |
| k05_fib | 1.29 | 1.25 | 1.32 | 69.0 -> 69.9 (+1 %) |
| k06_divmod_var | 2.86 | 2.90 | 2.94 | 338.9 -> 351.7 (+4 %) |
| k07_divmod_const | 9.44 | 9.45 | 9.70 | 343.0 -> 355.9 (+4 %) |
| k08_sieve | 1.10 | 1.12 | 1.17 | 110.6 -> 115.7 (+5 %) |
| k09_map_add | 1.54 | 1.48 | 1.78 | 94.6 -> 111.6 (+18 %) |
| k10_minmax | 1.93 | 1.89 | 1.90 | 78.2 -> 79.0 (+1 %) |
| k11_copy_fill | 1.33 | 1.37 | 1.54 | 81.8 -> 92.3 (+13 %) |
| k12_append | 1.43 | 1.54 | 1.45 | 193.7 -> 199.7 (+3 %) |
| k13_alloc | 0.85 | 1.01 | 1.04 | 361.8 -> 362.2 (0 %) |
| k14_hashmap | not compiled | not compiled | compiled, not measured (below) | |
| k15_tokenize | 49.98 | 57.51 | 57.30 | 340.7 -> 349.5 (+3 %) |
| geometric mean, integer (5) | 2.24 | 2.25 | 2.36 | |
| geometric mean, array (7) | 1.67 | 1.67 | 1.82 | |
| geometric mean, other (2) | 6.51 | 7.64 | 7.72 | |
| geometric mean, all 14 | 2.25 | 2.30 | 2.46 | |

- **What checked arithmetic costs**, by the minima of the two runs of this
  session: 13 to 18 % on the loops that are little more than `+` on ints
  (k01, k02, k03, k09, k11), 3 to 5 % on k06, k07, k08, k12, k15, nothing
  measurable on k04, k05, k10, k13. The geometric mean against Rust profile B
  (which checks overflow too) went from 2.30 to 2.46. The test is a `jo` after
  every `+` `-` `*`; nothing removes a test the loop bounds make unnecessary.
- **k14_hashmap** compiles now (`dict[int, int]`) and gives Rust's checksum at
  10,000, 40,000 and 80,000 operations, with both back ends. It was not
  measured at the kernel's size (1,000,000): the dict of the run-time is a
  linear scan (`win_runtime.tg`), the run did not end in 558 s of CPU time and
  was killed, and the script counted the kernel as invalid. At 80,000
  operations: 6.46 s against Rust's 0.017 s, and four times the time for twice
  the size. This is the dict, not the back end.
- No statement about Rust follows from these numbers other than the ratios in
  the table: all 14 are above 1 now (k01 and k13 by less than the spread of
  their runs).

### Cost of the compiler

`tests/record_cost.ps1` (L10) flags all three numbers against the last line
of `cost_history.jsonl`, which is from before ONO-0431, ONO-0433 and ONO-0429
(a compiler of 705,024 bytes): the compiler compiling itself takes 3.2 s
(1.3), is 1,217,024 bytes, and peaks at 453 MB (254). The sources grew to
29,185 lines in 20 files, and the stack back end's code for them is checked
arithmetic now. The compiler built by `--backend=ssa` compiles itself in 2.2
s.

### What is left

- **SSA milestone 2**, by what it would move (first unsupported instruction,
  test programs): floats (203 functions: XMM registers in `x64_mir` /
  `x64_regalloc`), exceptions (156: handler blocks, `exc_check` as a
  conditional edge to the handler or to the function's exit), `call_virtual`
  (40), the C boundary (63), the fixed-width integers (40).
- **Before the SSA back end can be the default**: the module-level code and
  the fall-back functions keep the stack back end in every executable; the
  five corpus programs above differ (in the SSA back end's favour); no
  overflow test is removed, in either back end.
- **The dict** is a linear scan; k14 is the measure for replacing it.
- **Corpus**: the 13 WRONG-OUTPUT, 31 CRASH and 80 accepts-bad programs by
  cause are in `tests/corpus/repro/README.md` (non-ASCII `str`, `__del__`,
  stack exhaustion without a trap, the stack reserve, frames with thousands of
  locals, a block header at the end of a file without a block, ownership rules
  that `tigrc <file> -o` does not check).
- **`sh/modules`** (ONO-0426): as in the section ONO-0429; its qualified
  names need a separator that is not the dot of `Class.method` /
  `Owner.field`. Both back ends look methods up as `<Class>.<method>` in the
  function table (`win_codegen.tg`, `ssa_build.tg`), so the choice concerns
  both.
- `tests/check_ownership.ps1` checks the ownership checker against a frozen
  front end unless `-FrontEnd` is given; that was left as it is (163 of 163
  cases with the reference `.scratch\bin-sh2\tigr.exe`).
- Main has moved since the branch point (the fuzz layer L8 of ONO-0436 is not
  in this tree).

## ONO-0440: dicts as hash tables, sets

Every dict of a program compiled by `compile_program` (`tigrc <file> -o`, `tigrc run`,
`tigrc run --native`, both back ends) is now an insertion-ordered hash table written in
Tigr: `RtCollDict` in `../rt/collections.tg`. `hd_rewrite` (`pipeline.tg`) turns the
dict instructions into calls of `rt_coll_hd_*`; the instruction table is in `../MIR.md`,
section ONO-0440. The WebAssembly driver keeps the old instructions and its own dict.

### The table

- Layout (CPython 3.6+'s compact dict): dense `keys` / `vals` / `hashes` columns in
  insertion order, an `index` of 2^k slots with linear probing (-1 empty, else the
  position of an entry). `del` leaves a tombstone (hash -1) whose slot stays occupied;
  a rebuild drops the tombstones when the entries would fill 2/3 of the slots, and the
  new size is the smallest power of two >= 8 above 3 * live. A loop over a dict that
  holds tombstones compacts it first.
- Up to 8 entries there is no index (`mask` = -1): lookups compare keys one by one and
  hash nothing; the 9th entry (or a compaction) hashes the keys and builds the index.
- Hashes are deterministic (no seed), 0 .. 2^32 - 1: a word key (int, bool) folds its
  high half into the low one and goes through a 32-bit finalizer (two rounds of
  `x = ((x ^ (x >> 16)) * 73244475) & M`, then `x ^ (x >> 16)`); a str key is FNV-1a
  over its UTF-8 bytes (`__rt_byte`, `len`) and the same finalizer. No product reaches
  2^63, so checked `int` arithmetic never traps in them.
- A missing key (`d[k]`, `del d[k]`, `pop(k)`, `set.remove`) is a trap, status 70, with
  the reference compiler's text: `trap: KeyError: 'k'` / `trap: KeyError: 5`.

### Sets

`set[T]` with T `str`, `int` or `bool`: the same table without the value column.
Accepted: displays `{a, b}`, `set()`, `set(xs)` of a list, set, dict (its keys) or str,
set comprehensions, `add remove discard clear copy`, `union intersection difference
symmetric_difference` (one set argument) and their `_update` / `update` forms,
`issubset issuperset isdisjoint`, `| & - ^` and `|= &= -= ^=`, `== != <= < >= >`,
`in` / `not in`, `len`, truth values, `for` (insertion order, ADR-0021), `list sorted
min max sum any all` of a set, a set as a dict value or list element.

Rejected with `file:line: message`: elements other than str / int / bool (floats,
lists, tuples, sets), `frozenset`, `set.pop()`, set methods with several arguments or
a list argument (`s.union([2])`), indexing a set, `d.keys() | {...}`, `print` of a
list of sets.

`print(d)` / `str(d)` of dicts and sets give CPython's text (str keys and values quoted
with CPython's choice of quote and its escapes, `True`, `None`, nested lists / dicts /
sets, `{}`, `set()`). Lists printed on their own keep the reference compiler's form (str
items without quotes).

### Disagreements met while writing the tests

| Case | `tigr run` (Rust) | CPython 3.11 | Self-hosted |
|---|---|---|---|
| int / bool keys, dict methods, `del d[k]`, dict `==`, truth value of a dict, sets | rejected | accepted | accepted (expected files from CPython) |
| `print(d)` | internal error, exit 2 | `{'a': 1}` | `{'a': 1}` |
| a key added while a loop runs over the dict | the loop sees it | RuntimeError | the loop sees it |
| a key deleted while a loop runs over it | (no `del`) | RuntimeError | the loop skips the entry after it (compaction shifts the entries) |
| missing key | trap, status 70 | KeyError, status 1 | trap, status 70 |
| order of a set | (no sets) | by hash | insertion order (ADR-0021) |

### The cost of `raise` in an rt file

The first version made the compiler compiling itself 26 % slower (3.4 s -> 4.3 s, peak
432 -> 628 MB). Not the tables: `rt_coll_range_check` in collections.tg has `raise
ValueError` (ONO-0437), so every program with a dict loaded `runtime/exc.tg` as well, was
type-checked a third time and was lowered with the exception machinery (lowering of the
compiler 0.33 s -> 1.1 s). `rt_coll_range_check` and `rt_coll_range_list` moved to
`../rt/range.tg`, loaded for `range(...)` with a non-literal step in a loop and for
`range(...)` as a value (those programs load exc.tg as before). An rt file that a
common feature loads should not `raise`.

### Numbers

- k14_hashmap (`dict[int, int]`, 1,000,000 inserts and 1,000,000 `in` + get), against
  Rust profile B: stack back end 5.7 to 6.8, SSA back end 2.5 to 3.1 (three runs each;
  before: not measurable at this size). At 80,000 operations: 890 -> 6.0 (stack) and
  803 -> 2.2 (SSA). Report: `benchmarks/results/self-hosted/2026-12-03-ono-0440-dict.md`.
- Stage 2 (`record_cost.ps1`, L10): 3.41 s / 432 MB before, 3.16 s / 456-478 MB now.
- Tests: `tests/win_test_dict_order`, `_big` (300,000 int and 100,000 str operations,
  checksums), `_print`, `_strkeys`, `_small`, `_trap_strkey`, `_trap_intkey`,
  `tests/win_test_set_basic`, `_trap_remove`.

### Not done

- Nothing is freed (out of scope): a rebuild leaves the old index and columns behind.
- The back ends' and the interpreter's own dict instructions are now unused by
  `compile_program` and were left in place.
- A dict changed during a loop over it does not raise RuntimeError.

## ONO-0438: modules and the strict front end

### Modules

| Form | Meaning |
|---|---|
| `import m`, `import a.b`, `import m as a`, `import m, n` | the module is a namespace: `m.f()`, `m.C(...)`, `x: m.C`, `m.CONST`, `m.var`, `m.var = v`, `class D(m.C)`, `except m.Error`, `case m.C(...)` |
| `from m import x, y`, `from m import x as y`, `from m import (x, y)` | functions, classes, constants and module-level variables of `m` under their own or another name |
| `from m import *` | every top-level name of `m` that does not start with `_` (names `m` imported itself included) |
| `from .m import x`, `from ..m import x` | relative to the folder of the importing file |

- **Where a module is found**: `a.b` is the file `a/b.tg`, looked for in the
  folder of the importing file, then in the folder of the entry file, then
  in every `--path` folder. There is no `__init__.tg`. A module is one file:
  two import paths that reach the same file are the same module, and two
  files with the same module name in different folders are two modules.
- **Built-in modules** stay what they were (`import sys`, `fs`, `math`,
  `mem`, and the other reserved names when no file of that name exists);
  `from <built-in> import x` is an error that says to write `import <name>`.
- **Initialisation order**: the top-level code of every imported module
  runs once, before the entry file's, each module after the modules it
  imports (the order in which the loader finishes them). An import nested in
  a function or a block is resolved at compile time the same way; nothing is
  loaded lazily. This is what the Rust-hosted `tigr run` does.
- **Variables**: `from m import counter` names the variable of `m` itself
  (a later assignment in `m` is seen by the importer), as in the Rust-hosted
  compiler; in Python it would be a copy made at the import.
- **Private names**: two modules may define the same name (`_helper`, a
  class `_Node`, a global) without meeting each other; the entry file too.
- **Errors**, all `file:line: message`: module not found; a name the module
  does not define (also when it is never used; the Rust-hosted compiler
  reports it only at a use); a name that is both imported and defined in the
  importing module; an import cycle (the message gives the chain, a -> b ->
  a; the Rust-hosted compiler rejects cycles too); `from . import x`; a
  module used as a value (`x = m`, `print(m)`).
- `__name__` is `"__main__"` in every module (as in the Rust-hosted
  compiler).

**Inside the compiler** a top-level name `x` of a module other than the
entry file is `m::x`; the dots of a module path become `::` too
(`pkg::inner::x`) and a method is `m::C.method`, so the only dot in a name is
still the one of `Class.method` / `Owner.field`. The names of the entry file
and of the rt files have no prefix: the image of a single-file program is
the same as before (compared on the test programs). `::` cannot be written
in an identifier. The
type checker, the lowerer, MIR dumps (`--emit-mir`), both back ends, the SSA
back end and the interpreter see only these names and treat them as opaque
text. What a person reads is the source spelling: compile-time messages pass
through `mod_display` (`m.x`), an uncaught exception and the default text of
an object show the bare class name (`mod_bare_name`: `GeoError: ...`,
`<Point object>`). A second module file with the same module name gets
`name~<index>::`. `@extern` functions keep their names (two modules may
declare the same one).

How it is built (`pipeline.tg`, blocks marked `ONO-0438`): the rt-aware
`ModuleLoader` is unchanged in what it does for rt files, `require_rt` and
reachability. `mod_scan` loads what the import statements of a user file
name; `mod_resolve_names` (class `ModNames`) then runs once over all parsed
files, before `merge`: it collects the top-level names of each module, binds
the imports in loading order and rewrites the trees in place (names,
`m.x` on a module alias, type names, bases, patterns, `global`), with the
scopes of functions, lambdas, comprehensions and `except ... as`. A
single-file program whose only imports are plain built-in ones skips it.
The compiler's own imports (`from pipeline.pipeline import ...`) go through the
same pass.

### Strict lexer and parser

Nothing is skipped silently. The lexer reports: a file that is not UTF-8
(anywhere, strings and comments included), a character that is not part of
the language, a control or non-ASCII character outside strings and
comments, a tab in indentation, a dedent that matches no outer level, a lone
carriage return, a backslash that does not end its line, a malformed number,
an unclosed / unmatched / mismatched bracket (with the line of the opener),
an unterminated string. The parser reports what it expected and what it
found: "expected `:`, found end of line", "expected an indented block",
"unexpected indent", "expected the end of the statement, found ...",
"expected an expression, found ...", "expected a function name" (a class
name, a parameter name, a module name, a type), "`return` outside
function", "unexpected keyword `else`: no matching statement", "nesting
too deep: more than 200 nested levels" (expressions; the same limit as the
Rust-hosted compiler, and a diagnostic where the compiler's own stack used
to overflow). The wording follows the Rust-hosted compiler's E0002-E0010 and
E0100-E0109. One error per line is kept; the first one is the first line of
the output.

Accepted now because the Rust-hosted compiler accepts them: a backslash at
the end of a line, `;` between simple statements, a suite on the line of its
header (`if c: a; b`, `class A: pass`), a byte order mark at the start of a
file, the parameter markers `*` and `/`.

`tests\check_strict.ps1` (layer L3 of `check_all.ps1`): 93 programs of
`tests\win_strict_cases.txt` that must be rejected with exit status 1, no
executable, and the expected `file:line` and message in the first line.

Fuzz (`tests\fuzz`, layer L8): 40 of the 65 lines of `findings\known.txt`
are gone, all of them accepts-invalid classes of the lexer and the parser
(and `import` of a module that does not exist). Measured with two campaigns
on this compiler, seed 1 (20,000 mutations, 5,000 grammar programs, the
stress shapes) and seed 2 (20,000 mutations): none of the removed classes
occurs, and the accepts-invalid findings that remain are checks the type
checker does not make.

### Not done

- `from <built-in module> import name` (error, see above); namespace objects
  as values (`x = m`, passing a module) are errors.
- `del a, b` and a starred target (`a, *b = xs`) are compile errors here;
  the Rust-hosted compiler accepts them.
- Importing a class under another name (`from m import Point as P`) works
  here and in CPython; the Rust-hosted compiler rejects it (E0390).
- Blocks nested deeper than about 100 levels are rejected by the Rust-hosted
  compiler and accepted here; a chain of several thousand binary operators
  (`1 + 1 + ...`) still exhausts the compiler's stack.
- What the type checker does not check stays unchecked (the remaining
  accepts-invalid findings of `tests\fuzz\findings\known.txt`: declared
  fields, definite assignment, return paths, ownership).
- Three DaomaiUI test programs of the corpus compile now that their modules
  load and differ from the reference where they index non-ASCII strings
  (`str` is bytes in the native back ends; ONO-0439).

## ONO-0442: the ownership check in tigrc (2026-12-03)

Every build (`-o`, `--emit-mir`, `--emit-drops`) runs `ownership/core.tg` between type
checking and lowering; its errors (`file:line: E04xx: ...`, the reference's codes) stop the
build like type errors. `tigrc run` is the permissive mode (not checked); `tigrc run --strict`
checks first. `--emit-drops <file>` writes the drop points it computed and `--own-notes`
prints the constructs it did not analyse; neither changes the executable (drops are not
lowered yet: memory is still never returned). Details, the dump format and the rules for
exceptions, `del`, `match`, comprehensions, tuples, closures and built-ins:
`pipeline/OWNERSHIP.md` section 11.

- Rejected now (as `tigr check`): unbound owned temporaries (`for x in [1, 2]`,
  `len(s.split())`, a slice or owned call result iterated in place), comprehensions outside
  an assignment, owned tuple components, closures that capture an owned value, `raise` /
  `try` with re-bound or module-level owned values, use after a move (including in a
  handler after a move in the `try` body). Rejected here but accepted by the reference: a
  slice of a list of owned values (the reference frees the elements twice).
- (Removed by ONO-0457: the per-file opt-out marker; see the ONO-0457 section below.)
- The run-time support modules (`compiler/runtime/*.tg`) are not checked (one note per
  function).
- Cost: +0.75 s (+19 %) and +43 MB peak when the compiler compiles itself
  (`record_cost.ps1`, OWNERSHIP.md 11.7).

## ONO-0439: strings by code point, the stack, hardware faults, located errors

### Strings count code points

`len`, `s[i]`, `s[a:b]`, `for ch in s` and the str methods of `runtime/str.tg` count code
points, as Python does; the bytes stay UTF-8. MIR `str_len`, `str_index`, `str_slice`,
`str_slice_from` and `str_byte` (the `__rt_byte` of rt files) take and give code-point
indexes (MIR.md). The layout of a str is unchanged (`[tag][byte length][bytes]`); the tag
word carries what makes this cheap:

| tag word | meaning |
|---|---|
| `1 + 0x100` | ASCII: byte length = code points; every operation is the old byte operation |
| `1 + 0x200 + count << 32` | not ASCII, `count` code points |
| `1` | not known yet (a str built at run time from non-ASCII parts); the first `len` scans it and stores one of the two above |

Strings in `.rdata` get the exact tag at compile time (`win_str_tag_of`); `int_to_str`
and `chr` below 128 are ASCII; concatenation, repetition and `join` AND the ASCII flags of
their parts. Cost: an ASCII str costs what it did (one test of the tag inline in the stack
back end). A non-ASCII str: `len` is O(1) after the first scan; `s[i]` and `__rt_byte`
convert the index with `str_cp_off`, which keeps 8 cache slots (`(address >> 4) & 7`,
24 bytes each: str, code point, byte offset) and walks from the cached position, so a
loop over the characters is O(1) a step and a random index costs a walk proportional to
its distance in bytes. The cache relies on strings never being freed (true today; a
freeing str must clear its slot).

`ord` of a one-character string and `chr` were already code points. `bytes` keep byte
semantics (as in the reference interpreter): their boxes are flagged ASCII, which means
"indexed by byte"; `b[i]` of a byte from 0x80 is a new one-byte box (`tigrc run` makes a
bytes constant one host character per byte). The compiler adapts by itself: `strings_are_bytes()` (pipeline) and
`win_strings_are_bytes()` (win_pe) are false once it runs with this runtime.

The rt `upper` / `lower` map Latin-1, Latin Extended-A, the Vietnamese letters (Latin
Extended Additional, O/U with horn), basic Greek (with the accented vowels) and Cyrillic
one to one; `strip` also removes U+0085, U+00A0, U+1680, U+2000..U+200A, U+2028, U+2029,
U+202F, U+205F, U+3000.

### One-character strings

`s[i]`, `chr(c)` and iteration give, for a character below 128, an entry of a static
table in `.rdata` (129 boxes of 24 bytes: the 128 ASCII characters and the empty string)
instead of a new allocation.

### The stack

- **Depth limit.** Every function of the program (both back ends; `tigrc run --native`
  runs the same image) calls `l_depth_enter` in its prologue and `l_depth_leave` before
  `leave; ret`: one counter per thread, in a TEB TLS slot (`TlsAlloc` at start; `.bss`
  holds the slot's `gs:` offset; a library frees the slot on unload, and an index past the
  TEB's 64 slots uses `gs:[0x28]`). A single shared counter drifted into false overflows
  under `mem.thread_create` and its cache line serialized the threads. The 100,000th nested
  call of a thread ends the program with
  `trap: stack overflow` and status 70, which is exactly the reference interpreter's
  limit (`f(99998)` of a function recursing to 0 runs, `f(99999)` traps), whatever the
  frame sizes. `tigrc run` (mir_interp) has the same limit. Cost: two calls of a 5-instruction
  leaf routine per call; about 10 bytes a function.
- **Stack reserve** (`WIN_STACK_RESERVE`, win_pe.tg): 64 MiB (was the writer's 2 MiB),
  enough for 100,000 frames of about 600 bytes; only address space is reserved.
  `tigrc run --native` runs the program on the compiler's main thread, whose reserve is
  the same value since tigrc.exe is built by this back end.
- **Probes.** A frame or an outgoing argument area of a page or more is allocated a page
  at a time, touching each page (`win_rt_stack_sub`: prologues of both back ends,
  `win_cg_call`, `fn_call`); before, a function with about 500 locals or a call with as
  many arguments jumped over the guard page and crashed.
- **Real exhaustion** (frames larger than 600 bytes nested deeply): the vectored handler
  below turns `EXCEPTION_STACK_OVERFLOW` into the same `trap: stack overflow`, status 70;
  `SetThreadStackGuarantee(64 KiB)` keeps room to print it.

### Hardware faults

The entry point registers a vectored exception handler (first in the chain) and an
unhandled-exception filter. Stack overflow anywhere: the trap above. A hardware fault
(`access violation`, `illegal instruction`, `integer division by zero`, `integer
overflow`, `privileged instruction`, `in-page error`, `misaligned data`, the floating-point
kinds) whose address is in the program's code, and any other exception nobody handles:

```
fatal: access violation at 0x10ed (offset in the program image)
```

on stderr (an address outside the image is printed as it is, `(outside the program
image)`), then `TerminateProcess` with the exception code as status (0xC0000005 ...), so
a test harness still sees a crash, but Windows Error Reporting is never involved: no
report, no dialog, no process left behind. An exception inside a C function called
through `@extern` that the C code handles itself is not touched (the address test).

**WER reports and zombie processes (investigated).** The 300+ reports in
`C:\ProgramData\Microsoft\Windows\WER\ReportArchive` (capped at about 500, so a count
does not grow: compare names) came from (1) the PowerShell test scripts, which run
crashing executables (mostly the `.ref.exe` of the Rust path in `check_native_win.ps1`,
and old-runtime stack overflows) with the shell's error mode 0x8001, which lacks
`SEM_NOGPFAULTERRORBOX`: every crash was reported; (2) the Python runners, which set the
error mode, still got a few reports when many crashes ran in parallel. The ~120
processes without threads were held open by the Program Compatibility Assistant service
(PcaSvc held about 62,000 process handles) and appeared together with reported crashes.
Fixes: the runtime handler above (a program built by this compiler no longer crashes into
WER), and every `tests/check_*.ps1` now calls `SetErrorMode(0x8003)` at its start
(inherited by what it starts). Measured: 5 crashing old executables started from
PowerShell left 5 reports; the same with the error mode, 0; 10 crashes of new
executables (access violation, runaway recursion), 0.

### Located errors

- The back ends' `undefined name: x (in function f)` and `wrong number of arguments in a
  call of C.m (in module level)` (code the front end let through) are printed as
  `file:line: ...` (`compile_locate`, pipeline.tg: the first use of the name in that
  function or in the module-level statements, else the definition of the callee).
- More than 200 nested expression levels is an error with a location instead of a stack
  overflow of the compiler (before: at about 1,300 parentheses). Since the merge with
  ONO-0438 (ONO-0454) this is ONO-0438's `nesting too deep: more than 200 nested levels`,
  which counts levels as the oracle does (E0109); ONO-0439's own counter was removed.
- `self.a: T = v` in a method is an assignment to the field; when the class body does not
  declare the field, `T` is its type (the oracle rejects this form;
  `win_expected_win_test_rtfix_fieldann.txt`).
- `ord` of one character that is not well-formed UTF-8 (a string literal with an invalid
  byte sequence; the lexer accepts it, ONO-0438) is U+FFFD instead of a TypeError, so such
  a source no longer stops the compiler without a location.

Fuzz triage (`tests/fuzz/findings/known.txt`): the classes `REJECT-NO-LOCATION` x3 and the
two `exit 0xC00000FD` crashes are gone. Two lines were added, both the depth limit above:
`COMPILER-CRASH trap: trap: stack overflow` (a flat chain of 65,536 `+` still recurses
that deep in the compiler, now a clean trap instead of a WER crash; the oracle compiles
it) and `WRONG-OUTPUT exit 70; stdout differs from the expected value` (recursion
524,288 deep: the oracle traps as well).

Not done: division by a constant without `idiv` in the stack back end (not trivial there:
the operand-stack code has no constant operand; the SSA back end is the place, ONO-0441).

Tests: `win_test_rtfix_unicode`, `_chars`, `_depth`, `_overflow`, `_bigframe` (a generated
program: 6,000 locals, a call with 1,200 arguments), `_fieldann`,
`win_test_ffi_rtfix_fault` (`win_expected_win_test_ffi_rtfix_fault.txt` / `.exit`).

## ONO-0454: integration round 5 (sh/rtfix into the integration branch)

What changed where ONO-0439 (strings by code point, stack, faults) met ONO-0438 (modules,
strict front end), ONO-0440 (dict/set hash tables), ONO-0442 (ownership in builds) and
ONO-0443 (parallel check scripts):

- **Nesting limit**: one counter, ONO-0438's `nest_in` (`nesting too deep: more than 200
  nested levels`, counted as the oracle counts); ONO-0439's second counter in
  `parse_expr_any` is gone (with both, the limit was about 100).
- **Located back-end errors** (`compile_locate`) use the program ONO-0442 keeps in
  `Compilation` (`loader`, `root`); module members are matched by `mod_bare_name` and the
  message goes through `mod_display`.
- **dict / set with str keys**: `rt_coll_hash_s` hashes the code points (`__rt_byte` gives
  code points now), the same for a str whatever its tag word says (literal, concatenation,
  slice, `chr`, `join`); keys are compared with str `==` (bytes). The rt code reads no
  tag word. Tests: `win_test_dict_unicode` (against `tigr run`), `win_test_set_unicode`
  (expected output from CPython). The repr of a str key still escapes only ASCII control
  characters (CPython also escapes U+0080..U+00A0 and other non-printable code points).
- **UTF-8 check of a source file**: `lex_utf8_error` looked only where `strings_are_bytes()`,
  which is false with the code-point runtime, so it switched itself off; and a str of the
  native runtime cannot show every malformed sequence (a continuation byte after an ASCII
  character is invisible to `s[i]` and `ord`, yet slices keep it). The module loader now
  reads the file's bytes (`fs.read_bytes`) and checks them (`utf8_bad_line`: RFC 3629, no
  overlong forms, surrogates or values above U+10FFFF): `file:line: source is not valid
  UTF-8`. Skipped when the compiler runs interpreted (argv[0] is a `.tg` file), where
  `fs.read_text` already stops on invalid UTF-8. Cost when the compiler compiles itself:
  about 14 MB peak and 0.1 s (the old check cost about 35 MB, mostly one allocated
  one-character str per character). Strict cases `bytes_utf8_*` (`\xNN` in a case named
  `bytes_*` is a raw byte; `check_strict.ps1`).
- **Error mode**: `SetErrorMode(0x8003)` is set once in `tests/check_common.ps1`; the error
  mode belongs to the process and is inherited by every child, so the runspace pool's
  workers are covered. Scripts that do not dot-source `check_common.ps1` keep their own call.
- **Ownership**: the ONO-0439 test programs pass the check unchanged (no marker).
- Corpus: same 911 -> 953, wrong 16 -> 5, crash 31 -> 0; accepts-bad 38 -> 41 (three
  programs with `self.items: list[int] = []` in `__init__`, which ONO-0439 accepts on
  purpose; the oracle says "not supported yet"). DaomaiUI `test_dui_layers`, `_raster` and
  `_widgets` are SAME.
- Cost (`record_cost.ps1`): stage 2 5.14 s -> about 4.1 s, image 1,501,696 -> 1,590,784
  bytes (+5.9 %: the depth counter calls, the probes, the fault handler, the str leaf
  routines), peak 797 MB -> about 310 MB (the static one-character strings: the compiler's
  lexer no longer allocates a str for every character it looks at).

## ONO-0456: print with any number of arguments

`print(*values, sep=" ", end="\n")` as the Rust-hosted compiler: zero, one or many values of the
types the one-argument `print` takes (each formatted exactly as `print(x)` does it), `sep=` and
`end=` (str expressions, any order, after the positional ones). Each value is turned into its
text when it is evaluated (left to right; `print(l, push(l))` shows `l` before the push, as the
oracle does), nothing is written until all are evaluated (a trap in the third argument writes
nothing of that print). Rejected with `file:line: message`: `file=` (use `eprint`), `flush=`
(the Rust-hosted compiler rejects it too), `sep=None` / `end=None`, a non-str `sep` / `end`, an
unknown keyword, a positional argument after a keyword, and any of this in a program that defines
its own `print`. Dicts and sets in a print with several arguments work (the Rust-hosted `tigr run`
stops with an internal error for them; CPython prints them). How: the parser rewrites such a
call to `__print(__ptext(a), ..., sep=, end=)` (`Parser.print_desugar`); see MIR.md, section
ONO-0456 (`print_raw`). `interp/mir_interp.tg` uses `print(text, end="")` in `op_print_raw`:
the one place in the compiler's sources that uses the feature.

## ONO-0457: one permissive language; ownership as a classifier (2026-12-03)

ADR-0023 step 1, front end only (no change to generated code). A build still runs
`ownership/core.tg` between type checking and lowering, but a finding no longer stops it:
the values it concerns are classified *shared* (to be reference counted by the task that lowers
drops), every other list or class value *unique*. Rule, limits and formats:
`pipeline/OWNERSHIP.md` section 12.

- Accepted now: every program the type checker accepts, with Python's aliasing (`b = a` on a
  list, dict, set or object gives a second name for one value; a use after what used to be a
  move; one object in two containers; the same list passed twice; `for k in [1, 2, 3]`;
  `print(list(d.keys()))`). Nothing is freed yet, so no code generation was needed:
  `tests\win_test_shared_*.tg` (expected output from CPython 3.11, the Rust-hosted oracle rejects
  them).
- `--strict` (builds and `tigrc run`): every finding is an error and stops the build, as before.
- `--explain-shared` (builds and `tigrc run`): one line per shared value on stdout,
  `file:line: shared: <what>: <reason>`, sorted by file and line, then
  `shared: <n> value(s) in <m> function(s); unique: <k>`. With only this option nothing is
  written (no lowering).
- `--emit-drops` writes dump format v2: every drop / temp line has `class=unique|shared|...`, and
  `bind`, `shared-temp`, `shared-type`, `classes` lines follow.
- The marker `# tigr: ownership=unchecked` is gone (from the compiler and the 26 test programs
  that had it).
- The compiler's own sources stay strict-clean (gate L4: `tigrc.tg --strict` has no error and no
  shared value; 3,095 unique bindings). `rt\*.tg` functions are still not analysed.
- Gaps: `str` / `dict` / `set` / tuple values are not classified (plain values, never freed);
  the classification is per binding for a whole function and spreads through types, so it is
  conservative (OWNERSHIP.md 12.3).

## ONO-0458: class protocols (2026-12-03)

Everything is lowered in the front end to existing MIR (no new instruction). Output and exit
status follow `tigr run` of the Rust-hosted compiler, which differs from Python and from
`docs/classes-g2.md` in the places listed at the end.

Supported now:
- `@dataclass` and `@dataclass(...)` on a class: a generated `__init__` (one parameter per
  annotated field, in order; a field's `= default` is the parameter's default; keyword
  arguments work) unless the class has its own, and a generated field-by-field `__eq__`
  (so `!=` too) unless it has its own. Methods, `@staticmethod`, `@classmethod` (`cls(...)`)
  and field assignment work as for any class. `print` gives `<C object>`, as in `tigr run`.
  (`cp_dataclass_pass`: the methods are AST nodes added before the declarations are read.)
- `a + b`, `-`, `*`, `/`, `//`, `%` with an object on the left call its `__add__` `__sub__`
  `__mul__` `__truediv__` `__floordiv__` `__mod__` (virtual where overridden); `a op= b` is
  `a = a.__op__(b)`; `obj(args)` of a variable holding an object calls its `__call__`.
- `hash(x)` of int (itself), bool (1 / 0), None (0), str (`h = h * 31 + byte` over the UTF-8
  bytes, wrapping 64-bit: `runtime/hash.tg`), an object with `__hash__`, a dataclass (the same fold
  over its fields; a float field stops the program, `trap: unhashable type`, status 70).
- `type(x)`: the str `<class 'T'>` of the static type (`int` `str` `bool` `float` `NoneType`
  `list`, the class name, `object` for every other type); `type(a) == type(b)` compares texts.
- `callable(x)`: True for a function value and for an object whose class has `__call__`.
- `isinstance(x, T)` with T one of `int` (a bool is one) `str` `bool` `float` `list`, a class,
  or a tuple of these; decided from the static type, except for the classes of a tuple when x is
  an object (`instance_of`).
- `C.__name__`, `C.__doc__`, `C.__module__` of a class and of a top-level function (`""` when
  there is no docstring, `__main__`).
- `getattr(o, "f")`, `getattr(o, "f", default)`, `hasattr(o, "f")` (fields only),
  `setattr(o, "f", v)` and `delattr(o, "f")` as statements, with a str literal name; the call
  is rewritten to `o.f`, the default, `True`/`False`, `o.f = v` or nothing.

Rejected with `file:line: message` (as by `tigr run`, unless marked): reflected operators
(`3 * obj`), unary and bitwise special methods, `**` on objects; a dataclass field that is
not a number, bool, str or None (E0357); a field without a default after one with; `@dataclass`
on a class with a base class (marked: `tigr run` accepts it and leaves the base fields
unassigned); `hash()` of a float, a list, a tuple, a fixed-width value; `hash()` of an object
without `__hash__` (marked: `tigr run` raises TypeError at run time, exit 1); `type(x).__name__`,
`type(x) is T`, `type(x) == int`; `isinstance` with `dict`, `tuple`, `set`; `__module__` of a
name of an imported module (marked); `obj.__class__`, `obj.__doc__`, `__qualname__`, `__mro__`;
class-level constants (`class C: LIMIT: int = 3`: `tigr run` rejects them too); getattr and
friends with a name that is not a literal.

Where `tigr run` differs from Python or the documents (followed here):
- `@dataclass` options (`eq=False`, `frozen=True`, `order=True`, positional arguments) are
  accepted and ignored: `frozen` instances can be assigned, `eq=False` still compares fields,
  `order=True` gives no `<`. `classes-g2.md` section 6 says they are honoured or rejected.
- A dataclass field must be a number, bool, str or None (another dataclass is "move-only");
  `classes-g2.md` G2-C6 allows copyable dataclass fields.
- A dataclass is hashable (Python sets `__hash__` to None when `eq=True`); hash values are not
  Python's (ints hash to themselves, `-1` included; str hashes are deterministic).
- `type(x)` is a str, not a type object, and its argument is not evaluated; neither is the
  argument of `isinstance` when the static type decides it, nor the object of `hasattr`.
- `f.__doc__` without a docstring is `""` (Python: None); `delattr` leaves the field in place.
- `x in xs` for a list of objects compares identity in `tigr run`; this compiler (ONO-0420)
  calls `__eq__` (a pre-existing difference, not changed here).

The ownership check (`ownership/core.tg`) treats `a + b` on objects like the call
`a.__add__(b)` (a fresh owned value, operands borrowed); before, `c = a + b` was E0406.

## ONO-0459: built-in module members written in Tigr (2026-12-03)

`from <built-in module> import name [as alias]` works for every module the Rust-hosted
compiler accepts it for (`sys math json re os io net database tls http crypto websocket
logging fs mem path compression time functools random datetime copy collections itertools
daomaiui quic binformat ed25519 subprocess`; `threading`, `queue`, `concurrent`,
`dataclasses`, `enum`, `tigr`, `std` stay rejected as there). The name is bound to the
member (`ModNames.bind_from_builtin`; every use becomes `module.name`), a name the module
does not provide (list `mod_builtin_provides`, the Rust-hosted loader's lists) and `import *`
are errors with file and line.

The members below are functions of `runtime/json.tg`, `json_float.tg`, `random.tg`, `time.tg`,
`fs.tg`, `re.tg` (all top-level names `rt_<module>_...`). The checker picks the function
from the argument types (`stdmod_pick` in `pipeline.tg`) and the lowerer emits a direct
`call`; the rt file is loaded only when the program uses it. No new MIR instruction, no
machine code: the operating system is reached through `@extern` kernel32 declarations in
the rt files (`QueryPerformanceCounter`, `GetSystemTimePreciseAsFileTime`, `Sleep`,
`DeleteFileW`, `FindFirstFileW` ..., `FormatMessageW`).

| member | accepted | as the Rust-hosted compiler |
|---|---|---|
| `json.dumps(x)` | `int`, `float` (the text of `str(x)`), a `str` literal (serde_json escaping: `\" \\ \n \r \t \b \f`, other control characters `\u00xx`, non-ASCII unchanged), a `bool` literal, `None` (`null`) | same: a `str` or `bool` that is not a literal, a list or a dict is rejected there too (list / dict it encodes at run time: not here) |
| `json.loads(s)` | a `str` literal that is a scalar JSON text: int (fits `int`; else float), float, string (all escapes, surrogate pairs), `true`/`false`, `null` | typed as there (`-0` and numbers with `.`/`e` are floats). A text that is an array or an object, or any non-literal `str`, gives a dynamically typed value there: rejected here |
| `random.random() randint(a, b) seed(n) choice(xs) shuffle(xs)` | the types of `tigr_sema` `random_mod.rs` | SplitMix64 of `tigr_math::random`: a seeded sequence is bit for bit the same (`randint` over the full `int` range included); an unseeded generator starts from the clock; `randint(a, b)` with `a > b` and `choice([])` are traps (status 70) with the same messages. `choice` / `shuffle` take a list of any element type |
| `time.now() time.time() monotonic() perf_counter() sleep(secs)` | `sleep` takes a `float` | seconds since 1970 / since the first call of `monotonic`; a `sleep` of 0 or less (or NaN) returns at once |
| `fs.remove(path)`, `fs.list_dir(path)` | `str` | `DeleteFileW` / `FindFirstFileW`; the names in the order the file system gives them, without `.` and `..`; a failure is the trap `fs.remove 'p' failed: <system message> (os error N)` as there |
| `re.sub(p, r, s)` | `p` and `r` literals; `p` not empty and without regex syntax (`\ . ^ $ | ? * + ( ) [ ] { }`), `r` without `$` | every occurrence replaced, as there. A regex engine is not part of the run time yet |
| `sys.exit()` | no argument | exit status 0 |

Not done: `compression.gzip_decompress` / `gzip_compress` (the base64 and gzip framing, the
CRC check and the error texts of flate2 are not reproduced, and `gzip_compress` would have to
write the same bytes as flate2), `sys.version` and the other attributes of `sys` (the
Rust-hosted `tigr run` prints nothing at all for `print(sys.version)`, `print(pi)` after
`from math import pi`, or `print(len(argv))` after `from sys import argv`: the constants of a
module imported by name are not typed there; here they are real values, so these programs
differ by design), `json` of arrays and objects, the other members of `random`, `os`, `io`,
`path`, ...

Image cost (bytes of the executable of a one-statement program: 13,824 without any of these):
`json.dumps(5)` 13,824; `json.dumps("a")` with `json.loads` of a string and of a float 35,840
(float run time included); `random.seed` + `randint` 15,360; `time.monotonic()` 14,848;
`fs.list_dir` 18,432.

Differences between `tigr run` and the documents: none found. Known gaps of the self-hosted
compiler seen on the way: `len` of a non-ASCII `str` counts bytes (the oracle counts code
points); `print` with several arguments (ONO-0456).

Tests: `tests/win_test_stdmods_*.tg` (json, random with its two traps, time, fs with its two
traps, import, sysexit, re); `tests/corpus/run_corpus.py` marks the three programs whose
output is an unseeded random number as SKIPPED (`NONDETERMINISTIC`).

## ONO-0460: encoder byte matrix (plan item P-03)

`tests/win_test_x64_encode.tg` imports `win_x64` and prints, as hex, the bytes of every encoder
method of `X64Asm` (all 63 of them, the low-level helpers included): all 16x16 register pairs of
the register-register forms, every base register (RSP/R12 with their SIB byte, RBP/R13 without a
disp-less form) with displacements 0, 1, -1, 127, 128, -128, -129, 2^31-1, -2^31, immediates at
the imm8/imm32 edges and the imm64 values of `mov_ri`, SIB scales 1/2/4/8 with every index, every
condition code of `setcc`/`jcc`, labels forward and backward through `resolve()`, the RIP-relative
and SSE forms, byte loads and stores: 10,820 cases in 1,057 lines (151,479 bytes), 0.7 s native.
The output grammar and the matrix scheme are in the program's header.

- **Golden file**: `tests/win_expected_win_test_x64_encode.txt`. `check_native_win.ps1` lists the
  program in `$goldenNames`: its native output must equal that file, also when it equals the Rust
  path's output (both compile the same `win_x64.tg`, so only a fixed file catches a change of the
  encoder). `native\` is a module search folder of the test programs (`$searchPaths`), not part of
  the reference-cache key. The Rust path does not build the program (`unsupported type annotation
  X64Asm`: an imported class), so the L1 line says `ref differs or did not build`.
  `check_wasm.ps1` skips it (the wasm driver has no `native\` search folder).
- **Hand-checked subset**: the 186 `H` lines (163 instructions and 23 `raw.*` fragments of
  `b`/`imm*`/`rex`/`modrm_rr`/`mem`/`memx`/`rip_disp`/`rel32_to`) carry bytes written from the
  encoding rules (REX.WRXB, ModRM, SIB, disp8/disp32, imm8/imm32/imm64) and are compared at run
  time (`OK`/`MISMATCH`, then `# hand-checked: 186 ok=186 mismatch=0`).
- **Oracle (development only, never at gate time)**: `tests/tools/x64_encode_oracle.py`
  (`python -I -X utf8`, Python 3.11.0) decodes every non-raw case of the golden file with GNU
  objdump 2.47.20260726 (Binutils for MinGW-W64 x86_64, `F:\Android_Build\mingw64\bin\objdump.exe`,
  `-M intel`) and checks that each case decodes to exactly the expected instruction(s), lengths
  included, from the form and parameters alone. Result on the committed file:
  `ORACLE: cases=10797 ok=10797 mismatch=0 rex40=540` (540 redundant REX 0x40 prefixes, see below).
  It was checked to catch single-byte changes (a wrong REX.R, a wrong displacement byte, a wrong
  condition code: 3 of 3 reported).
- **Defects found**: none. Non-canonical but correct: a REX prefix is always emitted (0x40 where no
  bit is needed; needed for spl/bpl/sil/dil in the byte forms, redundant in `setcc` for the other
  registers, `store_byte` with al..bl, `store_byte_imm` with bases 0..7 and `sse_rr`/`cmpsd`); the
  SIB forms always carry a displacement (disp8 0 for disp 0); `mov_ri` never uses the 5-byte
  `B8+r imm32` form. Documented behaviour: an index of 4 (RSP) in `loadx`/`storex`/`leax`/
  `load_bytex` encodes SIB index 100, "no index", so the operand silently loses its index.
- Out-of-range operands (immediates or displacements that do not fit, registers above 15, shift
  counts above 63, `alu_mi` immediates outside imm8) are truncated silently: plan item P-06, no
  negative cases here.
- Changing the encoder on purpose: re-run the program, review the diff of its output, run the
  oracle on the new output, and commit the new golden file with the change.

## ONO-0464: types of unannotated code

**Cause of the old limit.** `TypeChecker.check` repeated whole-program passes (module level,
then every function in table order) until nothing changed, at most 20. A type that has to travel
against that order moves one function per pass: a chain `f0 .. fN` called from its end (the
parameter type goes down one function per pass), a closure nested N deep (the result comes out one
level per pass). Past 20 steps the type stayed unknown: `cannot determine the type of the result of
f31` (callchain_32), `... of lv0` (closures_20). Not an order bug and not a missing case: the cap.

**Now.** The types settle on a work list (`inf_settle`): one unit (a function or the module level)
is checked at a time. `TypeInfo` records which functions and classes the unit read (`inf_read`, in
`find_fn`, `find_var`, `find_field`, `fn_value_type`, and at every call in `pass_args` /
`result_of`) and logs every slot that changed (`inf_store`, in `set_var` / `set_ret` /
`set_field`); a change puts back exactly the units that read the changed function or class, and
that function. The whole-program passes then run until a pass changes nothing (no count cap);
normally that is one pass, which reports the errors.

**What bounds it.** `unify` only fills unknown parts in (or moves a class up to a common base), so
every re-check is caused by a strictly more complete type: the work is bounded by the number of
slots times the depth of their types. A type deeper than `4 * nodes + 16` cannot be built by the
program and contains itself (`x = []; x = [x]`, which compiled before): it
is refused and reported (`the type of a value here would contain itself`). A recursion or mutual
recursion without a base type runs out of changes and stays an error with file and line (`cannot
determine the type of the result of f`).

**Implicit generics that are never called** (a top-level `def` with a parameter that nothing gives
a type, which no checked code refers to, directly or through other such functions) are not
type-checked and get no code, as `docs/diagnostics.md` (types, E03xx) says and the Rust-hosted
compiler does; undefined names in them are still errors. A function that is referred to (called,
or used as a value) and still has a parameter without a type stays the error `cannot determine the
type of x`.

**Measured** (fixed-point `tigrc2.exe`, median of 3, generator `tigr-stress/deep/gen_deep.py`
shapes): call chain of 10 / 100 / 1,000 / 2,000 functions: 0.029 / 0.040 / 0.230 / 0.440 s
(linear; before: rejected from 32 on). Nesting 10 / 20 / 30 / 40 / 50 / 60 / 70 / 90: 0.041 /
0.052 / 0.079 / 0.113 / 0.210 / 0.299 / 0.429 / 0.886 s (the source of nesting N has N^2/2 names;
each captured name walks up the enclosing functions, so the time grows a little faster than the
source). `find_fn` (a scan of every function per call) and `add_capture` (a scan of every capture)
now use indexes. Self-compile (median of 5): 5.1 s before, 3.5 s after.

**Not changed:** deep class hierarchies (`hiernosuper_200`: 4.7 s, `_400`: 58 s) are as slow with
annotations on `main` (the same 5.1 s / 63 s): the cost is outside inference.

Tests: `tests/win_test_infer_{chain,nest,mutual}.tg`; strict cases `infer_*` in
`tests/win_strict_cases.txt`.
## ONO-0463: wide integers (`u128`, `i128`), and literals at 2**63

### The defect

`tigrc` trapped (`trap: integer overflow in '-'`, status 70) on a `u64` / `usize`
literal whose bit pattern is the int minimum (`9223372036854775808`,
`0x8000000000000000`): `fx_literal_instrs` wrote that pattern with `int_to_str`, which
negates its argument. It is now `iconst -9223372036854775807 iconst 1 isub`. The
neighbours were checked against `tigr run` (`.scratch` probes, not kept): `2**64 - 1` and
`2**64` of `u64` in decimal, hex, binary and octal (the second is E0331 in both),
`9223372036854775808` of `i64` (E0331 in both), `9223372036854775808` with no annotation
(E0303 / "does not fit an int" in both), and `-9223372036854775808` as an `int`, which
`tigr run` accepts and `tigrc` rejected: it is accepted now (`a = -9223372036854775808`,
`print(-9223372036854775808)`, a `range` step). The compiler folds no constant
expressions (`9223372036854775807 + 1` traps at run time in both).

### Representation and cost

A `u128` / `i128` value is a reference to an immutable object `RtWide` of
`runtime/wide.tg`: the 128-bit two's-complement pattern in four limbs of 32 bits (one
object: header + 4 words). The type is static; the routines take `s` (0 / 1) where
the signedness matters. Every operation is a call of an `rt_wide_*` routine written in
Tigr (no machine code was added) and makes a new object; nothing is changed in place, so
values may be shared freely, and since the native run time frees nothing, a loop that
makes 128-bit values grows the heap by about 48 bytes per result. The routines keep
every int below 2**63 (32-bit limbs, 16-bit halves for products), so they cannot overflow
an int themselves. Fast paths: `* // %` of operands that fit an int use the int
operation; a divisor below 2**31 divides limb by limb; the general division is shift and
subtract, one bit per step (simple before fast). `runtime/wide_exc.tg` holds the routines
that raise (`//` `%` with a zero divisor, a negative shift count), so a program without
them is not lowered with the exception machinery.

Measured (this machine, one run each): 10**6 iterations of `t = t + u128(i) * u128(i)`
1.45 s and 244 MB peak (`tigr run`: 0.77 s); 10**5 iterations of a 74-bit `i128` divided
by a small one 1.0 s, 112 MB (`tigr run`: 0.16 s). Image of `print(int(a + a))` with
`a: u128`: 24,576 bytes (20,480 for the same with `int`); with `//`: 35,840 (runtime/exc.tg
comes in).

### What is supported (each checked against `tigr run`)

- Annotations, inferred locals, parameters, results, fields, globals, list elements
  (`list[u128]`, `list[list[i128]]`, comprehensions), dict values, tuple elements,
  closures and lambdas; literals up to 2**128 - 1 / down to -2**127 in decimal, hex,
  binary, octal with `_`, in typed slots, `W(literal)`, list displays and `append`.
- `+ - * // %` and unary `-` (i128) with the oracle's traps (`integer overflow in '+'`
  ..., `'//'` for `MIN // -1`, `MIN % -1` is 0); `ZeroDivisionError` (both texts) and the
  `ValueError` of a negative shift count can be caught; `<< >>` with an `int` (or
  `usize`) count: a lost bit is `integer overflow in '<<'`, a count of 128 or more
  `shift amount out of range`; `& | ^ ~`; augmented assignment.
- `== != < <= > >=` (signed or unsigned order).
- `u128(x)` / `i128(x)` of int, bool, every fixed-width type and each other (range
  traps `integer out of range in u128()`); `int(x)`, `u8(x)` .. `isize(x)` of a 128-bit
  value (`integer out of range in int()` ...); `float(x)` (rounded to nearest even).
- Methods: `wrapping_add/sub/mul/neg/shl/shr`, `saturating_add/sub/mul`,
  `wrapping_into(T)` (both ways), `cast_signed` / `cast_unsigned`, `count_ones`,
  `leading_zeros`, `trailing_zeros` (`u32` results), `rotate_left/right` (count modulo
  128), `swap_bytes`, `is_power_of_two` / `next_power_of_two` (u128 only; overflow is
  `integer overflow in next_power_of_two()`), `to_le_bytes` / `to_be_bytes`,
  `u128.from_le_bytes(b)` / `from_be_bytes`.
- Every executor: the stack back end, `tigrc run` (the routines are ordinary MIR
  functions), `tigrc run --native`, and `--backend=ssa`, which compiles the `rt_wide_*`
  routines and their callers itself (only `__exc_report` falls back, as before; no SSA
  file was changed).
- Also accepted now: `xs[i]` with `i: usize` (read, `+=`, `del`; the index goes through
  `u64_to_int`).

### Rejected (compile error with file and line), as in `tigr run`

`print` / `str` / `repr` / f-strings / `hash` / `bool` / truth values of a 128-bit value,
`min` / `max` / `abs` / `sum` / `sorted` / `sort`, `in` / `index` / `count` / `remove`
and `==` of lists or tuples holding them, dict keys and set elements, `**`, `/`, mixing
with `int` or another type, `-` of a `u128`, `checked_*` / `overflowing_*`, `pow`,
`u128(str)` / `u128(float)`, a `u128` shift count, a non-`int` rotate count, an `int`
literal as the argument of a `u128` parameter.

### Differences from `tigr run`

- `to_le_bytes()` / `to_be_bytes()` give a `list[u8]` (the oracle has `Array[u8, 16]`,
  which the self-hosted compiler does not have): `x: list[u8] = a.to_le_bytes()` and
  `u128.from_le_bytes(bytearray(16))` are accepted here and rejected there (a list of
  another length is the trap `from_le_bytes / from_be_bytes needs exactly 16 bytes`), and
  a temporary as the argument (`u128.from_le_bytes(a.to_le_bytes())`) is accepted here
  and E0406 there.
- `sorted(xs)` of a `list[u128]` is rejected here; `tigr run` accepts it and returns the
  list unsorted (`[3, 1]` stays `[3, 1]`: a defect of the oracle).
- `xs[i]` with `i: usize` above the largest int is the trap `integer out of range in
  int()` here.

Tests: `tests/win_test_wideint_basic.tg` (the edges 0, ±1, 2**63, 2**64 - 1, 2**64,
2**127 - 1, -2**127, 2**128 - 1, every operation and method, fields, lists, the caught
exceptions, the u64 / int literals at 2**63), `tests/win_test_wideint_mix.tg` (400 rounds
of a 128-bit generator through every operation, checksummed), and 15
`tests/win_test_wideint_trap_*.tg`.
## ONO-0465: float-domain errors are exceptions; Unicode case mappings (2026-12-03)

### Float-domain errors

Every float-domain error that CPython 3.11 raises is now that exception, with CPython's
class and message: catchable by its class and its bases (`ArithmeticError`, `Exception`),
and when nobody catches it, `<Class>: <message>` on stderr and exit status 1. Before, each
was `trap: <message>` with status 70 and no handler saw it. The scheme is ONO-0419's:
`raise` in the rt files, and for `fdiv` the operand test of `exc_expand` (`../MIR.md`,
section ONO-0465).

| Operation | Class: message | `tigr run` (Rust-hosted) |
|---|---|---|
| float `/` by 0.0 or -0.0 (also `math.log(x, 1.0)`) | ZeroDivisionError: float division by zero | same |
| `int / int` by 0 | ZeroDivisionError: division by zero | same |
| float `//` by zero | ZeroDivisionError: float floor division by zero | same |
| float `%` by zero | ZeroDivisionError: float modulo | same |
| `0.0 ** y` (y < 0, finite), `0 ** -n` | ZeroDivisionError: 0.0 cannot be raised to a negative power | same |
| `int(x)`, `round(x)`, `math.floor/ceil/trunc(x)` of NaN | ValueError: cannot convert float NaN to integer | same (floor / ceil of a variable: rejected there) |
| the same of an infinity | OverflowError: cannot convert float infinity to integer | trap `float out of range in int()`, 70; `round(inf)` raises ValueError "...NaN..." |
| float `**` overflow (finite operands, infinite result) | OverflowError: (34, 'Result too large') | trap `float overflow in '**'`, 70 |
| `math.sqrt(x)`, x < 0 | ValueError: math domain error | trap `complex result in '**'`, 70 |
| `math.log(x)`, x <= 0 (each argument of `log(x, b)`) | ValueError: math domain error | -inf / nan |
| `math.sin/cos(x)`, x infinite | ValueError: math domain error | nan |
| `math.exp(x)`, x finite above 709.782712893384 | OverflowError: math range error | inf |
| `math.pow(0.0, y<0)`, `math.pow(x<0, non-integer y)` | ValueError: math domain error | ZeroDivisionError / trap `complex result` |
| `math.pow` overflow | OverflowError: math range error | trap `float overflow in '**'`, 70 |
| `float(text)` of no number | ValueError: could not convert string to float: '<text>' | rejected (E0390) |

Still traps (status 70), by decision (ADR-0021) or because CPython has no error there: an int
out of range (`int(1e30)`, `int ** int` overflow), a negative base with a fractional exponent
in `**` (a complex number in CPython), a negative exponent held in a variable of `int ** int`
(a float in CPython), `round(x, n)` with n above 308 (CPython returns a number). `math.sqrt(-0.0)`
is 0.0 (x ** 0.5, as there; CPython -0.0).

Programs that use floats load runtime/exc.tg now (float.tg raises). Image sizes (bytes, before ->
after): `print(x / y)` 30,720 -> 30,720; `print(int(x))` 24,064 -> 24,064; a `try` around a
float division 36,352 -> 36,352; the n-body test 69,632 -> 69,632.

### str.upper() and str.lower()

`runtime/str_case.tg` (loaded for upper() / lower(); the hand-written partial table left
`runtime/str.tg`) maps as CPython 3.11 does: every one-to-one case mapping of Unicode 14.0, the
mappings to several characters (`ß` -> `SS`, `ﬁ ﬂ ﬀ ﬃ ﬄ ﬅ ﬆ`, `ŉ`, `ǰ`, `ΐ`, `ΰ`, `և`, the
Armenian ligatures, the Greek letters with iota subscript, `ẖ ẗ ẘ ẙ ẚ`, `İ` -> `i̇`) and
the Final_Sigma rule of lower() (CPython's `handle_capital_sigma`, case-ignorable characters
skipped). The tables (`runtime/str_case_data.tg`, 21 KB of hexadecimal text) are generated by
`tests/tools/gen_str_case.py` from str.upper() / str.lower() of CPython 3.11.0 itself (the
version is in the file's header); they are read at the first string with a character outside
ASCII, upper()'s and lower()'s separately. Checked against CPython for all 1,112,064 code
points (upper, lower, and the sigma class of each). `capitalize`, `title`, `swapcase`,
`casefold` do not exist in tigrc. A program with `s.upper()` is 24,064 -> 35,840 bytes. The
compiler's own `dll.lower()` (win_memrun.tg) became an ASCII comparison, so the compiler does
not carry the tables (1,688,576 -> 1,686,016 bytes).

`tigr run` follows a newer Unicode than CPython 3.11 (five blocks differ:
`tests/win_test_strcase_table.tg`, whose expected output is CPython's). Both compilers give
`"x".replace("", "-")` = `x` (CPython: `-x-`), and `repr(s)` of a str without quotes.

Tests: `win_test_floaterr_caught` (compared with `tigr run`), `win_test_floaterr_math`
(expected from CPython), `win_test_floaterr_uncaught_{floordiv,mod,pow,idiv,int}` (exit 1,
`tigr run`), `win_test_floaterr_uncaught_{inf,powovf,sqrt,exp,log}` (exit 1, expected from
CPython), `win_test_strcase_special` (`tigr run`), `win_test_strcase_table` (CPython);
`win_test_float_trap_div` / `_int` are compared with `tigr run` now (exit 1), `_parse` expects
exit 1.

## ONO-0467: `--mem-stats` (step M0 of MEMORY.md, 2026-12-03)

Allocation counters in the image, allocation side only: nothing is freed that was not freed
before, no layout changes. Code: `native/win/memstats.tg` (counters, report), hooks of one line
each (`# ONO-0467`) in `win_runtime.tg`, `win_codegen.tg`, `win_sized.tg`, `win_ffi.tg`;
`win_pe.tg` adds the import `HeapSize`, the counter block in `.bss` and the report's texts in
`.rdata` only with the option; `tigrc.tg` and `win_memrun.tg` take the options.

- `tigrc <input.tg> -o <x.exe> --mem-stats`: at normal exit, at `sys.exit` and when an exception
  nobody catches ends the program (status 1, after its message) the image writes one line to
  stderr: `mem: alloc=N free=N live=N peak=B bytes=B` (blocks allocated, blocks freed,
  `live = alloc - free`, the highest sum of live requested bytes, all bytes requested). A trap
  (status 70, also an `assert`, which the front end lowers as `sys.exit(70)`; so a program's own
  `sys.exit(70)` writes nothing either) and a hardware fault write nothing (ADR-0021 decision 5).
- `--mem-stats-table` (implies `--mem-stats`): after that line, `mem: heap-model ...` (the bytes
  under the model of MEMORY.md 1.4: request + 8 rounded up to 16; total, live, peak; live requested
  bytes; bytes freed), `mem: realloc=N freed=B` (slot blocks of growing lists and run-time dicts
  freed), one `mem: kind <k> alloc= bytes= heap= free= freed=` line per kind that occurred, one
  `mem: size <=S alloc= bytes=` line per size class (16, 24, .. 64, then powers of two) and one
  `mem: class <Module::Class> alloc= bytes=` line per class with objects, in class-id order.
- `tigrc run --native [--path <dir>]... --mem-stats[-table] <input.tg>`: the same (the counters are in
  the image's `.bss`; the compiler's own allocations are not counted). `tigrc run --mem-stats`
  without `--native` is refused with status 2: counters in the interpreter are step M3.
- Kinds: `str` (every str built by a run-time routine; `bytes` values made by those routines are
  counted as `str`, so `bytes` stays 0 today), `list` (32-byte header payload, or 48 bytes in
  Windows images that pack lists for FFI), `list.slots` (first slot block), `list.slots.grow`
  (the block of a growing list: allocated and, for the old block, freed
  under this kind, also when the old block was a `list.slots`; `resize` of `win_sized.tg` too),
  `dict.rt` / `dict.rt.entries` / `dict.rt.entries.grow` (the dicts of `win_runtime.tg`, tag 3; the
  `dict` and `set` of programs are `RtCollDict` objects with four `list[int]` columns, so they
  appear as `object` + `class RtCollDict` + 4 `list` + 4 `list.slots`), `object`, `exception` (an
  object whose root class is `BaseException`), `tuple`, `closure` (function values and bound
  methods), `buffer` (UTF-16 paths, the command line, the buffer of `fs.write_bytes`), `mem.alloc`
  (the C boundary; `mem.free` counted as its free), `unknown` (an `alloc` call that does not say
  what it allocates).
- **Unknown**: every allocation of the SSA back end (`ssa_b_alloc`, `native/ssa/build.tg:317`), whose
  files were not to be touched: objects and tuples of functions it compiles. Measured on the
  compiler compiling itself, built with `--backend=ssa --mem-stats-table`: `kind unknown
  alloc=584816`, exactly the objects (no per-class lines then). Step M11 (or M1, which changes
  `ssa_b_alloc` anyway) must emit the kind store before that call: `win_mem_kind(a, e.ms, code)` is
  one `mov qword [rip+d], imm32` with the code `16 + 2 * class id (+1 exception)` for an object,
  `WIN_MK_TUPLE` for a tuple.
- Without the option the image is byte for byte the image of before: every hook tests
  `e.ms.on` at compile time and emits nothing (checked: the baseline compiler of `main` baead26b and
  this one give identical images for every `win_test_*.tg` and for `tigrc.tg`).
- Cost with the option: `alloc` calls a leaf routine (about 55 instructions, no call) and each annotated call
  site stores the kind (11 bytes); `free` calls `HeapSize`. Numbers in
  `benchmarks/results/self-hosted/2026-12-03-ono-0467-mem-m0.md`.
- Check: `tests/check_memstats.ps1 [-Compiler <tigrc.exe>]` builds every program of
  `check_native_win.ps1` with and without `--mem-stats`, runs the stats image twice and requires the
  same stdout and exit status, the plain stderr followed by exactly the `mem:` line (nothing for a
  trap), the same counters on both runs; for `win_test_memstats_*` also `run --native --mem-stats`
  and the `MemPoint` line of the table. Since ONO-0480 it is gate layer `L4m memstats` of
  `check_all.ps1` (gates round and full).

## Windows ownership trace

`daomai build ... --trace-ownership` enables allocation counters and writes counted
object lifetimes to stderr on exit. The default kind is `str`. Use
`--trace-ownership-kind=list` to follow list headers and their retain, release and
free events. The separate list slot allocations are visible in the aggregate counters.

`--trace-ownership-site=FUNCTION` selects a MIR function on the allocation stack.
For strings, `--trace-ownership-site=FUNCTION@FIELD` also records the old and new
values at stores to that field. `--trace-ownership-sample=N` records about one eligible
allocation in every N, where N is a power of two from 1 through 65,536. Each selected
allocation keeps its ID across the subsequent lifetime events.

The report includes trace capacity, dropped events, hash collisions and image base.
Subtract the image base from the recorded caller addresses and resolve the resulting
RVAs against the same executable. Missing FREE events are inconclusive when the
corresponding table entry was evicted or the trace buffer ran out of space.

## ONO-0472: `Array[T, N]`

`Array[T, N]` is accepted in annotations (variables, parameters, results, class fields):
N an integer literal up to 4096; T `int`, `float`, `bool`, `str` or a fixed-width integer
(`u8`, `u32`, `u64`, `usize`, `i32`, ...). It is a value type: a store, a return and a function
entry copy it where the program copies it (see the table in `MIR.md`, section ONO-0472), and an
index outside `0 .. N-1`, a negative one included, stops the program with `trap: index out of
range` (status 70). Supported: a list display of exactly N elements (ints convert in an
`Array[float, N]`, integer literals take the width of an `Array[u8, N]`), `a[i]`, `a[i] = v`,
`len(a)`, `for v in a`, `x, y, z = a`, passing to and returning from functions and methods,
class fields. Rejected with `file:line: message`: `a[i] += v`, `==`, slices, `+`, methods,
nested aggregates (`Array[tuple[...], N]`, `Array[Array[...], N]`), a named or generic length,
a display of another length, a constant index out of range. A plain list (a variable, a call result) cannot be stored where an Array is expected; only a display can. Not rejected although the Rust-hosted compiler does: a list display as an argument for an Array parameter, and print(a), which prints an array as a list. The ownership classifier treats an array as a plain
value (never moved, never shared). Tests: `win_test_array_{basic,types,func,trap,trap_set,
trap_high}` (compared with `tigr run`). The libraries `tigr-sha256`, `tigr-argon2`, `tigr-ed25519`
and `tigr-yescrypt` now get past their `Array` annotations and stop at `rotate_left` /
`rotate_right`.
## ONO-0470: calls and definitions as in CPython

Supported now (each also in `tigrc run` and with `--backend=ssa`):
- Default values are evaluated once, when the `def` runs (module level, class body, or the
  enclosing function for a nested def), left to right; a mutable default is shared between
  calls; `def f(a=1 // 0)` raises at the def. A nested def may now have any default (it had to
  be a literal).
- `*` and `/` in a parameter list: a positional argument for a keyword-only parameter, a
  keyword for a positional-only one, too many positional arguments and a missing keyword-only
  argument are compile errors with CPython's TypeError text (`` `g` takes 1 positional argument
  but 2 were given``, `` `h` got some positional-only arguments passed as keyword arguments: 'a'``,
  `` `k` missing 1 required keyword-only argument: 'd'``). A keyword-only parameter without a
  default may follow parameters with defaults.
- `repr()` of a str quotes and escapes as CPython 3.11 (quote choice, `\\ \n \r \t`, `\xHH`
  / `\uHHHH` / `\UHHHHHHHH` for the code points that are not printable); so do `!r` and `%r`, and
  str elements inside print / str / repr of lists, dicts, sets and tuples. New: str() / repr()
  of a list, repr() of a dict or set, print / str / repr of a tuple, a list / dict / set / tuple
  in an f-string without a format spec.
- `s.replace("", t)` inserts t around every code point, `s.count("")` is `len(s) + 1`,
  `s.split("")` raises `ValueError: empty separator`.

Still rejected or different:
- `*args`, `**kwargs` (parse error, as before), so there is nothing to forward.
- A call through a function value (`Callable`) does not know the parameter kinds or defaults
  (as before: all arguments by position).
- A `def` inside `try` / `with` at module level is still a nested def (as before).
- repr() of a str leaves unassigned code points unescaped (CPython escapes them); repr() of an
  object without `__repr__` inside a tuple uses its `__str__`. A list whose element type was
  never determined (`tr = []` filled only inside an unannotated function, `stress:tg/06_mutual`)
  still prints the elements as numbers: a type-inference gap, not part of this task.
- Calling a function at module level before its `def` has run reads a default that is not set
  yet (CPython: NameError).

The Rust-hosted oracle disagrees with CPython on all of the above (`repr` without quotes, lists
of str printed `[a, b]`, `replace("")` / `count("")`, defaults at the call, `g(1, 2)` accepted);
the tests follow CPython: `win_test_calls_defaults`, `_defaults_raise`, `_kwonly`, `_repr`,
`_strempty` (expected files recorded from CPython), and the expected files of
`win_test_coll_builtins`, `coll_lists`, `fstr_basic`, `print_mixed`, `str_convert`,
`str_methods`, `str_textproc` (their outputs now quote str elements / follow CPython).

## ONO-0485: nested classes, map / filter, type parameters and the `type` statement

All three are rewrites of the syntax tree (no new MIR instruction; every back end, the MIR
interpreter and `--backend=ssa` see ordinary classes, loops and comprehensions).

Nested classes (`NcPass`, run on each file right after it is parsed):
- A class in a class body or in a function (any depth, also in a method or inside `if`) is moved
  to the top level of its file as `Outer::Inner` / `f::<locals>::Inner` (`C::m::<locals>::Inner`
  for a method `m`): two `Inner` of different scopes are different classes. Messages show
  `Outer.Inner`; `type(x)` shows `<class 'Inner'>` (as for top-level classes, the module is
  not shown; CPython: `<class '__main__.Outer.Inner'>`); the uncaught-exception line on stderr
  shows `Inner: ...` (CPython `Outer.Inner: ...`).
- Accepted references: `Outer.Inner` at any depth (also `m.C.Inner` / `C.Inner` of an imported
  class, through ModNames), `self.Inner` / `cls.Inner` in a method of the class or of a class
  derived from it (bases found by name in the same file), a bare `Inner` in the class body
  (base of a sibling class) and in the function that defines it (and functions nested in it),
  annotations naming it bare or dotted from any enclosing class or function, `isinstance`,
  `except Outer.Error`, `raise Outer.Error(...)`, class patterns `case Outer.Inner(...)`,
  static and class methods, inheritance from and by a nested class.
- Rejected: a method of a class defined in a function reading or writing a local variable of
  that function (`a class defined inside a function cannot use the function's local variable
  `x``; Python would close over it). A bare `Inner` inside a method of `Outer` is not rewritten
  (Python: NameError).
- Differences: every call of a function shares one local class (Python creates a new class
  object per call; only identity comparisons of the classes could tell). A class defined inside
  an `if` exists whether or not the branch ran.

map / filter (`MfPass`, after NcPass):
- `for t in map(f, a)` -> `for v in a: t = f(v); ...`; `map(f, a, b, ...)` in a `for` ->
  `for v1, v2 in zip(a, b): ...`; `for t in filter(f, a)` -> `for v in a: if f(v): t = v; ...`.
  These loops behave exactly as in Python (f runs once per step, between the steps of the body).
- Anywhere else `map(f, a)` is `[f(v) for v in a]` and `filter(f, a)` is
  `[v for v in a if f(v)]`, built at once (`list(...)`, `sum(...)`, `sorted(...)`,
  `", ".join(map(str, xs))`, `max`, `any`, `all`, a variable iterated later).
  Differences from CPython's lazy iterator: f runs for every element before the consumer sees
  the first (observable when f or the consumer prints or raises; `any(map(f, xs))` calls f for
  every element), the value can be iterated twice, has a len() and prints as a list, and an
  endless input never finishes.
- `filter(None, a)` keeps the true elements. f: a def, a lambda, a builtin (`str`, `int`,
  `len`, ...), a bound method (`obj.m`), or a method of a built-in type (`str.upper` -> `v.upper()`).
- Rejected (compile errors): f any other expression (a call, a subscript), keyword arguments,
  `map` with fewer than two arguments, `filter` without exactly two, `map` with several
  iterables outside a `for`. A file that binds `map` / `filter` itself keeps its own.

Type parameters and aliases (parser, Python 3.12 syntax; CPython 3.11 rejects both):
- `def f[T, U: bound](...)` and `class C[T]:`: the parameters are erased (an annotation naming
  `T` counts as no annotation; the type is inferred from the uses). One function / class still
  has one set of types: `f(1)` and `f("a")` in one program are a compile error (the Rust-hosted
  compiler monomorphises functions; it rejects generic classes, E0358).
- `type X = T`, `type X[P, Q] = T`: every later annotation `X` / `X[A, B]` in the same file is
  replaced by the value with the parameters substituted. The alias is not a run-time value
  (`print(X)` is an undefined name), is not importable, and must be defined before it is used
  (no forward references). `type` stays an ordinary name elsewhere (`type(x)`, `type = 5`).
- Rejected: `*Ts`, `**P`, defaults of type parameters, an empty `[]`.
## ONO-0482 (2026-12-03): methods of the fixed-width integers

Now accepted on `u8` `u16` `u32` `u64` `usize` `i8` `i16` `i32` `i64` `isize` (as in the Rust-hosted
compiler; `u128` / `i128` had them since ONO-0463):

- `rotate_left(n)` / `rotate_right(n)`: `n` is an `int` (a `bool` is widened); it is taken modulo the width,
  so 0, the width, a larger count and a negative count all work (`rotate_left(-1)` is `rotate_right(1)`).
  A signed type rotates its bit pattern. The stack back end emits the machine `rol` / `ror` (a narrow
  value is first copied across the word with one multiplication, so one rotate serves every width).
- `count_ones()`, `leading_zeros()`, `trailing_zeros()` (all give `u32`, on the bit pattern: `i8(-1).count_ones()`
  is 8; the width for 0), `swap_bytes()` (`bswap`), `is_power_of_two()` and `next_power_of_two()` (unsigned
  types only, a compile error for a signed one; `next_power_of_two` of a value above 2 ** (width - 1) is
  `trap: integer overflow in next_power_of_two()`, status 70). `leading_zeros` / `trailing_zeros` use `bsr` /
  `bsf` after a test for 0; `count_ones` is a SWAR sequence (no `popcnt`, which not every x64 CPU has).
- New encoder methods `X64Asm.bswap` and `X64Asm.bitscan`, new shift groups `X64_S_ROL` / `X64_S_ROR`; the
  encoder matrix test and its golden file carry them (objdump oracle: `cases=11525 ok=11525 mismatch=0`).
- The SSA back end does not know the new instructions (`fx_rotl` ..): a function that uses them is compiled by the
  stack back end and listed by `--backend-stats` (`backend: stack: f: fx_rotl`). WebAssembly: not implemented.

Still rejected (`'name' is not a method of ...`, or `unsupported method`): `checked_*` and `overflowing_*` (the
Rust-hosted compiler rejects them too, E0335), `widening_mul`, `to_le_bytes` / `to_be_bytes` / `to_ne_bytes` and
`T.from_le_bytes(...)` of the 8 .. 64 bit types (they build a tuple or an `Array[u8, N]`).

Programs: `win_test_intmeth_rotate`, `_bits`, `_trap_u8` .. `_trap_usize` (generated for every width with
edge values and counts 0, 1, width - 1, width, above, negative).

## ONO-0484: sequence patterns and starred expressions

Supported now (stack back end, `tigrc run`, `--backend=ssa`; no new MIR instruction):
- `match` sequence patterns `[a, b]`, `(a, b)`, `()`, `[first, *rest]`, `[*init, last]`,
  `[a, *_, z]`, open sequences `case a, *b:`, nested sequence / class patterns, literals,
  captures, `_`, `|` alternatives inside an element, guards. A list subject: the length is
  compared first (`== n`, or `>= n - 1` with a star), elements are read by index (negative after
  the star), the star name takes a new list (a slice). A tuple subject: the length is known, so a
  pattern of another length never matches; the star name of a tuple takes a list of the
  elements (they must have one type). A str or bytes subject never matches (as in CPython);
  any other subject type (dict, set, int, object) is a compile error. Parser and lowering:
  `seqpat_items`, `seqpat_check`, `seqpat_lower` (N_PAT_SEQ, kind 4841).
- Unpacking a list: `a, b = xs`, `a, *b, c = xs`, `for a, *rest in rows:`, nested targets.
  The length is checked at run time with CPython's ValueError (`not enough values to unpack
  (expected 2, got 1)`, `too many values to unpack (expected 2)`, `... (expected at least 2,
  got 1)`), by `runtime/unpack.tg` (loaded only by such a program; not for a list display of the
  right length). Starred targets of a tuple or an array (length known: compile-time check).
- `*` in displays: `[*xs, 1, *t]`, `{*xs, 3}` (lists, arrays and tuples; a starred list is a
  loop), `(*t, 1)` for tuples and arrays.
- `f(a, *t, *xs)` for a top-level function of the program: a starred tuple or array gives its
  elements (counted at compile time); a starred list must be the last argument and fills the
  remaining parameters, defaults included, with CPython's TypeError at run time
  (`f() missing 2 required positional arguments: 'b' and 'c'`, `f() takes from 1 to 3
  positional arguments but 4 were given`).
- Ownership (L4): unpacking a list variable borrows it (a list of owned values: E0390, as a
  slice); `*xs` in a display or call borrows xs; a star capture of a pattern is a binding of the
  pattern (borrow note).

Rejected (compile errors with file and line):
- `*args` / `**kwargs` parameters and `**d` arguments (not in tigrc, nothing to forward);
  `print(*xs)`, a starred argument to a method, a class, a function value or a built-in, a
  starred argument together with keyword arguments, a starred list that is not the last argument;
- a starred list in a tuple display (the tuple length would be known only at run time); a
  starred set, dict or str; unpacking a str; a starred target that is not a name; two stars;
- list unpacking in comprehension targets (`[x for x, y in rows]` with lists) as before;
- `as` patterns, mapping patterns, value patterns, star outside a sequence, `case *x:`.

The Rust-hosted oracle rejects named rest captures (E1030), sequence patterns on tuples (E1002),
starred displays and arguments (E0290) and star unpacking of anything but a list display; the
tests `win_test_seqpat_star`, `win_test_starred_values`, `win_test_starred_errors` therefore
have expected files recorded from CPython 3.11; `win_test_seqpat_basic`,
`win_test_starred_unpack` are compared with `tigr run`.

## ONO-0441: the SSA back end compiles everything (coverage)

With `--backend=ssa` no function and no module-level code is left to the stack
back end any more: `check_ssa.ps1` ends with `functions ssa=1898 stack=0;
top-ssa=195 top-stack=0` (ONO-0437: `ssa=1330 stack=502`, the module-level
code always the stack back end's), and the compiler compiled by itself with
`--backend=ssa` has 1289 of 1289 functions and its module-level code from the
SSA back end (877,568 bytes; S1 == S2 == S3). The default is still the stack
back end, and its output for the compiler is the fixed point as before.
The fall-back itself stays: a function the builder refuses is compiled by the
stack back end and listed by `--backend-stats` with the reason.

### How each family is compiled

| Family | SSA | Machine code |
|---|---|---|
| `call_virtual C.m n` | `SSA_CALL` of the dispatch stub of `C.m`. The stack back end makes the stub's label when it meets the first call; with `--backend=ssa`, `win_cg_ssa_cover` (win_codegen.tg) gives every `call_virtual` of the program its label before the first function is compiled and hands the tables to the back end (`SsaBackend.virtuals` / `virtual_argc` / `virtual_labels`). The key `C.m` is looked up whole, never taken apart | an ordinary call; the stubs are emitted by `win_emit_stubs` as before |
| exceptions | no new control flow. The pending exception is one word of the image (`e.g_exc`): `SSA_RLOAD` reads it, `SSA_RSTORE` writes it. `exc_check L` = `RLOAD`, then a conditional edge to the block of `L`; `exc_throw L` = `RSTORE`, `SSA_JUMP`; `exc_take` = `RLOAD`, then `RSTORE 0`; `exc_match` = the class id of the object compared with the ids of the instruction. A pad (`exc_label`) is a label block whose entry state is the variables and an **empty operand stack** (`b_depth = 0`): a jump to it passes the variables only, so whatever the raising expression had on the stack is dropped there | `mov reg, [rip+g_exc]` / `mov [rip+g_exc], reg` (`XM_RLOAD`, `XM_RSTORE`) |
| fixed-width integers, `bytes_const`, `buf_*`, `cmp_u*` | `SSA_STACKOP` (kind `SSA_SO_SIZED`): the instruction is not translated but *embedded*. Its operands are the SSA operands, its result (if any) an SSA value; the table `SsaBackend.so_*` (one entry per distinct instruction of the program, so `imm` means the same in every function) says which. The wrapping shifts are `SSA_WSHIFT` (already there, now emitted) | the operands are pushed, `win_sx_emit` (win_sized.tg) writes exactly the code the stack back end writes, the result is popped. The allocator treats it like a call (the volatile registers and every XMM register are destroyed). `XM_WSHIFT`: count in `rcx`, the rules of `win_cg_wrapping_shift` |
| the C boundary | `call_c` / `call_c_indirect` = `SSA_STACKOP` (`SSA_SO_CCALL`) around `win_ffi_emit_call`; `call mem.read_*` / `mem.write_*` = `SSA_STACKOP` (`SSA_SO_READ`, `SSA_SO_WRITE`); `mem.alloc` `mem.free` `mem.copy` `mem.fill` = `SSA_CALL` of the run-time routine; `callback_addr` = `SSA_FNADDR` of the thunk; `c_list_addr` and `c_str_args` are loads and arithmetic | as above |
| floats | A float is its 64 bits in an ordinary word wherever the stack back end has it so (variables, arguments, results, fields, elements). Arithmetic is `SSA_FADD` `SSA_FSUB` `SSA_FMUL` `SSA_FDIV` `SSA_FCMP` `SSA_ITOF` `SSA_FCALL` on values of the new type `SSA_T_F64`, with `SSA_FBITS` (word -> f64) in front and `SSA_FWORD` (f64 -> word) behind. `fconst` is a `SSA_CONST` of the bits, `fneg` / `fabs` are `XOR` / `AND` of the word. After the optimiser, `ssa_float_tidy` (ssa_float.tg) removes `FBITS(FWORD(x))`, makes a block parameter an f64 when float code reads it and some path brings an f64 (a float carried round a loop stays in an XMM register), and deletes unused pure float instructions | SSE2 only (`addsd` `subsd` `mulsd` `divsd` `cmpsd` `cvtsi2sd` `movq` `movsd` `movaps`). A second register class in the allocator: `xmm0`..`xmm4` are allocated (register numbers 16..20), `xmm5` is the emitter's scratch; every call destroys all of them, so a float alive across a call is in an 8-byte frame slot. `fdiv` tests the divisor's bits for zero and traps with the stack back end's text; `fcall` passes `xmm0` to the C function |
| module-level code | compiled as a function without parameters and without locals: every name is a global (`SSA_GLOAD` / `SSA_GSTORE`). `--ssa-dump=@top` prints it | as a function; the statistics line keeps `backend: <n> of <m> function(s) ...` and ends with `; the module-level code by the SSA back end` (or `stack back end`, with a line `backend: stack: <module level>: <reason>`) |

### What a pass has to know

- New instructions (ssa_ir.tg): `SSA_RLOAD` 44, `SSA_RSTORE` 45, `SSA_STACKOP`
  46, `SSA_FBITS` 47, `SSA_FWORD` 48, `SSA_FADD` 49, `SSA_FSUB` 50, `SSA_FMUL`
  51, `SSA_FDIV` 52, `SSA_FCMP` 53, `SSA_ITOF` 54, `SSA_FCALL` 55; machine
  instructions `XM_RLOAD` 38 .. `XM_FCALL` 50. None is a terminator and none
  holds a block number: an instruction is copied by copying `op`, `ty`, `imm`,
  `aux` and the operands.
- With an effect (`ssa_has_effect`): `SSA_RSTORE`, `SSA_STACKOP` (it may trap,
  call C, write memory), `SSA_FDIV` (traps), `SSA_FCALL`. Pure: `SSA_FBITS`
  `SSA_FWORD` `SSA_FADD` `SSA_FSUB` `SSA_FMUL` `SSA_FCMP` `SSA_ITOF`.
  `SSA_RLOAD` has no effect but reads a word that any call, `SSA_STACKOP` or
  `SSA_RSTORE` can change: two of them are the same value only when nothing of
  that kind lies between them.
- `SSA_T_F64` values exist only as results of the float instructions and, after
  `ssa_float_tidy`, as promoted block parameters. `ssa_float_tidy` must stay
  the last SSA pass: nothing before it knows an f64 block parameter, and
  `xm_select` refuses an f64 where a word is expected (and the other way
  round) instead of converting.
- Handlers are ordinary label blocks reached by ordinary `SSA_BR` edges and
  `SSA_JUMP`s; there is no exceptional edge, no landing-pad convention and no
  implicit control flow out of a call. A call that can raise is followed by
  the test of the slot the MIR already contains (`exc_check`).
- The three places that know the layout of a `str` object are
  `ssa_b_str_len`, `ssa_b_str_byte` and `ssa_b_str_c_args` (ssa_build.tg),
  marked `ONO-0441`; the prologue is one function, `xe_prologue`
  (x64_emit.tg).

### Tests

`win_test_ssa_float_regs` (floats carried round loops, through branches, with
more floats alive than there are XMM registers, across calls),
`win_test_ssa_exc_stack` (pads entered with operands on the stack, from
several calls of one statement, in loops, through `finally` and through a
caller without a handler), `win_test_ssa_sized_regs` (fixed-width arithmetic
and wrapping shifts with many values alive around them) and
`win_test_ssa_virtual` (virtual calls with values alive across them; with
`win_expected_win_test_ssa_virtual.txt`, because the Rust-hosted compiler
rejects a subclass where the base class is declared). Everything else is
covered by the programs of the families' own tasks, which all go through the
SSA back end now.

### Limits

- `SSA_STACKOP` is the stack back end's code with pushes and pops around it:
  correct and complete, not fast. A loop of `u32` arithmetic gains nothing
  from the SSA back end until the fixed-width operations become instructions
  of their own.
- No XMM register survives a call; a float that lives across one is stored
  and reloaded.
- A float that reaches a block parameter only as a word on every path
  (loaded from a field, returned by a call) stays a word and is converted
  where it is used.

## ONO-0441 (optimisation passes)

The SSA back end (`tigrc --backend=ssa`) optimises each function between
`ssa_build` and `xm_select`. The order is in `ssa_passes.tg`
(`ssa_run_passes`); every pass has a switch, `--ssa-no-opt` sets all of them.

| Pass | Switch | File | What it does | Test (`tests/`) |
|---|---|---|---|---|
| loop rotation | `--ssa-no-rotate` | `ssa_rotate.tg`, `ssa_front.tg` | on the MIR lines, before the builder: the test of a `while` loop (at most 12 lines without a call or a store) is repeated at every jump back to it, so an iteration ends in one conditional jump; the builder makes the block parameters | `win_test_ssa_opt_rotate.tg` |
| inlining | `--ssa-no-inlining` | `ssa_inline.tg` | a call of a function of the program is replaced by a copy of its body when the body costs at most 4 instructions (16 for a call in a loop), at most 300 instructions per function, two rounds, never into itself; the callee is found from the label of the call, is built once per compilation, and stays in the program | `win_test_ssa_opt_inlining.tg` |
| SCCP | `--ssa-no-sccp` | `ssa_sccp.tg` | constants through block parameters, branches on constants folded, blocks that cannot be reached removed; an operation that would overflow is not folded | `win_test_ssa_opt_sccp.tg` |
| block tidying | `--ssa-no-thread` | `ssa_tidy.tg` | a block entered from one place is appended to it; a block that only branches on a parameter that is a constant on every path, or only jumps, is bypassed | (all of them) |
| list accesses in pieces | (with licm / range) | `ssa_loop.tg` | `list_get` / `list_set` become `load` length, `idx_fix`, `bound_chk`, `load` data, `loadx` / `storex` | |
| common subexpressions | `--ssa-no-cse` | `ssa_gvn.tg` | equal pure instructions and equal reads (no write between them) in a dominating block are merged | |
| LICM | `--ssa-no-licm` | `ssa_loop.tg` | loop-invariant instructions move in front of the loop; the rules are below | `win_test_ssa_opt_licm.tg` |
| range analysis | `--ssa-no-range` | `ssa_range.tg` | an interval per value (widening, two narrowing sweeps), refined by the branches that dominate a use, and `x < y` proofs by induction over loop variables; removes `bound_chk`, `idx_fix`, the overflow test of `+ - * neg <<` (`add.nc` in the dump: no `jo` is emitted), and compares that are decided | `win_test_ssa_opt_range.tg`, `win_test_ssa_opt_range_ovf.tg` |
| loop versioning | `--ssa-no-version` | `ssa_loop.tg` | an innermost loop whose bounds checks the ranges could not remove is made twice; compares in front (`n <= len`, and for an index `p + i`: `p <= len`, `n <= len - p`) select the copy in which the range analysis then removes the checks | `win_test_ssa_opt_version.tg` |
| division by a constant | `--ssa-no-divconst` | `ssa_div.tg` | `//` and `%` by a constant from 1 to 2^62: shift / mask for a power of two, else a multiplication by the 64-bit reciprocal (`mulhi`) and the correction to floor division (left out when the dividend is known not to be negative). Other divisors: the `idiv` stays, and the code tries one unsigned 32-bit division first when both operands are below 2^32 | `win_test_ssa_opt_divconst.tg`, `win_test_ssa_opt_divconst_var.tg` |
| multiply by a small constant (ONO-OPT-STRRED, widened by ONO-OPT-PEEPHOLE) | `--ssa-no-mulconst` | `ssa_div.tg` (`ssa_mulconst` / `ssa_mulconst_classify`) | `c * x` / `x * c` for c == 2**k (any k >= 1) becomes `x << k`; for c == 2**k + 1 (3, 5, 9, 17, 33, 65, ...) becomes `(x << k) + x`; fires only where range analysis (must run first; needs `--ssa-no-range` off too) has already marked the `mul` `aux = 1` (proven not to overflow there), since an unproven `mul` and the shift (+ add) it would become can trap on different inputs with a different message (`XE_T_OVF_MUL` vs. `XE_T_SHL` / `XE_T_OVF_ADD`, `x64_emit.tg`). A third shape, c == 2**k - 1 (`(x << k) - x`), was found by the offline miner (`compiler/tools/ssa_strred_miner.tg`) but is NOT implemented: the intermediate shift can be larger in magnitude than the proven-safe original product, so it needs its own range check, not just the `mul`'s `aux` flag | `win_test_ssa_opt_mulconst.tg` |

Every pass works from a list of the instructions it knows. An instruction it
does not know has an effect, may trap, reads and writes everything and is
neither moved nor removed (it is copied as it is when a loop or a callee is
copied). New instructions: SSA 80-84 (`mulhi`, `bound_chk`, `loadx`,
`storex`, `idx_fix`), XM 80-84.

**Traps (ADR-0021, decision 5).** No pass makes a trap happen that would not
have happened, or moves one across an output, a store or a call. LICM moves
an instruction that may trap only out of the head of a loop's first block,
while everything in front of it moved too or is pure. A bounds check is never
moved: where it cannot be proven, the loop is copied and guarded instead. A
zero divisor is still the ZeroDivisionError, `INT_MIN // -1` still traps.
Each test program ends in the trap that must survive, after the lines printed
before it.

**What `--ssa-dump` shows** (function, lines of the optimised SSA):

- `sum_all` of `win_test_ssa_opt_range.tg`: `v16:any = loadx v29, v14` /
  `v19:i64 = add.nc v14, v18`; with `--ssa-no-range` the loop also holds
  `v27:i64 = idx_fix v14, v7` / `bound_chk v27, v7` and a plain `add`.
- `count_up` of `win_test_ssa_opt_rotate.tg`: the loop is the one block
  `b5(v12, v13):    ; while_1$r` ending in `v19:bool = lt v18, v1` /
  `br v19, b6, b7`; with `--ssa-no-rotate` it is `b1(v4, v5):    ; while_1`
  with `br v7, b4, b3` at the top and a `jump b1(v13, v15)` at the end.
- `scale` of `win_test_ssa_opt_licm.tg`: `v33:ptr = load v1 [24]`,
  `v34:i64 = const 3`, `v19:i64 = mul v2, v34` stand in `b4`, in front of
  `b5(v14, v15):    ; while_1$r`; with `--ssa-no-licm` the loads are in `b5`.
- `sum_to` of `win_test_ssa_opt_version.tg`: `v43:bool = le v2, v25` in front,
  then `b5` with `bound_chk v14, v25` and its copy `b8` with only
  `v33:any = loadx v28, v31`.
- `stays_four` of `win_test_ssa_opt_sccp.tg`: `v44:any = const 4` /
  `v26:i64 = mul v17, v44`; no compare of `k`, no `sub`.
- `count_digits` of `win_test_ssa_opt_inlining.tg`: `v38:bool = ge v16, v37` /
  `br v38, b14, b13` in the loop, no `call is_digit`.
- `main` of `win_test_ssa_opt_divconst.tg`: `v424:i64 = mulhi v142, v423` /
  `v427:i64 = shr v425, v426`.

**Measurements** (this machine, `benchmarks/kernels/run_bench.ps1
-TigrcArgs --backend=ssa`, 3 + 15 rounds, median kernel time; "before" is
the compiler of commit 59c92b9; each run twice; the runs shared the machine
with the acceptance checks, 10 to 35 % CPU load). Tigr / Rust profile B
(`-C opt-level=3 -C overflow-checks=yes -C panic=abort`); above 1 Rust is
faster.

| Kernel | before | before (2nd) | after | after (2nd) | after, Tigr ms |
|---|---|---|---|---|---|
| k01_mix | 1.11 | 1.11 | 1.06 | 1.01 | 70.1 |
| k02_sum_list | 2.50 | 2.51 | 1.43 | 1.28 | 70.3 |
| k03_matmul | 2.97 | 2.97 | 1.46 | 1.32 | 65.9 |
| k04_gcd | 1.79 | 1.77 | 1.14 | 1.27 | 205.4 |
| k05_fib | 1.27 | 1.28 | 1.40 | 1.22 | 102.1 |
| k06_divmod_var | 3.01 | 3.01 | 1.24 | 1.32 | 171.7 |
| k07_divmod_const | 9.88 | 9.93 | 1.28 | 1.56 | 61.9 |
| k08_sieve | 1.06 | 1.15 | 1.02 | 1.06 | 115.3 |
| k09_map_add | 1.89 | 1.87 | 0.78 | 0.77 | 56.0 |
| k10_minmax | 1.92 | 1.95 | 1.44 | 1.41 | 68.2 |
| k11_copy_fill | 1.40 | 1.33 | 0.69 | 0.80 | 56.9 |
| k12_append | 1.37 | 1.42 | 1.46 | 1.57 | 232.4 |
| k13_alloc | 0.84 | 0.86 | 0.92 | 0.94 | 409.4 |
| k15_tokenize | 58.21 | 65.39 | 61.03 | 61.13 | 399.0 |
| geometric mean (14) | 2.39 | 2.43 | 1.52 | 1.55 | |

k14_hashmap is not in the table: at the kernel's size the run does not end
(the dict of the run-time, see ONO-0437). The spread of a kernel within one
run was 14 to 40 % (k11, k12, k15 above 100 %), so a difference of a few
hundredths between two columns of one kernel means nothing; the numbers
below 1 for k09, k11 and k13 are these measurements and no general statement
about the two compilers (ADR-0003).

Each pass switched off in turn (kernel milliseconds, median of 7, quiet
machine, geometric mean of the 14 kernels): all passes 116.7; without sccp
116.1, inlining 117.4, cse 117.8, thread 119.3, version 128.2, licm 133.4,
rotate 138.0, range 146.6, divconst 149.6; `--ssa-no-opt` 190.5; the
compiler of 59c92b9 189.4. Single kernels: divconst k07 56 -> 398 ms, k06
172 -> 459, k04 199 -> 325; range k02 81 -> 142, k03 59 -> 108, k09 63 ->
112, k11 55 -> 113; rotation and LICM k02, k03, k09, k10, k11 by 20 to 55
ms each; versioning k03 59 -> 78, k11 55 -> 82; inlining k04 199 -> 232.
SCCP changes no kernel.

**The compiler compiling itself with `--backend=ssa`** (median of 7):

| | time | size of the result |
|---|---|---|
| before (59c92b9, 29,596 lines) | 2.50 s | 843,776 bytes |
| after (33,191 lines) | 3.87 s | 993,792 bytes |
| after, the sources of 59c92b9 as input | 3.43 s | 885,248 bytes |
| after, the sources of 59c92b9, `--ssa-no-opt` | 2.44 s | 843,776 bytes |

On the same input the passes cost 1.0 s (40 %) and 4.9 % of size. Largest
single parts, from switching one off: inlining 0.44 s and 89 KB, rotation
0.34 s and 44 KB, the range analysis 0.24 s (it saves 26 KB). `--ssa-no-opt`
gives the image of 59c92b9 byte for byte.

**Checks** (2026-12-03): `check_selfhost_fixedpoint.ps1`: FIXEDPOINT-OK,
1,353,216 bytes; `check_ssa.ps1 -SelfCompile`: 200 of 200 programs,
SSA-SELFCOMPILE-OK S1 == S2 == S3 (993,792 bytes), test programs identical
= 200; `check_ssa.ps1 -SsaOptions --ssa-no-<pass>` for sccp, range, rotate,
licm, version, inlining, divconst, cse, thread and `--ssa-no-opt`: 200 of 200
each. `check_ssa.ps1 -ScratchName <name>` lets such runs go side by side.

**Not done, and limits.**

- (Live-interval splitting and the coalescing of a loop variable with the
  value that feeds it were not written when this list was made; they are
  now, see "Live-interval splitting and coalescing" below. The allocator
  takes the loop depth of a block from the passes, `SsaFn.b_hot`, with the
  original of a copied loop one level lower.)
- Versioning: innermost loops only, at most 3 checks and 6 loops per
  function, not when a value made in the loop is used after it other than
  through a block parameter (so mostly rotated loops).
- LICM reads a list's length and data pointer in front of a loop although a
  check of a number stays in front of the read: a list, str or dict is never
  None in a program the front end accepts. An object's field is read only
  behind its `null_chk`, which holds it back.
- Inlining looks one call deep per round and never at `call_virtual` or a
  call through a value. The thresholds were set by the size of the compiler
  itself (14 / 45 gave 1,363,968 bytes), not by a benchmark.
- k10 was 63 ms with `--ssa-no-thread` and 79 ms with all passes in the
  quiet run: the two inner `if` are the same instructions in another block
  order. Not looked into.
- k15 is `rt.str_index` and `rt.str_ord` for every byte (two calls and a
  one-character string), k12 the call of the append routine, k13 the
  allocator, k05 the call itself: none of these passes touches them.

### Live-interval splitting and coalescing

(2026-12-03, on top of b22e784. This replaces the first two points of the
list above: both are written now.) `x64_regalloc.tg` has four steps around
the linear scan, each with a switch; `--ssa-no-opt` includes all four, and
with all four off the allocation is the one of the scan alone (the images
of 42 programs were compared with those of the compiler before: equal byte
for byte). Order: coalesce, scan, refill, [split, scan, refill], frame.

| Step | Switch | What it does | Test |
|---|---|---|---|
| coalescing | `--ssa-no-coalesce` | before the scan: the two sides of a parallel-move pair `p <- s` become ONE virtual register when they do not interfere, in the exact sense: neither is live after a definition of the other, except where that definition is the copy itself (live-out set of the block and a walk back). A loop variable and its next value then share a register and the block on the back edge is a bare jump. Hottest blocks first; refused when exactly one of the two lives across a call and the other is the more used one | `win_test_ssa_opt_coalesce.tg` |
| refill | `--ssa-no-refill` | after every scan: a value in memory gets a register that no value holds anywhere in its interval. The scan gives a register to the first comer and may take it away later for a heavier value; what the first comer kept out meanwhile never looked at that register again | `two_exits` of `win_test_ssa_opt_split.tg` |
| rematerialization (ONO-OPT-REMAT) | `--ssa-no-remat` | after every scan: a value left in memory that is defined by one operand-free, side-effect-free instruction (a constant load, or the address of a string literal or of a function) is recomputed at each plain-operand use instead of given a slot and reloaded; the definition is dropped. A value used as a call argument or as the source of a parallel move is left to the ordinary spill path | `win_test_ssa_opt_remat.tg` |
| splitting | `--ssa-no-split` | after the first scan: a value left in memory gets a NEW virtual register inside a loop that calls nothing (every occurrence in the loop's blocks is renamed), with `new <- old` on the edges into the loop head and, only when the loop changes the value, `old <- new` on every edge that leaves it to a block where the value is live. Then the scan runs again. Both register classes: an f64 that lives across a call (no XMM register survives one) is in an XMM register inside such a loop | `win_test_ssa_opt_split.tg` |
| shared frame slots | `--ssa-no-slots` | values in memory whose intervals do not overlap share a slot (first fit, by start position, over the first 48 slots) | `slots` of `win_test_ssa_opt_split.tg` |

A value is split only where the part can count on a register: one that,
over the positions the loop spans, nobody holds after the first scan and
refill, or only values that weigh less than one occurrence of the value in
the loop. A value that neither enters nor leaves the loop is not split.
When no loop has room, the machine IR is not touched and there is no second
scan. A part that still ends in memory, like its value, stays in the
value's slot, so the copies between the two are not emitted. At most 8
parts per loop, 48 per function. A value that the loop changes is usually a
block parameter of the loop head already, that is a virtual register of its
own, and the coalescer keeps it apart from the value outside when that one
lives across a call; so what is left to split are mostly values the loop
only reads.

**In the dump** (`--ssa-dump=<function>`, the `allocation` part: every
operand is printed with its place, and a part has a number of its own).

- `count_up` of `win_test_ssa_opt_coalesce.tg`, with `--ssa-no-coalesce`:
  `6: r4@r9 = add r2@r8, r3@rdx` / `7: r5@r10 = add r3@rdx, #1` and on the
  back edge `9: parmove (r2@r8, r4@r9, r3@rdx, r5@r10)`; without the switch:
  `6: r1@rax = add r1@rax, r3@rdx` / `7: r3@rdx = add r3@rdx, #1` /
  `9: parmove` (empty, the block is skipped) and
  `coalesced: 3 pair(s) of parallel moves became one virtual register each`.
- `many_across` of `win_test_ssa_opt_split.tg`: in front of the loop
  `5: parmove (r8@r8, #0, r9@rdx, #0, r31@rcx, r6@[rbp-56], r32@rax, r7@[rbp-64])`,
  in the loop `15: r18@r10 = imul r31@rcx, #3`, after it
  `31: r29@rax = add r28@rax, r6@[rbp-56]`, and
  `split: r31@rcx is r6@[rbp-56] inside the loop at B1`.
- `floats_changed`: `22: parmove (r21@xmm2, r17@[rbp-24], r23@rdx, #0, r43@xmm1, r14@[rbp-32])`,
  `split: r43@xmm1 is r14@[rbp-32] inside the loop at B3`; the value the
  loop changes is written back where the loop is left:
  `42: parmove (r17@[rbp-24], r21@xmm2)`.
- `two_exits`: `refilled: 1 value(s) left in memory by the scan got a
  register nobody held meanwhile` (`r0@[rbp+16]` becomes `r0@rbx`).
- `slots`: `frame: 3 spill slot(s)`, 5 with `--ssa-no-slots`.

**Measured: kernels** (2026-12-03; the machine was shared, 7 to 46 % of 72
processors busy). Every round ran each variant of a kernel once, one after
the other, 15 rounds after 2 warm-up rounds; minimum kernel time in ms
(the medians agree; the spread of single runs was 20 to 50 %, with single
outliers of several times the median on k09 to k13).

| Kernel | before (b22e784) | after | `--ssa-no-coalesce` | `--ssa-no-split` | `--ssa-no-refill` | Rust B | before / B | after / B |
|---|---|---|---|---|---|---|---|---|
| k01_mix | 69.5 | 69.2 | 69.4 | 69.2 | 69.2 | 64.7 | 1.07 | 1.07 |
| k02_sum_list | 69.7 | 45.2 | 69.4 | 45.4 | 45.1 | 47.8 | 1.46 | 0.95 |
| k03_matmul | 50.3 | 44.8 | 50.2 | 44.8 | 44.7 | 38.1 | 1.32 | 1.18 |
| k04_gcd | 194.0 | 193.4 | 192.2 | 193.3 | 193.3 | 165.6 | 1.17 | 1.17 |
| k05_fib | 77.0 | 76.8 | 76.9 | 76.8 | 76.8 | 60.4 | 1.27 | 1.27 |
| k06_divmod_var | 151.7 | 140.3 | 151.6 | 140.3 | 140.2 | 129.1 | 1.18 | 1.09 |
| k07_divmod_const | 52.8 | 49.5 | 52.6 | 49.5 | 49.2 | 39.3 | 1.34 | 1.26 |
| k08_sieve | 109.1 | 105.0 | 109.5 | 106.8 | 107.2 | 105.5 | 1.03 | 1.00 |
| k09_map_add | 53.1 | 42.6 | 54.7 | 43.1 | 42.9 | 68.0 | 0.78 | 0.63 |
| k10_minmax | 66.0 | 56.5 | 66.2 | 56.7 | 56.9 | 43.3 | 1.52 | 1.30 |
| k11_copy_fill | 54.4 | 46.2 | 49.7 | 50.1 | 50.9 | 68.7 | 0.79 | 0.67 |
| k12_append | 217.8 | 218.0 | 217.8 | 219.3 | 214.1 | 142.5 | 1.53 | 1.53 |
| k13_alloc | 394.7 | 394.0 | 399.8 | 397.6 | 398.3 | 430.9 | 0.92 | 0.91 |
| k15_tokenize | 366.7 | 358.1 | 364.6 | 355.8 | 359.8 | 6.4 | 57.3 | 56.0 |
| **geomean** (n=14) | | after / before **0.91** | 1.09 x after | 1.01 x after | 1.01 x after | | **1.53** | **1.39** |

`run_bench.ps1` (3 warm-up and 15 measured runs, medians, profile B), the
same 14 kernels, twice before and twice after: geomean Tigr / Rust B 1.54
and 1.56 before, 1.41 and 1.39 after; the array group 1.21 and 1.17 before,
0.97 and 0.97 after; the integer group 1.19 and 1.24 before, 1.20 and 1.21
after.

What the numbers say, plainly:

- The whole effect on the kernels is the coalescing: k02 -35 %, k09 -20 %,
  k10 -14 %, k03 -11 %, k06 -8 %, k07 -6 %, k08 -4 % (k11 is too noisy to
  quote). The back edge of these loops lost its two or three moves and, in
  k02, k08, k10, k12 and k15, values that were in memory are in registers
  (k15 `kernel`: 17 slots before, 4 after).
- Splitting does nothing for the kernels: none of them has a value that
  lives across a call and is used in a loop without calls, and no part is
  made. It is 1.01 x within the noise. In the compiler itself 18 parts are
  made in 13 of 1,410 functions, all 18 get a register. It does not pay
  measurably anywhere yet; it is what `many_across` shows and no more.
- Refill is the same picture: one value in k15, not measurable; in the
  compiler it is 0.6 % of the image.

**Measured: the compiler** (minimum of 7 rounds, variants in turn).

| | time | image |
|---|---|---|
| the sources of b22e784 compiled with `--backend=ssa` by the compiler before | | 1,034,240 bytes |
| the same sources by the compiler after | | 979,968 bytes (-5.2 %) |
| the first of these two images compiling those sources, `--backend=ssa` | 4.00 s | |
| the second (same program, new allocation) doing the same | 3.84 s (-4 %) | |
| the same two with the stack back end | 2.66 s / 2.52 s (-5 %) | |
| self-compile after: S1 compiling the sources of this commit (1,246 lines more) | 4.34 s | 1,020,416 bytes |
| ... with all four switches off | 4.18 s | 1,080,832 bytes |
| ... `--ssa-no-coalesce` / `-refill` / `-split` / `-slots` | 4.26 / 4.33 / 4.20 / 4.16 s | 1,061,376 / 1,026,560 / 1,019,904 / 1,025,536 bytes |

The four steps together cost about 0.16 s of 4.3 s (the single switches
are inside the noise of 0.1 s) and take 5.6 % off the image, 4.0 % of it
the coalescing. The compiler built by the stack back end grew from
1,400,320 to 1,451,520 bytes.

**Checks** (2026-12-03): `check_selfhost_fixedpoint.ps1 -NoPrograms`:
FIXEDPOINT-OK, 1,451,520 bytes; `check_ssa.ps1 -SelfCompile`: 206 of 206
programs, SSA-SELFCOMPILE-OK S1 == S2 == S3 (1,020,416 bytes), D == A, test
programs identical = 206; `check_ssa.ps1 -SsaOptions` with
`--ssa-no-split`, `--ssa-no-coalesce`, `--ssa-no-refill`, `--ssa-no-slots`
and `--ssa-no-opt`: 206 of 206 each. The compiler compiled twice gives the
same bytes.

**Limits, and what the dumps still show as cost of the allocator.**

- An interval still has no holes. In `kernel` of k03 the counter of the
  loop copy without checks is set in a block that the layout puts in front
  of the copy with checks (`32: parmove (r19@rcx, #0)`), so it holds `rcx`
  across that whole loop; there the running sum is in memory
  (`36: r21@[rbp-96] = loadx r7@r8, r20@r12`, then the `add` and the
  `storex` on the slot, every iteration). The copy that runs when the
  tests in front pass has everything in registers.
- A value is split at loops only, and only when a register can be counted
  on for the whole loop: the lengths and data pointers that the middle loop
  of k03 reads stay in memory (`16: bound_chk r14@r14, r4@[rbp-56]`), because
  every register is held by something heavier somewhere in that loop.
- The room test looks at the first scan; the second scan may decide
  otherwise. A part without a register costs nothing when its value is in
  memory too (same slot); when the value outside got a register in the
  second scan, one move on the way into the loop remains.
- The coalescer's walks have a budget (30 steps per instruction of the
  function plus 1,000); in a very large function the last pairs stay moves.
  Refill: 200 steps per virtual register.
- A merge is refused when exactly one side lives across a call and the
  other is the more used one. That keeps loop variables out of memory, and
  leaves one move per entry or exit of such a loop.
- Not the allocator, but visible in the same dumps: k10's inner loop is a
  conditional jump over a `mov` for each of min and max (no `cmov`); a
  float constant used in a loop is moved from a general register to an XMM
  register in every iteration (`r32@xmm3 = fbits r19@rax` in
  `floats_changed`), and the boxed copy of a float sum is made in every
  iteration although only the exit needs it (`r18@rcx = fword r22@xmm0`).

## ONO-0441: the three parts together, and the default

(2026-12-03, commit 52a23ad. The coverage work, the passes and the allocator
steps of the three sections above were written side by side and merged; the
numbers in those sections are the ones of their own commits. The figures of
the merged tree and the kernel suite against Rust are in
`benchmarks/results/self-hosted/2026-12-03-ono-0441-ssa-m2.md`.)

**One body, in order** (`ssa_backend_pipeline`, ssa_driver.tg): `ssa_front`
(loop rotation on the MIR lines, then `ssa_build`), `ssa_run_passes`,
`ssa_float_tidy`, `xm_select`, `xra_allocate`, `xe_emit`. The module-level
code goes the same way as the function `@top` (`is_top`); it is never an
inlining site (`ssa_run_passes(..., own = -1)`: the inliner numbers the
functions of the program, and `@top` is none of them). Opcode ranges: the
coverage instructions are SSA 44 to 55 and XM 38 to 50, the instructions of
the passes SSA 80 to 84 and XM 80 to 84; the numbers between are free.

**A body above 30,000 MIR lines** (`SSA_BIG_LINES`, ssa_ir.tg) is compiled as
with `--ssa-no-opt`, and `--backend-stats` says so: `backend: unoptimised:
<name>: <n> MIR lines, above 30000`. The reason is memory: one function of
30,000 statements (285,010 MIR lines) took 0.84 GB in the stack back end,
1.8 GB in the SSA back end without the passes, 3.3 GB with them, and with
`--ssa-no-range` 5.6 GB and "trap: out of memory" on a loaded machine. The
largest function of the compiler has 1,506 MIR lines (median 50). Without
the passes the SSA back end still needs about twice the stack back end's
time and memory on such a body.

**Checks for the SSA back end outside `check_ssa.ps1`.**
`check_determinism.ps1 -CompilerArgs --backend=ssa -ScratchName <name>` runs
layer L9 with the option; the corpus takes it from the environment
(`$env:TIGRC_EXTRA_ARGS='--backend=ssa'`, then `check_corpus.ps1 -Compiler
<tigrc2.exe>`; never with `-UpdateBaseline`). `tigrc run --native` does not
read `--backend=` or any `--ssa-` option (`memrun_main` builds with the
defaults), so `check_memrun.ps1` cannot be pointed at the SSA back end
today; it follows the default.

**Checks at 52a23ad.** `GATE round: PASS (3,402 s)`, layer L2s
`programs=207 pass=207 fail=0 ssa=2064 stack=0 top-ssa=207 top-stack=0`;
`check_ssa.ps1 -SelfCompile`: `SSA-SELFCOMPILE-OK S1 == S2 == S3: 1020928
bytes ... D == A (1452544 bytes); 1411 of 1411 function(s) compiled by the
SSA back end ... test programs identical=207 different=0`; `check_ssa.ps1
-SsaOptions` with each of the fourteen `--ssa-no-<x>` and with
`--ssa-no-inline`: 207 of 207 each; the corpus with `--backend=ssa`:
`same=885 ... regressions=0 improved=5` (five programs of
`stress:deep`, deep recursion and very many locals, that crash with the
stack back end and run with the SSA back end's smaller frames), the same
with every switch off; `check_determinism.ps1` with `--backend=ssa`:
36 of 36 outputs identical.

**Can `--backend=ssa` be the default?** Nothing known fails with it, and
it was tried: the same sources with `self.enabled = 1` (ssa_ir.tg, the one
place where the default lives) compile themselves to a fixed point
(1,020,928 bytes, second and third generation identical; `--backend=stack`
then gives the 1,452,544-byte image again), and with that compiler
`check_memrun.ps1` passes 207 of 207 and `check_interp.ps1` 189 of 189.
It was not flipped here. What should be settled first:

1. The gate measures the default. `check_native_win.ps1` compares each image
   with the one of the interpreted compiler, and
   `check_selfhost_fixedpoint.ps1` and `bootstrap_from_seed.ps1` (ONO-0434)
   work with the default back end's image of the compiler; a flip changes
   every one of these images in one commit, and the stack back end then
   needs a run of its own (`--backend=stack`) to stay tested.
2. Nothing has fuzzed the SSA back end (`check_fuzz.ps1` is not in this
   tree). About 8,000 lines of passes and allocator are checked by 207
   programs, the corpus and the compiler compiling itself.
3. The three places that read the layout of a `str` (`ssa_b_str_len`,
   `ssa_b_str_byte`, `ssa_b_str_c_args`, ssa_build.tg) must follow
   ONO-0439; the stack back end calls the run-time and does not care.
4. Cost on very large bodies (above), and compile time: built by the stack
   back end the compiler needs 6.5 s for itself with `--backend=ssa` against
   4.0 s; after a flip (built by the SSA back end) 4.1 s against today's 4.0.
5. Fixed-width integers, `buf_*` and the C boundary are the stack back end's
   code inside `SSA_STACKOP`: correct, and as slow as before.

**Assumptions the passes make about the rest of the compiler** (a change
elsewhere that breaks one of them breaks the pass silently):

- A `list`, `str` or `dict` value is never None (the front end rejects
  `list[int] | None`); LICM reads a list's length and data pointer in front
  of a loop on that ground.
- A list's header is `[8]` length, `[24]` data pointer (ssa_loop.tg), the
  same layout the inlined list operations of ONO-0437 use. ONO-0440 rewrites
  `rt\collections.tg`: if the list header moves, `ssa_loop.tg` and
  `ssa_build.tg` move with it.
- A callee is found by the label of the call instruction, through the
  tables `ssa_inline_tables(ssa, p.fn_first, p.fn_last, p.fn_params)` that
  win_codegen.tg hands over; no symbol name is parsed (ONO-0438).
- `win_codegen.tg` is touched in four places, each marked `ONO-0441`:
  `win_cg_ssa_cover` and its call (the dispatch stubs of `call_virtual` get
  their labels before the first function), the hook that offers the
  module-level code to the SSA back end, the tables for the inliner, and
  the return of `ssa.emit_error` (a malformed fixed-width instruction is
  reported when it is emitted).

## ONO-0466: integration round 7 (sh/ssa2 onto main)

The SSA back end of ONO-0441 (milestone 2: coverage, optimisation passes, allocator steps)
was written on a base older than integration rounds 4 to 6. What changed where it met
main (ONO-0438, 0439, 0440, 0442, 0443, 0456 to 0460):

- **Strings (ONO-0439).** `str_len` and `str_byte` count code points: the SSA back end calls
  the leaf routines `str_len` / `str_cp_at` (`ssa_b_str_len`, `ssa_b_str_byte`). The layout
  of a str is unchanged (`[tag][byte length][UTF-8 bytes]`), so `c_str_args` (the C boundary
  takes bytes) keeps reading it in `ssa_b_str_c_args`. The ONO-0441 sections above that say
  these three helpers "must follow ONO-0439" are settled by this. No `LOADB` reads a str any
  more, so the range analysis (`LOADB` = 0..255) never sees a code point.
- **Leaf routines.** `str_len`, `str_cp_at`, `str_cp_off`, `depth_enter`, `depth_leave`
  clobber only volatile registers; `str_index` / `str_slice` save rbx, rsi, rdi, r12-r14.
  An `SSA_CALL` of them (all volatile registers lost) is therefore correct; it is not the
  cheapest convention (a narrower clobber set is possible later).
- **Depth counter and probes (ONO-0439).** `xe_prologue` (the one prologue of the SSA back
  end) calls `l_depth_enter` and allocates the frame with `win_rt_stack_sub` (probing each
  page); `XM_RET` calls `l_depth_leave`. The module-level code, now compiled by the SSA back
  end, does neither (`XmFn.is_top`), as `win_cg_body` does for the stack back end.
- **Inlining and the depth limit.** An inlined copy had lost its callee's prologue and with
  it its place in the depth count: a recursion ending in an inlined helper ran one level
  deeper, and a mutual recursion through an inlined one-line function ran 60,000 levels
  where `tigr run` and the stack back end trap at 50,000. The copy now calls
  `rt.depth_enter` where the call stood and `rt.depth_leave` before each former `ret`
  (`ssa_inl_splice`). Test: `win_test_ssa_inline_depth` (against `tigr run`).
- **Fallback and inlining.** A function the builder refuses is never inlined (as before); a
  function outside `--ssa-range` is not inlined either now, so bisecting with
  `--ssa-range` isolates it.
- **LICM and None.** The assumption "a list, str or dict is never None" of the ONO-0441
  sections is false for a list field that is never assigned (the self-hosted front end
  accepts it; `tigr run` rejects it, E0352). LICM moved the length read of such a list in
  front of the loop past a checked `+` that stayed, so the program faulted where it should
  have trapped on the overflow. Now anything that stays in front of a read through a
  pointer and may trap or write holds the read back (`ssa_licm`). Test:
  `win_test_ssa_licm_none` (expected files).
- **dict / set (ONO-0440).** `hd_rewrite` turns every dict instruction into a `call` of
  `runtime/collections.tg` before the back ends see it; the SSA builder's own dict cases are no
  longer reached. The list header (`[8]` length, `[24]` data) is unchanged.
- **New MIR.** `print_raw` (ONO-0456) is lowered as a call of `rt.print_raw`; ONO-0438,
  0440, 0458 and 0459 added no instruction. Names with `::` are compared whole (`Class.method`
  is built by appending `.` + method to the class's full name, which matches ONO-0438).
- **Range analysis.** Every instruction it does not list gets the full range; calls (which
  now carry `str_len` and `str_byte`) are never treated as safe operations.
- **`check_ssa.ps1`.** Main's parallel pool (ONO-0443) with ONO-0441's `-ScratchName` and
  `top-ssa` / `top-stack`; stderr is compared without the address in `fatal: <kind> at 0x...
  (offset in the program image)` (ONO-0439), which differs whenever the two back ends lay out
  the code differently (`win_test_ffi_rtfix_fault`).
- **Stack back end.** Without `--backend=ssa` the merged compiler writes the same bytes as
  main's: main's compiler sources give main's 1,688,576-byte fixed point exactly, and all
  260 test programs give identical images.

## ONO-0481: integration round 11 (SSA milestone 2 onto main after rounds 8 and 9)

`sh/integration7` (ONO-0466) merged onto main fd8f6160. The only text conflict was this file
(both sides appended sections; main's first). Where the SSA back end meets what rounds 8 and
9 added:

- **Float division by zero (ONO-0465).** The stack back end ends an unguarded `fdiv` by zero
  as an uncaught `ZeroDivisionError` (status 1, `win_rt_raise_with`); the SSA back end still
  jumped to the trap routine (status 70) with the new message. `xe_trap_is_exception`
  (x64_emit.tg) now lists `XE_T_FDIV`. Where a handler can catch it the front end tests the
  divisor first (`fconst 0 fcmp_ne branch_true`): ordinary MIR, and `SSA_FDIV` stays an
  instruction with an effect (`ssa_has_effect`), not moved by LICM (`ssa_licm_class` gives it
  no class), not folded by SCCP (no float folding) and a full write for GVN (`ssa_writes`).
- **Wide integers (ONO-0463).** Every `u128` / `i128` operation is a `call` of `runtime/wide.tg`:
  calls write everything for LICM / GVN, and the range analysis gives a call's result the full
  range. The literal `2**63` (`iconst -9223372036854775807 iconst 1 isub`) is folded by SCCP to
  INT_MIN without overflow; the range analysis saturates its own arithmetic.
- **Type ids (ONO-0463: 18 fixed, `T_FIRST_COMPOUND = 18`).** No SSA file names a type id:
  `exc_match` and `INSTOF` take `class_id` / `class_end` from the stack back end's tables
  (`ssa_backend_classes`).
- **In-place operators (ONO-0468).** `xs += ys`, `xs *= n`, `s |= t` ... call
  `rt_coll_list_iadd` / `_imul` / `rt_coll_set_iop` and `pop` the None; the target is not
  stored again, so `xs` is one SSA value through a loop while its length and slot block
  change. Safe because a call is `SSA_W_ALL`: LICM keeps the `[8]` / `[24]` reads in the loop,
  GVN does not reuse them across the call, and versioning (which needs a length read outside
  the loop, `ssa_ver_candidates`) finds no candidate in such a loop.
  Test: `win_test_ssa_r9_inplace` (expected from CPython 3.11; `tigr run` rejects `+=` on lists).
- **Work-list inference (ONO-0464), `runtime/str_case.tg`, `runtime/exc.tg` for float programs:** front
  end and rt only; no new MIR instruction (MIR.md sections of ONO-0463 / 0465 say the same).
- Test `win_test_ssa_r9_mix`: wide integers, the `u64` literal, a guarded `fdiv` in an
  optimised loop with an inlined helper, and the unguarded `fdiv` by zero at the end (status 1),
  against `tigr run`.

State at this merge: `--backend=ssa` compiles 1874 of 1874 functions of the compiler and the
module-level code (0 fallbacks; main had 9 under milestone 1); 298 of 298 programs agree with
the stack back end with no switch and with each of the 15 `--ssa-no-*` switches; the stack back
end writes main's bytes (main's sources give main's 1,750,528-byte fixed point; 296 programs
identical between main's compiler and this one). Self-compile cost (5 runs, record_cost.ps1's
method, shared machine): built by the stack back end 3.96 s / 374 MB with the stack back end,
6.99 s / 840 MB with `--backend=ssa`; built by the SSA back end 2.32 s / 374 MB and
3.87 s / 839 MB. The memory: no object is ever freed (MEMORY.md, 1), so the per-function
structures of the SSA back end (`SsaFn`, block graph, ranges, `XmFn`, live intervals) all stay
allocated: 514 MB with `--ssa-no-opt`, 734 MB with `--ssa-no-inlining`, 764 MB with
`--ssa-no-range`.

### ONO-0481, integration round 13 (main 8fb9f80a: rounds 10 and 12)

The only text conflict was again this file (main's ONO-0467 / 0471 / 0472 / 0470 sections
first). Meeting points:

- **`--mem-stats` (ONO-0467).** The SSA back end's own allocations (an object of a class, a
  tuple, a closure: the three sites where win_codegen.tg calls `win_mem_kind`) now carry their
  kind: with `--mem-stats` ssa_build.tg names the call `rt.alloc#<kind>` (`ssa_b_alloc_name`,
  the class code by `ssa_b_class_kind`, the same rule as `win_mem_class_code`), x64_mir.tg
  keeps the kind in `aux` of the XM_CALL and `xe_call` emits `win_mem_kind` just before the
  `call` (the argument moves are in front; nothing else allocates in between). Without the
  option the name is `rt.alloc` and the image is the one of before. The other allocations are
  inside run-time routines that both back ends call. `win_test_memstats_objects` with
  `--mem-stats-table --backend=ssa` prints the same table as the stack back end and no
  `kind unknown`; `check_memstats.ps1` now fails on a `kind unknown` line there and takes
  `-CompilerArgs --backend=ssa -ScratchName <dir>`. Layer L4m itself runs the default back end.
- **Name indexes (ONO-0471).** `win_cg_ssa_cover` uses `win_ix(p.virtuals, p.ix_virtual, ..)`.
  The SSA back end keeps its own copies of the program tables (ssa_ir.tg cannot import
  win_codegen.tg), so it has its own `SsaIndex` / `ssa_ix` (same algorithm) for `fn_names`,
  `class_names`, `field_names`, `globals`, `strings`, `virtuals`, `instance_methods`; the
  per-function lists (labels, variables) are still scanned.
- **`Array[T, N]` (ONO-0472).** Lists with a negative-index test in front of an access whose
  index is not a literal (`cmp_lt`, a branch, `sys.exit` on the failing side): ordinary MIR.
  In MIR the failing side falls through into the label after `call sys.exit`, so the label
  has two predecessors and a guard narrows the index only on the edge of the branch; the upper
  bound stays the list check (`bound_chk`), removed only where the range analysis proves it. A copy is `list_slice_from` (a call: a new list, and a full write for LICM
  and GVN), so a store into the copy is never confused with the original.
  Test `win_test_ssa_r12_array` (against `tigr run`): guards, copies, aliasing in loops, a
  stored-into parameter, a negative index at the end (status 70).
- **Defaults in `__dflt_N` (ONO-0470).** A call that leaves a parameter out is a `gload`;
  LICM moves a `gload` only out of a loop that writes nothing (no call, no `gstore`), and
  GVN reuses it only until the next full write, so a default list that a callee appends to,
  or a nested def that stores the global again on every iteration, is read again. Test
  `win_test_ssa_r12_dflt` (CPython 3.11 expected output; the oracle rejects mutable defaults).
- `runtime/repr.tg`, `runtime/str_split.tg`, keyword-only checks: front end and rt only.
**Where the SSA back end's memory goes** (`--mem-stats-table`, the compiler built by the SSA
back end with the table, compiling `tigrc.tg`; same image with each back end): with
`--backend=ssa` `alloc=9914202 live=8259465 peak=791152077 bytes=1278043395`, with the stack
back end `alloc=6321182 live=6130635 peak=326438317 bytes=413746471`. The difference is almost
all `kind list.slots.grow`: 1,654,736 grown slot blocks, 988 MB requested, 494 MB of it freed
(the old blocks) and the rest live to the end (stack back end: 190,546 grows, 187 MB). The SSA
and machine-IR structures are parallel `list[int]`s filled by `append`, one set per function
(and per pass: `SsaOpt`, `SsaCfg`, `SsaTidy`, `SsaRange` are made again for every run); the
objects themselves are small (`SsaFn` 3,484 objects, 0.75 MB) and no `kind unknown` remains.
Nothing frees them after the function is emitted (MEMORY.md, 1). Reusing the lists from one
function to the next, or freeing them, would bring the peak near the stack back end's.

**ONO-0482 under SSA (main 3c13aea5).** The seven instructions `fx_rotl`, `fx_rotr`,
`fx_popcnt`, `fx_clz`, `fx_ctz`, `fx_bswap`, `fx_nextpow2` need no SSA code of their own here:
`win_sx_arity` (win_sized.tg) knows them, so `ssa_build` makes each an `SSA_STACKOP` of kind
`SSA_SO_SIZED`, and `xe_emit` runs the stack back end's own `win_sx_emit_bits` on it (operands
pushed, result popped; all volatile registers count as lost, as for a call). The result is the
same machine code sequence as the stack back end's, with the same edge cases (count modulo the
width, negative counts, the width for 0, the overflow trap of `next_power_of_two`). The
fallback that the ONO-0482 section above describes was the one of milestone 1 on main; with
milestone 2 the compiler's 1,967 functions all go through the SSA back end. The passes do not
look into an `SSA_STACKOP`: no constant folding, CSE or range fact crosses it (`bswap` twice is
computed twice). Test: `win_test_ssa_r13_intmeth` (against `tigr run`). Register-level code
for these (and for the other `fx_*`) is later work.

## ONO-0491: narrow integers and `list[u8]` / `list[u16]` at the C boundary; C-string methods

Supported now:
- `@extern` parameters and results, `@callback` parameters and results of type `i32`, `u16`,
  `i16`, `u8`, `i8` (and `i64`, `usize`, `isize`): `ffi_abi_of` gives the width; the C result
  and a callback's parameters are zero- or sign-extended to the canonical word (gpu_ffi_gaps.md
  G1).
- `@extern` parameters `list[u8]`, `list[i8]`, `list[u16]`, `list[i16]`, `list[u32]`,
  `list[i32]` (and `list[i64]` / `list[usize]` / `list[isize]`, 8-byte words like `list[int]`):
  C receives the elements packed at their own size; what C writes is in the list after the call;
  an empty list passes NULL; an `int` address is still accepted in the list's place. The packing
  is `runtime/ffipack.tg` (MIR.md, ONO-0491): every list keeps one packed block, so a pointer C keeps
  or returns (`lstrcpyW`'s result, a window class name) stays valid until the list grows, as in
  the Rust-hosted compiler. Same code with `--backend=ssa` (the calls are ordinary calls).
- `s.encode_utf8z()`, `s.encode_utf16z()`, `buf.decode_utf8([limit])`, `buf.decode_utf16([limit])`
  (`runtime/utf.tg`; also under `tigrc run`): lossy decoding as Rust's `from_utf8_lossy` /
  `from_utf16_lossy` (one U+FFFD per maximal invalid UTF-8 subpart / per unpaired surrogate).

Still rejected / different:
- `mem.address_of` of a list of elements narrower than 8 bytes (corpus `borrows_native__003`,
  `ffi_mem__027`, `ffi_mem__028`, `ffi_mem__030`, `ffi_mem__031`): the address must alias the list
  in both directions, which needs lists stored packed (gpu_ffi_gaps.md G10, storage part).
- Between two calls the packed block and the list are not kept in step: C writing through a kept
  pointer after the call, or the program changing the list while C holds the pointer, is seen by
  the other side only at the next call with that list. Shared memory belongs in `mem.alloc`.
- A list passed as a temporary (`lstrlenW("abc".encode_utf16z())`) is accepted; the Rust-hosted
  compiler rejects it (E0406, ownership of the temporary).
- `list[bool]` and `list[float]` parameters, float scalars (G8).

Tests: `win_test_ffi_u8u16` (kernel32 / msvcrt `qsort` / own callbacks; expected output from the
Rust-hosted `tigr build`), `win_test_u8u16_text` (against `tigr run`). Of the 73 corpus programs
the corpus skips because they declare `@extern`, `tigrc` compiled 7 before and 25 after; their
output equals the Rust-hosted `tigr build` except where it depends on the machine (process id,
command line, number of windows).

## ONO-0494: the object layout of MEMORY.md (step M1)

Every object has a **count word at `p - 8`**; nothing else in the layout moved (every offset
from `p` is what it was):

```
p - 8   count word   0 = exactly one owner; n > 0 = n more owners; bit 63 set = immortal
p       kind word    bits 0..7 kind, bits 8..9 str flags, bits 10..13 REFS / FWD / FINALIZED /
                     VISITED (WIN_FLAG_*, none set by anything yet), bits 32..63 as before
p + 8   ...          as before M1
```

- **Heap objects** come from the new routine `alloc_obj(size)` (`win_rt_emit_alloc`,
  `win_runtime.tg`): `HeapAlloc(HEAP_ZERO_MEMORY, size + 8)` and the block + 8 as the result,
  so the count word is 0 without a store. Callers: the 13 run-time routines that make a `str`
  (int_to_str, str_concat, str_concat_list, str_repeat, str_chr x3, fs_read_text, argv,
  str_index x2, str_slice x2), `collection_new` for list (and `bytearray` / `buf_new`) and
  dict headers, and in both back ends objects / exceptions, tuples and closures (stack:
  `win_cg_call_named`, `tuple_new`, `fn_make`; SSA: `ssa_b_alloc`, `ssa_b_fn_make`). The SSA
  back end still names the call `rt.alloc` / `rt.alloc#K` (the --mem-stats kind); only the
  label changed. List slot blocks (and their growth), run-time buffers (`wide`, `argv`,
  `fs.write_bytes`) and `mem.alloc` blocks are not objects: `alloc` / `free` as before.
- **Static objects** have the immortal word `0x8000000000000000` in front: `win_add_str`
  (literals, run-time messages, the --mem-stats texts) and `win_sx_add_box` (bytes constants,
  messages of win_sized.tg) return the offset of the object, 8 bytes into their block; the
  one-character strings are 32-byte entries (`WIN_STR_CHAR_SIZE`), `WinRtFix.chars` points at
  the first str and `win_str_char_entry` computes `chars + 32 * code`.
- **Not changed, checked:** FFI (`str` argument = `p + 16`, length `p + 8`), `mem.*` (only
  buffers), the code-point cache (keyed by `p`), `--mem-stats` (`l_put` reads `p + 8` / `p + 16`;
  `free_note` sizes only freed blocks, never objects), the in-memory loader (`win_memrun.tg`:
  image bytes only), the PE writer (byte lists), `rt/*.tg` (no address arithmetic).
- **--mem-stats** counts what is requested from the heap, size + 8 for an object: `mem: class
  MemPoint alloc=1000 bytes=40000` (was 32000; `check_memstats.ps1` updated).
- **Not in this step** (MEMORY.md lists them under M1, but nothing can emit or read them yet):
  the `MASK` operand of `tuple_new` / `fn_make`, `class_refs`, `mark_refs`, the class
  descriptors and `rt.alloc_obj` as an rt primitive. With no counted kind (M5 onward) every mask
  and `REFS` bit is 0 by definition (MEMORY.md 4), and these are 5.1 instructions, which M2 adds
  with hand-written `.mir` programs.

Test `win_test_ffi_memlayout_str` (expected file: it reads the layout): through its own `@callback`
it gets `p + 16` of strings made by every routine above and of literals and table entries, and
prints whether the count word is 0 (heap) or negative (static) and the flag bits 0; an image of
a compiler before M1 prints `False` on every count line.

Cost (the compiler compiling itself, `--mem-stats-table` counters, deterministic): requested
peak 378,701,479 -> 419,498,287 bytes (+10.8 %), heap model (request + 8 rounded up to 16) peak
471,928,992 -> 517,197,648 (+9.6 %): `str` 128.7 -> 166.7 MB (most strings are 17..24-byte
requests that now cost 48 heap bytes instead of 32), objects 54.4 -> 61.6 MB, list headers
unchanged at 64.6 MB (40 bytes still fit 48). Image of the compiler 2,156,544 -> 2,179,584 bytes:
`.rdata` +22,488 (8 bytes x 2,811 static objects, 129 of them the one-character table), `.text`
+512 (one file-alignment step: the `alloc_obj` routine).

## ONO-0489: remaining float gaps

Supported now (front end and rt only; no new MIR instruction, every back end unchanged):
- `sorted()`, `list.sort()`, `min`, `max` of a `list[float]`, with `key=` / `reverse=` and a
  float-valued key: kind code `KC_FLOAT` (7) in runtime/collections.tg, compared in integer
  arithmetic (a NaN is unordered and unequal, the two zeros equal, so a stable sort keeps
  them in order). Below 64 elements a float sort is CPython 3.11's own algorithm (one
  `count_run`, binary insertion; `reverse=` reverses before and after), so NaNs end where
  CPython leaves them; at 64 and more the merge sort is used (equal for NaN-free data).
- `sum(xs)` / `sum(xs, start)` of a `list[float]` (`rt_float_list_sum`, runtime/float.tg): plain
  additions from left to right, as CPython 3.11 (3.12 compensates; 3.11 does not).
- `text % x` with a float x: runtime/float_fmt.tg, CPython's conversions f F e E g G d i s r and
  `%%`, flags `- 0 + space`, width, precision; digits are those of the exact binary value
  rounded half to even (big integers of float_big.tg). A NaN prints without a sign.
- A tuple display going where a tuple type is declared (variable, field, `return`): int
  literals become floats where the element type is float, and integer literals take a
  fixed-width element type (`t: tuple[u8, i16] = (255, -3)`).
- `resize`, `fill`, `copy_from` of a `list[float]` (pads with 0.0; an int fill value is
  converted).
- `mem.read_f64` / `mem.write_f64` (the 64 bits, `read_u64` / `write_u64`) and
  `mem.read_f32` / `mem.write_f32` (`write_u32` / `read_u32` behind runtime/float_f32.tg: round to
  nearest even to binary32 with overflow to infinity and binary32 subnormals, back exactly; a
  NaN keeps its upper payload bits and is quiet), DaomaiUI docs/gpu_ffi_gaps.md G5 items 1 to 4
  (the conversions are rt functions, not user-visible `f32_bits` yet). An int value is converted.
- `float(x)` of a fixed-width x other than `u64` / `usize`.

Not supported / differences:
- `sum([])` of an empty `list[float]` gives `0.0` (CPython: the int `0`).
- `nan in xs` is False (CPython: True when it is the same object, identity first).
- `%x`, `%X`, `%o`, `%c` of a float trap (`%x format: an integer is required, not float`).
- f-string format specs on floats (`{x:.2f}`) are still rejected; runtime/float_fmt.tg has the
  routines they would need.
Tests: `win_test_floatgaps_*` (sort, sortnan, percent, percentpy, tuple, fill, mem, trap_pctx).

## ONO-0487: multiple inheritance and the MRO

Supported: `class C(B1, B2, ...)` with the C3 linearization of CPython computed at compile time;
method and field lookup, `call_virtual` dispatch, constructors (`__init__` of the first class of
the MRO that has one), `isinstance` (every class of the MRO), explicit `B.m(self, ...)` calls and
`super().m(...)` following the MRO of the object's run-time class (the cooperative diamond runs
each class once: `D>B>C>A`), in the stack back end, the MIR interpreter (`tigrc run`) and
`--backend=ssa` (no fallback: `instance_of` becomes one `SSA_INSTOF` per run of class ids, or-ed;
the constructor's `__init__` is found by the MRO; the dispatch stubs are the stack back end's).
A list display of objects whose classes have several common bases takes the first class of the
first element's MRO that every element derives from. Layout: with no class of several bases
everything is as before (prefix layout, one id range per class); otherwise a class's own fields
take the lowest slots no field of a related class (one sharing a subclass with it) has, and
`instance_of` tests the runs of class ids of the classes whose MRO holds the class.

Rejected with `file:line: message`: bases without a consistent order (`Cannot create a consistent
method resolution order (MRO) for bases X, Y`, CPython's TypeError text on one line), `duplicate
base class X`, a cycle through any base, a field name declared by two unrelated classes of one MRO
(one attribute in Python, two slots here), `super().m(...)` whose possible targets take different
parameters or exist for some subclasses only, and `C.__mro__`: the Rust-hosted compiler gives a
list of class names without `object` (`len` 4 for a diamond, printed `[D, B, C, A]`) while
CPython gives a tuple of classes ending with `object` (`len` 5); following either would differ
from the other, so the four corpus programs that read `__mro__` stay rejected. `issubclass` is
not provided (neither by the Rust-hosted compiler: "Tigr has no run-time reflection").
Tests: `win_test_mro_order` (the classic K1/K2/K3/Z example, fields of two bases read through
either base type), `win_test_mro_super` (cooperative `__init__` and methods in a diamond),
`win_test_mro_isinstance`, expected files recorded from CPython 3.11 (the Rust-hosted `tigr run`
rejects these programs: it passes no object of a class with several bases where a base is
expected); the compile errors are `win_reject_mro_*.tg` (new in `check_native_win.ps1`: with
`-Compiler`, each must fail with the text of its `# expect:` line).

## Added by ONO-0499

The Windows x64 SSA backend emits a register test followed by a width-specific load or store
for `mem.read_*` and `mem.write_*`. A null address branches to a cold block that reports the
existing message and exits with status 70. The integer forms share the stack backend's
load/store encodings. The float forms use the same accesses through the existing `u32` and
`u64` lowering. Each access checks its own address.

**Measurements** (Windows, `--backend=ssa` before and after ONO-0499). The program writes
100,000 consecutive 64-byte records with 16 `mem.write_u32` calls per record. Allocation,
readback and printing are outside the timed region. Each executable ran in three separate
processes, with three warm-up iterations and 15 measured iterations per process. The table
shows the median of 45 measurements per compiler. Both builds ended with the expected final
field value of 99,999.

| Kernel | Writes per sample | Before (ns/write) | After (ns/write) | Target (ns/write) |
|---|---:|---:|---:|---:|
| `mem.write_u32` | 1,600,000 | 2.0173 | 0.5694 | 1.5 |

Build the following with `tigrc bench.tg --backend=ssa -o bench.exe`. Each timed line is
nanoseconds per write.

```tigr
import mem
import time

def fill(base: int) -> None:
    i: int = 0
    while i < 100000:
        p: int = base + 64 * i
        mem.write_u32(p + 0, i)
        mem.write_u32(p + 4, i)
        mem.write_u32(p + 8, i)
        mem.write_u32(p + 12, i)
        mem.write_u32(p + 16, i)
        mem.write_u32(p + 20, i)
        mem.write_u32(p + 24, i)
        mem.write_u32(p + 28, i)
        mem.write_u32(p + 32, i)
        mem.write_u32(p + 36, i)
        mem.write_u32(p + 40, i)
        mem.write_u32(p + 44, i)
        mem.write_u32(p + 48, i)
        mem.write_u32(p + 52, i)
        mem.write_u32(p + 56, i)
        mem.write_u32(p + 60, i)
        i += 1

def main() -> None:
    base: int = mem.alloc(6400000)
    for sample in range(18):
        start: float = time.perf_counter()
        fill(base)
        elapsed: float = time.perf_counter() - start
        if sample >= 3:
            print(elapsed * 625.0)
    print(mem.read_u32(base + 6399996))
    mem.free(base)

main()
```
