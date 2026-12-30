# The typed MIR of the self-hosted pipeline (ONO-0391)

This is the contract between the front end written in Tigr
(`pipeline/pipeline.tg`: `Lexer` -> `Parser` -> `TypeChecker` ->
`MirLowerer`) and its consumers:

- `native/win/codegen/core.tg`, the Windows x64 back end written in Tigr. It
  accepts exactly the instructions listed here; anything else is a compile
  error (`unsupported MIR instruction: ...`).
- `wasm/codegen.tg` and its files, the WebAssembly back end (`daomai build --target wasm32`,
  `wasm/README_WASM.md`). It implements every instruction of this file except the calls into C
  libraries (`call_c` of an `@extern` that names a DLL, `call_c_indirect`) and the file system
  (`fs.*`); the statements below that "the WebAssembly back end does not know" an instruction are
  from before it was rewritten.
- `crates/tigr_cli/src/ir_bridge.rs` (Rust, `tigr dev self-host-compile`),
  which reads the same instruction strings out of the JSON that
  `Codegen.emit` wraps them in. It knows the older, untyped subset; the
  last section says which instructions it does not know.

Change the instruction set only together with this file.

## Form

A program is `Mir.instrs`, a `list[str]`: one stack-machine instruction per
element. An instruction is an opcode, optionally followed by one space and
an operand text that runs to the end of the string (`sconst` operands may
contain any character, including spaces and newlines).

As text (files, stdout) an instruction is one line produced by
`mir_text_line`: `\`, newline, carriage return and tab inside it are
written `\\`, `\n`, `\r`, `\t`. `win_native_driver.tg` writes this form for
`.mir` jobs.

The output is deterministic: the same source gives the same instruction
list, label numbers and temporary names included.

## Types

The front end infers one type for every expression and every variable
(`TypeChecker`, `TypeInfo`):

| Type | Values | Run-time representation in the Windows back end |
|---|---|---|
| `int` | 64-bit signed; overflow is a run-time error (ONO-0424) | the number |
| `bool` | `True`, `False` | 1, 0 |
| `None` | `None` | 0 |
| `str` | byte string (UTF-8 text) | pointer to `[1][byte length][bytes]` |
| `list[T]` | growable sequence | pointer to `[2][length][capacity][pointer to 8-byte slots]` |
| `dict[str, V]` | insertion-ordered map, `str` keys only | pointer to `[3][length][capacity][pointer to 16-byte (key, value) entries]` |
| class `C` | object; `None` is also a value of every class type | pointer to `[4][class id][one slot per field name of the program]` |

Where the types come from:

- literals, constructor calls `C(...)`, the built-ins (`len`, `str`, `ord`,
  `chr`, `print`), operators;
- annotations on variables (`x: T = ...`), parameters, returns
  (`-> T`) and fields (`name: T` in the class body);
- without an annotation: a variable takes the type of the values assigned
  to it; a parameter the type of the arguments of every call; a function
  the type of its `return` expressions (`None` when it has none); a field
  the type of the values assigned through the receiver (`self.x = ...`);
- `[]` and `{}` start as `list[unknown]` / `dict[unknown, unknown]` and are
  completed by an annotation, by `append`, by an element assignment or by
  being passed, assigned or returned where a complete type is expected.

A variable has one type per scope (the module level, or one function): a
name assigned in a function is local to it, every other name is a
parameter or a global. Inference runs whole-module passes until a pass
changes nothing; a type only ever goes from unknown to known.

Anything left without a type, and every type mismatch, is a compile error
of the form `file:line: message` (for example `t.tg:7: cannot determine the
type of `x``, `t.tg:9: unsupported operand types for `+`: int and str`).
There is no fallback: the lowerer never sees an untyped expression, and it
stops with an internal error if it ever does.

Because every instruction below names the types it works on, a back end
never inspects a value to find out what an operation means.

## Instructions

Stack effects are written `before -> after`, top of the stack on the
right. Every expression pushes exactly one value; a statement leaves the
stack as it found it.

### Constants and variables

| Instruction | Stack | Meaning |
|---|---|---|
| `iconst N` | `-> int` | decimal integer (a hexadecimal literal in the source is converted) |
| `bconst true` / `bconst false` | `-> bool` | |
| `none` | `-> None` | |
| `sconst TEXT` | `-> str` | the string TEXT (everything after the first space) |
| `load NAME` | `-> v` | value of a variable |
| `store NAME` | `v ->` | assign a variable |
| `pop` | `v ->` | discard |

Names: a name stored at module level is a global. Inside a function every
name stored anywhere in it is a local, any other name is a parameter or a
global. The front end creates the temporaries `__for_idx_N`,
`__for_iter_N` (loop state) and `__sc_N` (the result of an `and` / `or`
used as a value); they follow the same rule.

### Integers and booleans

| Instruction | Stack | Meaning |
|---|---|---|
| `iadd` `isub` `imul` | `int int -> int` | checked arithmetic: a result outside the `int` range is a run-time error (`trap: integer overflow in '+'` / `'-'` / `'*'`, as in `tigr run`; ONO-0424) |
| `ifloordiv` | `int int -> int` | `//`: quotient rounded toward minus infinity; a zero divisor is a run-time error (a `ZeroDivisionError` since ONO-0419), and so is `-9223372036854775808 // -1` (`trap: integer overflow in '//'`, ONO-0424) |
| `imod` | `int int -> int` | `%`: result has the sign of the divisor; a zero divisor is a run-time error (a `ZeroDivisionError` since ONO-0419); `-9223372036854775808 % -1` is 0 |
| `ineg` | `int -> int` | `-x`; `-(-9223372036854775808)` is a run-time error (`trap: integer overflow in '-'`, ONO-0424) |
| `cmp_eq` `cmp_ne` | `a a -> bool` | equality of two `int`, two `bool`, or two values of a class type / `None` (identity) |
| `cmp_lt` `cmp_le` `cmp_gt` `cmp_ge` | `int int -> bool` | signed order |
| `bool_not` | `bool -> bool` | |

`/` is rejected by the type checker (there is no float type), so there is
no `idiv`.

### Strings

| Instruction | Stack | Meaning |
|---|---|---|
| `str_concat` | `str str -> str` | `a + b` |
| `str_repeat` | `str int -> str` | `s * n`; `n < 1` gives `""` |
| `str_len` | `str -> int` | number of code points (ONO-0439; was the byte length) |
| `str_int_concat_len` | `str, int -> int` | length in code points of a prefix followed by decimal integer text. Emitted by the ordinary interpreter. |
| `str_index` | `str int -> str` | the one-character string at a code-point index (ONO-0439; was one byte); a negative index counts from the end; out of range is a run-time error |
| `str_slice` | `str int int -> str` | `s[a:b]` with Python clamping (negative bounds count from the end) |
| `str_slice_from` | `str int -> str` | `s[a:]` |
| `str_eq` `str_ne` | `str str -> bool` | byte equality |
| `str_lt` `str_le` `str_gt` `str_ge` | `str str -> bool` | byte-wise lexicographic order; a proper prefix sorts first |
| `str_contains` | `needle:str haystack:str -> bool` | `needle in haystack` (substring) |
| `str_ord` | `str -> int` | `ord(s)`: the byte of a one-byte string; any other length is a run-time error |
| `str_chr` | `int -> str` | `chr(n)` for 0..127; anything else is a run-time error |
| `print_str` | `str -> None` | write the bytes and a newline to stdout |
| `print_parts KINDS` | `v0 .. vN sep end -> None` | write values in order, with the string separator and terminator. Each `s` selects a guest string and each `i` selects a decimal integer. Ordinary interpreter only. |

`s[:b]` is lowered with `iconst 0` as the lower bound. `str(x)` of a `str`
produces no instruction.

### Lists

| Instruction | Stack | Meaning |
|---|---|---|
| `list_new N` | `v1 .. vN -> list` | list literal with N elements, in source order |
| `list_len` | `list -> int` | |
| `list_index` | `list int -> v` | negative index counts from the end; out of range is a run-time error |
| `list_set` | `v list int ->` | `xs[i] = v` (the value is evaluated first) |
| `list_append` | `list v -> None` | `xs.append(v)` |
| `list_pop` | `list -> v` | `xs.pop()`: removes and returns the last element; empty is a run-time error |
| `list_slice` | `list int int -> list` | `xs[a:b]`: a new list (Python clamping) |
| `list_slice_from` | `list int -> list` | `xs[a:]` |
| `list_contains` | `v list -> bool` | `v in xs` for elements of type `int` or `bool` |
| `list_contains_str` | `str list -> bool` | `s in xs` for a `list[str]` (byte equality) |

### Dicts

| Instruction | Stack | Meaning |
|---|---|---|
| `new_dict N` | `k1 v1 .. kN vN -> dict` | dict literal with N entries |
| `dict_len` | `dict -> int` | |
| `dict_get` | `dict str -> v` | `d[k]`; a missing key is a run-time error |
| `dict_set` | `v dict str ->` | `d[k] = v` (insert or overwrite) |
| `dict_contains` | `str dict -> bool` | `k in d` |

### Objects

| Instruction | Stack | Meaning |
|---|---|---|
| `get_attr NAME` | `obj -> v` | read field NAME |
| `set_attr NAME` | `v obj ->` | write field NAME |
| `class_def C F1,F2,.. M1,M2,..` | `->` | declares class C with its field and method names (either list may be empty); emitted after the methods of C |

### Calls

| Instruction | Stack | Meaning |
|---|---|---|
| `call F N` | `a1 .. aN -> r` | call the function F defined by `func_begin F ...` |
| `call C.M N` | `recv a2 .. aN -> r` | method M of class C; the receiver is the first argument, and N counts it. The class is the static type of the receiver, so there is no dispatch at run time |
| `call C N` | `a1 .. aN -> obj` | construct an object of class C: allocate, then call `C.__init__` with the object as the first argument when the class defines it |
| `call print 1` | `int -> None` | print an `int` and a newline |
| `call str 1` | `int -> str` | decimal text of an `int` |
| `print_bool` | `bool -> None` | print `True` or `False` and a newline |
| `sys_argv` | `-> list[str]` | `sys.argv`. Not implemented by the Windows back end yet |
| `call fs.exists 1`, `call fs.read_text 1`, `call fs.write_text 2` | | calls into the imported module `fs`. Type-checked, not implemented by the Windows back end yet |

A call always pushes one value (`None` for a function without a result).
The `"imports"` list of the JSON form names the F of every `call F N`,
except methods (`C.M`) and functions of an imported module (`fs.exists`).

### Functions and control flow

| Instruction | Stack | Meaning |
|---|---|---|
| `func_begin F P1 P2 ..` | | start of function F with its parameter names; functions do not nest |
| `func_end F` | | end of function F |
| `return` | `v ->` or `->` | return the value on the stack (`None` when the stack is empty) |
| `label L` | | a jump target, unique within its function |
| `jump L` | | |
| `branch_false L` | `bool ->` | jump when false |
| `branch_true L` | `bool ->` | jump when true |

Instructions outside every `func_begin` / `func_end` pair are the
module-level code, executed once in order. A method of class C is the
function `C.method`. A function body that does not end in a `return`
statement is closed with `none`, `return`.

Rules a consumer may rely on:

- At a label, every path (each `jump` / `branch_*` to it and the
  instruction before it) arrives with the same number of values on the
  stack. The labels of `if` / `while` / `for` are always reached with an
  empty stack; the labels of a short-circuit `and` / `or` used as a value
  may sit inside an expression, with the operands evaluated so far below.
- `break` and `continue` do not exist as instructions: the front end
  emits `jump` to the loop's end label, or to the label where the next
  iteration starts (`while_N` for `while`, `forstep_N` for `for`, so the
  index always advances).
- `and` / `or` / `not` in a condition are control flow: the right operand
  of `and` / `or` is evaluated only when the left one does not decide.
  Used as a value, `a and b` / `a or b` branch in the same way and then
  store `bconst true` or `bconst false` into a temporary `__sc_N`, which
  is loaded after the join label; only `bool` operands are accepted.
- Evaluation order is left to right, except assignments, where the value
  comes first: `x.f = v` is `<v> <x> set_attr f`; `xs[i] = v` is
  `<v> <xs> <i> list_set`. An augmented assignment evaluates its target
  twice (`x.f += v` is `<x> get_attr f <v> iadd <x> set_attr f`).
- A string literal used as a statement (a docstring) produces no code.

### Shapes the lowerer produces

```
if C: A else: B        <C> branch_false else_N  A  jump endif_M  label else_N  B  label endif_M
while C: A             label while_N  <C> branch_false endwhile_M  A  jump while_N  label endwhile_M
for x in XS: A         <XS> store __for_iter_J  iconst 0  store __for_idx_I
                       label for_N  load __for_idx_I  load __for_iter_J  list_len  cmp_lt  branch_false endfor_M
                       load __for_iter_J  load __for_idx_I  list_index  store x
                       A
                       label forstep_K  load __for_idx_I  iconst 1  iadd  store __for_idx_I  jump for_N
                       label endfor_M
                       (str_len / str_index when XS is a str)
```

## Run-time errors

In the Windows back end an index out of range, a missing dict key, a
division by zero, `ord` / `chr` outside their domain and heap exhaustion
print `trap: ...` to stderr and end the process with status 70 (71 for
heap exhaustion).

## What the Rust bridge does with this

`ir_bridge.rs` was written against the earlier untyped output and is not
edited by this task. Instructions it knows and still receives unchanged:
`iconst bconst none sconst load store pop iadd isub imul ifloordiv imod
ineg cmp_* bool_not get_attr set_attr str_concat str_len str_index
print_str list_new list_len list_index list_append new_dict dict_get
dict_set call class_def label jump branch_false branch_true return
func_begin func_end`.

Instructions it does not know (it records them as `__unknown` markers
with no stack effect, so a program that uses them compiles to wrong code
or crashes on the Rust path): `str_repeat str_slice str_slice_from str_eq
str_ne str_lt str_le str_gt str_ge str_contains str_ord str_chr print_bool
list_set list_pop list_slice list_slice_from list_contains
list_contains_str dict_len dict_contains sys_argv`.

Instructions it knows that the typed front end no longer emits:
`idiv iop cmp_in cmp_not_in bool_and bool_or subscript_get subscript_set
slice len method_call call_indirect break continue`. Method calls now
arrive as `call C.M N`, which the bridge treats as a call of the function
`C.M`.

## Added by ONO-0409 (2026-12-02)

Nothing above was changed or removed. A program that uses none of the
source features named here produces exactly the MIR it produced before.

### New instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `iand` `ior` `ixor` | `int int -> int` | `&` `\|` `^` on the 64-bit two's-complement value. Also emitted for two `bool` operands (`bool bool -> bool`; the values are 0 and 1) |
| `inot` | `int -> int` | `~x`, which is `-x - 1` |
| `ishl` | `value:int count:int -> int` | `value << count`. A negative count is a run-time error; so is a result that does not fit an `int` (`1 << 63`; `-1 << 63` fits). Zero shifted by any count is zero |
| `ishr` | `value:int count:int -> int` | `value >> count`, rounding toward minus infinity (arithmetic shift). A negative count is a run-time error; a count of 64 or more gives 0 or -1 |
| `list_clear` | `list -> None` | `xs.clear()`: the length becomes 0 |
| `call fs.read_bytes 1` | `str -> list[int]` | the bytes of a file, each 0..255 |
| `call fs.write_bytes 2` | `str list[int] -> None` | creates or replaces a file with exactly these bytes; an element outside 0..255 is a run-time error |
| `call sys.exit 1` | `int -> None` | ends the process with this status; does not return |

`fs.read_bytes`, `fs.write_bytes` and `sys.exit` are functions of an imported
module, like `fs.exists`: they are not listed in `"imports"`.

### New types and their instructions: `u32`, `u64`

Two fixed-width unsigned integer types, a first part of
`docs/type-system-g2.md` section 2. A value is one 64-bit word like every
other value; a `u32` is kept zero-extended (its upper 32 bits are zero), a
`u64` uses all 64 bits. They never mix with `int`: every conversion is an
instruction below or nothing at all.

| Instruction | Stack | Meaning |
|---|---|---|
| `u32_from_int` | `int -> u32` | `u32(x)`: the value when it is 0..4294967295, else a run-time error. Also emitted for `u32(x)` of a `u64` (same test on the same bits) |
| `u64_from_int` | `int -> u64` | `u64(x)`: the value when it is not negative, else a run-time error |
| `u64_to_int` | `u64 -> int` | `int(x)`: the value when it is at most 9223372036854775807, else a run-time error |
| `u32_wshl` `u32_wshr` | `u32 count:int -> u32` | `x.wrapping_shl(n)` / `x.wrapping_shr(n)`: shift by `n` modulo 32, the result cut to 32 bits; the right shift fills with zeros. A negative count is a run-time error |
| `u64_wshl` `u64_wshr` | `u64 count:int -> u64` | the same with `n` modulo 64 |

Lowered to instructions that already exist: `u64(x)` of a `u32`, `int(x)` of
a `u32` and `u32(x)` of a `u32` produce nothing; `&` `|` `^` on two values of
one fixed-width type are `iand` `ior` `ixor`; `~x` is `inot` for a `u64` and
`inot`, `iconst 4294967295`, `iand` for a `u32`; `==` `!=` are `cmp_eq`
`cmp_ne`; `<` `<=` `>` `>=` on two `u32` are `cmp_lt` .. `cmp_ge` (the signed
order of zero-extended values is their unsigned order). Order on `u64`,
arithmetic, the other fixed-width types and the other `wrapping_*` /
`checked_*` / `saturating_*` methods are rejected by the type checker, so no
instruction exists for them yet.

### Existing instructions the Windows back end now implements

`sys_argv` (the command line split by the rules of the Microsoft C runtime,
element 0 being the program), `call fs.exists 1` (`str -> bool`),
`call fs.read_text 1` (`str -> str`, the bytes of the file unchanged) and
`call fs.write_text 2` (`str str -> None`). A file that cannot be opened, read
or written is a run-time error.

### Source features lowered to existing instructions

- Integer literals: `iconst N` is still decimal; the source may now also spell
  the value in binary (`0b1011`), octal (`0o17`) or with `_` between digits. A
  literal above 9223372036854775807 is rejected by the type checker.
- Augmented assignments `*=` `//=` `%=` `&=` `|=` `^=` `<<=` `>>=` have the
  shape of `+=`: `<target> <value> <instruction> <store target>`.
- Default arguments: the caller pushes them. A call that leaves out trailing
  arguments evaluates the default values (literals) of the missing parameters
  after its own arguments, and `call F N` / `call C.M N` / `call C N` always
  carries the full parameter count of the callee. `func_begin` is unchanged.
- `str(b)` and `int(b)` of a `bool` are a branch: `<b> branch_false pick_N
  <yes> store __sc_J jump picked_M label pick_N <no> store __sc_J label
  picked_M load __sc_J`, with `sconst True` / `sconst False` or `iconst 1` /
  `iconst 0`. `int(x)` of an `int` produces no instruction.

### Programs made of several files

`from M import a, b` produces no instruction. The front end
(`compile_program`) loads `M.tg`, merges the functions and classes that the
program uses into one program-wide namespace, and emits one MIR text: the
module-level code of each imported file in dependency order (imported before
importing, each file once), then that of the main file. Functions and classes
keep their source names, so two files of one program may not define the same
top-level name.

### Run-time errors (Windows back end)

In addition to the list above: a shift with a negative count, a `<<` whose
result does not fit, a value out of range in `u32()` / `u64()` / `int()`, a
file that cannot be opened, read or written, and a byte outside 0..255 given
to `fs.write_bytes` print `trap: ...` to stderr and end the process with
status 70.

## Added by ONO-0422: the C boundary (foreign function interface)

Nothing above was changed or removed. A program without `@extern`,
`@callback` and `import mem` produces exactly the MIR it produced before.
The instructions of this section are named `*_c*` / `c_*` because they are
calls and addresses of the platform C convention; calls of Tigr function
values (ONO-0421) are a different matter and have their own instructions.
Implemented by the Windows back end (`native/win/ffi/core.tg`); the WebAssembly
back end and the Rust bridge do not know them.

### Declarations (module level, before the first use)

| Instruction | Meaning |
|---|---|
| `extern_c NAME DLL` | the C function NAME exported by DLL: one entry of the import table. From `@extern("C")` (DLL is `KERNEL32.dll`) and `@extern("C", dll="...")`. An `@extern` function has no `func_begin`; an `@extern("C", indirect=True)` function produces no declaration at all |
| `callback_c F RET P1,P2,..` | the function F (which follows as an ordinary `func_begin F ..`) gets a C entry point. RET and P1.. are widths (below); the parameter list is empty text for a function without parameters |

### Instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `call_c NAME N RET` | `w1 .. wN -> r` | call the import NAME with N machine words as its C arguments (the first four in registers, the rest on the stack, as the C convention of the target says) and push its result, cut to the width RET |
| `call_c_indirect NAME N RET` | `code:int w1 .. wN -> r` | the same call, to the code address `code` instead of an import. NAME is the declaring function, used only in the message of the run-time error for `code == 0` |
| `c_str_args` | `str -> int int` | the two C arguments of a `str`: the address of its UTF-8 bytes (no terminator), then its byte length |
| `c_list_addr` | `list -> int` | the address of element 0 of a list whose elements are 8-byte words (`list[int]`, `list[u64]`); 0 for a list without elements. Valid until the list grows |
| `callback_addr F` | `-> int` | the address of the C entry point of F (`callback_address(F)`); F has a `callback_c` |
| `call mem.read_W 1` | `int -> int` | the integer of width W at an address, zero-extended (`u8 u16 u32 u64`) or sign-extended (`i8 i16 i32 i64`) |
| `call mem.write_W 2` | `addr:int v:int -> None` | store the low bits of `v` that W has |
| `call mem.copy 3` | `dst:int src:int n:int -> None` | copy n bytes; the ranges may overlap |
| `call mem.fill 3` | `addr:int byte:int n:int -> None` | set n bytes to the low 8 bits of `byte` |
| `call mem.alloc 1` | `int -> int` | a new zero-filled block of that many bytes (at least one), 16-byte aligned |
| `call mem.free 1` | `int -> None` | free a block of `mem.alloc`; 0 does nothing |

`mem.address_of(xs)` is `<xs> c_list_addr`. The `mem.*` calls are calls into
an imported module, like `fs.exists`: they are not listed in `"imports"`.

Widths (RET and the parameters of `callback_c`): `i64` `u64` (the whole
word), `u32` `u16` `u8` (zero-extended), `i32` `i16` `i8` (sign-extended),
`bool` (C's one-byte bool: 1 when the low byte is not zero), and for RET also
`void` (the instruction pushes `None`). C defines only as many bits of a
result or parameter register as the type has, so the consumer extends: a
`call_c` result after the call, a callback parameter on entry. The front end
emits `i64` `u64` `u32` `bool` `void` today; the narrower widths are for the
types of ONO-0424.

How a call is lowered: the arguments in source order, each followed by
`c_str_args` when it is a `str` (two words) or `c_list_addr` when it is a
list, then the call with the number of words. For an indirect call the first
argument is the code address and is not counted in N.

```
GetTickCount64()                        call_c GetTickCount64 0 u64
WriteFile(h, text, written, 0)          <h> <text> c_str_args <written> c_list_addr iconst 0
                                        call_c WriteFile 5 u32
call_int3(code, 6, 7, 2)                <code> iconst 6 iconst 7 iconst 2 call_c_indirect call_int3 3 u32
EnumWindows(callback_address(f), p)     callback_addr f  <p>  call_c EnumWindows 2 u32
```

### Run-time errors (Windows back end)

`mem.read_W` / `mem.write_W` of the address 0, `mem.copy` / `mem.fill` with a
negative length or (for a length above 0) the address 0, `mem.alloc` of a
negative size or with the heap exhausted, `mem.free` of an address the heap
refuses, and `call_c_indirect` with the code address 0 print `trap: ...` to
stderr (the text of the Rust-hosted runtime's first line, without the source
location) and end the process with status 70.

## Added by ONO-0417 (2026-12-02): tuples, keyword arguments, small forms

Nothing above was changed. A program that uses none of the source features named here
produces exactly the MIR it produced before.

### New type: `tuple[T1, ..., Tn]`

A fixed-length, heterogeneous product (n >= 1), as in `docs/type-system-g2.md` section 8.
In the type table it is a chain of cells `(TK_TUPLE, Ti, rest)`, the last cell's `rest`
being -1; two tuple types unify element by element and only with the same length.

Representation (Windows back end): **a heap block** `[5][n][v1]..[vn]` (kind tag 5, the
length, one 8-byte word per element), allocated by `tuple_new` and never written again
(tuples are immutable). Chosen over unboxed stack slots because a tuple must fit every
place a value goes (variables, parameters, results, fields, list elements, dict values,
nested tuples) as one 64-bit word without changing the calling convention or the
"every value is one word" rule of the back ends. Unpacking a tuple display
(`a, b = b, a`) and `for a, b in enumerate/zip(...)` do not build a block at all.
Copy-on-assignment needs nothing: the block is never mutated, so sharing it is a copy.

### New instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `tuple_new N` | `v1 .. vN -> tuple` | a tuple with N >= 1 elements, in source order |
| `tuple_get K` | `tuple -> v` | element K (0-based); K is a constant the type checker has checked against the length, so there is no run-time check |
| `store_global NAME` | `v ->` | store into the module-level variable NAME from inside a function that declares `global NAME`. A function that only reads a global keeps using `load NAME` (a name the function never `store`s is not one of its locals) |

`tuple_new`, `tuple_get` and `store_global` are implemented by `native/win/codegen/core.tg`
(`win_cg_tuple_line`); the WebAssembly back end and `ir_bridge.rs` do not know them.

### Source features lowered to existing instructions (plus the three above)

- `(a, b)`, `a, b` (after `=`, `return`, in an annotated assignment), `(a,)`: the elements,
  then `tuple_new N`. `()` is rejected (`tuple[()]` is not supported).
- `t[K]` with an integer literal K: `<t> tuple_get K`. A non-constant or negative index,
  or one out of range, is a compile error (the Rust-hosted compiler rejects `t[-1]` too).
  `len(t)`: `<t> pop iconst N`.
- `==` / `!=` on two tuples (the Rust-hosted compiler rejects them so far): both operands
  into temporaries `__tup_N`, then per element `load; tuple_get K; load; tuple_get K;
  cmp_eq|str_eq; branch_false` (nested tuples recursively), the result through a `__sc_N`
  temporary like `and` / `or`. `<` etc. on tuples are rejected.
- Unpacking `t1, t2, ... = value`: when `value` is a tuple display of the same length, its
  elements are evaluated left to right into temporaries `__tup_N`, then stored into the
  targets left to right (no tuple is built: `a, b = b, a` is four loads and four stores).
  Any other value: `<value> store __tup_N`, then per target `load __tup_N; tuple_get K;
  <store target K>`; a target may itself be a tuple (nested unpacking), a name, a field or
  an element.
- `t1 = t2 = value`: `<value> store __asg_N`, then `load __asg_N; <store tK>` for each
  target from left to right.
- `for <target> in X` where the target is a tuple pattern, or the loop has an `else`, or X
  is `enumerate(xs[, start])` / `zip(a, b, ...)` (the built-ins; only as the iterable of a
  `for`, as in the Rust-hosted compiler): the iterables and the start are evaluated once
  into `__for_iter_N` / `__for_start_N`; each step tests `idx < len` of every iterable
  (zip stops at the shortest), then pushes the components (`idx [+ start]`, `iter[idx]`)
  and stores them straight into the targets when the target is a tuple of that length,
  otherwise builds the tuple (`tuple_new`) and stores / unpacks it. A plain list whose
  elements are tuples is unpacked per element, so any iterable of tuples (for example a
  future `dict.items()` that yields a `list[tuple[K, V]]`) works with the same code.
- `while C: A else: B` and `for ...: A else: B`: `B` sits between the loop's normal exit
  label and a separate end label that `break` jumps to.
- `x if c else y`: `<c> branch_false L1 <x> store __sc_N jump L2 label L1 <y> store
  __sc_N label L2 load __sc_N` (only one branch is evaluated).
- `a < b < c` (any chain of comparisons, `in` / `not in` / `is` included): `a < b and
  b < c` with each middle operand evaluated once and kept in `__chain_N`; the first false
  comparison jumps to the end; the result goes through `__sc_N`.
- `x is y` / `x is not y`: `cmp_eq` / `cmp_ne` (identity), for objects and `None` only.
- Keyword arguments (functions, methods, constructors of the program): the positional
  arguments are pushed as before; the keyword arguments are then evaluated in source order
  into temporaries `__kw_N`, and pushed in parameter order, a missing parameter as its
  default value. `call F N` keeps carrying the callee's full parameter count.
- Default values may be any expression (not only literals). As in the Rust-hosted
  compiler, a default is evaluated at every call that leaves the argument out (Python
  evaluates it once, at the `def`); it is type-checked in the module's scope and lowered
  at the call site, so a name in it that is also a local of the calling function is a
  compile error.
- `divmod(a, b)` of two ints: `<a> store __dm_N <b> store __dm_M load load ifloordiv load
  load imod tuple_new 2` (a zero divisor traps in `ifloordiv`).
- `obj.f op= v` / `c[i] op= v` whose `obj`, `c` or `i` contains a call: those are evaluated
  once into `__aug_N` temporaries (`<c> store; <i> store; load load list_index|dict_get;
  <v> op; load load list_set|dict_set`). Without a call the old shape (target evaluated
  twice) is kept.
- `global NAME`: no instruction; stores to NAME in that function become `store_global`.
  `del NAME`: no instruction (accepted for a variable only). `pass`: no instruction.

## Added by ONO-0418 (2026-12-02): strings

### New instructions

Only an rt file (`compiler/runtime/<feature>.tg`, see README_WIN.md) produces them;
they come from the calls `__rt_byte`, `__rt_concat` and `__rt_trap`, which the type
checker accepts only inside such a file.

| Instruction | Stack | Meaning |
|---|---|---|
| `str_byte` | `str int -> int` | the code point at a valid code-point index (ONO-0439; was the byte; not checked: the rt code checks it) |
| `str_concat_list` | `list[str] -> str` | one new str made of the elements one after another |
| `str_trap` | `str -> None` | write the str (a complete message, `trap: ...\n`) to stderr and exit with status 70; does not return |
| `eprint_str` | `str -> None` | `eprint(s)`: the bytes and a newline on standard error (any program may use it) |

### Existing instructions with a wider meaning

| Instruction | Now |
|---|---|
| `str_ord` | `ord(s)`: also a string that is exactly one UTF-8 sequence of 2..4 bytes gives its code point. Anything else: `TypeError: ord() expected a character`, status 1 (as the reference compiler) |
| `str_chr` | `chr(n)` for 0..0x10FFFF without the surrogates: the UTF-8 bytes of the code point. Anything else: `ValueError: chr() arg not in range(0x110000)`, status 1 |

### Source features lowered to calls of rt functions

The front end loads `runtime/str.tg` into the program when it uses one of these, and the
calls are ordinary `call F N` (the receiver of a method is the first argument):

- `s.m(args)` -> `call rt_str_m_<m> N` (missing default arguments are pushed by the
  caller, as for any call); `s.format(a, b)` -> the texts of the arguments,
  `list_new N`, `call rt_str_format 2`.
- `int(s)` -> `iconst 10`, `call rt_str_to_int 2`; `int(s, base)` -> `call rt_str_to_int 2`.
- `s % v` -> `call rt_str_percent_str 2` (str value) or `iconst 0|1`,
  `call rt_str_percent_int 3` (int / bool value).
- An f-string is the concatenation (`str_concat`) of its literal pieces and fields.
  A field without format spec is the value's text (`call str 1` for an int, a
  `True`/`False` choice for a bool, `sconst None`, `call C.__str__ 1` /
  `call C.__repr__ 1` for an object). A field with a spec is
  `<value> sconst FILL iconst ALIGN iconst SIGN bconst ALT iconst WIDTH iconst GROUPING sconst KIND call rt_str_fmt_int 8`
  for an int or bool, and `<text> sconst FILL iconst ALIGN iconst WIDTH iconst PREC call rt_str_fmt_str 5`
  otherwise; the spec is parsed at compile time.
- `str(None)` / `repr(None)` -> `pop`, `sconst None`; `print(None)` prints `None`.
  `repr(x)` of an int, bool or str is its `str()` (as the reference compiler).

### Reachability

`compile_program` removes from the MIR every function that the module-level code
does not reach through `call` instructions (directly or through other functions; a
call of class `C` reaches `C.__init__`), and every `class_def` of a class that is
never constructed and has no reachable method; the method list of a kept `class_def`
names only the methods kept. This applies to user functions and rt functions alike.

## Added by ONO-0420: classes (2026-12-02)

### Changed operands
- `get_attr` / `set_attr` name the field qualified by the class that declares
  it: `get_attr Owner.field`. A field inherited from a base class carries the
  base's name, so one field has one name in every subclass.
- `class_def C C.f1,C.f2 m1,m2 [Base]`: the fields are the class's own fields
  (qualified), the methods its instance methods (static methods and class
  methods are plain functions `C.m` and are not listed; a property setter is
  the function `C.x.setter`). A fourth piece names the base class when there is
  one. Bases are emitted before subclasses.

- Explicit interpreter ownership plans can declare `class_field_kind C F K` for
  a field `C.F`. The supported arena kinds are `1` for strings, `2` for lists
  and `4` for class instances. A nullable field uses its present type. The
  declaration has no stack effect. The interpreter uses it to classify
  `get_attr` values and values displaced by `swap_attr`, and to find the
  correct arena during object destruction. Older MIR without this declaration
  keeps its existing field-kind inference.

### New instructions
| Instruction | Stack | Meaning |
|---|---|---|
| `call_virtual C.m N` | `obj a2..aN -> r` | call method `m` with dynamic dispatch on the run-time class of `obj` (the first of the N arguments); `C` is the static class. Emitted only when a subclass of `C` overrides `m`; otherwise `call C.m N` as before |
| `instance_of C` | `obj -> bool` | True when `obj` is an instance of `C` or of a subclass; False for None |

Method calls through `self`, `super().m(...)` (`call Base.m N`, static) and
`Base.m(obj, ...)` follow Python: only `super()` and explicit class calls are
static.

### Shapes the lowerer produces
- Special methods become ordinary calls (`call`/`call_virtual`): `print(o)`,
  `str(o)` -> `__str__`; `repr(o)` -> `__repr__`; `len(o)` -> `__len__`;
  `o[i]` / `o[i] = v` -> `__getitem__` / `__setitem__`; `x in o` ->
  `__contains__`; `a == b`, `<`, ... -> `__eq__`, `__lt__`, ... (`!=` without
  `__ne__` is `__eq__` then `bool_not`; a missing ordering method uses the
  reflected one of the right operand). `==` / `!=` without `__eq__` compare
  identity (`cmp_eq` on the two objects, as for `x == None`).
- When the program prints or converts an object of a class without
  `__str__` / `__repr__`, the lowerer emits a function `C.__str__` /
  `C.__repr__` that returns `sconst <C object>`; printing None prints `None`.
- Truth value of an object (`if o`, `while o`, `not o`, `and`/`or`):
  `__bool__`, else `__len__` != 0, else "is not None".
- `x in xs` on a list of objects of a class with `__eq__` is a loop that calls
  `__eq__` on each element that is not None (identity first, as Python).

### Run-time errors
A field read or write or an instance-method call on None prints
`trap: field or method of None` to stderr and exits with status 70 (Windows
back end; the arguments of the call are evaluated before the trap).

## Added by ONO-0421 (2026-12-02): function values, closures, `match`

Nothing above was changed. A program that uses none of the features below
produces exactly the MIR it produced before.

### New type

`Callable[[A1, .., An], R]` is a function value. The native back ends represent it
as a pointer to a closure object with a kind tag, code address, capture count and
capture values. A closure with managed captures stores a reference mask in the
high 32 bits of its kind tag.
Function types are structural: two functions with the same parameter and
result types have the same type, whatever they capture.

### New instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `fn_make F K [MASK]` | `c0 .. c(K-1) -> fn` | a new function value whose code is `F` and whose captures are the K operands in order. Each set bit of the optional decimal mask transfers one retained reference to the closure. Omitting the mask means zero. `F` receives the function value itself as its first parameter |
| `fn_env K` | `fn -> v` | capture K of a function value |
| `fn_call N` | `fn a1 .. aN -> r` | call the function value with N arguments: the code of `fn` is called with (`fn`, a1, .., aN) |

### Shapes the lowerer produces

- A nested `def g` or a `lambda` becomes a function of its own, named
  `<enclosing>.<g>` or `<enclosing>.<lambda>#<node>` (a name a program cannot
  write), with the hidden first parameter `__env`. Its body starts by copying
  the captures into locals (`load __env`, `fn_env k`, `store <name>` for each).
  These functions are emitted after the module-level code and the other
  functions. Where the `def` / `lambda` is, the captured values are pushed and
  `fn_make` makes the value (`store g` follows for a `def`). The lowerer retains
  managed captures before the instruction. The closure releases masked captures
  when its last owner releases it. Capture indices 32 and above are outside the mask.
- A nested `def` that calls itself by name: `load __env`, the arguments,
  `call <its function> N+1` (a direct call with the same closure).
- A top-level function `f` used as a value: `fn_make __fnval.f 0`. A bound
  method `obj.m` makes a closure with the receiver in capture slot zero.
  A managed receiver uses `<obj> retain fn_make __bound.C.m 1 1`. The adapters are emitted after
  the module-level code, once per function or method that is used so:
  `func_begin __fnval.f __env __a0 .. __a(n-1)`, `load __a0` .. `call f n`,
  `return`; for `__bound.C.m` `load __env`, `fn_env 0` comes first (the
  receiver).
- A function value can come from a variable, field, element or call result.
  The lowerer holds the managed callee in a counted slot while it evaluates
  arguments and calls `fn_call N`. Calls of a top-level function by name stay
  `call f N`.
- `match S:` stores the subject once in a temporary `__match_N`; each case is
  tested in order: the pattern code jumps to the next case (`case_N`) when it
  fails, binds the names (`store`), tests the guard (`branch_false case_N`),
  runs the body and jumps to `endmatch_N`. A literal pattern is
  `load __match_N <literal> cmp_eq|str_eq branch_false case_N`; a class pattern
  `C(f=p)` is `load __match_N none cmp_ne branch_false case_N` followed by the
  sub-pattern on `load __match_N get_attr f`. Every label is reached with an
  empty operand stack.

### How code written in Tigr calls a function value

A run-time routine written in Tigr (a `compiler/runtime/*.tg` function, e.g. a
`sorted(xs, key=f)` helper) takes the function as an ordinary parameter,
annotated `Callable[[T], K]` or left to inference, and calls it as `f(x)`:
the type checker gives the parameter its function type and the lowerer
emits `load f`, `<x>`, `fn_call 1`. Nothing else is needed: any function
value (top-level function, lambda, closure, bound method) can be passed.

## Added by ONO-0427 (2026-12-02): the branches together

No new instruction. What the merged lowerer emits where two of the sections
above meet:

- `get_attr Owner.field` / `set_attr Owner.field` (ONO-0420) in every place a
  field is read or written: augmented assignment (ONO-0417), the sub-patterns
  of a class pattern and a call through a field that holds a function
  (ONO-0421). A bare `get_attr field` is no longer emitted.
- A class pattern `case Sub(...)` on a subject whose static class is a base of
  `Sub`: `load subject; none; cmp_ne; branch_false next; load subject;
  instance_of Sub; branch_false next`, then the field tests.
- The adapter `__bound.C.m` of a bound method (C = the static class of the
  receiver expression): `load __env; fn_env 0; load __a0 ..;` then the call
  `obj.m(...)` would be: `call D.m N` (D = the class that defines `m`) or
  `call_virtual C.m N` when a subclass overrides `m`.
- Keyword arguments in a call through a function value: evaluated in source
  order into temporaries (`__kw_N`), pushed in parameter order, then `fn_call
  N`; the parameter names are those of the callee the type checker found (see
  `native/README_WIN.md`, ONO-0427).
- `fn_call` on None (a field of function type that was never assigned) stops
  the program like a field of None: `trap: field or method of None`, status 70.

Reachability (`prune_unreachable`): a function is kept when a kept function
names it by `call`, `fn_make`, `callback_addr`, or by `call_virtual C.m` (every
function whose name after the class is `m`); a class is kept with its bases
when a kept function names it by `call` (constructor; the nearest inherited
`__init__` is kept too), `instance_of`, `get_attr` or `set_attr`; `callback_c
F` is dropped with `F`.

Interpreter instruction numbers after the merge: `tuple_new` 83, `tuple_get`
84, `str_byte` 85, `str_concat_list` 86, `str_trap` 87, `eprint_str` 88,
`call_method` 89, `call_virtual` 90, `instance_of` 91, `fn_make` 92, `fn_env`
93, `fn_call` 94.

## ONO-0419: exceptions

`raise`, `try` / `except` / `else` / `finally` and `assert`. A program that uses
none of them produces exactly the instructions it produced before.

### The scheme

An exception is an object of an exception class, a class that derives from
`BaseException`. ONO-0429: the 23 built-in exception classes are ordinary
classes (ONO-0420) written in Tigr, `runtime/exc.tg`; the front end makes that file
part of a program that uses exceptions (a `try`, a `raise`, or a class derived
from a built-in exception class), with `require_rt("exc")`, and puts its
classes before the classes of the program. `BaseException` has the field
`__exc_msg` (a `str`), `__init__(self, message: str = "")` and `__str__`; the
other 22 classes have an empty body. So an exception is constructed with
`call C N`, `super().__init__(m)` is `call Base.__init__ 2`, `str(e)` is a
call of `__str__` (`call BaseException.__str__ 1`, or `call_virtual` when a
class of the program defines its own), and the reachability pass drops the
exception classes that the program neither names, constructs nor derives from.

One global slot, the *pending exception*, is `None` (0) except while an
exception travels from its `raise` to a handler. There is no unwinding table
and no second return value:

- inside a function, a raise is a jump to a *pad* (`exc_label`) with the
  exception in the slot;
- a function that does not handle the exception returns normally (the value
  `None`) with the slot still set, and the code after the `call` looks at
  the slot (`exc_check`).

Which instructions can find the slot set is computed for the whole program
(`MirLowerer.exc_finish`), to a fixed point over the call graph (function 0 is
the module level). ONO-0429, the callees of a call instruction: `call F N` runs
F, or for a class the nearest `__init__` (its own or inherited);
`call_virtual C.m N` may run the `m` of C and of every subclass of C;
`fn_call N` may run any function that a `fn_make` names (the graph is an
over-approximation for the last two):

- `under[f]`: f may run while a `try` is open somewhere up the call chain: f is
  called inside a `try` region, or from a function that is `under`.
- `can[f]`: f may return with the slot set: outside its own `try` regions it
  raises while `under`, or it calls a function that `can`.

From these:

- A `call` / `call_virtual` / `fn_call` is followed by `exc_check` only when
  one of its callees `can`. Every other call costs nothing extra; a program
  whose raises are all uncaught has no check at all.
- A raise outside every `try` region of a function that is not `under` cannot
  be caught by anybody: it ends the program on the spot
  (`call __exc_report 1`).
- A raise outside every region of a function that is `under` goes to the
  function's *unwind pad*, emitted before `func_end`:
  `exc_label exc_unwind_F`, `none`, `return`.
- At the module level an unhandled exception goes to the pad `exc_top`, at the
  very end of the list, which reports it.

The cost on the path without exceptions is: one load, test and branch after a
call of a function that `can`; and the operand test described under "Run-time
errors" for `//`, `%` and shifts in code where their error can be caught.

Where ownership work (ONO-0415) hooks in: a pad is the one place per region
where control arrives when the region is left by an exception. Values owned
by a function are dropped at its unwind pad before `none` / `return` (a
function that owns something and calls a function that `can` gets a pad for
that reason alone); values owned by the body of a `try` are dropped at the
start of its pad, `exc_label H` or `exc_label F` below, before `exc_take`. The
operand stack needs no drops at a pad only as long as it holds no owned
temporaries; when it can, `exc_check` and `exc_throw` are the instructions
that know what is on it. The copies of a `finally` body made for `return` /
`break` / `continue` are ordinary code on the normal path.

### Instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `exc_throw L` | `exc ->` | the operand becomes the pending exception; control continues at pad `L` of the same function |
| `exc_check L` | `->` | when an exception is pending, control continues at pad `L` of the same function; else nothing. Emitted directly after a `call` |
| `exc_label L` | `->` | the pad `L`. Reached only from `exc_throw L` and `exc_check L`, with any number of values on the operand stack: they are discarded, the stack is empty afterwards. Never reached by falling into it: the instruction before it is a `jump` or a `return` |
| `exc_take owned` | `-> exc` | takes the pending exception and tags the result as an object arena value for the explicit interpreter ownership plan |
| `exc_take` | `-> exc` | pushes the pending exception and empties the slot |
| `exc_match C1,C2,...` | `exc -> bool` | whether the class of the exception is one of the listed classes (exactly: the front end lists every class of the program that derives from a class named in the `except` clause). The reachability pass keeps the listed classes |

(`eprint_str` is the instruction of ONO-0418; the `exc_new` of the ONO-0419
branch is gone, ONO-0429.)

Label names: `exc_pad_N` (handlers of a `try`), `exc_fin_N` (its `finally` when
an exception passes), `exc_done_N`, `exc_end_N`, `exc_next_N`, `exc_ok_N`,
`exc_unwind_F` (F = number of the function), `exc_top`, `exc_finished`. Temporaries
(ordinary variables, made by `store`): `__exc_cur_N` (the exception being
handled), `__exc_sv_N` (the exception waiting while a `finally` body runs),
`__exc_ret_N` (a return value waiting while `finally` bodies run),
`__exc_a`, `__exc_b`. The variable of `except C as e` is
`e#N`: each clause has its own.

### Lowering

```
try: B                          B                       (calls in B: exc_check H)
except C1 as e: H1              E                       (else body; exceptions in it go to F)
except (C2, C3): H2             jump exc_done_N
else: E                         exc_label H   exc_take   store __exc_cur_N
finally: F                      load __exc_cur_N   exc_match C1,<subclasses>   branch_false exc_next_A
                                load __exc_cur_N   store e#K   H1   jump exc_done_N
                                label exc_next_A
                                load __exc_cur_N   exc_match C2,C3,<subclasses>   branch_false exc_next_B
                                H2   jump exc_done_N
                                label exc_next_B
                                load __exc_cur_N   exc_throw F        (no clause matched)
                                label exc_done_N
                                F   jump exc_end_N
                                exc_label F   exc_take   store __exc_sv_N
                                F   load __exc_sv_N   exc_throw <outer pad>
                                label exc_end_N
```

Exceptions raised in B go to H; those raised in a handler or in the else body
go to F (to the enclosing pad when there is no `finally`). A bare `except:`
and `except BaseException:` have no `exc_match`. Without `except` clauses, B
is followed by `label exc_done_N` directly and its exceptions go to F.

- `raise X`: `<X> exc_throw L` with L the innermost pad, the unwind pad or
  `exc_top`; or `<X> call __exc_report 1 pop` where nobody can catch. `raise C`
  is `raise C()`. A bare `raise`: `load __exc_cur_N` of the enclosing clause.
- `C()` / `C(m)` of an exception class: `<m, or the default value sconst >
  call C 1`, as for every class (ONO-0420); `raise C` pushes the default
  values of the `__init__` that C has or inherits. `super().__init__(args)`:
  `load self  <args>  call Base.__init__ K`.
- `str(e)` / `print(e)`: the `__str__` of the object, as for every class.
- `return V` inside a `try` that has a `finally`: `<V> store __exc_ret_N`, the
  `finally` bodies of all enclosing `try` statements (innermost first, each
  with the pads of the code after its `try`), `load __exc_ret_N  return`.
  `break` / `continue`: the `finally` bodies of the `try` statements inside
  the loop, then the `jump`.
- `assert C, M`: `<branch to assert_N when C holds>  sconst trap: assertion
  failed:   <M>  str_concat  eprint_str  pop  iconst 70  call sys.exit 1  pop
  label assert_N` (without M: one `sconst trap: assertion failed`). An
  assertion is a trap, not an exception, as in the Rust-hosted compiler.
- `__exc_report exc` is an ordinary function appended to the list when it is
  called: it compares the class of `exc` with every exception class
  (`exc_match`), builds `<Class>: <message>` (`<Class>` alone for an empty
  message; the message is the `__str__` of the object) and ends with
  `eprint_str  pop  iconst 1  call sys.exit 1  pop`.
  (`call sys.exit 1` needs no `import sys` in the program.)

### Run-time errors

Three run-time errors are exceptions, as in the Rust-hosted compiler; all the
others stay traps (status 70) and cannot be caught.

| Error | Exception | Message |
|---|---|---|
| `ifloordiv` with divisor 0 | `ZeroDivisionError` | `integer division or modulo by zero` |
| `imod` with divisor 0 | `ZeroDivisionError` | `integer modulo by zero` |
| `ishl` `ishr` `u32_wshl` `u32_wshr` `u64_wshl` `u64_wshr` with a negative count | `ValueError` | `negative shift count` |

No instruction changed for this. Where such an error can be caught (inside a
`try` region, or in a function that is `under`), the front end tests the
operand first and raises:

```
store __exc_b   store __exc_a
load __exc_b   iconst 0   cmp_ne   branch_true exc_ok_N          (cmp_ge for the shifts)
sconst integer division or modulo by zero   call ZeroDivisionError 1   exc_throw L
label exc_ok_N
load __exc_a   load __exc_b   ifloordiv
```

Everywhere else the instruction stands alone, and a back end that reaches the
error ends the process with status 1 after writing `ZeroDivisionError: ...` or
`ValueError: negative shift count` to standard error: what an exception that
nobody catches does. The same holds for `str_ord` of a str that is not one
character (`TypeError: ord() expected a character`) and `str_chr` of a number
outside 0..0x10FFFF (`ValueError: chr() arg not in range(0x110000)`): status
1, never catchable, as in the Rust-hosted compiler.

This replaces, for these errors, what the sections "Run-time errors" above say
(`trap: ...`, status 70).

### Other consumers

The interpreter (`interp/mir_interp.tg`, `tigrc run`) implements the
instructions (`exc_throw` 95, `exc_check` 96, `exc_take` 97, `exc_match` 98;
`exc_label` is a label) with the same scheme: one pending slot (`Machine.exc`);
`exc_throw` and `exc_check` discard the operands of the current function and
jump; `exc_label` is a label. The catchable run-time errors need nothing
there, because the operand test is part of the MIR.

`ir_bridge.rs` and the WebAssembly back end do not know the `exc_*`
instructions and `eprint_str`: a program that uses exceptions does not compile
there. A program without them is unchanged, except that those back ends still
end with status 70 where this section says 1.

## Added by ONO-0423 (2026-12-02): collections

(Merged by ONO-0429: the branch's `trap` instruction is main's `str_trap`, the run-time
file is loaded with `require_rt("collections")` like `runtime/str.tg`, and `d.items()` and
`key=` exist.)

### New instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `dict_get_int` | `dict int -> v` | `d[k]` for an `int` or `bool` key; a missing key is a run-time error |
| `dict_set_int` | `v dict int ->` | `d[k] = v` for an `int` or `bool` key |
| `dict_contains_int` | `int dict -> bool` | `k in d` for an `int` or `bool` key |
| `dict_del` | `dict str ->` | `del d[k]`; the following entries move up one place, so the insertion order is kept; a missing key is a run-time error |
| `dict_del_int` | `dict int ->` | the same for an `int` or `bool` key |
| `dict_key_at` | `dict int -> k` | the key of entry i (0 <= i < `dict_len`, not checked); used by `for k in d` and `d.items()` |
| `dict_value_at` | `dict int -> v` | the value of entry i |
| `dict_clear` | `dict -> None` | sets the length to 0 |

`int`/`bool` keys compare as words, `str` keys by content. A dict type
`dict[K, V]` with K one of `str`, `int`, `bool`; the `_int` instructions are
used whenever K is not `str`. None of these instructions names a function or a
class, so `mir_reach` needs no entry for them.

### Calls of run-time routines: `call rt_coll_NAME N`

Everything else (list `insert remove index count extend pop(i) copy sort
reverse`, `+`, `*`, `==`, slices with a step, slice assignment, `del` of a
slice, `min max sum any all sorted reversed abs`, `list(...)`, dict methods,
`print` of lists, `key=` / `reverse=`, ...) is an ordinary `call F N` of a
function written in Tigr in `runtime/collections.tg`, whose names all start with
`rt_coll_`. The type checker asks for the file with
`require_rt("collections")` wherever it accepts a construct whose lowering
calls a routine (the same mechanism as `runtime/str.tg`, ONO-0418: `compile_program`
loads the file as module `__rt_collections` and checks the program again), and
the reachability pass keeps the routines the program reaches. Besides the
primitives of `runtime/str.tg` the file may call `__rt_dict_key(d, i)` /
`__rt_dict_value(d, i)` (-> `dict_key_at` / `dict_value_at`) and the
reinterpretations `__rt_as_str`, `__rt_as_list`, `__rt_as_dict`,
`__rt_as_sdict`, `__rt_word` (no instruction); a run-time failure is
`__rt_trap(message)` (-> `str_trap`: the message on stderr, status 70).

**One routine for every element type.** The MIR is typed and has no generics,
but every value is one 64-bit word. The routines take elements as `int` and
lists as `list[int]`; moving elements needs no type. Where the meaning depends
on the type (equality, order, truth value, text), the lowerer pushes a kind
code, an `iconst` computed from the static type: `0` int (also `u32`/`u64`),
`1` str, `2 + 8*E` list of kind E, `3` bool, `4` None or object (identity;
the hook for `__eq__` of ONO-0420 is `rt_coll_eq`), `5 + 8*S + 16*V` dict
(S = 1 for str keys, V the value kind).

### Changed meaning

- `list_contains` (word comparison) is now also used for lists of objects and
  of `None` (identity); a list of lists or of dicts calls
  `rt_coll_list_contains`.

### Source features lowered to existing instructions

- `for x in range(a, b, step)` does not build a list: counter variables
  `__for_idx_N`, `__range_stop_N`, `__range_step_N`; a literal step chooses
  `cmp_lt` / `cmp_gt`, a variable step calls `rt_coll_range_check` (step 0 is
  a run-time error) and `rt_coll_range_more`.
- `for k in d` walks `dict_len` / `dict_key_at`.
- A comprehension builds its result in a variable `__comp_N` with
  `list_new 0` / `new_dict 0` and `list_append` / `dict_set`; its loop
  variables are ordinary variables of the enclosing scope (as in `tigr run`).
  ONO-0429: `for k, v in pairs` stores each element in `__comp_item_N` and
  unpacks it with `tuple_get`.
- A dict display whose keys are not all distinct literals is built with
  `new_dict 0` and one `dict_set` per pair, so a repeated key keeps the last
  value.
- Truth values of `int`, `str`, list, dict and `None` in conditions, `not`,
  `and`/`or` operands and `bool(x)` compare the value (or its length) with 0
  (`MirLowerer.coll_truth`, called by `lower_truth` of ONO-0420 for every type
  that is not a class).
- ONO-0429: `d.items()` builds a list of `tuple_new 2` (key, value) tuples with
  `dict_key_at` / `dict_value_at`, in insertion order.
- ONO-0429: `sorted(xs, key=f, reverse=b)`, `xs.sort(key=f, reverse=b)`,
  `min(xs, key=f)`, `max(xs, key=f)`: `xs` goes to `__keyed_xs_N`; with `key=`
  the keys are `call rt_coll_keys 2` (list, function value: one `fn_call` per
  element, inside the routine), without it the list itself; then
  `call rt_coll_sorted_by 4` / `rt_coll_sort_by 4` / `rt_coll_minmax_by 4`
  (list, keys, kind of the keys, reverse / want-max). An exception raised by
  the key function crosses the routine like any call (`exc_check`).

## Added by ONO-0424 (2026-12-02)

(Merged by ONO-0429.) `int` arithmetic now traps natively exactly as in `tigr run` (the
changed rows of `iadd` `isub` `imul` `ifloordiv` `imod` `ineg` above). A program that
uses none of the features below produces the MIR it produced before.

### New types

`u8` `u16` `i8` `i16` `i32` `i64` `usize` `isize` (`usize` / `isize` are 64-bit)
join `u32` and `u64`. Every value is one 64-bit word held canonical:
sign-extended for a signed type, zero-extended for an unsigned one. `bytes`
(only from a `b"..."` literal or an expression of `bytes`; `bytes` is not an
annotation, as in `tigr run`) has the run-time shape of `str`. `bytearray` is
another name of `list[u8]`. Below, `T` is a fixed-width type name, written after
the instruction.

The interpreter stores `bytearray(n)` and typed byte-list displays in packed
storage. `list_new_byte N` consumes N values and pushes a mutable list. Its
element loads still produce canonical 64-bit values. The native backends use
the existing word-sized list slots.

### New instructions

| Instruction | Stack | Meaning |
|---|---|---|
| `fx_add T` `fx_sub T` `fx_mul T` | `T T -> T` | checked: a result outside `T` is a run-time error (`trap: integer overflow in '+'` / `'-'` / `'*'`) |
| `fx_floordiv T` `fx_mod T` | `T T -> T` | `//` `%` rounded as for `int`; a zero divisor and `MIN // -1` are run-time errors; `MIN % -1` is 0 |
| `fx_shl T` `fx_shr T` | `T count:int -> T` | `<<` (a result outside `T` is an error) / `>>` (arithmetic for a signed `T`); a count below 0 or at least the width is an error (`trap: shift amount out of range`) |
| `fx_neg T` | `T -> T` | `-x` of a signed `T`; `-MIN` is an error |
| `fx_wadd T` `fx_wsub T` `fx_wmul T` | `T T -> T` | `wrapping_add` / `_sub` / `_mul`: the result cut to the width of `T` |
| `fx_wneg T` | `T -> T` | `wrapping_neg()` |
| `fx_wshl T` `fx_wshr T` | `T count:int -> T` | `wrapping_shl` / `wrapping_shr` for every `T` other than `u32` / `u64` (those keep `u32_wshl` .. of ONO-0409): count taken modulo the width |
| `fx_sadd T` `fx_ssub T` `fx_smul T` | `T T -> T` | `saturating_*`: the result clamped to the range of `T` |
| `fx_from T S` | `S -> T` | `T(x)` of a value of `int` (also `bool`) or of fixed-width type `S`: the value when it fits `T`, else `trap: integer out of range in T()`. Not emitted when every `S` fits `T`, nor for the `u32` / `u64` cases of ONO-0409 |
| `fx_wrap T` | `any fixed-width -> T` | `x.wrapping_into(T)`, `cast_signed()`, `cast_unsigned()`: the low bits of `x` re-read as `T` |
| `cmp_ult` `cmp_ule` `cmp_ugt` `cmp_uge` | `u64 u64 -> bool` | unsigned order; emitted for `u64` and `usize` (the other types use `cmp_lt` ..) |
| `bytes_const HEX` | `-> bytes` | a `b"..."` literal; `HEX` is its bytes in two lowercase hex digits each, absent for `b""`. `\xHH` above 7F is stored as its 2 UTF-8 bytes, as `tigr run` does; a non-ASCII character in the literal is a compile error |
| `buf_new` | `n:int -> list[u8]` | `bytearray(n)`: `n` zero elements; a negative `n` is an error |
| `buf_read ACC` | `list off:int -> int` | `read_ACC(off)`, `ACC` one of `u16_le` .. `i64_be`: the bytes are the low 8 bits of the elements `off ..`; signed accessors sign-extend; `u64_*` returns the 64 bits as an `int` (as `tigr run` does) |
| `buf_write ACC` | `list off:int v:int -> None` | `write_ACC(off, v)`: `v` must fit the signed or unsigned range of the width (a `u` accessor also takes a negative value that fits the signed range) |
| `buf_fill` | `list v -> None` | `fill(v)` |
| `buf_fill_range` | `list v start:int count:int -> None` | `fill(v, start, count)` |
| `buf_copy` | `dst src -> None` | `dst.copy_from(src)` |
| `buf_copy_range` | `dst src s_off d_off count -> None` | `dst.copy_from(src, s_off, d_off, count)`; the ranges may overlap |
| `buf_resize` | `list n:int -> None` | `resize(n)`: new elements are 0 |

None of these instructions names a function or a class (`mir_reach` needs no entry).

Lowered to existing instructions: `+` `==` `<` .. on `bytes` are `str_concat`
and the `str_*` comparisons, `b[i]` is `str_index str_ord`, `b[i:j]` is
`str_slice`; `&` `|` `^` on a fixed-width type are `iand` `ior` `ixor`, `~` is
`inot` (followed by `iconst 255 iand` / `iconst 65535 iand` for `u8` / `u16`);
`int(x)` of a type that fits `int` and `W(x)` of a type that fits `W` produce
nothing, `int(x)` of `usize` is `u64_to_int`. An integer literal in a slot of a
fixed-width type (annotated variable, assignment to a typed variable, list
literal / element store / `append` / `fill` of a fixed-width list, `W(literal)`)
is range-checked by the type checker and emitted as `iconst` of its bit
pattern (`iconst -9223372036854775807 iconst 1 isub` for the minimum).

### Rejected by the type checker (as in `tigr run`)

`**` on fixed-width values, `checked_*` / `overflowing_*` / `saturating_neg`,
mixing two different types (or a type and `int`) in arithmetic or a
comparison, `-x` of an unsigned type, `print` / `str()` / `in` of fixed-width
values, `wrapping_into(int)`, `for` / `in` / methods on `bytes`, the
annotation `bytes`, an integer literal as the argument of a parameter of a
fixed-width type (write `u8(200)`).

### Run-time errors (Windows back end)

All the errors above print `trap: ...` and end with status 70. The `int` and
fixed-width messages are those of `tigr run`; the byte-buffer messages are
fixed texts (`trap: list.read: the bytes at this offset are out of range for
the list`) where `tigr run` includes the offset and lengths. ONO-0429: a zero
divisor of `ifloordiv` / `imod` is the `ZeroDivisionError` of ONO-0419 (status 1
when nobody catches it); a zero divisor of `fx_floordiv` / `fx_mod` stays a trap
(`trap: division by zero`, status 70), as every other error of this section: `except`
does not catch them.

## Added by ONO-0416: floating point

(Merged by ONO-0429; what changed in the merge is marked.)

The type `float` is an IEEE-754 binary64. A float value is its 64 bits in an
ordinary 8-byte value slot (a variable, a field, a list element, a dict
value, an argument, a result): `load` `store` `get_attr` `set_attr`
`list_index` `list_set` `list_append` `dict_get` `dict_set` `return` carry it
like an `int`. In the typed form of the MIR the type is written `float`.

### Instructions

| instruction | stack | meaning |
|---|---|---|
| `fconst BITS` | `-> float` | the float whose bits are the decimal integer BITS, 0 .. 9223372036854775807 (a literal has no sign: `-1.5` is `fconst 4609434218613702656`, `fneg`) |
| `fadd` `fsub` `fmul` | `float float -> float` | IEEE result, rounded to nearest (ties to even); an overflow gives an infinity, an invalid operation a NaN |
| `fdiv` | `float float -> float` | the same for the quotient; a divisor that is `0.0` or `-0.0` is a run-time error (`trap: float division by zero`), whatever the dividend |
| `fneg` | `float -> float` | flips the sign bit (also of a zero, an infinity, a NaN) |
| `fabs` | `float -> float` | clears the sign bit |
| `fcmp_eq` `fcmp_ne` `fcmp_lt` `fcmp_le` `fcmp_gt` `fcmp_ge` | `float float -> bool` | IEEE comparison: `0.0 == -0.0`; with a NaN operand everything is false except `fcmp_ne` |
| `itof` | `int -> float` | the nearest float to an `int` (or a `bool`: 0.0 / 1.0), ties to even |
| `fcall NAME` | `float -> float` | NAME of the C run-time library, `double NAME(double)`: `sin` `cos` `exp` `log` (the Windows back end imports it from `ucrtbase.dll`, and only when the program has the instruction) |

ONO-0429: the branch's instruction `trap` is gone; the support code stops with
`__rt_trap(text)`, the `str_trap` of ONO-0418.

There are no instructions for `//`, `%`, `**`, rounding, conversion to `int`
or to and from text: those are calls of functions written in Tigr.

### Run-time support written in Tigr (`compiler/runtime/*.tg`)

ONO-0429: the support files are rt files of ONO-0418, asked for by the type
checker with `require_rt` (`TypeChecker.float_use`) where a float type or
operation is found, not by a scan of the source: `float` (it imports
`float_big`, `float_parse`, `float_text`) for any float, for `int / int` and
`int ** int`; `float_pow` (with `float_pow_log`, `float_pow_exp`) for `**` on
floats and for the module `math`; `float_round` for `round` (it imports
`float_pow` and `float_divmod`); `float_divmod` for `//` and `%` on floats.
`ModuleLoader.load_rt` loads `rt/<feature>.tg` from the folders it searches for
every rt file; new there: an rt file may import other files of its folder
(they count as rt files: `ModuleLoader.rt_mods`), `from float import ...` in
one rt file names the feature `float` however it was loaded, and the
module-level statements of rt files (the tables of `float_big`, `float_text`,
`float_pow`) are placed before the program's own statements, with the classes
of rt files. The functions are named `rt_float_<name>`; the reachability pass
(`prune_unreachable`) drops the ones the program does not call (the branch's
own `rt_prune`, `rt_load`, `rt_needs` are gone). A program without floats is
compiled exactly as before, and `abs` / `min` / `max` of ints stay with
ONO-0423.

The support files use two functions that only the self-hosted compiler knows,
and that produce no call:

| source | MIR | meaning |
|---|---|---|
| `__float_bits(x)` | nothing | the bits of a float as an `int` |
| `__float_from_bits(n)` | nothing | the float with these bits |

Calls the lowerer writes. The results are those of the Rust-hosted compiler,
bit for bit; where it refuses the call (`float(s)`, `math.floor` of a
variable), those of Python 3:

| source | MIR |
|---|---|
| `print(x)` / `str(x)` | `call rt_float_str 1` (then `print_str`): the shortest text that reads back as the same float, in Python's layout |
| `float(s)` | `call rt_float_from_str 1`: correctly rounded; `inf` `nan` `infinity`, `_` between digits, surrounding blanks |
| `float(i)` `float(b)`, an `int` where a float is expected | `itof` (an int literal where a float is expected is folded into `fconst`) |
| `int(x)` `math.trunc(x)` | `call rt_float_to_int 1` |
| `math.floor(x)` `math.ceil(x)` | `call rt_float_floor 1` / `call rt_float_ceil 1` |
| `round(x)` / `round(x, n)` | `call rt_float_round 1` (an `int`, ties to even) / `call rt_float_round_n 2` (a float: `x * 10.0 ** n` rounded to a whole number, ties to even, divided by `10.0 ** n`) |
| `a / b` of two ints | `call rt_float_idiv 2`: the correctly rounded quotient, also above 2^53 |
| `x // y` `x % y` | `call rt_float_floordiv 2` / `call rt_float_mod 2` (the sign of the divisor, exact remainder) |
| `x ** y` `math.pow(x, y)` | `call rt_float_pow 2`; `i ** j` of two ints `call rt_float_ipow 2` (an `int`); `math.sqrt(x)` is `call rt_float_sqrt 1` = `x ** 0.5`, as in the Rust-hosted compiler |
| `abs(x)` | `fabs` (ONO-0429: of an int it is the code of ONO-0423) |
| `min(a, b, ...)` `max(...)` of floats | `call rt_float_min 2` / `rt_float_max` per further argument (ONO-0429: of ints the code of ONO-0423) |
| a float in an f-string without a format spec, `str()` in `lower_text` (ONO-0429) | `call rt_float_str 1` |
| `==` / `!=` of tuples with a float element (ONO-0429) | `fcmp_eq` for that element |
| `i < x`, `x == i` ... (an int against a float) | `<i> <x> iconst OP`, `call rt_float_cmp_if 3` (`<x> <i> iconst OP`, `call rt_float_cmp_fi 3`), a `bool`; OP: 0 `==`, 1 `!=`, 2 `<`, 3 `<=`, 4 `>`, 5 `>=`. Exact: the int is not converted |
| `x in xs` (a `list[float]`) | `call rt_float_list_contains 2` |
| `bool(x)` | `fconst 0`, `fcmp_ne` |
| `math.pi` `math.e` `math.tau` `math.inf` `math.nan` | `fconst` |

### Run-time errors

`trap: float division by zero` (`/`), `trap: division by zero` (`int / int`),
`trap: float floor division by zero` (`//`), `trap: float modulo` (`%`),
`trap: 0.0 cannot be raised to a negative power`, `trap: complex result in '**'`,
`trap: float overflow in '**'`, `trap: negative exponent in int '**'`,
`trap: integer overflow in '**'`, `trap: cannot convert float NaN to integer`,
`trap: float out of range in int()`, `trap: could not convert string to float`:
one line on standard error, status 70. ONO-0429: they stay traps, `except` does
not catch them (a zero divisor of `//` / `%` on ints is the `ZeroDivisionError`
of ONO-0419).

### The interpreter (`tigrc run`)
`interp/mir_interp.tg` (opcodes 139..151 after ONO-0429) executes every instruction of this section.
`fcall` (opcodes 232..234) needs a build with the feature `interp-libm`, which every Windows image of
the compiler has; without it a program with `fcall` is refused with
`tigrc run: unsupported instruction fcall <name>`. The compiler's own
sources use no floating point, so `fadd` `fsub` `fmul` `fdiv` `itof` and the
comparisons are computed there on the bits in integer arithmetic; the results
are the bits the SSE2 instructions give, NaNs included.

## Added by ONO-0429 (2026-12-02): the feature branches together

`sh/integration2` is main (3a7b30c) with, merged in this order, `sh/exceptions`
(ONO-0419), `sh/collections` (ONO-0423), `sh/sized` (ONO-0424) and `sh/floats`
(ONO-0416). `sh/modules` (ONO-0426) is not merged; `native/README_WIN.md`, section
ONO-0429, says why. Each branch had numbered its node kinds, type kinds and
interpreter opcodes from the same free numbers; main's numbers were kept and the
incoming branch was renumbered. The tables below are the numbering now.

### Node kinds (`N_*` of `pipeline.tg`)

1 `N_INT`, 2 `N_STR`, 3 `N_BOOL`, 4 `N_NONE`, 5 `N_NAME`, 6 `N_ERROR`,
7 `N_BINOP`, 8 `N_BOOLOP`, 9 `N_COMPARE`, 10 `N_UNARYOP`, 11 `N_CALL`, 12 `N_ATTR`,
13 `N_SUBSCRIPT`, 14 `N_SLICE`, 15 `N_LIST`, 16 `N_DICT`, 17 `N_PARAM`, 18 `N_TYPE`,
20 `N_MODULE`, 21 `N_IMPORT`, 22 `N_FROM_IMPORT`, 23 `N_CLASSDEF`, 24 `N_FUNCDEF`, 25 `N_WHILE`,
26 `N_FOR`, 27 `N_IF`, 28 `N_ELIF`, 29 `N_ELSE`, 30 `N_RETURN`, 31 `N_AUGASSIGN`,
32 `N_ASSIGN`, 33 `N_ANNASSIGN`, 34 `N_EXPR`, 35 `N_BREAK`, 36 `N_CONTINUE`, 37 `N_PASS`,
38 `N_TUPLE`, 39 `N_IFEXP`, 40 `N_KWARG`, 41 `N_GLOBAL`, 42 `N_DEL`, 43 `N_CHAIN`,
44 `N_FORMAT`, 45 `N_TRY`, 46 `N_EXCEPT`, 47 `N_FINALLY`, 48 `N_RAISE`, 49 `N_ASSERT`,
50 `N_WITH`, 51 `N_LISTCOMP`, 52 `N_DICTCOMP`, 53 `N_COMPFOR`, 54 `N_COMPIF`, 55 `N_BYTES`,
56 `N_FLOAT`, 60 `N_DECORATOR`, 61 `N_DECOLIST`, 4211 `N_LAMBDA`, 4212 `N_MATCH`, 4213 `N_CASE`,
4214 `N_PAT_OR`, 4215 `N_PAT_CLASS`, 4216 `N_PAT_KW`, 4217 `N_PAT_BAD`, 4218 `N_NONLOCAL`.

### Type ids (`T_*`) and type kinds (`TK_*`)

0 `T_UNKNOWN`, 1 `T_INT`, 2 `T_BOOL`, 3 `T_STR`, 4 `T_NONE`, 5 `T_U32`, 6 `T_U64`, 7 `T_U8`,
8 `T_U16`, 9 `T_I8`, 10 `T_I16`, 11 `T_I32`, 12 `T_I64`, 13 `T_USIZE`, 14 `T_ISIZE`, 15 `T_BYTES`,
16 `T_FIRST_COMPOUND`.

0 `TK_PRIM`, 1 `TK_LIST`, 2 `TK_DICT`, 3 `TK_CLASS`, 4 `TK_MODULE`, 5 `TK_TUPLE`, 6 `TK_FLOAT`, 4211 `TK_FUNC`,
4212 `TK_PCONS`, 4213 `TK_PNIL`.

### Interpreter ownership operands

Explicit interpreter ownership plans can emit `sys_argv owned`. It produces a
fresh kind-2 list with one owned kind-1 string slot per argument. The interpreter
counts all of those slots as guest allocations. Existing release and destroy
instructions retire the list and its strings when their owners are done.

Within the explicit ownership plan, `retain 1` retains a string arena value
even when a preceding load did not carry a kind. Runtime calls that retain a
statically typed string use it to pass ownership into fields and containers.
The untyped `retain` and `exc_take` instructions keep their legacy decoding.

`release temporary_string` retires a private string arena slot after scalar
concatenation copies the input or unwinds before using it. It operates in
ordinary interpreter runs and in diagnostics.

`retain caught_exception` and `release caught_exception` consume an owner
word above an exception object. Retain keeps the object on the stack and
release consumes it. A proven private built-in exception can be reclaimed
in ordinary runs. Its owner word records whether to reclaim the message
with the exception or leave the message with its existing owners. A nested
catch takes a separate share while the earlier handler can still resume.

For a checked `list[str]` subscript, `list_index 1` gives the decoder the
string result kind. It still reads a borrowed element. A separate `retain`
gives a binding its own reference when the ownership plan calls for it.

During a checked collection copy or extension, `list_index retain_element` reads
one element and retains it using the source list's element arena kind. The
generated copy loop discards the resulting operand after acquiring that share.
A slice records the source element kind and produces a new list owner.
`mark_refs K` records the declared element arena (1 for strings, 2 for lists,
4 for objects) so an initially empty list can release elements added later.
Bare `mark_refs` uses the kind inferred at construction.

The ordinary interpreter emits `sys_argv index` for `sys.argv[i]` and `sys_argv length` for `len(sys.argv)`. These instructions read the session arguments without making a list. The index instruction consumes the index and keeps list indexing semantics, including bounds and negative indexes.

`sys_argv snapshot` produces a new mutable list. Its immutable strings reuse session-owned slots, so changes to one list do not change another snapshot. Bare legacy MIR and explicit ownership-plan MIR keep their existing behavior.

Bare `sys_argv` and `list_index` retain their legacy MIR behavior.

### Opcodes of the interpreter

[`mi_registry`](interp/opcode/registry.tg) maps instruction names to interpreter opcodes.

0 `halt`, 1 `iconst`, 2 `load_local`, 3 `store_local`, 4 `load_global`, 5 `store_global`, 6 `iadd`, 7 `isub`,
8 `cmp_lt`, 9 `branch_false`, 10 `jump`, 11 `call`, 12 `return`, 13 `list_index`, 14 `get_attr`, 15 `imul`,
16 `cmp_eq`, 17 `cmp_ne`, 18 `cmp_le`, 19 `cmp_gt`, 20 `cmp_ge`, 21 `branch_true`, 22 `pop`, 23 `bool_not`,
24 `set_attr`, 25 `list_len`, 26 `list_set`, 27 `list_append`, 28 `str_concat`, 29 `str_index`, 30 `str_eq`, 31 `str_len`,
32 `ifloordiv`, 33 `imod`, 34 `ineg`, 35 `iand`, 36 `ior`, 37 `ixor`, 38 `inot`, 39 `ishl`,
40 `ishr`, 41 `str_ne`, 42 `str_lt`, 43 `str_le`, 44 `str_gt`, 45 `str_ge`, 46 `str_contains`, 47 `str_ord`,
48 `str_chr`, 49 `str_repeat`, 50 `str_slice`, 51 `str_slice_from`, 52 `print_str`, 53 `print_bool`, 54 `call print`, 55 `call str`,
56 `list_new`, 57 `list_pop`, 58 `list_clear`, 59 `list_slice`, 60 `list_slice_from`, 61 `list_contains`, 62 `list_contains_str`, 63 `new_dict`,
64 `dict_len`, 65 `dict_get`, 66 `dict_set`, 67 `dict_contains`, 68 `call_new`, 69 `sys_argv`, 70 `call fs.exists`, 71 `call fs.read_text`,
72 `call fs.write_text`, 73 `call fs.read_bytes`, 74 `call fs.write_bytes`, 75 `call sys.exit`, 76 `u32_from_int`, 77 `u64_from_int`, 78 `u64_to_int`, 79 `u32_wshl`,
80 `u32_wshr`, 81 `u64_wshl`, 82 `u64_wshr`, 83 `tuple_new`, 84 `tuple_get`, 85 `str_byte`, 86 `str_concat_list`, 87 `str_trap`,
88 `eprint_str`, 89 `call_method`, 90 `call_virtual`, 91 `instance_of`, 92 `fn_make`, 93 `fn_env`, 94 `fn_call`, 95 `exc_throw`,
96 `exc_check`, 97 `exc_take`, 98 `exc_match`, 99 `dict_get_int`, 100 `dict_set_int`, 101 `dict_contains_int`, 102 `dict_del`, 103 `dict_del_int`,
104 `dict_key_at`, 105 `dict_value_at`, 106 `dict_clear`, 107 `fx_add`, 108 `fx_sub`, 109 `fx_mul`, 110 `fx_floordiv`, 111 `fx_mod`,
112 `fx_shl`, 113 `fx_shr`, 114 `fx_neg`, 115 `fx_wadd`, 116 `fx_wsub`, 117 `fx_wmul`, 118 `fx_wneg`, 119 `fx_wshl`,
120 `fx_wshr`, 121 `fx_sadd`, 122 `fx_ssub`, 123 `fx_smul`, 124 `fx_from`, 125 `fx_wrap`, 126 `cmp_ult`, 127 `cmp_ule`,
128 `cmp_ugt`, 129 `cmp_uge`, 130 `bytes_const`, 131 `buf_new`, 132 `buf_read`, 133 `buf_write`, 134 `buf_fill`, 135 `buf_fill_range`,
136 `buf_copy`, 137 `buf_copy_range`, 138 `buf_resize`, 139 `fneg`, 140 `fabs`, 141 `itof`, 142 `fadd`, 143 `fmul`,
144 `fsub`, 145 `fdiv`, 146 `fcmp_eq`, 147 `fcmp_ne`, 148 `fcmp_lt`, 149 `fcmp_le`, 150 `fcmp_gt`, 151 `fcmp_ge`.

Next free: node kind 57 (57 .. 59, then 62 and up; 4211 .. 4218 belong to
ONO-0421); type kind 7; interpreter opcode 160 (ONO-0456 took 152 for `print_raw`, ONO-0482 153 .. 159; `mi_exec_g9` holds 144 .. 159, a new group `g10` is needed for 160; the
numbers 54, 55 and 70 .. 75 are the calls of built-in functions, `call print` ..
`call sys.exit`). A new fixed type id takes 16 and moves `T_FIRST_COMPOUND` up:
`TypeInfo.__init__` then needs one more entry in each of `t_kind` / `t_a` / `t_b`, and
every "is this a compound type" test must be written with `T_FIRST_COMPOUND`, as
they all are now. `float` is not a fixed id: it is the compound type
`intern(TK_FLOAT, 0, 0)`, `TypeInfo.t_float` (the first type interned, so 16).

### Rules the merged compiler keeps

- **One mechanism for run-time code written in Tigr.** A feature's routines are
  in `rt/<feature>.tg`; the type checker asks for the file with `require_rt`
  where it accepts the construct, `compile_program` loads it (`load_rt`) and
  checks the program again, and the reachability pass (`prune_unreachable`,
  `mir_reach`) drops what is not called. Features: `str`, `exc`, `collections`,
  `float`, `float_pow`, `float_round`, `float_divmod`. The lowerer only writes
  `call rt_<...> N`: every checker path whose lowering calls a routine must
  call `require_rt` (a missing one shows as `call of an unknown function`).
  `pipeline.tg` imports no source module; the copies of rt code that
  branches had embedded in it, their own loaders and pruning passes
  (`coll_link_runtime`, `rt_load`, `rt_prune`) are gone. An rt file may import
  other files of the `rt` folder and may have module-level statements (they run
  before the program's own).
- **Primitives of rt files** (accepted only in rt files, no call is made):
  `__rt_byte` `__rt_concat` `__rt_trap` (ONO-0418), `__rt_as_str` `__rt_as_list`
  `__rt_as_sdict` `__rt_as_dict` `__rt_dict_key` `__rt_dict_value` `__rt_word`
  (ONO-0423); `__float_bits` / `__float_from_bits` (ONO-0416) are accepted
  anywhere.
- **One way to stop with a message**: `str_trap` (the complete text
  `trap: ...\n`, status 70) and `eprint_str`. The stand-ins of the branches
  (`trap`, `__rt_fail`, `__float_trap`) are gone.
- **Instructions that name a function or a class** are known to `mir_reach`:
  `call`, `call_virtual`, `instance_of`, `get_attr` / `set_attr` (`Owner.field`),
  `callback_addr`, `fn_make`, `exc_match`, and `class_def`. None of the
  instructions of ONO-0423, ONO-0424 and ONO-0416 names one.
- **Exceptions and traps.** Catchable (`except`): everything `raise`d, a failed
  `assert`, a zero divisor of `//` / `%` on `int` (`ZeroDivisionError`), a negative
  shift count of `ishl` / `ishr` and the `u32` / `u64` wrapping shifts (`ValueError`). Not
  catchable, `trap: ...` and status 70: `int` overflow, every error of the
  fixed-width types and byte buffers (their zero divisor included), every error
  of floats (`/` by zero included), and the errors of collections (an index or
  key that is not there, `pop` / `min` / `max` of an empty collection, a `range`
- **The interpreter** (`tigrc run`) executes every instruction except, on a host
  other than Windows, `fcall` (ONO-0416: `math.sin / cos / log`) and the
  instructions of the C interface (ONO-0422); it refuses those by name
  (`unsupported instruction ...`). Its trap texts and exit statuses are those of
  the executable.
  them. Its trap texts and exit statuses are those of the executable.

## Added by ONO-0437 (2026-12-03): errors of the fixed-width types that are exceptions

Found by the corpus (`tests/corpus`) after `sh/integration2` came to main's
line: in the Rust-hosted compiler these are exceptions, not traps. This
replaces what the sections of ONO-0424 ("Run-time errors (Windows back end)")
and ONO-0429 ("Exceptions and traps") say about them.

| Where | Class | Message |
|---|---|---|
| `fx_floordiv T` with a zero divisor | `ZeroDivisionError` | `integer division or modulo by zero` |
| `fx_mod T` with a zero divisor | `ZeroDivisionError` | `integer modulo by zero` |
| `fx_shl T` `fx_shr T` `fx_wshl T` `fx_wshr T` with a negative count | `ValueError` | `negative shift count` |
| `range(a, b, 0)` (`rt_coll_range_check`, a `raise` in `runtime/collections.tg`) | `ValueError` | `range() arg 3 must not be zero` |

They follow the scheme of ONO-0419: where the error can be caught
(`exc_mir_raises`, `exc_expand` of `pipeline.tg`) the front end tests the
operand before the instruction and raises; elsewhere the instruction's own
test writes `<Class>: <message>` to standard error and ends the process with
status 1 (messages 6, 7 and 25 of `win_sized.tg`, `win_sx_is_exception`; the
interpreter's `mi_fx_fail` the same). Still traps (status 70, not catchable):
overflow of the checked operators, `MIN // -1`, a shift count of the type's
width or more, the conversions out of range, the byte buffers.

`imod` with a zero divisor says `integer modulo by zero` in both back ends and
in the interpreter (`ifloordiv`: `integer division or modulo by zero`).

The SSA back end (`--backend=ssa`) has checked `int` arithmetic as its only
behaviour since this task; what it compiles and what it leaves to the stack
back end is in `native/README_WIN.md`, section ONO-0437.

## Added by ONO-0440 (2026-12-03): dicts as hash tables, sets

No instruction is added or removed, and the dict instructions keep their stack
effects. What changed is what a dict is at run time in a program compiled by
`compile_program` (`tigrc <file> -o`, `tigrc run`, `tigrc run --native`, both
back ends): an object of the class `RtCollDict` of `runtime/collections.tg`, an
insertion-ordered hash table (index table of 2^k slots with linear probing,
dense key / value / hash columns, tombstones removed by a rebuild). After
lowering, `hd_rewrite` (in `pipeline.tg`) replaces every dict instruction by
the call of the routine with the same operands in the same order:

| Instruction | Becomes |
|---|---|
| `new_dict 0` | `call rt_coll_hd_new 0` |
| `dict_len` | `call rt_coll_hd_len 1` |
| `dict_get` / `dict_get_int` | `call rt_coll_hd_get_s 2` / `call rt_coll_hd_get_w 2` |
| `dict_set` / `dict_set_int` | `call rt_coll_hd_set_s 3` / `call rt_coll_hd_set_w 3`, then `pop` |
| `dict_contains` / `dict_contains_int` | `call rt_coll_hd_has_s 2` / `call rt_coll_hd_has_w 2` |
| `dict_del` / `dict_del_int` | `call rt_coll_hd_del_s 2` / `call rt_coll_hd_del_w 2`, then `pop` |
| `dict_key_at` / `dict_value_at` | `call rt_coll_hd_key_at 2` / `call rt_coll_hd_value_at 2` |
| `dict_clear` | `call rt_coll_hd_clear 1` |

`new_dict N` with N > 0 is no longer emitted there: a display with entries is
built with `new_dict 0` and one `dict_set` per entry (`MirLowerer.hd_on`). The
type checker loads `runtime/collections.tg` whenever the program has a dict or set
type (`hd_uses_dicts`). `dict_key_at i` is the i-th live entry: a table that
holds tombstones is compacted first. The WebAssembly driver
(`tests/wasm_driver.tg`) lowers without `compile_program` and keeps the
instructions and its own dict. The back ends and the interpreter still
implement the instructions; nothing the self-hosted compiler emits reaches them.
The rt routines may call one more primitive, `__rt_as_hd(w)`: the word as an
`RtCollDict` (no code).

Sets (`set[T]`, T one of `str`, `int`, `bool`) are the same object without
the value column. `new_dict 0` makes one, and `dict_len`, `dict_contains[_int]`,
`dict_key_at` and `dict_clear` serve `len`, `in`, `for` / truth values and
`clear()`; the rest are calls: `rt_coll_set_add_{s,w}` (set, elem),
`rt_coll_set_remove_{s,w}` (set, elem, strict), `rt_coll_set_op` (a, b, code,
str_keys; codes 0..3 union / intersection / difference / symmetric difference
into a new set, 4..7 the same in place, giving `a`), `rt_coll_set_test` (a, b,
code 8..10, str_keys), `rt_coll_set_cmp` (a, b, code 0..3 for `<=` `<` `>=`
`>`, str_keys), `rt_coll_set_copy`, `rt_coll_set_from_list` (list, str_keys).
Kind code of a set: `6 + 8*E` (E the kind of the elements). `print` / `str` of
a dict or set call `rt_coll_pyrepr` (value, code) with the code of
`MirLowerer.pyrepr_code`: 0 int, 1 str, 3 bool, 4 None, `2 + 8*E` list,
`5 + 8*K + 64*V` dict, `6 + 8*E` set.

A missing key (`d[k]`, `del d[k]`, `pop(k)`, `set.remove`) is still a trap
(status 70, not catchable, as in `tigr run`); the message is now the reference
compiler's: `trap: KeyError: 'key'` for a str key, `trap: KeyError: 5` for a
word key.
A table of up to 8 entries has no index (`mask` = -1): lookups compare the keys
one by one and do not hash the key; the hash column holds 0 for its live
entries and the first rebuild (the 9th entry, or a compaction) hashes them
(`strk` says whether the keys are strs). `rt_coll_range_check` and
`rt_coll_range_list`, which raise `ValueError` (ONO-0437), moved from
`runtime/collections.tg` to `runtime/range.tg` (`require_rt("range")` for `range(...)`
with a non-literal step in a loop and for `range(...)` as a value): with the
`raise` in collections.tg, every program with a dict loaded `runtime/exc.tg` and was
lowered with the exception machinery (the compiler compiling itself: 3.4 s ->
4.3 s).

## Added by ONO-0438 (2026-12-03): the names of modules (`::`)

No instruction was added. What changed is the text of names.

A top-level name `x` (function, class, global variable) of a module other
than the entry file is written `<module>::x`, where the dots of the module's
path are `::` as well: `geo::area`, `pkg::inner::who`. The parts that already
had a dot keep it, after the module prefix:

```
func_begin win_mod::geo::Point.norm1 self        a method:      <module>::<Class>.<method>
class_def win_mod::geo::Point win_mod::geo::Point.x,win_mod::geo::Point.y __init__,norm1
class_def Named Named.name __init__ win_mod::geo::Point      a class of the entry file with a base of a module
call win_mod::geo::area 2
exc_match win_mod::geo::GeoError
```

(`win_mod.geo` is the module `tests\win_mod\geo.tg` of the test programs.)

Rules a reader of MIR can rely on:

- `::` never occurs in a name of the entry file or of an rt file (they have
  no prefix), and cannot be written in a source identifier; a name contains
  at most one dot, the one of `Class.method` / `Owner.field`, and it comes
  after the last `::`.
- A name is opaque: instructions, the function table, the class table and
  the global table compare whole names. Nothing splits a name at `::` except
  the two display helpers of `pipeline.tg`: `mod_display` (compile-time
  messages: `m::x` is shown as `m.x`) and `mod_bare_name` (the text of a
  class name at run time: `sconst GeoError` for the report of an uncaught
  `win_mod::geo::GeoError`, `<Point object>`).
- A second module file with the same module name as an earlier one has the
  prefix `<name>~<index>::` (`~` cannot be written in an identifier either).
- `@extern` functions are not prefixed (the name is the symbol of the C
  boundary); the same declaration in two modules is one function.
- Module-level code is, as before, the instructions outside `func_begin` ...
  `func_end`: the modules' first, in the order the loader finished them,
  then the entry file's. A module-level variable is a global with the
  qualified name (`load win_mod::geo::counter`, `store_global
  win_mod::geo::counter`).

## Added by ONO-0456 (2026-12-03): print with any number of arguments

| Instruction | Stack | Meaning |
|---|---|---|
| `print_raw` | `str -> None` | writes the bytes of the str to standard output, no newline (interpreter opcode 152, `rt.print_raw` of the Windows runtime); used for `print(..., end=E)` with an `end` |

`print(a, b, sep=S, end=E)` is lowered by the front end: every argument is turned into the
text that the one-argument `print(x)` writes (the lowering of `print(x)` minus its final
`print_str` / `print_bool` / `call print 1`, the last two becoming a text), the texts are
stored in temporaries (left to right, then `sep`, then `end`), joined with `str_concat`, and
written with `print_str` when there is no `end` and with `print_raw` (text + end) otherwise.
The wasm back end does not implement `print_raw`.
## Added by ONO-0463 (2026-12-03): `u128` and `i128`

No instruction is added. A value of `u128` or `i128` is a reference to an immutable object
of the class `RtWide` of `runtime/wide.tg` (four 32-bit limbs of the 128-bit two's-complement
pattern), held in an ordinary value slot like any object; every operation is a `call` of a
routine of `runtime/wide.tg` or `runtime/wide_exc.tg` (loaded with `require_rt("wide")` /
`require_rt("wide_exc")`, kept by `mir_reach` when called). `S` below is `iconst 0` for
`u128`, `iconst 1` for `i128`.

| Source | MIR |
|---|---|
| literal (also `-literal`, `W(literal)`, an element of a list display in a typed slot) | `iconst w3` `iconst w2` `iconst w1` `iconst w0` `call rt_wide_make 4` (limbs of the pattern, highest first) |
| `a + b`, `-`, `*` | `S` `call rt_wide_add 3` / `rt_wide_sub` / `rt_wide_mul` |
| `a // b`, `%`, `a << n`, `>>` | `S` `call rt_wide_div 3` / `rt_wide_mod` / `rt_wide_shl` / `rt_wide_shr` (`runtime/wide_exc.tg`: ZeroDivisionError, ValueError) |
| `&` `\|` `^`, `~x`, `-x` (`i128`) | `call rt_wide_and 2` / `rt_wide_or` / `rt_wide_xor`, `call rt_wide_not 1`, `call rt_wide_neg 1` |
| `==` / `!=` | `call rt_wide_eq 2` (then `bool_not`) |
| `<` `<=` `>` `>=` | `S` `call rt_wide_cmp 3` `iconst 0` `cmp_lt` (`cmp_le` ..) |
| `u128(x)` / `i128(x)` of int, bool, a fixed-width type | `S` `sconst u128` `call rt_wide_from_int 3`; of `u64` / `usize`: `call rt_wide_from_u64 1`; of the other 128-bit type: `sconst i128` `call rt_wide_recast 2`; of the same type: nothing |
| `int(x)`, `u8(x)` .. `isize(x)` of a 128-bit x | `S` `iconst BITS` `iconst SIGNED` `sconst NAME` `call rt_wide_to_word 5` |
| `float(x)` | `S` `call rt_wide_float_bits 2` (the bits of the float, which is what a float slot holds) |
| methods | `call rt_wide_<m>`: wadd wsub wmul negp (wrapping_), sadd ssub smul (with `S`), wshl wshr, rotl rotr, count_ones lz tz, swap, is_pow2, next_pow2, to_le to_be; `u128.from_le_bytes(b)` / `from_be_bytes`: `call rt_wide_from_le 1` / `rt_wide_from_be 1`; `wrapping_into(T)`: `rt_wide_wrap 3` to a narrower T, `rt_wide_from_u64` / `rt_wide_from_int` from a fixed-width value, nothing between the 128-bit types (also `cast_signed` / `cast_unsigned`) |

Type ids: 16 `T_U128`, 17 `T_I128`; `T_FIRST_COMPOUND` is 18 now (so `float` is 18).
They are not fixed-width types for `is_fixed_width`: no `fx_*` instruction sees them.

Also: `xs[i]` with `i: usize` on a list is accepted (as in `tigr run`); the index is
followed by `u64_to_int` (an index above the largest int is a trap). The literals
`2**63` of `u64` / `usize` and `-9223372036854775808` of `int` are
`iconst -9223372036854775807` `iconst 1` `isub`.
## ONO-0465 (2026-12-03): float-domain errors are exceptions

No new instruction. What changes for consumers:

- `fdiv` joins the instructions whose run-time error is an exception (`exc_mir_raises`):
  where the error can be caught the front end tests the divisor first, as for `ifloordiv`
  (temporaries `__exc_fa`, `__exc_fb`):

  ```
  store __exc_fb   store __exc_fa
  load __exc_fb   fconst 0   fcmp_ne   branch_true exc_ok_N        (either zero is equal to 0.0)
  sconst float division by zero   call ZeroDivisionError 1   exc_throw L
  label exc_ok_N
  load __exc_fa   load __exc_fb   fdiv
  ```

  Alone, an `fdiv` with a zero divisor writes `ZeroDivisionError: float division by zero`
  to standard error and ends with status 1 (was `trap: float division by zero`, 70), in the
  Windows back end and in the interpreter.
- The other float-domain errors are `raise` statements in the rt files (`runtime/float.tg`,
  `float_divmod.tg`, `float_pow.tg`), with CPython 3.11's class and message: int() / round()
  / math.floor / ceil / trunc of NaN (`ValueError: cannot convert float NaN to integer`) or
  of an infinity (`OverflowError: cannot convert float infinity to integer`), `int / int`
  by zero (`ZeroDivisionError: division by zero`), float `//` and `%` by zero
  (`ZeroDivisionError: float floor division by zero`, `... float modulo`), `0 ** -n` and
  `0.0 ** -y` (`ZeroDivisionError: 0.0 cannot be raised to a negative power`), float `**`
  overflow (`OverflowError: (34, 'Result too large')`), float() of a text that is not a
  number (`ValueError: could not convert string to float: '<text>'`).
- `math.*` calls are lowered through checking rt functions: `call rt_float_log_arg 1` before
  `fcall log` (each of the two for `log(x, base)`), `call rt_float_trig_arg 1` before
  `fcall sin` / `fcall cos`, `call rt_float_exp_arg 1` before `fcall exp` (each returns its
  argument or raises `ValueError: math domain error` / `OverflowError: math range error`),
  `math.pow` is `call rt_float_mpow 2` (no longer `rt_float_pow`), `math.sqrt` of a negative
  number raises `ValueError: math domain error`.
- Still traps (status 70): an int out of range (`int(1e30)`, `int ** int` overflow), a complex
  result of `**`, a negative int exponent of `int ** int`, `round(x, n)` with n above 308.

## Added by ONO-0472: `Array[T, N]` (no new instruction)

`Array[T, N]` (T: `int`, `float`, `bool`, `str` or a fixed-width integer; N an integer literal,
at most 4096) is a fixed-length value type. At run time it is an ordinary list of N elements, so
no instruction is new and every back end that has lists has arrays:

| Source | MIR |
|---|---|
| `[a, b, c]` stored into an `Array[T, 3]` slot | `list_new 3` (the length is checked by the type checker) |
| `arr[i]` / `arr[i] = v` | the list instruction with, in front of it for an index that is not a literal, `store __ai_N; load __ai_N; iconst 0; cmp_lt; branch_false aiok_M; sconst trap: index out of range; eprint_str; pop; iconst 70; call sys.exit 1; pop; label aiok_M; load __ai_N` (a negative index traps, a list would count it from the end; the upper bound is the trap of `list_index` / `list_set`) |
| `b = a`, `o.f = a`, `return a`, `x: Array[..] = a` where `a` is a variable, a field or a parameter | `<a> iconst 0 list_slice_from` (a copy; a display or a call result is already new; `return v` of a local variable is not copied) |
| a parameter that has an element stored in the body | at function entry `load p; iconst 0; list_slice_from; store p` |
| `p, q, r = arr` | `<arr> store __tup_N`, then per target `load __tup_N; iconst K; list_index; <store target K>` |

Rejected as the Rust-hosted compiler rejects them: `+=` on an element, `==` / `!=`, slices, `+` / `*`,
methods, a non-literal length, an element type that is not one of the list above, a constant
index outside `0 .. N-1`, a display with another length than N, an unpacking with another count.
## ONO-0470 (2026-12-03): calls and definitions as in CPython

No new instruction. New shapes of existing ones:

- Default values. A default that is a literal int, float, str, bool or None (or `-` before a
  number) is pushed by the call, as before. Any other default is evaluated once, where its
  `def` runs, into the module-level variable `__dflt_N` (N = the node index of the parameter):
  `<default> store __dflt_N` just before the `func_begin` of a top-level function, inside the
  class body's code (before each method's `func_begin`) for a method, and
  `<default> store_global __dflt_N` in the enclosing function for a nested def (the program then
  starts with `none store __dflt_N` so that the name is a global for every back end). A call that
  leaves the parameter out pushes `load __dflt_N`. Left to right, once per execution of the
  `def`; an exception raised there is raised at the def. A nested def's variable is shared by all
  closures that the def has made (a call reads the defaults of the last execution; CPython keeps
  them per function object).
- These variables are not seen by the ownership analysis: the value is shared by every call (and
  by every object a constructor stores it into). The task that lowers drops must treat
  `__dflt_N` values as never freed.
- `repr()` of a str, `!r` of a str in an f-string: `call rt_repr_str 1` (runtime/repr.tg). `%r` is
  handled inside `rt_str_percent`. print / str / repr of a list, repr of a dict or set, a list,
  dict or set in an f-string: `iconst <code> call rt_coll_pyrepr 2` (the code of
  `pyrepr_code`); `rt_coll_repr` / `rt_coll_list_repr` (the Rust-hosted oracle's form, without
  quotes) are gone. print / str / repr of a tuple, a tuple in an f-string: the lowerer builds the
  text with `tuple_get k` and `str_concat` (`(a, b)`, `(a,)`), each element by its repr.
- `s.split(sep)` whose separator is not a non-empty string literal: `call rt_str_split_checked 2`
  (runtime/str_split.tg, raises `ValueError: empty separator`).

## ONO-0482 (2026-12-03): methods of the fixed-width integer types

`T` is a fixed-width type name written after the instruction (`u8` .. `u64`, `usize`, `i8` .. `i64`,
`isize`; `u128` / `i128` have their own routines, `runtime/wide.tg`). New instructions, interpreter opcodes
153 .. 159:

| Instruction | Stack | Meaning |
|---|---|---|
| `fx_rotl T` `fx_rotr T` | `T count:int -> T` | `rotate_left` / `rotate_right`: the count is taken modulo the width (a count of 0, of the width, above it, or negative is not an error: `n & (bits - 1)`); a signed `T` rotates the bit pattern and gives it back as signed. Native: `rol` / `ror` of the whole word (a narrow pattern is first copied across the word by a multiplication) |
| `fx_popcnt T` | `T -> u32` | `count_ones()` of the bit pattern (`-1` of an `i8` has 8) |
| `fx_clz T` `fx_ctz T` | `T -> u32` | `leading_zeros()` / `trailing_zeros()` of the bit pattern; the width for 0. Native: `bsr` / `bsf` |
| `fx_bswap T` | `T -> T` | `swap_bytes()`. Native: `bswap` |
| `fx_nextpow2 T` | `T -> T` | `next_power_of_two()` of an unsigned `T`: 1 for 0 and 1, else the least power of two not below the value; `trap: integer overflow in next_power_of_two()` (status 70) when that is 2 ** width |

`is_power_of_two()` of an unsigned `T` is `fx_popcnt T; iconst 1; cmp_eq`. Message index 26 of
`win_sx_messages` is the new trap. The SSA back end and the WebAssembly back end do not know these
instructions: the SSA driver compiles a function that uses them with the stack back end and lists it under
`backend: stack:` (a loud fallback, never a different result). Not provided (a compile error `unsupported method`): `to_le_bytes`
.. `to_ne_bytes`, `from_le_bytes` .. `from_ne_bytes`, `widening_mul` (they build tuples and arrays).

## Added by ONO-0491: narrow integers and lists of them at the C boundary

No new instruction. The front end now emits the widths `i32` `u16` `i16` `u8` `i8` (and `i64`
for `i64` / `isize`, `u64` for `usize`) in `call_c` / `call_c_indirect` RET and in the parameter
and result lists of `callback_c`; the back ends already had them (`win_ffi_extend`).

A `list[u8]` `list[i8]` `list[u16]` `list[i16]` `list[u32]` `list[i32]` argument is not
`c_list_addr` (its slots are 8 bytes, C wants the elements packed). The packing routines
receive the list header as an `int`. The address-keyed cache in `runtime/ffipack_cache.tg` uses
the common copy routines in `runtime/ffipack.tg`:

```
copy_narrow_buffer(name, buf, n)
    <name> store L1  load L1 list_len store N1  load L1 iconst 2 call rt_ffipack_pack 2  store B1  load B1
    <buf>  store L2  load L2 list_len store N2  load L2 iconst 2 call rt_ffipack_pack 2  store B2  load B2
    <n>    call_c copy_narrow_buffer 3 u32
    load L1 load B1 load N1 iconst 2 iconst 0 call rt_ffipack_unpack 5 pop
    load L2 load B2 load N2 iconst 2 iconst 0 call rt_ffipack_unpack 5 pop
```

The last `iconst` is 1 for a signed element type. `rt_ffipack_pack` gives 0 for an empty list.
The packed address is valid only during the extern call. Windows uses `rt_ffipack_win_pack` and
`rt_ffipack_win_unpack` with the packed address and capacity in the list header, then explicitly
frees the block after unpacking. A C pointer returned by the call must not be retained; callers
that need an independent lifetime use `mem.alloc` and `mem.free`.
The other targets keep the address-keyed cache for the duration of the process.
`s.encode_utf8z()` / `s.encode_utf16z()` are `call rt_utf_encode8z 1` / `call rt_utf_encode16z 1`;
`buf.decode_utf8([limit])` / `buf.decode_utf16([limit])` are `call rt_utf_decode8 2` /
`call rt_utf_decode16 2` with `iconst -1` when no limit is given (`runtime/utf.tg`).

## Added by ONO-0487: multiple inheritance (2026-12-03)

### Changed operands
- `class_def C FIELDS METHODS BASES`: for a class with more than one base the fourth piece is
  the class's whole C3 method resolution order after C itself, comma-separated, `object` not
  listed (`class D(B, C)` with `B(A)`, `C(A)`: `class_def D  ...  B,C,A`). Its first name is
  the first base; a single name keeps its old meaning (the one base). The MRO of a class with
  one base is the class followed by the MRO of that base, so only classes with several bases
  carry the list. Every class of the list is emitted before C.
- No new instruction. Under multiple inheritance:
  - method lookup (`call C N` of a constructor's `__init__`, `call_virtual`, the dispatch
    stubs) follows the MRO of the run-time class instead of the chain of first bases;
  - `instance_of C` is true when C is in the MRO of the object's class;
  - a field `Owner.f` has one slot in every object whose class has Owner in its MRO (the
    native back end gives slots so that no two fields of one MRO share one; the interpreter
    has one slot table per class).
- `super().m(...)` in a method of class C: when the first `m` after C in the MRO is the same
  function for C and for every subclass of C, `call T.m N` as before. Otherwise (a diamond)
  the front end emits a test per subclass whose target differs, most derived first:
  `load self  instance_of S  branch_false next  load self <args> call T.m N  store tmp  jump end`,
  and for C itself the plain call, joined in a temporary.
- `mir_reach` / `prune_unreachable` read the list: a constructor reaches the first `__init__`
  of the MRO, and a kept class keeps every class of its MRO.
