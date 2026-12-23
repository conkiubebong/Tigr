# MEM-01: closures are not ownership-tracked values (root cause + why not fixed this pass)

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: `MirLowerer` and `lower_closure` are in `compiler/mir/lowering/` (`core.tg`).

## Root cause (confirmed by reading code, not guessed)

Every closure, capturing or not, is heap-allocated via `fn_make`
(`compiler/native/win/codegen/core.tg:2024-2060`, tag `WIN_GC_TAG_CLOSURE = 6`,
`compiler/native/win/gc.tg:74-79`). The **destroy walk already handles this tag
correctly** (`win_gc.tg:420-435`, `d_k_closure`): it walks the capture slots masked
as refs and releases each one through the normal worklist, exactly like a list or a
tuple. So the runtime GC machinery for closures is not the gap.

The gap is in the ownership *type system*, one layer up. `OwnershipChecker.owned()`
(`compiler/ownership/core.tg:1039-1047`) is the single predicate that decides
whether a type "has move semantics and a destructor" at all:

```
def owned(self, info: TypeInfo, t: int) -> bool:
    k: int = info.kind(t)
    if k == TK_LIST and info.is_array(t):
        return False
    return k == TK_LIST or k == TK_CLASS
```

`TK_FUNC` (closures/function values, ONO-0421) is not in this list. Every other
classification function used by the lowerer chains off `owned()` or off
`MirLowerer.m8_ptr()` (`compiler/pipeline/v2.tg:16523-16532`, which also only
recognizes `T_STR`/`T_BYTES`/`TK_LIST`(non-array)/`TK_CLASS`/`mir_managed_dict`). A
closure-typed value is therefore invisible to the whole counted/CL_SHARED/CL_UNIQUE
machinery: no drop point is ever generated for it, it is never a "ref" child when
masking a class's fields (`class_refs`) or a list's elements (`REFS`), and it is never
released at scope exit, return, or the variant-16 exception pad.

`lower_closure()` (`pipeline_v2.tg:18877-18905`) still issues a `retain` on each
*capture* that is itself a counted value (list/class/str/managed-dict), because the
capture's own type is tracked even though the closure holding it is not. That retain
is the only operation ever performed; nothing ever pairs it with a `release`, because
nothing ever calls `release`/`destroy` on the closure pointer itself. The code already
says this plainly:

> `pipeline_v2.tg:18897-18899`: "MEM-M8: a capture is an owner for as long as the
> closure lives (closures are not counted yet: it keeps the count, a leak at worst)."

A related comment in `own_is_captured()` (`ownership.tg:5424-5437`) independently
confirms the project's own stance on this area: a prior crash
(`win_test_closure_escape.tg`, heap corruption) came from *half*-tracking a captured
value's ownership, and the fix deliberately erred toward "leak safely" rather than
risk a double-free, explicitly filing closures under "M8/M10, not M5" — i.e. already
flagged internally as a separate, not-yet-done milestone.

## Probe confirming the leak (already done by the investigating agent)

`.scratch/mem9check/probe_closure_capture_unused.tg`, compiler `main` @ `70ee939`:
N=3000 → `live=9000`; N=9000 → `live=27000` (exact 3x, `free=0` both times, unbounded).

## Why this pass does not fix it

Making closures real counted values is not a local patch; it requires extending the
ownership type system to a **third ownable kind** alongside list and class, because:

1. `owned()` would need `TK_FUNC` added, which immediately activates the *entire*
   OwnershipChecker pipeline for every closure-typed binding in the whole program
   (drop-point generation, CL_UNIQUE/CL_SHARED classification, move/borrow checking,
   `own_build_counts`/`own_build_drops`) — not just the leaking case, every function
   value anywhere, including the zero-capture `__fnval.F`/`__bound.C.m` adapters that
   are currently plain heap blocks nobody ever touches ownership-wise.
2. `m8_ptr()` and `mark_refs`/`class_refs`-mask generation (which decide whether a
   class field or list element holding a closure is a "ref" child to walk on destroy)
   need the matching change, everywhere they are consulted — list element typing,
   field typing, parameter typing, return typing.
3. The existing `own_is_captured()` safety net (section above) was written
   specifically *because* half-tracking a captured value caused a heap-corruption
   crash before. Extending tracking to the closure value itself is the same class of
   change at a larger scale: every call site that currently assumes "a function value
   is never owned, never released, never double-freed" (the whole adapter-generation
   path, `lower_value_call`, `lower_value_args`, bound-method dispatch) would need to
   be re-audited for a case where that assumption no longer holds.
4. Self-hosting risk is high: the compiler itself uses closures (lambdas, nested defs,
   callbacks) throughout its own ~300+ files, so this change exercises itself on every
   build, not just on a narrow test corpus.

This matches exactly the kind of change the session's standing rule flags as "too
risky/complex for one pass, write a design doc instead" (the same posture taken for
variant 16's CL_UNIQUE half, which took three attempts and is still open).

## Recommended path for a future pass

1. Add `TK_FUNC` to `owned()` and `m8_ptr()` behind a dedicated flag (mirroring how
   `drops.m8_on`/`m9_on` gate earlier milestones), so the change can be toggled and
   measured independently (`--own-diff`-style dual-run comparison first, like variant
   16's design doc recommended for CL_UNIQUE).
2. Audit every site that currently special-cases "a function value never needs a drop
   point": `lower_value_call`, `lower_value_args`, `lower_adapter`, bound-method
   dispatch, and the `__fnval`/`__bound` name tables — these assume closures are inert
   today.
3. Reuse the existing `d_k_closure` destroy-walk (already correct) and the existing
   `own_is_captured()` safety-net pattern (already erring toward "leak not crash") as
   the two pieces that do NOT need to change.
4. Mandatory: 3-generation self-hosting, the full regression suite (16+ variants),
   new probes for closures stored in fields/lists/dicts (not just locals), closures
   called after a sibling capture was released, and recursive/mutually-capturing
   closures (potential reference cycles once closures become counted — note this
   would also need the already-known-missing cycle collector, see this session's
   separate `probe_refcycle.tg` finding).

## Practical severity note for DaoMaiViewPhone-Tigr

This leak only fires for closures that escape the scope that created them (stored in
a field/list/dict, or returned) *and* are eventually dropped without ever being
called again — a closure created and called immediately in the same expression is
retained and released in balance by its enclosing scope's normal temp handling and
does not leak by itself (the capture's retain is paired with that scope's own release
of the local it read from, not with releasing the closure). The real-world exposure is
therefore limited to "callback factory" / "event handler created per iteration and
discarded" patterns — worth a follow-up grep of DaoMaiViewPhone-Tigr for that specific
shape before prioritizing the fix above other open items.
