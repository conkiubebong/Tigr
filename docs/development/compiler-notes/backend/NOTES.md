# Native code generation notes (crates `tigr_backend`, `tigr_backend_cranelift`, `tigr_rt`, `tigr_math`, `tigr_link`)

ADR-0007: Cranelift behind `Backend::compile(module, target, options) -> ObjectArtifact`; Windows x64
is the only target that is linked and run; kernel32-only runtime; system linker. ADR-0009: one
shared `pow`; driver codes `E0903`/`E0904`; runtime-internal failure status 71.

## Dependency order

```
tigr_backend (zero deps: Target, ObjectArtifact, TrapSite, BackendError, rt_abi)
tigr_mir, tigr_span, cranelift-* <- tigr_backend_cranelift (the ONLY crate with third-party crates)
tigr_math (zero deps, no_std: pow, vendored from musl) <- tigr_rt, tigr_eval
tigr_fmt, tigr_math <- tigr_rt (no_std runtime; built as an image by tigr_link/build.rs)
tigr_backend <- tigr_link (embeds the runtime image, finds ld/LLD, links, PE import reader)
all of the above <- tigr_cli (build, run, dev demo)
```

## Runtime ABI (`tigr_backend::rt_abi`)

The Linux x86-64 bootstrap runtime writes signed integers and byte strings
directly to stdout with Linux syscalls. It retries interrupted and partial
writes. The buffered output and trap diagnostics described below apply to
the Windows runtime.

Linux bootstrap allocations use anonymous mappings with a private length
header. List storage grows separately from its stable three-word header.
The heap routines live in `tigr_rt_linux/heap.s`.
The Linux entry point also passes the argument count and vector in SysV
argument registers. The self-host bridge converts them only for programs
that use `sys.argv`.

Bootstrap objects store a one-based class tag before their eight-byte field
slots. Member names survive IR optimization as part of the internal operation
name. The bridge resolves them by receiver tag during native lowering.
Block-local forwarding keeps original value definitions until the
whole-function dead-code pass can account for successor-block uses.
Typed bootstrap string equality uses `tigr_rt_str_eq` on the two byte
buffers. Logical negation compares the scalar condition with zero.
Bootstrap string slices normalize signed code point bounds, locate the
corresponding UTF-8 byte boundaries and copy the span to a new string box.
String indexing shares the boundary scan and span copy, with a checked
negative-index adjustment and a bounds trap before copying.
Bootstrap string boxes store the byte and code point counts before their
UTF-8 payload. Constants, argument strings, concatenation and slices all
populate both counts. Equal counts identify ASCII and skip boundary scans.
The bootstrap bridge generates a single-threaded bump allocator for the
process-lifetime string boxes, object headers and collection headers. It
aligns small allocations to 16 bytes and keeps the freeable list backing
storage on the mmap allocator.
IR serialization divides the string-fragment list into halves. This
bounds recursion depth and avoids constructing all progressively larger
output prefixes in the process-lifetime allocator.
The Tigr frontend shares argument emission across direct, member and
indirect calls. The IR reader rejects member and indirect calls with
insufficient operands.
Native lowering compares annotation names by string content, including
parameter types and field types read out of metadata lists.
Augmented field assignments keep a typed list of right-hand instructions so
the self-compiled parser can increment its cursor.
The Tigr ELF writer emits one read-execute load segment and a non-executable
stack declaration. Its bootstrap-only byte output packs an integer list and
validates every element before sending the buffer to stdout.
The Tigr x86-64 backend emits a checked operand stack and frame-relative
local slots. Its integer print instruction uses Linux syscalls directly.
The wire input is newline-separated instructions with optional function
markers. The backend resolves rel32 branches within each function and
patches calls after laying out the whole image. Calls pass arguments on
the stack in source order, copy them into assignable callee slots, and
return one machine word in `rax`. This is an internal ABI.
String literals use read-only inline boxes with byte and code point
counts. The emitter validates base64 and UTF-8 before inserting the box.
Linux string printing writes the box payload and a newline via syscalls.
Native concatenation maps a writable string box and copies both UTF-8
payloads. Comparisons use unsigned UTF-8 byte order with a length tie-break.
The native span template shares copying between indexing and slicing.
It skips the boundary scan for ASCII and otherwise finds both UTF-8
boundaries in one pass.
The Tigr backend emits list allocation, indexing, append, and
zero-argument pop against the Linux list ABI. A list header contains the
backing pointer, length, and capacity. Each element occupies eight
bytes. The emitter copies the relocation-free prefix of `heap.s` from
`linux_bootstrap_runtime.tg` and resolves helper calls as rel32 fixups. The produced
executable uses Linux syscalls for backing store allocation and growth.
When IR uses `sys_argv`, the emitted entry reads argc and argv before
creating its stack frame. The Linux `argv` helper builds the shared list
once and the generated code reserves `r15` for its address.
Bootstrap dictionaries use the list header and 16-byte entries containing
a string pointer and a value word. Lookup scans the entries and compares
both byte length and content. Assignment overwrites a matching value or
appends an entry through the heap helper. A missing lookup returns zero,
matching the bootstrap IR bridge.
Signed division and remainder use the x86-64 `idiv` sequence and map a
zero divisor to the bootstrap exit-70 trap. Boolean negation flips the
normalized zero-or-one value.
Every label and branch boundary has an empty operand stack, and locals
are initialized in the straight-line entry prefix.
Bootstrap string ordering compares unsigned UTF-8 bytes and uses length
to break a prefix tie. List and dictionary length share the same layout slot.
The bootstrapped MIR lowerer uses typed AST dictionary bindings to select
these collection operations rather than generic calls.
The bootstrap uses the Linux runtime list ABI for zero-argument `pop()`
and loads the removed value from the returned slot immediately.
The Tigr pipeline uses its own string-list lookup to recognize keywords
and classify locally tracked names.

- Entry `tigr_start` (runtime) calls `tigr_main` (generated), flushes stdout, `ExitProcess(0)`
  (or 70 when that flush fails).
- Output: `print_begin(loc)` once per `print`, then `write_int/float/bool/none/str`: one call per
  value, `write_str(sep)` between, `write_str(end)` last. Stdout is buffered (4 KiB) and flushed at
  termination and before any trap/exception report.
- Traps: `tigr_rt_trap(msg, loc)` or `trap_begin` + `write_*` + `trap_end(loc)` (assert with a
  message; text escaped `\n` `\r` `\\`). `loc` = `<path>:<line>:<column>`. Exit 70.
- Exceptions: `tigr_rt_raise(type, msg)`, exit 1.
- Numeric helpers: correctly rounded int `/`, float `//` and `%` (own `fmod`/`floor`), int `**`
  and float `**` (both trap themselves; float `**` is `tigr_math::pow`, the function the
  evaluator calls), exact int/float comparison (-1/0/1/2=NaN), `range` length, `str ==`.
- `rt_abi::LOCATED` = the routines whose last two parameters are a location: `print_begin`, `trap`,
  `trap_end`, `int_pow`, `float_pow`. They can only be called through `FnEmitter::call_located`.
- Exit statuses: 0, 1 (uncaught exception), 70 (trap, everywhere), 71 (failure inside the runtime:
  `internal error: <message>`; always a defect of Tigr). The compiler's own internal error is 2.
- `tigr_rt_overflow_probe(a, b) -> a + b` is not part of what compiled programs use: it is a plain
  `+` in the runtime's own code, called only by the demos `rtadd` and `rtoverflow`, and is the probe
  of the overflow-check test (see "Rules").
- Adding a routine: constant + `RUNTIME_SYMBOLS` (+ `LOCATED` if it takes a location) in `rt_abi`,
  signature in `emit.rs` `runtime_signature`, `#[no_mangle] extern "C"` in `tigr_rt/src/ffi.rs`,
  logic in safe code (`state.rs`, `num.rs`).

## Writing standard output (type system §8.1 "Write failure", FU-07)

- `state::Streams` is one write *attempt* (`Option<usize>`); `state::write_all` continues a short
  write from the first unwritten byte and treats "no progress" and "more than requested" as failure.
  No byte is written twice; the buffer never exceeds its capacity (it is emptied on every path).
- A failed write of program output: stderr `trap: write to stdout failed` + ` --> <location of the
  most recent print>`, exit 70. The failure is returned as `state::Stop` and the FFI layer exits.
- The flush before normal exit and before an uncaught-exception report is such a write: on failure
  the write-failure trap replaces the outcome. The flush before another trap's report may fail
  silently. Writes to stderr are best effort: never an error, never a status change.
- Tests: `state::tests::fault_injection_at_every_stdout_call_index` (fail, zero, short at every
  call index); natively `tigr_cli/tests/native_security.rs` (stdout or stderr connected to a pipe
  whose read end is closed before the program starts).

## Defined behaviour only (type system §8.1 "Lowering obligation", FU-06)

Every check is an explicit compare-and-branch to a cold block inside the operation's own lowering
(`emit.rs`), independent of the MIR guards (`tigr_link/tests/end_to_end.rs` compiles MIR with no
guard in front of each operation). The instructions with trapping, masked or otherwise
input-dependent behaviour, checked against the instruction definitions of **Cranelift 0.138.0**
(`cranelift-codegen-meta/src/shared/instructions.rs`); review this table at every version bump:

| Cranelift instruction | Its behaviour in 0.138 | Where used | Guard that keeps it defined |
|---|---|---|---|
| `sdiv` | traps on divisor 0 and on `MIN / -1` | int `//` | divisor 0 raises first; `MIN // -1` traps (Tigr's message) first |
| `srem` | traps on divisor 0 | int `%` | divisor 0 raises first; a divisor of -1 is replaced by 1 (same remainder 0), so `MIN % -1` never reaches it |
| `ishl`, `sshr` | count taken modulo 64 | `<<`, `>>` | negative count raises first; `<<` passes a count in `0..=63` and handles `>= 64` explicitly (0 for `0 << n`, else trap); `>>` clamps the count to 63 |
| `fcvt_to_sint` | traps on NaN and out of range | **not used** | — |
| `fcvt_to_sint_sat` | defined for every input (saturates, NaN → 0) | `int(float)` | NaN raises and out-of-range traps before it, so saturation never shows |
| `sadd_overflow`, `ssub_overflow`, `smul_overflow` | wrap and return an overflow flag | int `+ - *` | the flag branches to the trap |
| `ineg` | wraps on `MIN` | unary `-`, `abs` | `MIN` traps first |
| `iadd`, `iadd_imm` (plain) | wrap | loop counters (`CounterDec`, `CounterAdvance`), floor adjustment | wrapping is the specified behaviour there (docs/mir.md §4) or cannot overflow |
| `fadd fsub fmul fdiv fneg fabs fcmp fcvt_from_sint` | IEEE-754, never trap | float arithmetic | float `/` raises on a zero divisor first (Python semantics, not a backend matter) |
| `load`, `store` | trap on a bad address unless flagged `notrap` | module-level variables only | address = symbol of a data object of the image; see "Memory flags" |
| `stack_load`, `stack_store` | in-frame accesses | `bigframe` demo only | frame is probed |
| `trap` (user code 1) | unconditional | after a call of a routine that never returns | unreachable |
| `call` | — | functions and runtime routines | — |

`ObjectEmitter::define_function` enforces the trap part mechanically: in the final machine code
only the trap codes of guarded instructions may appear (`user1`, `int_divz`, `int_ovf`;
`heap_oob` only with the memory-flag switch off); any other record is an internal compiler error.
No libcall is emitted (float `**` is a runtime routine, not Cranelift's `pow` libcall).

## Location table (type system §8.1, SR-CB-013)

- Each located call gets a site number (carried as the call instruction's Cranelift source
  location) and its location text is recorded under that number.
- After layout, `define_function` walks the relocations of the final machine code: every reference
  to a located routine must lie in a code range that carries a site number of this function, and
  the same relocation kind may not occur twice under one number (one call = one relocation on
  x86-64, a page + offset pair on AArch64). Violations are internal compiler errors (exit 2).
  Entries whose call was removed as unreachable are dropped.
- The table is `ObjectArtifact::trap_sites` (`function`, `offset`, `routine`, `location`), in code
  order per function. The text printed by a trap is the location argument of the same call, taken
  from the same record, so table and report cannot disagree.

## Memory flags (type system §8.1 "No unproven optimization facts")

One class only: `notrap` + `aligned` on loads/stores of module-level variables
(`FnEmitter::global_access_flags`). Proof: the address is the symbol of a zero-initialized data
object of the same image, defined with 8-byte alignment and 8 bytes per component, and every
offset used is `8 * k` with `k` below the component count. Switch:
`CompileOptions::proven_memory_flags` (default `true`; `false` emits no flag). No `readonly`,
`can_move` or alias-region fact is emitted anywhere; there is no ownership-derived alias fact yet.

## Stack probes (type system §8.1 "Stack probing", SR-CB-014)

- `enable_probestack=true`, `probestack_strategy=inline`, `probestack_size_log2=12`: no `__chkstk`
  and no probe symbol to resolve (an unresolved symbol would fail the link, never be skipped).
- Windows x64 is the only target where probing is run-tested. On every other target a function
  whose frame exceeds 4096 bytes is refused: `BackendErrorKind::FrameTooLarge` → `E0501`.
- Evidence: `bigframe` (1 MiB frame) prints `7`; the negative control
  `demo::compile_demo_without_stack_probes` crashes with an access violation (0xC0000005) and
  prints nothing; unbounded recursion with a small and with a multi-page frame ends with the
  platform's stack-overflow status and runs no further user code (`native_security.rs`).

## Rules

- `unsafe` only in `tigr_rt/src/ffi.rs` (crate lints: `unsafe_code = deny`, allowed on that
  module), each operation with a `SAFETY` comment. The image is `no_std`, `panic=abort`, fat LTO;
  `memcpy`/`memset`/`memcmp`/`bcmp`/`memmove` and a `rust_eh_personality` stub are defined there.
- Overflow checks in the image (diagnostics-and-cli §4.1, SR-CB-007): `build.rs` calls rustc
  directly, so the workspace profiles (`overflow-checks = true`) do not reach `tigr_rt`,
  `tigr_fmt` and `tigr_math` inside the image; the one flag list in `build.rs` carries
  `-C overflow-checks=on` for all three. An overflow in runtime arithmetic is a panic → `internal
  error`, status 71. Proof: `tigr_link/tests/end_to_end.rs`
  `the_runtime_image_panics_on_arithmetic_overflow_instead_of_wrapping` (`rtoverflow` exits 71;
  without the flag it prints the wrapped value and exits 0; `rtadd` is the control). Wrapping on
  purpose is spelled `wrapping_*` (`tigr_math/src/pow.rs`, `num::fmod`); never remove the flag to
  silence a panic.
- Runtime image build failure is a build error on Windows hosts (never a silent compiler without
  a runtime). The image is reduced to the needed `compiler_builtins` members by reading COFF
  symbol tables in `build.rs`.
- Linking: `ld -nostdlib -s --gc-sections --subsystem console --dynamicbase --nxcompat
  --high-entropy-va --no-insert-timestamp --stack 0x200000 -e tigr_start program.o rt*.o
  -L <toolchain lib> -lkernel32 -o program.exe` (`tigr_link::LINK_FLAGS`, `STACK_RESERVE_BYTES`).
  The linker runs **inside** the scratch directory with relative file names: no scratch, source
  or output path is on its command line (GNU ld cannot open paths outside the ANSI code page, so
  a non-ANSI `%TEMP%` used to break every build). Image properties are explicit, never a linker
  default: ASLR + high-entropy VA + NX, 2 MiB stack reserve (LLD's default differs from GNU ld's),
  zero timestamp (same program + same compiler = same bytes). Tests: `end_to_end.rs`
  (`every_demo...` reads the PE header, `linking_the_same_program_twice_gives_the_same_bytes`),
  `tigr_cli/tests/build.rs` (non-ANSI temporary directory).
- Linker discovery never uses the current directory: `TIGR_LINKER` and `TIGR_TOOLCHAIN_ROOT` must
  be absolute, relative `PATH` entries are skipped, and on Windows only an `.exe` is accepted (a
  `.cmd`/`.bat` would go through `cmd.exe`). `Linker::path` is always absolute. Arguments are always
  an argument vector. Tests: `tigr_link` unit tests on `find_linker_in`; `tigr_cli/tests/build.rs`
  (planted `ld.exe` in the working directory, batch file).
- Scratch directories (`ScratchDir`) and the staging file next to the output have a 64-bit
  unpredictable name part and are created with create-new semantics (`create_dir`, `create_new`):
  an existing entry is never adopted, written through, renamed or removed. The output is replaced
  by a rename of the staging file, only on success. No linker: `E0903`. Link step failed (linker
  message as a note) or output not writable: `E0904`.
- ONO-0058 (directive 15): the **default output path is Tigr's own PE writer** (`tigr_imagewriter`,
  productionised from the ONO-0038 PoC), so `tigr build`/`run` need **no external linker**. The
  system linker is only a fallback. `tigr_link::produce_executable(artifact, output, mode)` is the
  entry point; `LinkMode::Auto` (default) uses the own writer and falls back to `ld`/LLD only when
  the writer reports it cannot emit a construct (`Unsupported`: COMDAT, weak externals, common
  symbols, TLS — none of which the G1 Cranelift + kernel32-only runtime objects use, so no G1 build
  falls back). `tigr build --linker ld` forces the system linker, `--linker own` forces the writer.
  The own-writer path consults no `PATH`/`TIGR_LINKER`/`TIGR_TOOLCHAIN_ROOT` and starts no process;
  the image is deterministic (zero timestamp, real checksum), kernel32-only, DYNAMIC_BASE+NX_COMPAT+
  HIGH_ENTROPY_VA with a `.reloc` directory. `tigr_imagewriter` is `#![forbid(unsafe_code)]`,
  zero-dependency, bounds/overflow-checked (hostile objects error, never panic/hang — `tests/mutation.rs`
  plus the no-panic lints); it rejects anything outside what Tigr's own objects need rather than
  guessing. Own-writer end-to-end: `tigr_link/tests/own_writer.rs` (kernel32-only, determinism, runs).
- `tigr_math::pow` is vendored source (musl 1.2.5, MIT, from Arm optimized-routines): do not edit
  `tables.rs` by hand (`tools/gen_tables.py`), keep the operation order of `pow.rs` as in the C
  source, and re-run the CPython/exact differential after any change
  (`tests/gen_pow_oracle.py` + `TIGR_POW_ORACLE`).
- `"codegen":true` in the capability manifest is tied to `tigr_cli/tests/native_conformance.rs`
  (all execution cases build, run and equal `tigr dev eval` byte for byte; the count is asserted).

## Not done here

- No command-line spelling for the memory-flag switch (the specs name no flag); it is a
  `CompileOptions` field.
- `E0501` has no source span (the MIR has no span per function); unreachable for Windows x64.
- Executables are about 67 KB with the own writer (ADR-0009 expected growth; size work is tracked
  separately). The ld-linked build of the same program is a little larger (e.g. `add`: 67072 B own
  writer vs 68096 B ld).
- Stack exhaustion (G1): the process ends with the platform status (`0xC00000FD` on Windows x64,
  asserted in `native_security.rs`) and whatever is still in the 4 KiB stdout buffer is lost
  (`print("before")` followed by unbounded recursion prints nothing). Type system §8.1 allows it;
  the checked stack trap planned for G2 must flush first. The reference evaluator reports
  `trap: stack overflow` (status 70) instead, so no conformance case may depend on this.
- The runtime's panic handler does not flush stdout either (it must not touch a possibly
  inconsistent state): after an internal runtime panic (status 71) buffered output is lost.
- LLD is accepted by the linker driver but was never run on the bootstrap host (only GNU ld is
  installed): the flag list is written for both, the LLD path is untested.
- A `kernel32` import library outside the ANSI code page (the toolchain's own directory, passed
  as `-L`) is still out of reach for GNU ld; only the scratch, source and output paths are safe.

## Tuples and fixed arrays (ONO-0070)

- `AggClone` allocates a block of the layout and copies component by component (no memcpy libcall).
- `IndexGet`/`IndexSet` (`array_element`): one unsigned compare `index >= N` traps `index out of range`
  (so a negative `int` and a huge `usize` are out of range too), address = handle + index * stride, the
  stride being the distance between element 0 and element 1 of the layout (O(1) in the array length).
- `FixedBinOp::MulHigh`: `smulhi`/`umulhi` for 64-bit, extend-multiply-shift for 8/16/32; 128-bit is
  rejected by the verifier (its 256-bit product is not built).
## Lists (ONO-0072, `docs/lists-g2.md`)

- A list handle is the address of a 24-byte header `{ data @0, len @8, cap @16 }` (zeroed by
  `tigr_rt_alloc`); the element block grows in the runtime with `HeapAlloc`/`HeapReAlloc`
  (`tigr_rt_list_reserve/_push/_pop/_slot`, all in `rt_abi::LOCATED`: a failure traps with the source
  location). The generated code only loads/stores the element components at the address the runtime
  returns (`element_layout`: components aligned to their own size, stride rounded to the alignment).
  The header layout is a contract between `tigr_rt::ffi::ListHeader` and `mir.rs`.
- `drop_value` of a list is a Cranelift loop over the elements (index order) when they are owned, then
  `tigr_rt_free` of the block and of the header. The image now imports `HeapReAlloc` (kernel32 only).
- `tigr_cli/tests/lists_native.rs` is the native-vs-`dev eval` differential for lists (own writer,
  kernel32-only imports, traps with locations, exactly-once drops).

## List element access (ONO-0404)

- `list_slot` (every `ListGet`/`ListReplace`) is inline: one unsigned compare `index < len`, then
  `data + index * stride`. Out of line (cold blocks): an `int` index from the end is resolved as
  `index + len` (in range exactly for `-len <= index < 0`), and whatever is left calls
  `tigr_rt_list_slot` only to report the trap, followed by `trap` (the routine cannot return for such
  an index). No call returns into the hot path, so nothing in a loop is kept across a call. The
  arithmetic must stay equal to `tigr_rt::list::slot_index`; change both or neither.
- `MirModule::list_hoists` (`ListHoist`): per function, loops in which the optimizer proved that
  the length and the element block of some list locals cannot change. The backend checks the shape
  (header not the entry block and without parameters, blocks in range, no edge from outside to a
  block other than the header, every local a list; anything else is a `BackendError`), routes each
  edge that enters the loop through a new block that loads `len` and `data` once, and uses those
  in `list_slot` and `ListLen` inside the loop. It cannot check the promise itself: that is
  `tigr_cli/src/mir_loop_opt.rs` (`keeps_heap_shape`, a list of named operations; a new MIR
  operation is not in it and therefore disables the facts for loops that contain it). Pass `&[]`
  for no facts.
- `mir_loop_opt` runs after every `mir_opt` pass: field reads out of loops, loop rotation (the
  loop test is repeated in each latch; a MIR temp is then assigned in two places, which the backend
  does not mind because every local is a Cranelift variable), list facts. Nothing may run after it
  that assumes single assignment of temps.
- `promote_loop_globals` (module-level variables in locals across a loop) lives in `mir_loop_opt.rs` too
  and is called from the middle of `mir_opt`: natural loops under `keeps_heap_shape` only, loads in
  the preheader, a variable the loop stores is written back in a block on **every** exit edge, a
  variable it only reads is never written. Never write back in a block that paths around the loop
  also reach (ONO-0407: that zeroed the variable). Tests: `tigr_cli/tests/native_loop_globals.rs`.
- `TIGR_DUMP_CLIF=<text>` on `tigr build` prints the Cranelift IR and the final machine code of
  every function whose symbol contains `<text>` (`_` matches all); `TIGR_DUMP_OPTMIR` prints the
  MIR after the loop passes with the `list hoist:` facts.
- Parity tests: `tigr_cli/tests/native_list_access.rs` (run vs build, including every case in
  which the facts must not apply); malformed facts: `tigr_link/tests/end_to_end.rs`
  `a_malformed_list_hoist_is_refused`.

## ONO-0500: bulk raw memory copies

The self-hosted Windows stack and SSA backends call the same leaf routines for
the unsigned bulk mem operations. The routines check the raw address, count,
and list range before copying. Reads update existing list slots and writes
truncate using the scalar FFI store encoder. The MIR interpreter reports these
calls through its existing native-only FFI diagnostic.

## Self-hosted Win32 C strings (ONO-0501)

`mem.cstr(s)` returns a raw address to a fresh UTF-8 buffer with a NUL byte.
`mem.wstr(s)` returns a raw address to a fresh UTF-16LE buffer with a NUL unit.
The caller releases either address with `mem.free`. The helpers use the encoders in
`compiler/runtime/utf.tg` and the existing native memory operations on both back ends.
The MIR interpreter does not execute these memory operations.

## Linux ELF64 self-hosted native bootstrap (ONO-0264)

The bootstrap emitter also accepts generic `len` and `subscript_get` records
by routing collection values through the native list ABI.
Loop labels emitted by the bootstrap lowerer carry their own `while_` or
`for_` suffix. Native `break` and `continue` resolve to the matching
end or start label while emitting rel32 jumps.
The bootstrap object slice uses a fixed allocation and a one-word field at
offset eight. Constructor calls insert the allocated object below the
argument stack, invoke the generated Class.__init__, and return the
object handle. This is the first step toward tagged multi-field dispatch.
The current fixed layout assigns offsets 16 and 24 to the bootstrap
`offset` and `items` fields, respectively, while `value` remains at
offset 8. Two-argument constructors shift the operand stack before
invoking the initializer.
## Self-hosted SSA tail calls

- The SSA builder reuses the current frame for direct self calls followed by a return, or
  by `pop; none; return` when the MIR's returns all explicitly return `None`.
- Any instruction between the call and its return suffix prevents conversion. In particular,
  the MIR lowerer places pending tracked drops and `finally` work before the return and
  retains exception checks at may-raise call sites. Instance methods keep their per-call
  receiver check.
- Use `--ssa-no-tco` to disable this optimization alone.
