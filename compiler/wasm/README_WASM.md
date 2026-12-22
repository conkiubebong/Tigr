# The WebAssembly target of DaoMai (`wasm32`)

`daomai build app.tg --target wasm32 -o app.wasm` (or the shorter
`daomai build app.tg --web -o app.wasm`) turns a Tigr program into a WebAssembly
module that runs in a browser page or under Node.js. It is a normal target of the compiler:
it is listed by `daomai target list`, it uses the same module search (`--path`, the project
`modules/` folders, installed modules) as the other targets, and `daomai run` is unchanged.
Every byte of the module is written by Tigr code; no Binaryen, wabt or Emscripten.

```
app.tg
  -> front end (lexer, parser, type checker, ownership check, lowering)   compiler/pipeline/
  -> typed MIR                                                             compiler/MIR.md
  -> + the MIR of the run time, compiler/runtime/wasm_rt.tg, compiled by the same front end
  -> wasm_program.tg  first pass: functions, classes and their layout, externs, callbacks
     wasm_emit.tg     the method, fixed-width integers, checked arithmetic
     wasm_body.tg     one instruction at a time, blocks and loops, constructors, dispatch
     wasm_codegen.tg  the two passes, tables, imports, exports, memory, data
     wasm_module.tg   LEB128, sections, the module bytes
  -> app.wasm
  -> host/tigr_web.js (browser, or Node through host/run_node.mjs)
```

## Quick start

```powershell
daomai build app.tg --target wasm32 -o app.wasm
node compiler/wasm/host/run_node.mjs app.wasm [arguments]          # Node.js 22
node compiler/wasm/host/serve.mjs                                  # then open
#   http://127.0.0.1:8080/compiler/wasm/host/index.html?wasm=/app.wasm&arg=one   (a browser)
```

`daomai` finds the run time as `runtime/wasm_rt.tg` next to the compiler (the release packages
carry the whole `compiler/runtime` folder as `rt`), or above any `--path` folder.

## Program model: `_start`, events, idle

A page cannot block, so a program does not run to completion in one call. The module has
one entry for the module-level code and one for events:

| Export | Meaning |
|---|---|
| `_start()` | runs the module-level code of the program (imported modules first) and returns |
| `tigr_event(kind, a, b, c)` | any function declared `@callback("C")` is exported under its name; `tigr_event` is the one the host calls for timers, network, input and frames |
| `memory` | linear memory |
| `tigr_alloc(n) -> i32`, `tigr_free(p)` | the allocator of the module, for hosts that hand bytes to the program |

Event handling is cooperative and single threaded: the program registers interest (a timer,
a socket, a request, an animation frame), returns to the host, and is entered again through
`tigr_event` when the thing happens; a callback runs to completion. A host ends when the
program calls `sys.exit` / `tigr.exit`, when a trap happens, or when nothing is pending any
more (no timer, socket, request or frame). This is the model of a cooperative scheduler such
as tigr-task, which never reads a clock: its driver passes the time of the host
(`now_ms`) to `Runtime.advance`, runs `run_ready`, and asks `next_deadline()` for the next
`set_timeout` (`demo/task_demo.tg`).

A callback is kept in the module only when something takes its address. `tigr_web.tg` does that
for `tigr_event` (`callback_address(tigr_event)`).

## The host ABI (module `tigr`)

An import is declared in Tigr as an extern function of the module `tigr`; the name of the
function in the module is the `name=` of the declaration:

```python
@extern("C", dll="tigr", name="set_timeout")
def host_set_timeout(ms: int, id: int) -> None:
    pass
```

Any other host module can be used the same way (`dll="mylib"`); a DLL name that ends in `.dll`,
`.so` or `.dylib` is refused at compile time (`which a WebAssembly module cannot load`).
All parameters of an import are `i32` (the low 32 bits of the Tigr word; a `str` parameter is
two of them, address of its UTF-8 bytes and byte length). The result is `i32`, except that a
declared result of `u64` / `i64` is an `i64` (a BigInt in JavaScript) and `None` has no result.
Floating point math (`math.sin`, `cos`, `exp`, `log`) is `f64 -> f64`.
Intrinsics of the pseudo module `wasm` (`memory_grow`, `memory_size`, `str_data`, `call1`) are
compiled inline.

| Import | Signature | Meaning |
|---|---|---|
| `write` | `(fd, ptr, len)` | bytes to stdout (1) or stderr (2); the host line-buffers |
| `exit` | `(code)` | ends the program; the host unwinds (status 70 is a trap, its message went to stderr first) |
| `console_log` | `(level, ptr, len)` | `console.log` / `warn` / `error` (0, 1, 2) |
| `now_ms`, `now_us` | `() -> i64` | monotonic time since the module started |
| `argc`, `argv` | `() -> i32`, `(i, dst, cap) -> i32` | `sys.argv`; `argv` copies at most `cap` bytes of argument `i` to `dst` and returns its length (-1 when there is no such argument) |
| `math_sin` `math_cos` `math_exp` `math_log` | `(f64) -> f64` | the `fcall` instruction |
| `set_timeout`, `clear_timeout` | `(ms, id)`, `(id)` | after `ms` milliseconds the host enters `tigr_event(1, id, 0, 0)` |
| `ws_open` | `(id, url_ptr, url_len)` | opens a WebSocket (events 2 to 5) |
| `ws_send` | `(id, ptr, len, binary) -> i32` | 0 when sent, -1 when the socket is not open |
| `ws_take` | `(id, dst) -> i32` | copies the oldest received message of socket `id` to `dst` (the size came with the event), returns its length |
| `ws_close` | `(id, code)` | |
| `fetch` | `(id, url_ptr, url_len, body_ptr, body_len)` | GET when `body_ptr` is 0, else POST with those bytes; event 6 when done |
| `fetch_take` | `(id, dst) -> i32` | copies the response body, returns its length |
| `request_frame` | `()` | one `requestAnimationFrame`; event 9 |
| `canvas_init` | `(w, h)` | the canvas `#tigr-canvas` is created if the page has none |
| `canvas_fill_rect` | `(x, y, w, h, rgba)` | `rgba` is `0xRRGGBBAA` |
| `canvas_draw_rgba` | `(x, y, w, h, ptr)` | `w * h` pixels of 4 bytes at `ptr`, `putImageData` |
| `canvas_text` | `(x, y, ptr, len, rgba, size)` | `fillText` |
| `dom_set_text` | `(id_ptr, id_len, ptr, len)` | `textContent` of the element with that id (a `div` is added when there is none) |
| `dom_create` | `(tag_ptr, tag_len, id_ptr, id_len, parent_ptr, parent_len)` | a new element, in `parent` or in `body` |

Events (`tigr_event(kind, a, b, c)`, all `i32`): the host never keeps a pointer into the module
and never allocates in it; data that arrives (a message, a response) is announced with its size
and copied out by the program with the matching `*_take` import into a block it allocated.

| kind | name | a | b | c |
|---|---|---|---|---|
| 1 | timer | id of `set_timeout` | | |
| 2 | WebSocket open | socket id | | |
| 3 | WebSocket message | socket id | byte length | 1 for a binary message |
| 4 | WebSocket close | socket id | close code | |
| 5 | WebSocket error | socket id | | (a close event follows) |
| 6 | fetch done | request id | HTTP status, 0 for a network error | body byte length |
| 7 | key | key code | 1 down, 0 up | |
| 8 | pointer | x | y | buttons |
| 9 | frame | time (ms) | | |

`lib/tigr_web.tg` is the Tigr side: `web_set_timeout`, `web_ws_open`, `web_ws_send`, `web_fetch_get`,
`web_on_frame`, `web_draw_rgba`, `web_dom_set_text` and so on, with callbacks as function values.
Build with `--path compiler/wasm/lib`.

Hosts: `host/tigr_web.js` is a classic script (no build step, works as a `<script>` and with
`require` under Node) with `TigrHost.create(options).run(bytes)`; `host/run_node.mjs` is the Node
host (the global `WebSocket` and `fetch` of Node 22, run in a worker thread with a 256 MiB stack so
that recursion 100,000 calls deep works as it does in a Windows executable); `host/index.html` is a
page that loads a module by `?wasm=URL&arg=...` or from a file picker, shows stdout and stderr, and
forwards keys and pointer events.

## Values, memory and the run time

Every value is one `i64`: ints, bools, `None`, floats as their IEEE bits, addresses. The layouts are
those of the Windows back end (`compiler/MEMORY.md`): `str` is `[tag][byte length][bytes]` with the
tag of the code point count, a list is `[2][length][capacity][slots]`, an object `[4][class id][slots]`
with the slots of its class (base class first), a tuple `[5][n]...`, a closure `[6][table index][K]...`.
`str` indexes by code point; a `bytes` value is a `str` that is indexed by byte.

Linear memory: addresses below 16 are never used; 16..80 the state of the run time (heap pointer,
end of memory, the pending exception, the call depth, the class tables); 128..640 the free lists; 640..2688
the cached one-character strings; then the module-level variables (8 bytes each), the data segment
(string literals with an immortal count word, class tables, dispatch tables) and the heap.

**Allocator (`runtime/wasm_rt.tg`).** A block is an 8-byte size word and a payload of 8 + 16 k bytes (up to
504) or 2^k - 8, so blocks are multiples of 16 bytes and payloads are 8 modulo 16. Sizes have one free
list each; `wrt_alloc` pops, or takes bytes from the end of the heap and calls `memory.grow` (at least a
quarter more) when it is full; `wrt_free` pushes. Reused blocks are zeroed. `mem.alloc` blocks are 16-byte
aligned and `mem.free` returns them. Growing a list or a byte buffer frees the old slot array.

**Counted objects.** The front end counts strings, lists, objects, tuples and closures with `retain`,
`release` and `destroy` (MEMORY.md): the count word sits before the object (0 is one owner, negative is
immortal). The run time follows the protocol of `native/win/gc.tg` exactly: `release` at 0 destroys,
`destroy` runs `__del__` once (an exception raised by it is dropped, a resurrection stops the destruction),
walks the children with the reference masks of `class_refs` / the `REFS` flag of a list, and frees every
block. Memory therefore stays bounded for programs whose garbage is a counted object: a million iterations
of lists, objects, strings and `mem.alloc` blocks end with 128 KiB of memory (`wasm_test_memory.tg`). The
back end also frees the temporary strings of an expression itself (`s = a + str(i) + b` frees the
intermediate concatenations), which the MIR does not release. Cycles leak, as on Windows.

**Control flow.** MIR labels and jumps become `block` and `loop`: a forward jump needs a block that ends
at the label and starts at a statement boundary, a backward jump a loop; blocks that cross are made to
nest by starting the block earlier. The MIR of the front end never jumps into a loop from outside; if it
did the compiler would say `irreducible control flow`. Exceptions are the pending-exception word and the
pad labels of the MIR (`exc_throw`, `exc_check`, `exc_label`, `exc_take`, `exc_match`). Classes: static
calls are `call`, `call_virtual` goes through a per-method table indexed by the class id and
`call_indirect`; closures are table indices.

**Arithmetic.** `int` is checked exactly as in the Windows executables (overflow is `trap: integer
overflow in '+'`, status 70; division and modulo floor; zero divisors are the `ZeroDivisionError` that
ends with status 1 where nobody catches it). The fixed-width types, `wrapping_*`, `saturating_*`, rotates,
`popcnt` / `clz` / `ctz` / `bswap`, byte buffers and `float` use the same instructions and messages. Floats
are `f64` operations on the bits; printing and parsing are the Tigr routines of `compiler/runtime/float*.tg`, so
the text equals the Windows output byte for byte. A call depth of 100,000 is a trap (`trap: stack overflow`).

## What is not available on a page

A construct that a page cannot do is a compile error that names it:

- `fs.*` (files) and the `fs`, `net`, `tigr_db` modules of the standard library (they call kernel32 and
  ws2_32): `unsupported on wasm32: fs.write_text (a page has no file system ...)`, `extern function
  FindFirstFileW is imported from kernel32.dll, which a WebAssembly module cannot load`;
- `@extern("C")` into a DLL and indirect calls of C code (`@extern("C", indirect=True)`);
- a function with more than 1000 parameters.

## Checks

| Script | What it does |
|---|---|
| `compiler/tests/check_wasm.ps1` | every program of `compiler/tests` built for wasm32 and run under Node; stdout bytes and exit status equal the Windows executable of the same compiler; refused programs must say why |
| `compiler/tests/check_wasm_demo.ps1` | the WebSocket echo demo under Node and in a headless Chrome or Edge (DevTools protocol), and tigr-task driven by timers |
| `compiler/tests/check_wasm_modules.ps1` | tigr-json, tigr-bytes, tigr-websocket, tigr-cbor, tigr-url (installed with `daomai install` into a scratch folder) built for wasm32 and compared with the Windows build |
| `compiler/tests/bench_wasm.ps1` | the table below |

## Results (2026-12-12, Windows 10, Node 22.23, Chrome and Edge from the machine)

`check_wasm.ps1`: 403 programs of `compiler/tests`. 356 run with stdout bytes and exit status equal to the
Windows executable (traps with status 70, uncaught exceptions with status 1, the 100,000-call depth
limit, floats, fixed-width integers, byte buffers, classes with virtual calls, closures, exceptions,
`__del__`, sets and dicts, `mem.*`, `sys.argv`); 31 are refused with a message that names the
construct (16 call C code or a Windows DLL through `@extern`, 8 use `fs.*` directly, 6 use the standard
library modules `fs`, `net` and `tigr_db`, which call kernel32 and ws2_32, 1 has a function with 1200
parameters); 16 have no oracle (15 do not build
natively either, 1 crashes the Windows executable on purpose); 0 fail. `wasm_test_memory.tg`: three
million iterations that make and drop lists, objects, strings and `mem.alloc` blocks end with 128 KiB of
linear memory.

Released modules (`check_wasm_modules.ps1`, installed with `daomai install`, output equal to the Windows
build): tigr-json v0.3.1 (`json_probe`, `test_json_value`), tigr-bytes v0.1.0 (`test_unit`), tigr-websocket
v0.3.0 (the frame codec: 11 lengths x 3 opcodes x masked and unmasked, and `test_conn`: its 75 checks
pass in wasm32 while the Windows executable of the same program crashes with an access violation),
tigr-cbor v0.1.0 (`test_cbor`, RFC 8949 appendix A), tigr-url v0.2.0 (`legacy_probe` and the 985-line
`rust_url.tsv` corpus of the WHATWG parser). All compile; none needed a change in the module. tigr-task
(not released yet, checkout) runs under host timers (`demo/task_demo.tg`).

Demonstrations (`check_wasm_demo.ps1`): `demo/ws_echo.tg` opens a WebSocket to `demo/echo_server.mjs`
(handshake and frames by hand), sends `message N` from a timer every 100 ms, checks 20 replies, and
takes 2.5 s; the same module gives the same lines in headless Chrome (DevTools protocol).

Size and speed (`bench_wasm.ps1`, best of 5 runs on a loaded machine: the Windows start-up varies from
90 to 330 ms between runs):

| What | Windows x64 | wasm32 (Node 22) | wasm / native |
|---|---|---|---|
| hello world, module size | 23,552 bytes | 1,546 bytes | |
| hello world, compile + instantiate + run in a warm process | | 0.35 ms | |
| hello world, process start to exit | 90 to 330 ms | 360 to 600 ms (Node, a worker thread with a 256 MiB stack, 170 ms of it) | |
| CPU loop (checked arithmetic, `%`, list read and write, a call), 100 million iterations | 3,683 ms | 4,020 ms | 1.09 |
| CBOR encode + decode, 200 rounds (tigr-cbor), including process start | 144 to 454 ms | 398 to 737 ms | 1.3 to 2.8 |
| size: tigr-json probe | 45,056 bytes | 31,377 bytes | |
| size: tigr-bytes unit test | 59,904 bytes | 53,503 bytes | |
| size: websocket frame codec | 31,744 bytes | 15,925 bytes | |
| size: tigr-cbor test | 94,720 bytes | 76,420 bytes | |
| size: tigr-url corpus (985 URLs embedded) | 406,016 bytes | 378,189 bytes | |

The wasm modules carry only the run-time routines the program reaches (a module without lists has no
list code). The Windows executables include the PE headers and the whole run time.

## What remains

- **Garbage cycles and unreleased kinds.** Memory is bounded for everything the front end counts
  (strings, lists, objects, tuples, closures) and for the temporary strings the back end frees itself.
  Dicts and sets are objects of `runtime/collections.tg`. Cycles leak (as on Windows). A program that keeps
  allocating values the MIR never releases still grows: there is no collector, and the back end only frees
  the temporary strings it can prove are temporaries.
- **`@extern("C")` into DLLs, files, sockets.** Refused. A file API for pages (a virtual file system or File
  System Access) and `net` over `ws_*` / `fetch` are possible with the same ABI: add imports and a
  `fs_wasm.tg` / `net_wasm.tg` next to `fs_posix.tg`.
- **Browser stack depth.** A page has the engine's stack (roughly 10,000 to 50,000 Tigr frames), not 100,000.
  The overflow is `trap: stack overflow` (status 70), the same message, but earlier than on Windows.
- **Math.** `math.sin` / `cos` / `exp` / `log` use the engine's functions; the last digit can differ from the
  C library used by the Windows executable.
- **Reproduce.** `daomai build --target wasm32` needs `runtime/wasm_rt.tg` next to the compiler or above a `--path`
  folder (the release packages copy `compiler/runtime` as `rt`).
