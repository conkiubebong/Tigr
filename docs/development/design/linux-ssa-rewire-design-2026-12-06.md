# Linux backend rewire: off its own ad-hoc path, onto the shared SSA pipeline

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: the MIR comes from `compile_program` in `compiler/pipeline/driver.tg`.

Status: design only, no implementation. Branch `sh/linux-ssa-design`, worktree-local.

## 0. Correction of the task's premise (read first)

The dispatch for this task stated that `linux_x64.tg` "bypasses Tigr's own SSA
pipeline entirely, consuming raw Cranelift-IR JSON text as input instead (a
hidden Rust/Cranelift dependency)". That is **not what the file does**, and the
distinction matters for scoping the real work:

- `compiler/native/linux/x64.tg` (+ `linux_elf.tg`, `linux_runtime.tg`) is
  **pure Tigr**, zero Rust. It parses the exact same flat, line-oriented
  stack-machine MIR text format documented in `compiler/MIR.md` and
  produced by `compiler/pipeline/v2.tg` — the identical input
  `compiler/native/win/codegen/core.tg` (the Windows **stack** back end, the
  `--backend=stack` default) consumes. `win_codegen.tg` itself says so: "the
  idea of a push/pop stack machine over the hardware stack is adapted from
  [linux_x64.tg]" (`win_codegen.tg:13-16`), and `win_x64.tg:11-16` repeats the
  cross-reference. There is no Cranelift and no JSON anywhere near this file.
  `compiler/native/README_WIN.md:1254-1257` documents the actual seam
  (`win_codegen.tg`'s `ssa_backend_function`/`ssa_backend_toplevel` calls,
  `ONO-0431`).
- The genuinely Cranelift-IR-JSON-consuming, Rust-hosted path is a **different**
  pipeline: `crates/tigr_cli/src/self_host.rs` + `crates/tigr_cli/src/ir_bridge.rs`
  (`self_host.rs:1-10`: "Captures the Cranelift IR JSON from stdout... Lowers
  the IR to a Cranelift object via `ObjectEmitter`... Links the object with
  the bundled Linux ELF linker"). This drives `tigr dev self-host-compile`,
  reads `compiler/pipeline/main.tg`'s (not `pipeline_v2.tg`'s) JSON IR
  envelope, and depends on real `cranelift_codegen`, `tigr_backend_cranelift`,
  `tigr_imagewriter::elf_link`, `tigr_rt_linux` — all Rust. This is the
  compiler-dev skill's "self-hosted native-codegen bridge," which the skill
  explicitly documents (§3) as **a separate, deliberately Rust-hosted
  bootstrapping aid**, not the production backend. It is out of scope here:
  rewiring it onto the SSA pipeline wouldn't remove its Rust/Cranelift
  dependency (that dependency is the point of that command), and it already
  consumes a different front end (`main.tg`) than `pipeline_v2.tg`.

So the real, actionable gap — and the one that matches the task's actual
goal ("Linux gets the same optimizations and zero-Rust compliance as
Windows") — is: **`linux_x64.tg` is architecturally parallel to
`win_codegen.tg`'s *stack* back end, not to the *SSA* back end
(`ssa_driver.tg` + `ssa_build.tg`/`ssa_passes.tg`/`x64_mir.tg`/
`x64_regalloc.tg`/`x64_emit.tg`) that Windows also has and defaults off for
(`--backend=stack` is still the default; `--backend=ssa` opts in, ONO-0431).**
Linux has no equivalent opt-in at all today — every Linux function always
takes the one-instruction-at-a-time, byte-template path in `linux_x64.tg`,
so it never gets storefwd/div32/strength-reduction/TCO/rematerialization/
peephole, all of which live only in the `ssa_*.tg` passes and `x64_mir.tg`
selection. Zero-Rust compliance on the Linux side is *already true* for
`linux_x64.tg`'s own MIR-to-bytes path; this design is about optimization
parity, not a Rust-removal, and the "zero-Rust" framing from the dispatch
should be retargeted (if the owner cares about `self_host.rs`/`ir_bridge.rs`
specifically, that is a separate, much larger task: replacing the bootstrap
bridge's Cranelift dependency, not this one).

The rest of this document designs the SSA-pipeline rewire for `linux_x64.tg`
on that corrected understanding.

## 1. What `linux_x64.tg` currently does, and what must be preserved

Evidence is from `compiler/native/linux/x64.tg`, `linux_elf.tg`,
`linux_runtime.tg` as they exist on branch `sh/linux-merge` (not yet merged to
`main`; this worktree's `sh/linux-ssa-design` branch was cut from `main` before
that merge, so these files are not present on disk here — read via
`git show sh/linux-merge:./compiler/native/linux_x64.tg` etc., copies kept
for reference under `.scratch/linux-ssa-design-refs/` in this worktree,
untracked).

- **Input**: the shared flat MIR text (`x64_lower_lines`, `linux_x64.tg:908`):
  splits on `\n`, recognizes `func_begin NAME P1 P2..` / `func_end NAME`
  (`linux_x64.tg:926,948`), and inside a body a closed instruction set —
  `iconst`, `sconst64`, `load`/`store`, `iadd`/`isub`/`imul`/`ifloordiv`/
  `imod`/`ineg`, `cmp_*`, `bconst`, `bool_not`, `jump`/`branch_true`/
  `branch_false`/`label`/`break`/`continue`, `call NAME ARGC`, `return`,
  `list_new`/`list_append`/`list_pop`/`list_index`/`len`, `new_dict`/
  `dict_get`/`dict_set`, `get_attr`/`set_attr`, `str_concat`/`str_index`/
  `str_slice`/`str_eq`.../`print_str`, `call print 1`, `sys_argv`, `none`,
  `pop` (`linux_x64.tg:555-875`). This is a strict subset of the full MIR
  `compiler/MIR.md` documents — no closures/`fn_make`, no classes beyond
  single/multi-field object construction via a synthesized `__init__` call
  (`linux_x64.tg:816-843`), no FFI/`extern_c`, no exceptions, no GC, no
  `--mem-stats`. It is a bootstrap-level subset, materially less complete
  than what `win_codegen.tg`/the SSA pipeline support for Windows.
- **Linux-specific knowledge that must survive any rewire** (this is the
  valuable, non-duplicable part):
  - **Syscall ABI**: raw `syscall` sequences for `mmap`/`write`/`exit` with
    Linux syscall numbers hardcoded as immediates — e.g. `x64_trap_overflow`
    emits `mov edi,70; mov eax,60 (SYS_exit); syscall` (`linux_x64.tg:85-88`);
    `x64_print_i64`/`x64_print_string`/`x64_concat_strings`/`x64_string_span`
    each inline a `write(2)`-retry-on-`EINTR`/short-write loop and an
    `mmap(2)` call with `MAP_PRIVATE|MAP_ANONYMOUS` flags (`linux_runtime.tg`
    uses syscall 9 directly, e.g. `184,9,0,0,0,15,5` = `mov eax,9; syscall`
    at `linux_runtime.tg:18-19` and reused at `linux_x64.tg:318-319,430-431`).
  - **ELF64 image emission**: `linux_elf.tg`'s `elf64_linux_image` — ELF
    identification, one `PT_LOAD` (RX) mapping headers+code at a fixed base
    (`0x400000`) with file offset == virtual offset, plus a `PT_GNU_STACK`
    header (`linux_elf.tg:19-66`). No sections, no symbol table, no separate
    data segment, no relocations — the simplest possible static,
    position-independent-by-construction ELF64 executable.
  - **Linux calling-convention differences from Windows actually used here**:
    argv is read directly off the initial process stack at `rsp` at entry
    (`[rsp]` = argc, `[rsp+8]` = argv[0]) rather than via `GetCommandLineW`
    (`x64_lower_lines:969`, `x64_add_runtime_argv`), process exit is
    `syscall(60, code)` not `ExitProcess`, and I/O is `write(1, buf, len)` on
    fd 1 directly rather than `WriteFile`/`GetStdHandle`.
  - A **from-scratch internal calling convention** for calls between
    Tigr-compiled functions: push-args-on-stack, callee reads them at
    `[rbp+16+8*i]`, cleans up its own frame, caller pops the pushed args
    after `call` returns (`linux_x64.tg:777-800, 844-857`) — a pure stack
    machine, no register-passed arguments at all. This is **not** the same
    internal convention Windows uses (see §3) and does not need to be: it is
    never used to call any real OS API, only Tigr-to-Tigr and Tigr-to-runtime
    calls that this same file also defines, so it is free to differ.

## 2. The SSA pipeline's actual interface (Windows side)

Traced from `compiler/native/ssa/driver.tg`, `win_codegen.tg`,
`win_runtime.tg`, `win_pe.tg`, `x64_mir.tg`, `x64_regalloc.tg`, `x64_emit.tg`,
`win_x64.tg`, and documented in `README_WIN.md:1241-1335` (ONO-0431/0441).

Pipeline (one direction, `ssa_build -> ssa_opt/ssa_passes -> xm_select ->
xra_allocate -> xe_emit`):
```
stack MIR (lines[first:last])
  --ssa_build-->      SSA (SsaFn)            ssa_build.tg
  --ssa_run_passes-->  SSA, optimised          ssa_passes.tg (sccp, range, rotate,
                                                licm, version, inlining, divconst,
                                                cse, thread, mulconst/strength-
                                                reduction, remat)
  --ssa_float_tidy-->  SSA                     ssa_float.tg
  --xm_select-->       machine IR (XmFn)       x64_mir.tg  (instruction selection)
  --xra_allocate-->     allocated machine IR    x64_regalloc.tg (linear-scan)
  --xe_emit-->          bytes, into an X64Asm   x64_emit.tg (encoding via win_x64.tg)
```

**Call sites / contract** (this is what a backend plugs into):
- `ssa_backend_toplevel(ssa: SsaBackend, a: X64Asm, e: WinEnv, lines: list[str]) -> bool`
  and `ssa_backend_function(ssa, a, e, lines, first, last, name, params) -> bool`
  (`ssa_driver.tg:219,314`). Each compiles one function (or the module-level
  code as a parameterless function `@top`) **in place at the assembler's
  current position** and returns `True` on success; `False` means "nothing
  emitted, caller must fall back" (per-function fallback to the stack back
  end, `win_codegen.tg:2184,2196` — `if not ssa_backend_function(...): win_cg_body(...)`).
  A function containing anything the SSA pipeline doesn't yet handle falls
  back individually; this is the **existing, already-proven graceful-partial-
  coverage mechanism** — a Linux port gets it for free if it reuses the same
  driver shape.
- Two objects are threaded through every stage:
  - **`X64Asm`** (`win_x64.tg`) — the shared, ABI-agnostic x86-64 encoder:
    labels, `bind`/`resolve`, byte/word/dword emitters, every instruction
    form `x64_emit.tg` needs. This is already 100% reusable as-is for Linux;
    it knows nothing about Windows, PE, or Win32.
  - **`WinEnv`** (`win_runtime.tg:167`) — the *target* object: RVAs of the
    Win32 IAT import slots (`iat_exit`, `iat_write`, `iat_alloc`, ...), RVAs
    of fixed message strings, and **labels of the runtime routines**
    (`l_fail`, `l_write`, `l_print_int`, `l_alloc`, `l_str_concat`,
    `l_list_new`, `l_dict_get`, ... — ~30 labels). `x64_emit.tg` and
    `win_codegen.tg` call through these labels, never through a hardcoded
    Windows API call directly inside the per-instruction codegen; the only
    place a real Win32 call happens is inside the small set of routine
    *bodies* `win_rt_declare`/`win_rt_emit` (`win_runtime.tg`) generate once.
    **This is the exact seam a Linux target plugs into.**
- Final image assembly: `win_build_image(lines, result: WinBuild) -> list[int]`
  (`win_pe.tg:215`) is the top-level driver — `win_scan` (parses the MIR into
  `WinProgram` tables: functions, globals, strings, classes, FFI), builds a
  `PeImage` (`pe_new`/`pe_add_import`×14 for the Win32 functions used,
  `win_ffi_add_imports` for user `@extern`), constructs `WinEnv` with those
  IAT RVAs filled in, then runs `win_cg_program` (which is where
  `ssa_backend_toplevel`/`ssa_backend_function` get called per function,
  falling back to `win_cg_body` as above), then lays out the PE sections and
  returns the final `.exe` bytes.

**Windows-specific assumptions that are and are not baked into the
shared/reusable layers:**
- `x64_regalloc.tg` (linear-scan allocator) and most of `x64_mir.tg`
  (instruction selection) are **pure CPU-level** x86-64 concerns — register
  classes, interval splitting, encoding — with no OS dependency at all.
  Reusable unchanged.
- The **internal calling convention** `README_WIN.md:1285-1298` documents
  (args 0..3 in rcx/rdx/r8/r9, arg j>=4 on the stack above 32 bytes of shadow
  space, result in rax, r15 reserved, rbp/rsp fixed-frame) is baked into
  `x64_mir.tg`/`x64_regalloc.tg`/`x64_emit.tg` as fixed register uses. It
  happens to equal the real Windows x64 ABI, but **it is only ever used for
  Tigr-function-to-Tigr-function and Tigr-function-to-runtime-routine calls**
  — i.e. it is this backend's own invented internal convention, not an OS
  requirement, exactly as `linux_x64.tg`'s push/pop convention is its own
  invented internal convention (§1, last bullet). **Conclusion: this
  convention does not need to be parametrized for Linux.** Reusing the
  *Windows* register convention verbatim for Linux's internal calls is free
  and correct, because nothing outside the compiled program ever observes it
  (Linux syscalls use their own ABI, called only from inside the small
  runtime-routine bodies, exactly as today's `WriteFile`/Win32 calls are only
  made from inside Windows's runtime-routine bodies).
- The things that genuinely are Windows-specific and need a Linux
  counterpart, all concentrated at the "edge":
  1. **`WinEnv`'s IAT-RVA fields and the runtime-routine bodies that use
     them** (`win_runtime.tg`'s `win_rt_declare`/`win_rt_emit`, and friends
     in `win_sx_*`/`win_ffi_*`/`win_gc_*`) — these call Win32 via the IAT.
     A `LinuxEnv` needs the equivalent routine *labels* (same names ideally,
     `l_fail`, `l_write`, `l_alloc`, `l_print_int`, ... — same **set**, so
     `x64_emit.tg`'s call sites don't need to change at all, only which
     concrete `WinEnv`/`LinuxEnv` instance is passed in) with bodies that
     issue raw `syscall`s instead of IAT calls.
  2. **`win_pe.tg`'s whole image layer** — PE headers, `PeImage`,
     `pe_add_import`, section layout. Needs a Linux counterpart that
     produces an ELF64 image instead, reusing `linux_elf.tg`'s existing
     header-writing code but extended (§4) to lay out the richer set of
     regions (code, read-only string/const data, a writable globals/heap
     region, a class table) that the full SSA-pipeline-driven program needs
     — `linux_elf.tg` today only knows how to map one RX segment with
     everything (including "data") living inline in the executable byte
     stream, which is enough for `linux_x64.tg`'s minimal subset but not for
     real globals (`win_runtime.tg`'s `g_heap`/`g_stdout`) or a GC class
     table (`win_gc.tg`), both of which need writable memory.
  3. **The runtime-routine bodies themselves** (allocator via `mmap`,
     string/list/dict primitives, print, argv) — `linux_runtime.tg` already
     has working, syscall-based versions of a *subset* of these
     (`$rt_alloc`, `$rt_reserve`, `$rt_push`, `$rt_pop`, `$rt_slot`,
     `$rt_dict_slot`, `$rt_argv`) as **hand-assembled raw byte blobs**, not
     emitted through `X64Asm`. They should be ported to `X64Asm`-emitted code
     (so they can live beside `x64_emit.tg`'s own generated code, be
     relocated/labeled normally, and be extended incrementally) rather than
     reused as opaque blobs; the full Windows routine set (`str_repeat`,
     `str_ord`/`str_chr`, `str_contains`, `list_slice`, `list_contains*`,
     `dict_new`/`find`) has no Linux equivalent yet at any level and must be
     written new (syscall-free — pure allocator + memory ops, same as
     Windows's own non-syscall routines, so most of this is actually
     **OS-independent and shareable verbatim** between `WinEnv`'s and
     `LinuxEnv`'s routine bodies; only alloc/free, write/print, and argv
     actually touch the OS).

## 3. Design: a Linux "target" plugged into the existing SSA pipeline

Mirror the Windows structure file-for-file rather than inventing a new
abstraction layer (the pipeline already has exactly one extension point —
swap the env object and the image writer — so a generic "target trait"
would be over-engineering for two targets):

```
compiler/native/
  ssa_build.tg / ssa_opt.tg / ssa_passes.tg / ssa_float.tg   <- unchanged, shared
  x64_mir.tg / x64_regalloc.tg                                <- unchanged, shared
  x64_emit.tg                                                 <- unchanged *interface*;
                                                                   verify no hardcoded
                                                                   WinEnv-only assumption
                                                                   beyond field access
  win_x64.tg (X64Asm)                                          <- unchanged, shared encoder
  ssa_driver.tg                                                <- unchanged signatures;
                                                                   confirm genuinely
                                                                   env-polymorphic (WinEnv
                                                                   is just a struct the
                                                                   functions read fields
                                                                   from, not a type lock)
  linux_runtime2.tg      (NEW)  <- LinuxEnv class (mirrors WinEnv's field/label set),
                                    win_rt_declare/emit equivalents, syscall-based
                                    alloc/write/exit/argv bodies via X64Asm,
                                    OS-independent string/list/dict routine bodies
                                    ported from win_runtime.tg where no OS call is
                                    involved (reuse logic, not Windows-specific bytes)
  linux_elf2.tg           (NEW, or extend linux_elf.tg)
                                 <- ELF64 image writer with >1 PT_LOAD segment
                                    (RX text, RW data/bss), a linux_build_image()
                                    entry point parallel to win_build_image()
  linux_codegen.tg        (NEW) <- the Linux parallel of win_codegen.tg: win_scan
                                    equivalent (or reuse win_scan if it's already
                                    target-agnostic — check), the stack-backend
                                    fallback path reusing (not duplicating)
                                    linux_x64.tg's existing per-op lowering for
                                    functions the SSA pipeline rejects, and the
                                    same "if not ssa_backend_function(...): fall
                                    back" driver loop as win_codegen.tg:2196
  linux_x64.tg / linux_runtime.tg / linux_elf.tg (EXISTING)
                                 <- kept as the fallback "stack back end" for
                                    Linux, exactly as win_codegen.tg is kept as
                                    Windows's fallback once ssa_driver.tg exists;
                                    NOT deleted, NOT the primary path anymore
  tigrc.tg                      <- add --target=linux|windows (name TBD) alongside
                                    the existing --backend=ssa|stack; wires to
                                    linux_build_image vs win_build_image
```

Key design decisions:
1. **Do not touch `ssa_build.tg`/`ssa_passes.tg`/`x64_mir.tg`/
   `x64_regalloc.tg`/`x64_emit.tg`/`win_x64.tg` signatures.** Per §2's
   analysis, none of them are actually Windows-specific; they're
   parametrized already by taking a `WinEnv`-shaped object. Whether that
   needs a shared base "shape" (duck-typed is fine in Tigr's structural
   sense, but Tigr classes are nominal — confirm whether `x64_emit.tg`'s
   signatures literally say `e: WinEnv` as a type annotation, in which case
   either (a) widen those signatures to accept a renamed common class shared
   by both targets, e.g. rename `WinEnv` -> `TargetEnv` and keep a thin
   `WinEnv = TargetEnv` alias if needed for doc clarity, or (b) give
   `LinuxEnv` the exact same field names as a separate class and change the
   handful of `e: WinEnv` annotations in `x64_emit.tg`/`ssa_driver.tg` to a
   new shared type. (a) is less churn — same class, Windows and Linux each
   construct one instance with their own label/RVA values — and should be
   preferred unless a worker finds a reason it doesn't typecheck.
2. **New work is almost entirely additive** (`linux_runtime2.tg`,
   `linux_elf2.tg`/extended `linux_elf.tg`, `linux_codegen.tg`), not a
   rewrite of the optimizing pipeline.
3. **Scope the first milestone to feature parity with what `linux_x64.tg`
   already covers**, not full Windows parity — i.e. the SSA pipeline will
   itself fall back to the (kept) Linux stack back end for anything it
   doesn't handle, same as it does today for Windows. Expanding Linux's
   *feature* coverage (closures, FFI, exceptions, GC, full dict) is separate
   from this optimization-parity rewire and should stay a separate track.

## 4. Task breakdown (single-agent-sized pieces)

Sized and ordered like the M8/base64/sha256/sockets splits — each task
independently buildable/testable, dependencies explicit.

```jsonl
{"id": "LINUXSSA-01", "title": "Audit: confirm WinEnv/X64Asm/x64_emit.tg/x64_regalloc.tg have zero Windows-only assumptions beyond WinEnv's own fields", "deps": [], "effort": "S", "detail": "Read every use of `e: WinEnv` and every win_*-prefixed call inside x64_mir.tg, x64_regalloc.tg, x64_emit.tg, ssa_driver.tg. Confirm (or list exceptions to) the claim in this design doc's S2/S3 that only WinEnv's field values (not the code around it) differ between targets. Output: a short note updating or correcting this design doc, not code."}
{"id": "LINUXSSA-02", "title": "Rename/widen WinEnv to a target-neutral shared env class (or decide against it)", "deps": ["LINUXSSA-01"], "effort": "S", "detail": "Based on LINUXSSA-01's finding, either rename WinEnv -> TargetEnv (keep call sites otherwise identical) so a LinuxEnv instance can be passed to ssa_backend_function/xe_emit, or document why a second identical-shaped class is fine as-is as a type-system matter for this language. No behavior change; Windows build must still pass byte-for-byte (compare --backend=ssa output before/after)."}
{"id": "LINUXSSA-03", "title": "linux_runtime2.tg: LinuxEnv class + syscall-based alloc/write/exit/argv routine bodies via X64Asm", "deps": ["LINUXSSA-02"], "effort": "M", "detail": "Port linux_runtime.tg's $rt_alloc/$rt_reserve/$rt_push/$rt_pop/$rt_slot/$rt_dict_slot/$rt_argv from hand-assembled byte blobs to X64Asm-emitted instructions (so they're labeled/relocatable like win_runtime.tg's routines), matching the SSA pipeline's internal calling convention (rcx/rdx/r8/r9 args, result in rax -- see README_WIN.md:1285-1298) rather than linux_x64.tg's own push/pop convention. Provide l_fail, l_write/l_print_str/l_print_int (syscall write(1,...) + EINTR/short-write retry, logic ported from linux_x64.tg's x64_print_i64/x64_print_string templates), l_alloc/l_free (mmap/munmap). Unit-testable in isolation via --ssa-dump on a tiny program once LINUXSSA-05 exists."}
{"id": "LINUXSSA-04", "title": "linux_runtime2.tg: OS-independent string/list/dict routine bodies ported from win_runtime.tg", "deps": ["LINUXSSA-03"], "effort": "M", "detail": "str_concat/str_index/str_slice/str_eq/str_cmp/str_repeat/str_ord/str_chr/str_contains, list_new/append/get/set/pop/slice/contains*, dict_new/find/get/set: none of these call the OS, so port win_runtime.tg's logic directly (same memory layout MEMORY.md already documents as OS-independent), only swapping in LinuxEnv's l_alloc/l_fail for the Windows ones they call. This is the piece that gives Linux real feature parity with Windows beyond what linux_x64.tg's minimal subset supports today -- can be done incrementally, one routine at a time, each independently testable."}
{"id": "LINUXSSA-05", "title": "linux_elf2.tg (or extend linux_elf.tg): multi-segment ELF64 writer (RX text + RW data/bss)", "deps": [], "effort": "M", "detail": "Extend elf64_linux_image (linux_elf.tg) to accept separate code/rodata/rwdata regions and emit two PT_LOAD segments (RX for code+rodata, RW for globals/heap-bootstrap/class table), keeping the existing single-RX-segment path working for linux_x64.tg's fallback use. No dependency on LINUXSSA-01..04; can run in parallel."}
{"id": "LINUXSSA-06", "title": "linux_codegen.tg: win_scan reuse/port + linux_build_image() driver + per-function SSA/stack-fallback loop", "deps": ["LINUXSSA-02", "LINUXSSA-03", "LINUXSSA-05"], "effort": "M", "detail": "Parallel of win_codegen.tg's win_cg_program + win_pe.tg's win_build_image: scan the MIR into the WinProgram-equivalent tables (check whether win_scan is already target-agnostic and reusable directly -- likely yes, since it only parses MIR text), construct a LinuxEnv, call ssa_backend_toplevel/ssa_backend_function per function exactly as win_codegen.tg:2184,2196 do, fall back per-function to linux_x64.tg's existing x64_emit_body for anything the SSA pipeline rejects, then hand the assembled bytes to linux_elf2.tg's writer. Produces linux_build_image(lines, result) -> list[int]."}
{"id": "LINUXSSA-07", "title": "tigrc.tg: --target=linux option wiring", "deps": ["LINUXSSA-06"], "effort": "S", "detail": "Add a target selector (default stays windows/current behavior) that routes to linux_build_image instead of win_build_image, reusing --backend=ssa|stack and all --ssa-* flags unchanged (they're already env-agnostic per LINUXSSA-01/02). Update tigrc_usage()."}
{"id": "LINUXSSA-08", "title": "Linux SSA-pipeline regression gate: port/extend check_native_elf.sh (or equivalent) to run --backend=ssa and --backend=stack and diff behavior", "deps": ["LINUXSSA-07"], "effort": "S", "detail": "Mirror the Windows gate's --backend=ssa vs --backend=stack regression comparison (same program, both backends, same observable output) for Linux, using the existing compiler/tests/check_native_elf.sh / elf64_payload.tg as a starting point, run under WSL or an actual Linux runner since this produces ELF64 binaries that cannot execute on Windows."}
{"id": "LINUXSSA-09", "title": "Benchmark: Linux SSA-backend vs Linux stack-backend vs Windows SSA-backend, same programs", "deps": ["LINUXSSA-08"], "effort": "S", "detail": "Confirm the SSA optimizations (storefwd/div32/strength-reduction/TCO/rematerialization/peephole) actually produce measurably better Linux code than linux_x64.tg's stack path, analogous to Windows's own before/after numbers. Report in benchmarks/results/self-hosted/ per ADR-0003/CLAUDE.md's benchmark-gating rule before any 'Linux is now optimized' claim."}
```

Notes on sizing/dependencies: LINUXSSA-01/02 must land first and must not
regress Windows (byte-identical `--backend=ssa` output is the acceptance bar).
LINUXSSA-03/04 (runtime) and LINUXSSA-05 (ELF writer) are independent of each
other and can run in parallel once 02 lands. LINUXSSA-06 is the integration
point and the largest single piece; it could be split further (toplevel vs.
per-function driver) if a worker finds it too large once scoped in detail.
07-09 are small, strictly sequential wrap-up/validation tasks.

## 5. Open questions for the owner / lead before dispatch

1. Confirm the corrected understanding in §0 is acceptable, and whether a
   separate task should be opened against `self_host.rs`/`ir_bridge.rs`'s
   actual Cranelift dependency (out of scope here) or whether that bridge's
   Rust-hosted nature is accepted as permanent per the compiler-dev skill's
   framing of it as "a separate, deliberately Rust-hosted bootstrapping aid."
2. `sh/linux-merge` (containing `linux_x64.tg`/`linux_elf.tg`/
   `linux_runtime.tg`) has not yet been merged into `main` as of this
   writing (`main` HEAD `c8a4931`, `sh/linux-merge` HEAD `217cba96`, not an
   ancestor of `main`). LINUXSSA-01 onward assumes that merge has landed;
   if not, add a `LINUXSSA-00: merge sh/linux-merge into main` prerequisite.
