# Exception-pad release fix (variant 16) — confirmed structure and proposed mechanism

Status: the CL_SHARED/counted (MEM-M8) half is implemented, verified, and committed
(below). The CL_UNIQUE half (`probe2.tg`/`probe3.tg`'s original case) is still open —
see "What remains: CL_UNIQUE locals" at the end. Branch `fix/exception-pad-release`
(from `main` @ `2e36ef5`).

## Confirmed MIR structure

One exception-pad label is shared by ALL raising call sites within a function.
Verified two ways:

1. `probe2.tg` (two calls, same live set both times): both `call maybe_raise`
   sites emit `exc_check exc_unwind_4`, same label.
2. `probe3.tg` (two calls, DIFFERENT live sets — `other` not yet created at
   call 1; `data` already `del`eted via explicit `destroy` before call 2):
   same result — both sites emit `exc_check exc_unwind_4`. MIR for `leaky3`:

   ```
   81  call maybe_raise 1
   82  exc_check exc_unwind_4      # site A: live = {data}
   ...
   88  load data
   89  destroy                      # data freed on normal path (del)
   ...
   96  call maybe_raise 1
   97  exc_check exc_unwind_4      # site B: live = {other}, data already gone
   ...
   107 exc_label exc_unwind_4
   108 none
   109 return                      # pad drops NOTHING at either site
   ```

The pad currently does zero drops, so today site A leaks `data` and site B
leaks `other` (and `data`, correctly, is not leaked there since it was
already freed). This is worse than "uses the wrong single list" — there is
no list at all. Any fix that tries to attach ONE static drop-list to
`exc_unwind_4` is provably wrong: the correct set at A is `{data}` and at B
is `{other}`, and they are disjoint, so no single list is correct for both,
and a list containing both would double-free/invalid-free whichever one is
already gone at a given site.

## Why a flat-MIR-text patch to `exc_rewrite()` cannot work

`exc_rewrite()` runs over the already-flattened MIR text and does not know,
per `exc_check`, which locals are actually live/owned at that exact point —
that information only exists during lowering (`pipeline_v2.tg`) or via a
real dataflow pass over the CFG (`own_dataflow.tg`'s `run_dataflow()`
init-state at block entry). Patching the shared label after the fact would
require re-deriving per-site live sets with another ad hoc analysis —
duplicate, fragile work that the dataflow pass already does correctly.

## Proposed mechanism: per-call-site pad splitting at lowering time

In `pipeline_v2.tg`, wherever a call that can raise is lowered (the code
that currently emits `call ...; exc_check exc_unwind_N`), stop targeting one
shared function-level label. Instead:

1. Give each raising call site its own unique pad label, e.g.
   `exc_unwind_4_site7`, generated the same way temp labels are already
   allocated elsewhere in the lowerer.
2. Immediately after emitting the call and `exc_check <site-label>`, emit
   the pad body inline (or deferred to the end of the function, order
   doesn't matter to codegen): the pad contains `release`/`destroy` for
   exactly the owned locals the lowerer knows are live-and-owned at that
   lexical point (the same bookkeeping `use_safe`/`stmt_safe` already
   maintain for the normal-return exit path — the owned-locals set at a
   program point is already computed for drop-insertion on normal exits;
   reuse that same set for the exception exit at that point instead of
   recomputing anything new).
3. End every per-site pad with a `jump` to one shared re-raise tail
   (`exc_unwind_4_tail`) that does the actual unwind/propagate-exception
   work, which is identical regardless of which site raised — only the
   drop list differs, not the unwind mechanics.
4. This requires no change to `own_dataflow.tg` itself; it only requires
   that the lowerer's existing per-point owned-set tracking (already used
   for `use_safe`'s normal-path drops) also be emitted at each `exc_check`
   instead of being discarded there. `own_dataflow.tg` remains useful as
   the independent `--own-diff` oracle to verify the new per-site pads
   match its CFG-computed live sets (should be true by construction, since
   both read from the same live/owned state — but worth checking as a
   regression gate during implementation).

## Why not implemented in this pass

This changes the lowerer's exception-call-site codegen path, which is
exercised by every `try`/`except` in every compiled program, including the
compiler's own source. It requires: implementing the per-site label
allocation, wiring the existing owned-set snapshot into the exception exit
(not just the normal exit), a new shared re-raise tail block, and then the
full mandatory verification (3-generation self-hosting with byte-identical
gen2/gen3, nested try/except double-free probes using `probe2.tg`/
`probe3.tg` as permanent regression cases, full existing regression suite,
`--selftest` x5, real RAM measurement). That is substantially more surface
area than a single one-shot pass can safely verify, so per "better left
undone than fixed wrong," this pass stops at a confirmed structure and a
concrete mechanism rather than risking an unverified codegen change to the
exception path.

## Update 2026-12-14: the CL_SHARED/counted half turned out not to need
## per-site splitting at all, and is now fixed

Reading `exc_finish`/`exc_rewrite` and `m8_rewrite` together (both in
`pipeline_v2.tg`) found a second, independent ownership mechanism that the
first pass of this design doc did not distinguish from the CL_UNIQUE
direct-`destroy` case above: Tigr tracks two disjoint kinds of locals.

- **CL_UNIQUE** locals (e.g. `probe2.tg`/`probe3.tg`'s plain `list[int]`
  locals, never aliased): no refcount, dropped by an explicit `destroy`
  emitted into the MIR at specific lexical points during lowering
  (`trk_live`/`trk_drop_*`). This is the case the rest of this document is
  about, and it is still unsolved — see below.
- **CL_SHARED/counted** locals (MEM-M8: a value that can be aliased —
  `dict`, `set`, a class instance held by more than one binding, etc.):
  reference-counted. `m8_rewrite` (run *before* `exc_finish`, so it never
  sees the exception pads at all) wraps every `store` of such a local with
  `retain`/`release` of the OLD value first, and every local starts life
  as `None` at `func_begin`. This gives an invariant that holds at *every*
  point in the function, not just at `return`: each MEM-M8-tracked local is
  always either `None` or a currently-owned value — never garbage, never
  already-released. Releasing **all** of them is therefore always safe, at
  any program point, exception pad included — no per-site live-set is
  needed for this category, because the mechanism was already
  live-set-agnostic (it releases unconditionally at `return` too).

Fix (implemented, `compiler/pipeline/pipeline_v2.tg`, `exc_rewrite`'s
`func_end` handling): when a function's unwind pad is needed, release every
MEM-M8-tracked local and parameter of that function right after
`exc_label exc_unwind_N`, before the existing `none; return`. The function
name is captured at `func_begin` and looked up via `info.find_fn` to get
`self.drops.counted_names(fi, ...)` — the exact same lists `m8_rewrite`
already uses for the normal-return case.

Verified before commit:
- 3-generation self-hosting from the `main`-merged seed compiler
  (`daomai-main-merged`): gen2 and gen3 SHA-256 identical.
- `probe4.tg` (new: one raising call, two aliases of the same `dict` live
  at the raise point, no inner `try`): old compiler leaks 180 objects over
  20000 iterations (`alloc=180020 free=179840 live=180`); fixed compiler:
  `free=180020 live=0`.
- `probe6.tg` (new: the raise is two call-frames deep — `middle` calls
  `inner`, which raises; both frames hold an aliased `dict`): old compiler
  leaks 360; fixed compiler: `live=0`. Confirms each frame's own
  `exc_unwind` pad releases only its own locals, independently, as control
  unwinds through nested frames.
- `probe5.tg` (new: the raise is caught by a `try` *inside* the same
  function that holds the `dict`, execution continues normally afterward):
  `live=0` on both old and new — this path was already safe (it exits via
  the ordinary `return`, never through `exc_unwind`), confirming the fix
  changes behavior only on the previously-broken path.
- `probe2.tg`/`probe3.tg` (original CL_UNIQUE cases): unchanged on both old
  and new compiler (`live=2` either way) — expected and correct, since
  these use CL_UNIQUE locals, a different mechanism (see below); the fix
  does not touch that path, so no regression there either.
- 5 consecutive rebuild-and-run cycles of `probe6.tg`: identical
  `alloc`/`free`/`live` every time.
- A plain non-exception program (`tests/self_host_hello.tg`) still builds
  and runs unchanged (the new code only runs inside the pre-existing
  `need_unwind` branch, which is untaken when a function cannot raise).

This is committed to `fix/exception-pad-release` (not `main`, not pushed),
per the project's standing release gate.

## What remains: CL_UNIQUE locals (`probe2.tg`/`probe3.tg`'s original case)

The MEM-M8 fix above does not help CL_UNIQUE locals, because the safety
argument that made a blanket release correct for MEM-M8 does NOT hold for
them: a CL_UNIQUE local has no "always None or owned" invariant forced onto
it by every `store` (there is no M8-style wrapping for CL_UNIQUE at all),
so indiscriminately `destroy`-ing every CL_UNIQUE local of a function at
every possible exception pad would hit uninitialized/already-moved locals
and corrupt memory. This is the real reason the original analysis in this
document (per-call-site pad splitting, reusing `trk_live`) is still needed
for CL_UNIQUE — that part of the original design is unchanged and still
correct; see "Proposed mechanism" and "Why a flat-MIR-text patch... cannot
work" above.

One update to that plan: `own_dataflow.tg` (branch
`feat/ownership-redesign-proposal`, now at commit `9ab3745`, i.e. further
along than when this document first referenced it) already has a working
`build_cfg`/`run_dataflow`/`candidate_locals` CFG-and-liveness pass over
the *final* flat MIR (after `exc_finish`, exception edges included) — this
means the CL_UNIQUE per-site drop sets do not strictly have to come from
threading `trk_live` through every call-lowering site in `pipeline_v2.tg`
(invasive, many call sites). An alternative, likely lower-risk path: merge
or port `own_dataflow.tg` onto this branch, then add one self-contained
post-pass, run after `exc_finish` produces its output, that:

1. Builds the CFG of the already-finished MIR (reusing `build_cfg`, which
   already understands `exc_label`/`exc_check`/`exc_throw` edges).
2. Runs the dataflow to get, for each CL_UNIQUE local, whether it is
   live-and-owned at the block containing each `exc_check`/`exc_unwind_N`
   pad.
3. Rewrites each such call site to its own fresh pad label (the per-site
   splitting this document always called for), emits exactly the
   `destroy`s the dataflow says are needed there, then jumps to a shared
   re-raise tail that keeps today's unwind mechanics.
4. Verifies with `probe2.tg`/`probe3.tg` (already written, still the right
   regression cases — disjoint live sets at two sites, provably no single
   static list can be correct for both) plus the full protocol used above
   for the MEM-M8 half.

This is a separate, larger change (it affects codegen reachable from every
CL_UNIQUE local in the language, same risk class the original document
flagged) and was not attempted in this pass, per "better left undone than
fixed wrong" — the MEM-M8 half above was finished and verified in full
instead, since it was independently safe to ship on its own.
