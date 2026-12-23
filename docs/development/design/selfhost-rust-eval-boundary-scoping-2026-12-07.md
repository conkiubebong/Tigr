# self_host.rs / Rust-evaluator boundary: scoping, not implementation

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: the front end is split across `compiler/lexer/`, `parser/`, `loader/`, `typeck/`,
> `ownership/`, `mir/` and `pipeline/` (entry `pipeline/core.tg`).

Status: research/scoping only, no code changed. Written in response to a dispatch
that treated `crates/tigr_cli/src/self_host.rs` calling `crate::eval_source_str_no_ownership`
(the Rust tree-walking evaluator) as "the single most important remaining zero-Rust
gap." That framing is **outdated** — it was already corrected once, in
`docs/development/design/linux-ssa-rewire-design-2026-12-06.md` §0 and §5.1, and the facts
below confirm that correction still holds as of 2026-12-07. This document closes the
open question that doc left for the owner (§5.1) and gives the phased breakdown for
the two pieces of real work that remain.

## 1. What `self_host.rs` actually does (step by step)

Entry point: `tigr dev self-host-compile <input.tg> -o <output>`
(`crates/tigr_cli/src/self_host.rs::self_host_compile`, G8 Stage-6, ONO-0264).

1. Reads `compiler/pipeline/v2.tg` (`find_pipeline_path()` prefers
   `pipeline_v2.tg` over the older `pipeline/main.tg`), strips its own trailing
   `main()` call, and splices in a wrapper that embeds the *input* source as an
   escaped string literal and calls `Pipeline().compile(source)`.
2. Runs that wrapper through `crate::eval_source_str_no_ownership` — **the Rust
   tree-walking evaluator** (`tigr_eval`), with ownership checking disabled. This
   is the step the dispatch flagged: the self-hosted front end's own logic
   (lexer/parser/type-checker/MIR-lowering, all written in Tigr) is executed by
   being *interpreted* by Rust, not by running as compiled machine code.
3. The evaluator's stdout is a JSON envelope containing a `cranelift_ir` field —
   the compiled program's MIR, pre-translated by `pipeline_v2.tg` itself into a
   simplified Cranelift-IR-shaped JSON text.
4. `ir_bridge::IrBridge::parse_cranelift_ir` parses that JSON into `IrModule`/
   `IrFunction`/`IrBlock`/`IrInst`.
5. `lower_to_object` (the bulk of `self_host.rs`, ~900 lines) walks that IR and
   emits real Cranelift IR via `tigr_backend_cranelift::emit::{FnEmitter,
   ObjectEmitter}`, reusing the **main backend's own runtime ABI** (`rt_abi::*`,
   `tigr_rt`'s string/list/dict layouts) rather than inventing new runtime
   primitives — per the compiler-dev skill's §3 rule, and verified correct in this
   read: `__rt_str_concat`, `__rt_list_push`, `__rt_dict_get`, etc. all call
   through to the exact same `rt_abi` entry points `tigr build` uses.
6. `link_linux` always links the result with `tigr_imagewriter::elf_link` against
   `tigr_rt_linux::runtime_object()` — **hardcoded to the Linux ELF target**,
   regardless of host OS. There is no Windows-PE output path in this file at all.

So: this command is Rust-evaluator-driven, Cranelift-driven, and Linux-ELF-only.
Every one of those three properties is real and matches the dispatch's premise.
The question is whether this command *is* "the self-hosting loop" — it is not.

## 2. What already supersedes it: `tigrc.tg`'s proven zero-Rust fixed point

`compiler/tigrc.tg` ("tigrc: the Tigr compiler written in Tigr", ONO-0409) is a
**second, separate, far more complete pipeline**, built from the same front end
(`pipeline_v2.tg`) but a completely different, 100%-Tigr back end:
`compiler/native/win/pe.tg` → `win_codegen.tg` (stack backend, default) and/or
`ssa_driver.tg` + `x64_mir.tg`/`x64_regalloc.tg`/`x64_emit.tg` (optimizing SSA
backend, `--backend=ssa`, ONO-0431) → `pe_writer.tg` (hand-written PE32+ writer,
`.scratch/new-repos/tigr-pe`). Zero Cranelift, zero Rust evaluator, zero `ir_bridge.rs`
anywhere in this path.

`compiler/tests/check_selfhost_fixedpoint.ps1` already proves this is a *true*
self-hosting loop, not just "a self-hosted-looking front end still driven by Rust":

```
stage 1   tigr run tigrc.tg -- tigrc.tg -o tigrc1.exe     (Rust interpreter runs tigrc.tg)
stage 2   tigrc1.exe tigrc.tg -o tigrc2.exe               (tigrc1.exe, running as native
                                                            code with zero Rust/Cranelift
                                                            in the loop, compiles itself)
stage 3   tigrc2.exe tigrc.tg -o tigrc3.exe               (once more)
```

Required and currently passing (per `TASKS.jsonl` `ONO-0389` "Self-hosted Windows x64
back end in Tigr (**first zero-Rust path**)", status DONE, and numerous later
`SSA-SELFCOMPILE-OK stage1==stage2==stage3` gate results, e.g. `MEM-M7`, `ONO-SHA256-WIRE`,
`TDB-2`): `tigrc2.exe` and `tigrc3.exe` are byte-identical, and typically `tigrc1.exe`
too. Stage 1 is the *only* point where the Rust-hosted `tigr.exe` interpreter appears,
and it appears only as a one-time bootstrap seed (exactly the GCC/rustc bootstrap
pattern — a trusted binary compiles the first native generation, then that generation
reproduces itself) — not as a dependency of the self-hosted compiler's own operation.
This is the project's actual zero-Rust self-hosting milestone, already achieved for
the Windows target, continuously gated.

`check_native_win.ps1` additionally runs the native (`tigrc2.exe`-built or
interpreter-driven-native-backend-built) compiler against ~370 test programs and
confirms output parity; it uses `tigr dev self-host-compile` only as one of several
*reference oracles* for differential testing (`$ref`/`DIFF-REF`), explicitly
documented (TDB-2 comment, `check_native_win.ps1:86-93`) as the *weaker* of the
references — "the reference compiler's ir_bridge/self_host.rs bootstrapping path does
not support classes/exceptions/overflow-chain logic yet" — not as anything the real
pipeline depends on.

This matches `linux-ssa-rewire-design-2026-12-06.md` §0's own correction: it calls
`self_host.rs`+`ir_bridge.rs` "a separate, deliberately Rust-hosted bootstrapping aid,"
quoting the compiler-dev skill's own §3 framing, and explicitly declines to scope any
work against it, leaving that decision to the owner (§5, open question 1).

## 3. Blocker inventory: does `compiler/*.tg`'s own source need any Rust-only stdlib?

Checked by reading every `import`/`from` line reachable from `tigrc.tg` (its own
header lists its exact source set) and from `check_selfhost_fixedpoint.ps1`'s
`$sourceFiles` list:

- `tigrc.tg` itself: `import sys`, `import fs`, plus `pipeline_v2`, `win_pe`,
  `mir_interp`, `win_memrun`, `ssa_driver`, `ownership` — all self-hosted `.tg` modules.
- `pipeline_v2.tg`: `import sys`, `import fs` only.
- Every `native/win_*.tg` file: imports only other `native/*.tg` files, `pe_writer`/
  `byteints`/`hexcodec` (from `.scratch/new-repos`, themselves pure Tigr), and
  `ssa_ir`/`ssa_driver`/`ssa_inline`. No `crypto`, `tls`, `net`, or `tigr_db` imports
  anywhere in this set.

**Conclusion: the compiler's own source has no dependency on any of the Rust-backed
stdlib modules (crypto/TLS/sqlite-equivalent) the existing zero-Rust audit tracks.**
Those modules (`win_test_stdmods_crypto.tg`, `win_test_stdmods_net.tg`, etc., and the
now-self-hosted `runtime/crypto.tg` SHA-256 / `runtime/net.tg` TCP wrappers per `ONO-SHA256-WIRE`
and `ONO-SOCKET-WIRE`, both DONE) are *test programs* the compiler can compile, not
things the compiler needs in order to compile itself. The zero-Rust-stdlib tracks
(`TDB-0..TDB-10` for `tigr-db`, the crypto/net wiring already done) are therefore
fully orthogonal to self-hosting the compiler itself, and nothing in this inventory
blocks a pure-native-exe self-host loop (it's already running one, for Windows).

The only FFI/`@extern`-only feature actually used anywhere in this corpus is
Windows `kernel32.dll`/`ws2_32.dll` calls inside *test programs*
(`win_test_ffi_*.tg`) and `tigr-db`'s OS file layer (`runtime/tigr_db_os.tg`) — not inside
the compiler's own self-hosting chain.

## 4. The real, narrower gap (and why the Rust path should NOT be "fixed")

`self_host.rs` is Linux-ELF-only and Rust/Cranelift-driven on purpose, per its own
header comment ("This experimental command runs the pipeline with the bootstrap
evaluator's ownership checks disabled... still Rust dependencies") and per the prior
design doc's framing. Rewriting it to avoid the Rust evaluator would be solving a
problem that `tigrc.tg` already solved more completely (Windows native self-hosting,
fixed-point verified) — effort spent there is not "the #1 zero-Rust gap," it is
redundant with work already done.

The gap that is real and still open is **Linux native self-hosting parity with
Windows** — i.e., the equivalent of `check_selfhost_fixedpoint.ps1` for the Linux
target, built on `compiler/native/linux_*.tg`. Status as of this writing
(`TASKS.jsonl`):

- `LINUXSSA-01` through `LINUXSSA-07`: **DONE**. The Linux SSA backend
  (`linux_runtime2.tg`, `linux_elf2.tg`, `linux_entry.tg`, `linux_codegen.tg`) exists,
  reuses the shared `ssa_build`/`ssa_passes`/`x64_mir`/`x64_regalloc`/`x64_emit`
  pipeline via a renamed `TargetEnv` (ex-`WinEnv`), and `LINUXSSA-06`'s note records
  a real, independently verified 20504-byte ELF image produced and executed under
  WSL2 Debian across 5 programs.
- `LINUXSSA-07` added `--target=linux` to `tigrc.tg`'s CLI surface, but as read in
  this session's copy of `tigrc.tg` (lines 330-332), selecting `--target=linux` still
  prints `"tigrc: --target=linux is not yet implemented (LINUXSSA-06 lands the Linux
  native code generator); nothing written"` and exits 1 — i.e. `LINUXSSA-06`'s
  `linux_codegen.tg`/`linux_build_image()` landed as a **standalone driver**
  (`linux_codegen_driver.tg`) but has **not yet been wired into `tigrc.tg` itself**.
  This is a real, small, currently-unclaimed gap.
- `LINUXSSA-08` (Linux SSA-vs-stack-backend regression gate) and `LINUXSSA-09`
  (Linux-vs-Windows SSA benchmark) are in the design doc's breakdown but have no
  `TASKS.jsonl` entry yet — not started.
- No Linux equivalent of `check_selfhost_fixedpoint.ps1` exists yet: nothing today
  proves `tigrc.tg`, compiled to a Linux ELF executable by itself, reproduces itself
  byte-for-byte the way the Windows fixed point is continuously gated. This is the
  one piece of evidence that would make "zero-Rust self-hosting" true for Linux in
  the same strong sense it is already true for Windows.

## 5. Phased task breakdown

Sized like the project's existing `LINUXSSA-0x`/`TDB-0x` splits — each independently
buildable/testable, dependencies explicit. Numbered to continue the existing
`LINUXSSA-0x` sequence (08/09 already reserved by the design doc) plus a new
`SHRUST-0x` set for the `self_host.rs` disposition decision, kept separate because
it is a documentation/decision task, not a code dependency of the Linux work.

```jsonl
{"id": "LINUXSSA-W1", "title": "Wire tigrc.tg --target=linux to linux_codegen.tg's linux_build_image()", "deps": ["LINUXSSA-06", "LINUXSSA-07"], "effort": "S", "detail": "tigrc.tg currently prints a not-yet-implemented stub for --target=linux (tigrc.tg:330-332) even though linux_codegen.tg/linux_codegen_driver.tg (LINUXSSA-06) already produce a real, independently-verified ELF image. Replace the stub branch with a call into linux_build_image(comp.mir.instrs, ...) parallel to the existing win_build_image(...) call a few lines above, reusing the same comp/MIR the Windows path already has in scope. Acceptance: tigrc.tg --target=linux <file.tg> -o <out> produces a non-empty ELF64 file (checked with `file`/readelf under WSL or a Linux runner, since the output cannot execute on Windows) for at least the existing elf64_payload.tg / linux_codegen_driver.tg test inputs, with no change to --target=windows output (byte-identical before/after this change on the Windows gate)."}
{"id": "LINUXSSA-08", "title": "Linux SSA-pipeline regression gate (--backend=ssa vs --backend=stack parity)", "deps": ["LINUXSSA-W1"], "effort": "S", "detail": "As scoped in linux-ssa-rewire-design-2026-12-06.md: mirror the Windows --backend=ssa vs --backend=stack regression comparison for Linux, extending compiler/tests/check_native_elf.sh / elf64_payload.tg, run under WSL or an actual Linux runner. Acceptance: a script producing a PASS/FAIL summary comparable to check_native_win.ps1's, confirming both backends agree on observable output for the existing Linux test corpus."}
{"id": "LINUXSSA-FP", "title": "check_selfhost_fixedpoint_linux.sh (or .ps1 invoking WSL): Linux native self-host fixed point", "deps": ["LINUXSSA-W1"], "effort": "M", "detail": "The Windows-side proof that matters for the zero-Rust milestone (check_selfhost_fixedpoint.ps1: tigrc1==tigrc2==tigrc3 byte-identical, stage 1 only touching the Rust-hosted interpreter once) has no Linux counterpart yet. Build one: stage 1 `tigr run tigrc.tg -- tigrc.tg --target=linux -o tigrc1.elf` under the Rust interpreter (one-time bootstrap seed, same as Windows), stage 2 run tigrc1.elf (under WSL/a Linux runner) on tigrc.tg --target=linux -o tigrc2.elf, stage 3 tigrc2.elf -> tigrc3.elf. Acceptance: tigrc2.elf == tigrc3.elf byte-for-byte (report tigrc1 vs tigrc2 too, as the Windows script does, without failing the run if they differ -- the Windows script treats stage1-differs-from-stage2 as a reportable-but-non-fatal note in some historical runs). This is the actual missing piece of evidence for 'Linux has the same zero-Rust self-hosting guarantee Windows has.'"}
{"id": "LINUXSSA-09", "title": "Benchmark: Linux SSA-backend vs Linux stack-backend vs Windows SSA-backend", "deps": ["LINUXSSA-08"], "effort": "S", "detail": "Unchanged from the design doc's original scoping. Report in benchmarks/results/self-hosted/ per ADR-0003/CLAUDE.md's benchmark-gating rule before any 'Linux is optimized' or Rust-comparison claim."}
{"id": "SHRUST-01", "title": "Decide and document self_host.rs's permanent role now that tigrc.tg's native loop is the real self-hosting path", "deps": [], "effort": "S", "detail": "Documentation-only (no code change) unless the owner's answer to the open question below requires one. Update self_host.rs's header comment (currently still framed as 'the self-hosting pipeline', ONO-0379's own followup already flagged this exact comment as stale) to state plainly: this command is a Rust/Cranelift-hosted bootstrapping and differential-test-oracle tool for the Linux target, superseded as 'the self-hosting path' by tigrc.tg's proven Windows (and, once LINUXSSA-FP lands, Linux) native fixed point. Cross-link check_native_win.ps1's TDB-2 comment (which already independently arrived at the same characterization) and linux-ssa-rewire-design-2026-12-06.md section 0. No behavior change: self_host.rs keeps working exactly as today for check_native_win.ps1's reference-oracle use."}
{"id": "SHRUST-02", "title": "(only if the owner wants it) Retire tigr dev self-host-compile's production status / rename to make its bootstrap-tool nature explicit in the CLI itself", "deps": ["SHRUST-01", "LINUXSSA-FP"], "effort": "S", "detail": "Optional, gated on an explicit owner decision (see open question below) and on LINUXSSA-FP existing so Linux has its own real fixed-point proof first. If the owner wants the CLI surface itself to stop implying this is 'the' self-hosting command, rename the subcommand (e.g. tigr dev reference-self-host-compile) or add a --help note. Not a correctness fix: nothing is broken today, this is purely about not misleading future readers/agents into re-discovering the same already-answered question this document closes."}
```

Notes on sizing/dependencies: `LINUXSSA-W1` is the one small, concrete, currently
unclaimed piece of real wiring work and should be picked up first; `LINUXSSA-08`,
`LINUXSSA-FP` can run in parallel once it lands. `SHRUST-01` has no code dependency
and can happen any time; `SHRUST-02` is explicitly optional and gated on the owner.

## 6. Open question for the owner (flagging only, not deciding)

This document answers "is `self_host.rs`'s Rust-evaluator dependency the #1 zero-Rust
gap?" with **no** — that status belongs to Linux native self-hosting parity
(`LINUXSSA-W1`/`08`/`FP`/`09` above), which is nearly done and has concrete,
small remaining steps. What is *not* mine to decide, and was already left open by
`linux-ssa-rewire-design-2026-12-06.md` §5.1: should `self_host.rs`/`ir_bridge.rs`'s
Rust/Cranelift dependency be accepted as permanent (a deliberate bootstrapping/
test-oracle tool, never part of the "zero-Rust" claim) now that `tigrc.tg` makes it
unnecessary as a path to self-hosting? If the owner wants it actually removed or
replaced on principle (e.g. for the "maximal zero-Rust, no permanent exceptions"
directive), that is a much larger, separate task — rewriting `ir_bridge.rs`'s JSON-IR
Cranelift bridge to target Linux via `linux_codegen.tg`'s pipeline instead, which
would make `tigr dev self-host-compile` itself zero-Rust rather than retiring it.
This document does not recommend either path; it only confirms the fact pattern an
owner would need to decide between them, and proposes `SHRUST-01`/`02` as the
minimal next step in either case (fixing the stale, misleading comment first).
