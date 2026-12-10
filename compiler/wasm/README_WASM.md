# WebAssembly back end in Tigr (ONO-0408)

A second back end for the zero-Rust path: the typed MIR of the
self-hosted front end becomes a `.wasm` module that runs in Node.js and in
a browser. It sits beside the Windows back end (`../native/`) and reads
the same input.

```
source.tg
  -> front end in Tigr      compiler/pipeline/pipeline_v2.tg   (Lexer -> Parser -> TypeChecker -> MirLowerer)
  -> typed MIR              compiler/MIR.md
  -> wasm_codegen.tg        MIR -> wasm function bodies            (this directory)
     wasm_runtime.tg        runtime routines as wasm functions     (this directory)
     wasm_module.tg         LEB128, sections, module bytes         (this directory)
  -> the .wasm file         fs.write_bytes, in the driver
  -> host/run_node.mjs      Node.js           host/index.html + tigr_web.js   browser
```

No Rust, no LLVM, no Binaryen, no wabt: every byte of the module is
written by the three `.tg` files. The JavaScript hosts only provide two
imports and contain no program logic.

## Files

| File | Purpose |
|---|---|
| `wasm_module.tg` | `WasmFn` (body builder: one method per instruction form used), `WasmModule` (types, imports, functions, memory, globals, exports, code, one data segment, `name` section), `wasm_module_bytes` |
| `wasm_runtime.tg` | `WasmRt` and the runtime: trap, alloc, str_new, print_str/int/bool, int_to_str, str concat/index/slice/cmp/eq/repeat/ord/chr/contains, clamp, norm_index, list new/append/get/set/pop/slice/contains/contains_str, dict new/find/get/set/contains, floordiv, mod (37 functions) |
| `wasm_codegen.tg` | `wasm_scan` (first pass), `wasm_cg_body` (one function), constructors, `wasm_build_module(lines, result) -> list[int]` |
| `host/run_node.mjs` | Node.js host: `node run_node.mjs prog.wasm`; stdout, stderr message, exit status |
| `host/index.html`, `host/tigr_web.js` | browser host: file picker, or `?wasm=<url>`; output into the page |
| `host/serve.mjs` | minimal static server for the `?wasm=` form (fetch needs http://) |
| `../tests/wasm_driver.tg` | the driver: reads `wasm.job` (`<source>|<output>` per line; `.wasm` or `.mir` output) |
| `../tests/check_wasm.ps1` | the acceptance check (and `-SelfHost`: the front end compiled to wasm) |
| `../tests/wasm_test_control.tg` | control flow that stresses the label -> structured translation |
| `../tests/wasm_expected_test_lists.txt` | expected stdout of `test_lists.tg`, which today's `tigr run` rejects (E0651 on `result = []`) |

## How to run

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File repos\tigr\compiler\tests\check_wasm.ps1
# options: -Tigr <tigr.exe> (default .scratch\bin-wasm\tigr.exe)  -Node <node.exe> (default F:\Android_Build\node22\node.exe)
#          -Only test_basic,wasm_test_control   -SelfHost
```

It prepares the importable front end (`win_prepare_frontend.tg`, reused),
compiles all programs in one interpreter run, runs every module under
Node and compares stdout bytes and exit status with `tigr run`, or with
`wasm_expected_<name>.txt` / `win_expected_<name>.txt` (+ `.exit`) where
the evaluator cannot run the program (the conventions of
`check_native_win.ps1`). A program whose name contains `trap` must also
exit with 70. Output goes to `repos\tigr\.scratch\wasm\` (git-ignored).

By hand, from `repos\tigr\.scratch\wasm\` (after one run of the check, which
leaves `win_frontend.tg` there):

```powershell
$env:TIGR_PATH = "$PWD;<repo>\compiler\wasm"
"..\..\compiler\tests\test_nested.tg|out\test_nested.wasm" | Set-Content -Encoding ascii wasm.job
tigr run ..\..\compiler\tests\wasm_driver.tg
F:\Android_Build\node22\node.exe ..\..\compiler\wasm\host\run_node.mjs out\test_nested.wasm
```

### Browser demo

1. Run the check once (it writes `repos\tigr\.scratch\wasm\out\*.wasm`).
2. Either open `repos\tigr\compiler\wasm\host\index.html` directly
   (file://) and pick a `.wasm` from `.scratch\wasm\out\` with the file
   picker; or
3. serve the repository and pass the module in the URL:
   `F:\Android_Build\node22\node.exe repos\tigr\compiler\wasm\host\serve.mjs`
   (serves `repos\tigr` on http://127.0.0.1:8080/), then open
   `http://127.0.0.1:8080/compiler/wasm/host/index.html?wasm=/.scratch/wasm/out/test_nested.wasm`.

The page prints stdout into a `<pre>`, a trap message in red, and the
exit status.

## Design

### Host ABI

Imports, module `env` (nothing else):

| Import | Type | Meaning |
|---|---|---|
| `write(ptr, len)` | `(i32, i32) -> ()` | append `len` bytes of linear memory at `ptr` to stdout |
| `exit(code)` | `(i32) -> ()` | end the program with that status (the hosts throw and unwind) |

Exports: `memory`, `_start` (`() -> ()`, runs the module-level code;
returning means status 0), and the mutable i32 global `tigr_trap`: on a
run-time error the runtime stores the address of the message (a str
object, `trap: ...\n`, the texts of the Windows back end) there and calls
`exit(70)` (71 for heap exhaustion); the host prints it to stderr. That
keeps stderr out of the import list. An engine trap (`unreachable`,
out-of-bounds access: a bug, not a Tigr run-time error) is reported by the
host with status 134.

### Memory layout and object model

Linear memory, one memory, starting at `data end / 64 KiB + 2` pages and
grown on demand (`memory.grow`, +1 MiB of slack per growth).

```
0..15        unused (address 0 is None)
16..         data segment: str objects of the literals and of the runtime messages, 8-aligned
data end ..  heap: bump allocator, global 0 (`hp`, i32); never freed; fresh memory is zero
```

Every value is one wasm `i64`, as in the Windows back end:

| Kind | Representation |
|---|---|
| int, bool, None | the number (False = None = 0); `int` wraps at 64 bits |
| str | address of `[1][byte length][bytes]` (8-byte header words) |
| list | address of `[2][length][capacity][address of 8-byte slots]` |
| dict | address of `[3][length][capacity][address of 16-byte (key, value) entries]`, linear scan, insertion order |
| object | address of `[4][class id][one slot per field name of the program]` |

Addresses are i32 offsets into linear memory kept zero-extended in an i64
and wrapped (`i32.wrap_i64`) at each load/store; header fields are read
with the memarg offset (`i64.load offset=8` is the length). One value type
everywhere means MIR locals, globals, parameters and results need no type
information: the MIR does not say what type a `load x` has, and does not
need to. Strings are byte strings (as natively): `len`, indexing, slices
and `ord` count bytes; literals are stored as UTF-8.

Names: a name stored at module level is a mutable i64 global (index 2 +
k; globals 0 and 1 are `hp` and `tigr_trap`); in a function, parameters
are the first wasm locals and every stored name is another i64 local.
Calls: `call F N` is a direct `call` (the operands are already on the
wasm stack in order); `call C.M N` likewise with the receiver first;
`call C N` calls a generated constructor `C.new` (allocate, header, call
`C.__init__`, return the object). Runtime routines take the operands in
MIR stack order (`list_set` is `(value, list, index)`), so no instruction
needs a shuffle except `set_attr`, which goes through two scratch locals.
`ifloordiv` / `imod` are runtime calls (Python rounding, zero divisor
traps, `INT_MIN // -1` wraps instead of hitting wasm's trap). `new_dict N`
inserts pair by pair with `dict_set`, so a repeated key keeps the last
value (the Windows back end keeps the first).

### Control flow: method and cost

MIR has labels and jumps; wasm has only structured `block` / `loop` / `if`.
The method is the one that is correct for every control-flow graph
without analysis: each function is cut at its labels into segments
0..N and laid out as N nested blocks, the code of segment j following the
`end` of block j; a `loop` with a `br_table` dispatcher on an i32 local
`$pc` surrounds everything only when the function has a backward jump.

- forward jump / branch to segment j from segment k: `br (j-k-1)` /
  `br_if (j-k-1)`: one instruction, no dispatch;
- backward jump: `i32.const j; local.set $pc; br <loop>`, then the loop
  head's `br_table` jumps out of the right block: three instructions plus
  one indirect jump per loop iteration;
- falling into a label: falling out of a block, free.

`MIR.md` guarantees that every path reaches a label with the same operand
depth (0 except at the join labels of an `and` / `or` used as a value).
Blocks have no parameters here, so for a depth d > 0 every edge stores the
d values into scratch locals and the label reloads them. Code after an
unconditional `jump` / `return` up to the next label is dead and is not
emitted (wasm would otherwise have to validate it in its polymorphic
stack state). A real structuring pass (loops to `loop`, if/else to `if`)
would remove the `br_table` per iteration and the deep nesting; the
lowerer's shapes (MIR.md "Shapes") are regular enough for it, but it was
not needed for correctness and is left for later.

## Results

`check_wasm.ps1` of 2026-12-02 (Windows 10, Node 22, interpreter
`.scratch\bin-wasm\tigr.exe`): `SUMMARY programs=23 pass=23 fail=0`;
the 23 programs compile in one interpreter run in 1.2 s.

| Program | Verdict | Oracle | Exit | Module bytes |
|---|---|---|---|---|
| `test_basic` | PASS | tigr run | 0 | 2,931 |
| `test_control_flow` | PASS | tigr run | 0 | 3,036 |
| `test_nested` | PASS | tigr run | 0 | 3,125 |
| `test_strings` | PASS | tigr run | 0 | 3,036 |
| `test_lists` | PASS | wasm_expected_test_lists.txt | 0 | 3,104 |
| `test_classes` | PASS | win_expected_test_classes.txt | 0 | 3,107 |
| `test_dicts` | PASS | tigr run | 0 | 3,208 |
| `win_test_beyond` | PASS | win_expected_win_test_beyond.txt | 0 | 4,122 |
| `win_test_calls` | PASS | tigr run | 0 | 3,214 |
| `win_test_dicts2` | PASS | tigr run | 0 | 3,483 |
| `win_test_floordiv` | PASS | tigr run | 0 | 3,316 |
| `win_test_forloops` | PASS | tigr run | 0 | 4,057 |
| `win_test_in` | PASS | tigr run | 0 | 3,850 |
| `win_test_loops` | PASS | tigr run | 0 | 3,482 |
| `win_test_objects` | PASS | tigr run | 0 | 3,660 |
| `win_test_slices` | PASS | tigr run | 0 | 3,717 |
| `win_test_strings2` | PASS | tigr run | 0 | 3,277 |
| `win_test_strops` | PASS | tigr run | 0 | 4,134 |
| `win_test_trap` | PASS | tigr run | 70 (`trap: index out of range`) | 2,992 |
| `win_test_trap_div` | PASS | win_expected_win_test_trap_div.txt/.exit | 70 (`trap: division by zero`) | 2,940 |
| `win_test_trap_key` | PASS | tigr run | 70 (`trap: key not found`) | 3,012 |
| `win_test_typed` | PASS | tigr run | 0 | 4,822 |
| `wasm_test_control` | PASS | tigr run | 0 | 5,155 |

Sizes: a module is about 2.9 KB at minimum, nearly all of it the runtime
(code section 1.9 KB) plus the `name` section; the largest test is 5.2 KB.
Every module instantiates under Node (validation happens at
instantiation; a validation error would be status 134 and a FAIL).

### The back end compiled by itself

`wasm_module.tg` + `wasm_runtime.tg` + `wasm_codegen.tg` (concatenated,
`from` lines dropped) plus a small entry that builds a module for a fixed
MIR program and prints its bytes: 0 type errors in the self-hosted front
end, 9,325 MIR instructions, all supported; the result is a 33,150-byte
module (138 functions). Run under Node, the back end-as-wasm prints the
same 2,954 lines as the interpreted back end, byte for byte, and the
module it produced runs (`42`, `hi`). (Measured by hand with
`.scratch\wasm\bb_make.ps1`; not part of the check script.)

### Stretch: the front end as wasm (`-SelfHost`)

The input of the compilation is `pipeline_v2.tg` up to its `def main()`,
its own text as the string constant `SELFHOST_SOURCE`, and
`tests/win_selfhost_main.tg`, exactly the module the Windows `-SelfHost`
check builds (the embedded source stands in for file input, which the
back end does not have yet). Run of 2026-12-02:

- compiled by the interpreted chain to `frontend.wasm`: 177,212 bytes
  (40,875 of code, the rest is mostly the 120 KB string literal in the
  data segment), 193 functions, 14,833 MIR instructions, every one
  supported; 557 s under the interpreter (nearly all of it lexing the
  embedded literal, see `README_WIN.md` on `s[i]`);
- run under Node 22 it lexes, parses, type-checks and lowers the 120 KB
  of `pipeline_v2.tg` and prints 14,741 MIR instructions, 189,965 bytes,
  **identical byte for byte** to the interpreted front end's output
  (sha256 d0de5bda40e8b1b0...), exit 0, in 13.2 s wall time.

`SELFHOST-OK frontend`. The front end of the compiler runs in a
WebAssembly engine; the same module loads in the browser page (output into
the `<pre>`; it prints about 190 KB).

## What is missing

1. **I/O.** `sys_argv` and `call fs.*` are rejected
   (`unsupported MIR instruction`), as in the Windows back end. For wasm
   these become host imports (`args_get`-style argv, file read/write); in a
   browser they would map to fetched or user-picked files.
2. **Run time.** No garbage collection or free (bump allocator only;
   lists and dicts that grow leave their old store behind); one object slot
   per field name of the whole program; linear-scan dicts; no check for a
   field access on `None` (it reads near address 0 instead of trapping);
   `print` is one host call per line (no buffering).
3. **Control flow.** Dispatch-loop method (above); a structuring pass would
   make loops cheaper and the nesting shallower.
4. **For the UI toolkit (DaomaiUI, ADR-0019) on a canvas**, the host
   interface needs at least:
   - `present(ptr, w, h)`: hand a w x h RGBA8 framebuffer in linear memory
     to the host, which `putImageData`s it onto a `<canvas>`;
   - an event queue: `poll_event(ptr) -> kind` filling a fixed record
     (pointer x/y/buttons, key code, text input, resize, wheel), fed by
     DOM listeners in the host;
   - `now_ms() -> i64` for animation and timers, and a frame callback: the
     module exports `frame()` and the host calls it from
     `requestAnimationFrame` instead of running one long `_start`;
   - later: clipboard, fonts (or glyph rasterising in Tigr), file pickers.
   On the language side the self-hosted front end does not yet accept what
   such code is written with (`README_WIN.md` "Language subset", `MIR.md`):
   sized integers (`u8`, `u32`, `u64`) and `int(x)` conversions, bit
   operators (`&`, `|`, `^`, `<<`, `>>`) and `**` (pixel packing, blending),
   floats and `/` (layout, anti-aliasing; wasm has `f64`, the MIR has no
   float type), tuples, f-strings, default and keyword arguments, nested
   functions / lambdas (callbacks), exceptions, inheritance (widget
   hierarchies), dict keys other than `str`, string and dict methods, and
   module merging (`from x import y` is an error; the toolkit is many
   modules). A byte buffer type (or `list[u8]` with byte loads/stores)
   would be needed for a framebuffer that is not 8 bytes per pixel.
