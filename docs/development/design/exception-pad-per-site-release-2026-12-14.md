# Exception-pad release fix (variant 16) — confirmed structure and proposed mechanism

Status: design only, not implemented. Branch `fix/exception-pad-release` (from `main` @ `2e36ef5`).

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

## Concrete next steps for whoever picks this up

1. Find the call-lowering site in `pipeline_v2.tg` that currently emits
   `exc_check exc_unwind_N` (search for where `exc_unwind` labels are
   allocated/emitted) and the code that currently emits the normal-return
   drop sequence from the same owned-set tracking.
2. Change label allocation to be per-call-site instead of per-function.
3. Emit the per-point owned-set's drops into each new pad, then a `jump` to
   one shared tail that performs today's `exc_unwind_N` behavior (today:
   `none; return`, i.e. propagate).
4. Regression files to add permanently (already written, reusable as-is):
   `probe2.tg` (same live set at two sites — must still get exactly one
   drop of each local, no double-free), `probe3.tg` (disjoint live sets at
   two sites — must drop exactly the right one per site, never both, never
   neither).
5. Full verification protocol before any commit, per project standard.
