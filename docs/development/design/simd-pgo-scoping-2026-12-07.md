# SIMD and PGO: scoping, not implementation

Status: research/scoping only, no code changed. Written because the copied-in generic
research pack (`Tigr_Optimization_Research/05_LOOP_SIMD_PGO.md`, and `TASKS.csv`'s
`SIMD-01`/`SIMD-02`/`PGO-01`) describes SIMD and PGO in the abstract (SLP vectorization,
loop vectorization, full instrument-run-recompile PGO) without saying what any of that
means for *this* compiler's actual code today. Every other optimizer area already has
work in progress; this is the one with zero prior art and zero assigned agents. This
document reads the real pipeline (`compiler/native/ssa_passes.tg`, `x64_mir.tg`,
`x64_emit.tg`, `x64_regalloc.tg`) and the existing kernel-benchmark evidence to give a
concrete, ranked, phased breakdown instead of restating the generic pack.

## 1. Correction to a stale prior claim

`benchmarks/results/self-hosted/codegen-optimization-backlog-2026-12-06.md` §3 says adding
SIMD would require, among other things, "a second register class in `x64_regalloc.tg`
(xmm registers, different calling-convention and spill rules)" as a large, from-scratch
item. **That is no longer true and may already have been stale when written.** Reading
the current code:

- `x64_mir.tg:48-50,89-104`: `XmFn.v_cls` already distinguishes class 0 (general
  registers) from class 1 (xmm0..xmm4, numbered 16..20); `XM_FADD`/`XM_FSUB`/`XM_FMUL`/
  `XM_FDIV`/`XM_FCMP`/`XM_ITOF`/`XM_FCALL`/`XM_FBITS`/`XM_FWORD` already exist as
  instruction opcodes (ONO-0441).
- `x64_regalloc.tg:48-51,503,511,515,639,832,1273,1470,1523`: the allocator already
  branches on `v_cls` throughout — xmm0..xmm4 live ranges, calling-convention clobbering
  on calls (`XM_STACKOP`/`XM_FCALL` count as calls and destroy all xmm registers, same as
  `XM_CALL`/`XM_CALLI`), and spill handling are all already class-aware.
- `x64_emit.tg:889,898,1047,1067` and the comment at line 831 ("Only SSE2"): scalar
  `addsd`/`subsd`/`mulsd`/`divsd` encoding already exists, explicitly scoped to SSE2 —
  the baseline instruction set guaranteed on every x86-64 CPU, needing **no CPUID feature
  detection at all**.

So the register-class, calling-convention, and SSE2-encoding infrastructure the generic
pack assumes is greenfield already exists — built for scalar `f64`, not for packed
integer/float vectors, but as the same kind of REX+0F-prefixed xmm instruction encoding
packed SSE2 ops (`paddq`, `movdqu`, `pcmpeqd`, etc.) would need. Extending this to packed
ops is an incremental encoding addition to an existing subsystem, not a new one. This
substantially lowers the "Stage 1: explicit intrinsics with scalar fallback" cost the
generic pack describes as a prerequisite.

## 2. SIMD: what's the realistic opportunity here, concretely

**Loop auto-vectorization (the generic pack's Stage 3) is not a near-term target.** It
needs a dependence/alias analysis proving no overlap, an alignment analysis, a
runtime-overlap fallback path, and a second full instruction-selection path driven by
*loop shape* rather than per-instruction selection — `x64_mir.tg`'s selection model is
deliberately "one machine instruction per SSA instruction" (header comment, line 30-33),
which has no notion of "N scalar ops become 1 vector op" built in anywhere. Building that
is a large, multi-pass project with no existing partial implementation to extend.

**The real opportunity is narrower and already has supporting evidence in this repo's
own benchmark suite:** `benchmarks/kernels/k11_copy_fill` is *exactly* a memset/memcpy-
shaped pattern (`b[i] = r` fill, `c[i] = a[i]` copy, both over `list[int]`), and the
2026-12-02 kernel baseline (`benchmarks/results/self-hosted/2026-12-02-ono-0430-kernel-
baseline.md:58`) already measures it at **6.19x–8.83x slower than Rust** (profile
B 6.19x is the primary comparison) — one of the worse kernels in the `array` group
(group geomean 7.84x, line 64). Two structural facts make this specific pattern
tractable where general loop vectorization is not:

- **List storage for `list[int]` is already flat, stride-8, unboxed**: `XM_LOADX`/
  `XM_STOREX` (`x64_mir.tg:112-113`) are literally `d = [a + 8*b]` / `[a + 8*b] = c` —
  there is no per-element boxing to fight through for the common case.
- **Range analysis (`ssa_range.tg`) already proves bounds-check safety** for exactly this
  shape of loop (constant stride, loop-carried index, proven-in-range access) — this is
  the same machinery `ssa_div.tg`'s constant-divisor path and the loop-versioning pass
  (`ssa_loop.tg`) already reuse per the 2026-12-06 backlog doc (§0 table). A vectorized
  fill/copy still needs this proof (vectorizing past a bounds check that might trap mid-
  vector is unsound); it does not need a *new* proof mechanism.

**Minimal viable first step: idiom recognition, not general vectorization.** Pattern-
match the two specific shapes `k11_copy_fill` exercises — (a) a loop storing the same
loop-invariant scalar to every element of a provably-in-bounds contiguous range (memset
shape), (b) a loop copying element `i` of one list to element `i` of another over a
provably-in-bounds contiguous range with no aliasing between the two lists proven by
range analysis + distinct allocation provenance (memcpy shape) — and lower *those two
shapes specifically* to a vector loop: SSE2 `movdqu`/`movntdq`-style 128-bit (2 x i64)
load/store in the body, scalar prologue/epilogine for the non-multiple-of-2 remainder,
unconditionally available (no CPUID check needed for pure SSE2). This is close to what
LLVM calls "loop idiom recognition" (which intentionally runs *before* and *separately
from* full loop vectorization in LLVM's own pipeline, for exactly this reason: pattern-
matched memset/memcpy is far cheaper to prove correct than general vectorization). AVX2
(256-bit, 4 x i64) is a strict follow-on once CPUID+OSXSAVE/XGETBV detection exists
(genuinely new infra, per the generic pack) and is not needed for the first win.

Do **not** attempt general SLP (Stage 2) or loop vectorization (Stage 3) before this
idiom-recognition step produces a measured win — the project's own benchmark suite
(`k01`-`k15`) is dominated by scalar integer/recursive kernels where general
vectorization has no legal target at all (`k01_mix`, `k04_gcd`, `k05_fib`, etc.), so the
payoff surface for investing in general vectorization machinery, versus this narrow
idiom match, is small given the current benchmark set.

## 3. PGO: what's the realistic opportunity here, concretely

**There is no instrumentation/profiling infrastructure today** — confirmed by grep
across `compiler/native/`: no counter-increment IR op, no `.profdata`-equivalent
format, no profile-merge logic. Building the generic pack's full pipeline (instrument →
run representative workload → recompile with profile) from zero is a large project:
a new MIR-level counter op (block/edge counters), a stable function/CFG fingerprint so a
profile survives minor unrelated source edits, a profile file format, a profile-reading
path in `ssa_passes.tg`, and — per the generic pack's own acceptance bar — proof that
behavior is byte-identical with the profile present vs. absent except for layout/ordering.

**But a cheaper step already has a foothold in the code and should go first.**
`SsaFn.b_hot` (`ssa_ir.tg:397`, filled in `ssa_passes.tg:102-116` from `SsaCfg.depth`,
i.e. **static loop-nesting depth** — the oldest, simplest static branch-prediction
heuristic there is: "code inside more loop nests is hotter") already exists and is
already consumed by the register allocator for spill-cost weighting
(`x64_regalloc.tg:369-372`) and by `x64_mir.tg`'s copy of the same field
(`x64_mir.tg:144`). It is **not yet consumed by the inliner**: `ssa_inline.tg:258-259`
makes its inline-or-not decision from `cost <= SSA_INL_SMALL or inloop[k] > 0` — a
boolean "is this call inside *some* loop," not a weighted "how deep/hot is this loop
relative to others in the function." Sequencing also currently works against reusing
`b_hot` directly for inlining: `ssa_run_passes` (`ssa_passes.tg:48-125`) runs inlining
first (line 53-57) and only computes `b_hot` later (line 102-116, inside the
`cse or licm or ranges` block) — so today's `b_hot` values don't exist yet at the point
inlining decisions are made.

This gives a concrete, zero-new-infrastructure "PGO-lite" step: compute a cheap static
loop-depth estimate **before** inlining runs (a restricted version of the same
`SsaCfg`/`depth` computation already used later, or hoist the full `ssa_cfg_build` +
depth pass earlier in `ssa_run_passes` and reuse its result both for inlining and for the
later `b_hot` fill), and use it to raise the inline budget for calls inside deeper loop
nests instead of the current flat "inside *a* loop" boolean. This is static-only (no
profile file, no instrumentation, no training run) — exactly the "simpler win first"
option the task asks about, and it directly extends an existing field (`b_hot`) rather
than inventing a new heuristic.

**The next increment after that — real instrumentation-based PGO — has a plausible,
Tigr-specific training workload already sitting in the repo**: the self-compile fixed
point (`compiler/tests/check_selfhost_fixedpoint.ps1`, `tigrc.tg` compiling itself)
is exactly the kind of large, representative, already-continuously-run workload the
generic pack's "offline collect realistic workload" step calls for — profiling
`tigrc.tg` compiling itself would profile the compiler's own hot paths (SSA passes,
register allocation, instruction selection) directly, rather than needing a separately
curated training corpus. This is still a large item (needs the counter IR op and
fingerprinting first) but removes one open question (what workload to train on) that the
generic pack leaves unanswered.

## 4. Ranked recommendation (effort vs. expected win)

1. **SIMD idiom recognition for memset/memcpy-shaped loops** (§2) — medium effort (reuses
   existing xmm register class, SSE2 encoding infra, and range-analysis bounds proofs;
   new work is pattern detection + a handful of packed-SSE2 opcodes), the kernel suite
   already shows a concrete target (`k11_copy_fill`, 6.19x–8.83x) and a way to measure
   the win with the existing benchmark harness unchanged.
2. **Static loop-depth-weighted inlining ("PGO-lite")** (§3) — small effort (reorder an
   existing computation, change a comparison from boolean to weighted), no new file
   format or instrumentation, immediately measurable on the existing kernel suite
   (`k05_fib`, `k04_gcd` are call-heavy and loop-nested).
3. **AVX2 packed path + CPUID/OSXSAVE/XGETBV feature detection** — follow-on to (1),
   gated on (1) landing and showing a real win worth doubling the vector width for; this
   is where the generic pack's CPUID requirement actually becomes necessary (SSE2 needs
   none).
4. **Real instrumentation-based PGO using the self-compile as training workload** (§3) —
   large effort, needs new counter IR op + fingerprinting + profile format; worth
   starting only after (2) is measured and shown insufficient on its own.
5. **General SLP / loop auto-vectorization (generic pack Stages 2-3)** — premature now:
   no existing partial implementation to extend, and the current benchmark suite's
   scalar-integer/recursive kernels give it little surface to prove value against. Revisit
   only if/when the kernel suite grows array-heavy floating-point or SIMD-shaped
   workloads, or (1) demonstrates enough value to justify the investment in a real
   dependence/alignment analysis.

## 5. Phased task breakdown

Sized like the project's existing `LINUXSSA-0x`/`TDB-0x`/`SHRUST-0x` splits. These
*replace* the generic `SIMD-01`/`SIMD-02`/`PGO-01` placeholders in
`Tigr_Optimization_Research/TASKS.csv` with Tigr-specific, independently buildable steps;
`SIMD-01`/`SIMD-02`/`PGO-01` should be treated as superseded by this breakdown once an
owner reviews it, not run as originally (too generic) written.

```jsonl
{"id": "SIMD-00", "title": "Idiom-match memset-shaped fill loops (constant/loop-invariant value, provably in-bounds contiguous range) to SSE2 movdqu stores", "deps": ["range analysis (ssa_range.tg, done)"], "effort": "M", "detail": "New pass between ssa_range.tg's bound-check elimination and x64_mir.tg's instruction selection (or a new SSA-level rewrite recognizing the pattern post-range-analysis): a loop whose body is exactly 'list[i] = v' for loop-invariant v, with i proven in [0, len) by ssa_range.tg for the whole iteration space, rewrites to a vector loop body storing 2 x i64 per iteration (xmm register, movdqu or movntdq) with a scalar remainder for odd trip counts. No CPUID check needed (SSE2 baseline). Add a new XM_* opcode (e.g. XM_VFILL) parallel to the existing XM_STORE/XM_STOREX, reusing the existing xmm register class (x64_mir.tg v_cls=1) rather than inventing a new one. Acceptance: k11_copy_fill's fill half (b[i]=r) measurably closes gap vs Rust profile B on the existing benchmarks/kernels harness, with checksum parity preserved; a differential test proving identical output for trip counts 0,1,2,3,odd,even, and a case where the range proof fails (falls back to the existing scalar path unchanged)."}
{"id": "SIMD-01", "title": "Idiom-match memcpy-shaped copy loops (list[i] = other_list[i], both provably in-bounds, provably non-aliased) to SSE2 movdqu load+store", "deps": ["SIMD-00"], "effort": "M", "detail": "Same shape as SIMD-00 but for 'c[i] = a[i]': requires an additional non-aliasing proof (distinct allocation provenance of the two lists, not just distinct SSA values -- two different parameters could alias the same list at runtime) before vectorizing; fall back to scalar when provenance can't be established. Reuses SIMD-00's new XM_VFILL-sibling opcode pattern (e.g. XM_VCOPY) and the same xmm register class. Acceptance: k11_copy_fill's copy half (c[i]=a[i]) measurably closes gap vs Rust on the existing harness; a differential test with aliased lists (c is a) proving the fallback path is taken and output is still correct."}
{"id": "PGO-00", "title": "Hoist loop-depth computation before inlining and use it as an inline-budget weight instead of a boolean", "deps": [], "effort": "S", "detail": "ssa_run_passes (ssa_passes.tg:48-125) currently runs ssa_inline before computing SsaFn.b_hot / SsaCfg.depth (which happens later, inside the cse-or-licm-or-ranges block at lines 102-116). Compute a CFG + loop-depth pass before the inlining call at line 53-57 (either hoist the existing ssa_cfg_build+depth computation earlier and reuse it later too, or compute a cheaper loop-depth-only estimate if hoisting the full CFG build is too costly before inlining has run), and change ssa_inline.tg:259's 'cost <= SSA_INL_SMALL or inloop[k] > 0' to weight the inline budget by loop depth (deeper nesting = larger allowed cost), not just a boolean 'inside some loop'. Acceptance: no change in output on any existing test/kernel; measurable change in which calls get inlined on k04_gcd/k05_fib (call-heavy, loop-nested) and a benchmark run showing the effect (positive or neutral -- report honestly either way per ADR-0003)."}
{"id": "SIMD-02", "title": "AVX2 packed path with CPUID+OSXSAVE+XGETBV feature detection and scalar/SSE2 fallback", "deps": ["SIMD-00", "SIMD-01"], "effort": "L", "detail": "Only after SIMD-00/01 show a real win worth doubling vector width for. New: CPUID leaf 1 (OSXSAVE) + leaf 7 (AVX2) detection, XGETBV to confirm OS has enabled the YMM state, emitted once at program start (or build-time gated behind a --target-cpu-style flag, simpler first cut: runtime-detected with a function-pointer-style dispatch or a single runtime branch at the top of each vectorized function). Acceptance: identical results on AVX2-capable and AVX2-incapable (simulated via forcing the fallback branch) hardware/paths; no crash on a CPU without AVX2 (test by forcing the fallback path in a debug build, since forcing real hardware without AVX2 may not be available)."}
{"id": "PGO-01", "title": "Counter-instrumentation IR op + profile format + profile-guided hot/cold layout, trained on tigrc.tg self-compiling itself", "deps": ["PGO-00"], "effort": "L", "detail": "Only after PGO-00 is measured and shown insufficient alone. New MIR-level block/edge counter op; a profile file format keyed on a stable function/CFG fingerprint (per Tigr_Optimization_Research/05_LOOP_SIMD_PGO.md's 'reject stale incompatible profile' requirement); a training run using compiler/tests/check_selfhost_fixedpoint.ps1's existing tigrc.tg-compiles-itself workload as the representative training corpus (already a large, realistic, continuously-exercised program -- no need to curate a separate training set); profile-guided hot/cold block layout and inline-budget weighting replacing PGO-00's static estimate when a valid profile is present, falling back to PGO-00's static heuristic when absent or stale. Acceptance: per the generic pack's own bar -- identical results with profile absent/present; train/test workload separation reported; a report in benchmarks/results/self-hosted/ per ADR-0003 before any speedup claim."}
```

Notes on sizing/dependencies: `SIMD-00` is the one concrete, currently-unclaimed, highest-
expected-ROI item and should be picked up first (it also de-risks `SIMD-01`, which shares
its opcode/register-class machinery). `PGO-00` has no dependency on the SIMD items and can
run in parallel — it is the smallest task in this whole breakdown (a reordering + a
comparison change, no new opcode, no new file format). `SIMD-02` and `PGO-01` are both
explicitly gated on their respective "00" steps proving out first; neither should be
started speculatively.

## 6. Open question for the owner (flagging only, not deciding)

This document recommends idiom-recognition (memset/memcpy-shaped loops only) over general
auto-vectorization, and static-heuristic inlining over instrumentation-based PGO, as the
near-term path for *both* areas — i.e., it recommends against literally implementing
`Tigr_Optimization_Research/05_LOOP_SIMD_PGO.md`'s Stage 2/3 vectorizer and full PGO
pipeline right now. If the owner's intent for flagging this as a zero-coverage area was
specifically "stand up the full generic pipeline described in the research pack regardless
of near-term ROI" rather than "find the best next step," that would change the ranking in
§4 — this document takes the latter reading (consistent with how `TASKS.csv` sequences `G5`
SIMD/PGO last, after everything else, and with the project's benchmark-gated, no-
speculative-work-without-measured-win posture in ADR-0003) but does not assume it.
