# Ownership as post-MIR dataflow, not lower-time pattern recognition (2026-12-14)

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: `m8_owned_expr`, `temp_str`, `temp_list` and `use_safe` are methods of `MirLowerer`
> (`compiler/mir/lowering/core.tg`).

Prompted by the ecosystem owner after 14 reference-counting leaks were found in one afternoon
hunting a real RAM leak in a downstream project (DaoMaiViewPhone-Tigr; the chain is logged in
that project's `docs/porting/PERFORMANCE_REPORT.md`, ~39 rounds). Every one of the 14 was the
same shape of mistake in a different place: a classifier function in the lowerer answered
"is this value owned, and does someone still need to release it?" for one more syntactic shape
it had not been taught about yet, and answered wrong (silently - no trap, no wrong output,
just a slow leak only visible under `--mem-stats` over minutes of real traffic). This note asks
why that keeps happening, what Rust does instead, and sketches a redesign.

## 1. What Tigr does today

Ownership is decided **while lowering**, by a family of recognizer functions in
`compiler/pipeline/v2.tg`: `m8_owned_expr`, `temp_str`, `temp_list`, `use_safe`,
`stmt_safe`, `call_safe`, and others (a search for `m8_` and `*_safe` in that file is the full
list; there is no single registry of them, which is itself part of the problem). Each one
pattern-matches a *specific AST shape* - "a call whose result is passed straight into another
call", "a `.replace()`/`.upper()`/`.lower()` result rebound into a loop variable", "a list
display containing a constructor call", "a field store whose RHS came from a parameter" - and
decides, for *that shape only*, whether a `retain`/`release`/`destroy` is needed.

Backing this is a **static classifier** (`compiler/ownership/core.tg`) that gives every type
one of four classes (confirmed at `ownership.tg:116-119`):

| Class | Meaning |
|---|---|
| `CL_UNIQUE` | one owner at a time: static drop, no refcount |
| `CL_SHARED` | reference counted (the type, or a finding about it, says so) |
| `CL_UNCHECKED` | a binding the analysis hasn't looked at (mostly `rt/*.tg`, hand-audited instead) |
| `CL_PLAIN` | not tracked at all (`int`, `str` until M9, `dict`, `set`, `tuple`, ...) |

This classifier is sound for *types*. The bug is downstream of it: once a lowerer function
knows a value's type is `CL_SHARED` (needs counting), it still has to decide, **per syntactic
occurrence**, whether *this particular expression* is a fresh temporary that needs a release
after its last use, or a borrow that needs none. That decision is made locally, shape by shape,
with no mechanism that forces every shape to be covered. 14 counter-examples in one afternoon is
exactly what you would expect from a growing case list that nothing checks for completeness.

A worse instance just surfaced while chasing the leak further: `o.f = v` (`ownership.tg:
~5595-5609`) only emits `swap_attr` + `destroy` of the old field value when the field's static
type is proven `CL_UNIQUE`. When it falls to `CL_SHARED` - which happens whenever `v` comes from
something the classifier can't prove is uniquely owned, e.g. a function parameter - the lowerer
emits a bare `set_attr`: **no retain of the new value, no release of the old one, nothing**.
Per `MEMORY.md` section 4 this `CL_SHARED` field-store path was simply never implemented, not a
narrow bug in an otherwise-complete design. This affects every counted field of every class in
the language whenever it's assigned from a non-provably-unique source - plausibly the largest
single leak surface found in the whole investigation, and structurally different from the other
13 (those were missing cases in *expression* classification; this is a missing case in
*statement* lowering for field stores).

An earlier design pass in the same investigation (`docs/development/design/
owned-subexpr-release-gap-2026-12-14.md`, branch `feat/leak-gate-infra`) tried the obvious fix -
a post-lowering pass that walks the finished MIR and checks "did every value the classifier
called owned actually reach a release?" - and concluded it **cannot work as designed**: the
finished MIR carries no marker distinguishing "this temporary is owned, intentionally not
released because the consumer takes it" from "this temporary is owned, and a bug forgot to
release it". The information the check would need existed for one instant, inside the lowerer
function that decided the shape, and was never written down anywhere the MIR itself can be
asked. You cannot check completeness of a decision whose evidence is thrown away the moment it's
made.

## 2. What Rust does instead

*(General knowledge of rustc's architecture, not verified against rustc's own source for this
note - treat specifics as needing confirmation against current rustc documentation before
relying on them for an implementation.)*

Rust separates two concerns that Tigr currently conflates into one ad-hoc lowering step:

**Borrow checking** proves, before anything is dropped, that no value is used after it's moved
and no two live borrows conflict. This is the layer that makes Rust "deny by default, prove
to allow": if the compiler cannot construct a proof, it is a hard compile error - never a
silent guess that defaults to "probably fine, don't bother dropping this".

**Drop elaboration** is a separate, later pass, and it is the one directly relevant here. By the
time it runs, MIR is already built: every function is a control-flow graph of basic blocks, every
local variable is a numbered slot, and every syntactic shape in the source (chained calls, loop
rebinds, list literals containing calls, field stores from parameters - all 14 shapes found in
this investigation and any others not yet found) has already been lowered down to the *same*
small instruction set (`Assign`, `Call`, `Drop`, `SwitchInt`, ...). Drop elaboration does not
pattern-match the original syntax at all - it cannot, because by this stage the syntax is gone.
Instead it runs a **dataflow analysis directly over the MIR control-flow graph** (the relevant
rustc passes are conventionally named along the lines of `MaybeInitializedPlaces` /
`MaybeUninitializedPlaces` - confirm exact names against current rustc docs if implementing
against them precisely): for every local that has drop glue, compute, at every point in the
CFG, whether that local is still "maybe initialized" (something was moved into it and nothing
has since moved it out or dropped it). Where a local is initialized on *some* incoming paths to a
join point but not *others*, the analysis introduces a runtime "drop flag" so the generated code
asks at runtime; otherwise the answer is known statically. A `Drop` terminator is then inserted
at exactly the points the dataflow result calls for - loop back-edges, every early return, the
natural fall-through at the end of a block, unwind paths during a panic - mechanically, from the
dataflow result, not from recognizing what the original Rust syntax looked like.

The property this buys: coverage is **total by construction**, not by case-list size. A new
syntactic shape in the source language - some construct nobody had written a recognizer for -
still lowers to the same MIR instruction set, so the same dataflow pass handles it without
anyone having taught the compiler about that shape. There is no "shape 15" waiting to be found,
because the pass never looked at shapes to begin with; it looks at CFG reachability and
init-state, which is exhaustive over *any* CFG by the nature of a fixed-point dataflow
computation.

## 3. Why Tigr's architecture can't get this for free, and what would have to change

The reason a post-MIR check didn't work here (section 1, citing the `feat/leak-gate-infra`
finding) is the direct analogue of why rustc's approach *does* work: rustc's MIR is a
**complete, self-describing artifact** before drop elaboration ever runs - every local, every
place, every statement is already final. Tigr's MIR, as currently generated, is not: ownership
decisions are baked into *which instructions get emitted at all* during lowering, with no residual
marker saying "a decision was made here, and here is what it was" for a later pass to re-check or
recompute. Making Tigr's ownership handling look like Rust's is therefore not "add one more pass"
- it requires the MIR itself to change shape first:

**Step 1 - a type-level "needs drop" predicate, reusing what exists.** `CL_UNIQUE` and
`CL_SHARED` (and, once M9/M10 land for `str`/`dict`/`set`/tuples/closures, their counted
equivalents) already answer "does this *type* ever need a drop/release at all" - this part does
not need to be rebuilt, only exposed as a single query usable by a later pass instead of being
read ad-hoc by a dozen lowering-time functions.

**Step 2 - MIR that can be asked, not just produced.** Every "this is a fresh counted value"
creation (the shape-specific allocation points `temp_str`/`temp_list`/the class/tuple
constructors/the runtime's own `rt.alloc_obj`, per `MEMORY.md` 5.2) needs to go through a
*single* MIR-level marker per local - e.g. a per-local "has drop glue" flag computed purely from
that local's static type via step 1, independent of which source shape produced it. Once this
flag exists, the lowerer no longer needs to decide ownership per-shape at emission time; it only
needs to emit normal `Assign`/`Call`/`SwitchInt` instructions and let the flag say which locals
are candidates for a later pass.

**Step 3 - the dataflow pass itself.** A forward fixed-point analysis over the already-built MIR
CFG per function: state = set of "has drop glue" locals currently initialized; `Assign` to a
local sets it initialized, a move/consumption clears it, a join point (two incoming edges from a
branch, or the back-edge of a loop) takes the intersection (only initialized if initialized on
every incoming path) and iterates to a fixed point for loops (an edge pointing backwards needs at
least one re-iteration before the join is stable - standard worklist dataflow, not a new
algorithm class; Tigr's MIR is far simpler than Rust's - no closures-as-separate-MIR-bodies, no
async state machines, no monomorphization - so this pass should be considerably smaller than
rustc's equivalent).

**Step 4 - mechanical insertion, and retirement of the old path.** Wherever the dataflow result
says a "has drop glue" local stops being initialized on a given path (falls off the end of a
block with nothing moving it out, an early `return`, a loop iteration ending, an unwind edge)
emit `release`/`destroy` there. This *replaces* `m8_owned_expr`/`temp_str`/`temp_list`/
`use_safe`/`stmt_safe`/`call_safe` and the `CL_SHARED` field-store gap entirely, rather than
patching alongside them - keeping both systems running in parallel only makes sense as a
transitional cross-check (build both, assert they agree, until confidence is high enough to
delete the old one), not as a permanent dual path.

## 3b. A structural fact that changes step 3's shape: Tigr's MIR is a flat instruction stream, not a block graph

Checked against `compiler/MIR.md` (not assumed): Tigr's MIR as emitted today is a **flat linear
instruction stream** with `label L` / `jump L` / `branch_true L` / `branch_false L` /
`exc_label L` — the stack-machine style shown throughout `MIR.md` (e.g. the `if`/`while`/`for`
lowerings at `MIR.md:231-237`, exception pads at `:779-810`). There is **no existing data
structure of basic blocks with explicit successor edges** the way rustc's MIR has one natively.
Section 3's step 3 ("a forward fixed-point analysis over the already-built MIR CFG") therefore
needs a **step 3a that does not yet exist**: build the block graph from the flat stream before any
dataflow can run.

**Step 3a - CFG construction from the flat stream (needed, not yet designed in section 3):**
1. Scan the instruction stream once; start a new block at the function entry, at every `label L`,
   and immediately after every `jump`/`branch_true`/`branch_false`/`return`/an `exc_throw`/
   `exc_check` that can transfer control (the instruction after a `jump` is unreachable by
   fall-through and starts fresh only if some other `label` also points there).
2. Each block's successors: a `jump L` block has one successor (the block starting at `L`); a
   `branch_true`/`branch_false L` block has two (the block at `L`, and the block that follows it
   in stream order, i.e. the "else" fall-through); a block ending in `return` has none; a block
   whose last instruction is a `call`/arithmetic op that can trap into an `exc_label` pad (per
   `MIR.md`'s exception section, `:725-810`) also has an edge to that pad - confirm with
   `MIR.md`'s own exception-flow description before implementing, this note does not re-derive it
   in full.
3. "Locals" for the dataflow are every storage slot the lowerer already names with `store`/`load`
   - both source-level variables and the compiler's own synthetic ones (`__sc_N` for short-circuit
   results, `__ai_N` for index-bounds checks, `__for_idx_I`/`__for_iter_J` for `for` loops, per
   `MIR.md`'s own naming). A synthetic local only needs tracking if its static type has drop glue
   (step 1's query) - most do not (ints, bools), so the tracked set in practice should be much
   smaller than "every local in the function".

This is the main reason section 4's step 1 of 4 ("expose the type query, no behavior change") is
correctly sequenced first and step 3 ("implement the dataflow pass") is the largest of the four:
step 3 now implicitly includes building the CFG, which step 1's existing text did not call out as
separate work. Re-estimate step 3's size upward accordingly when scoping actual effort.

## 3c. Dataflow pseudocode, in terms of the structure above

```
# Step 1 (exists): needs_drop(static_type) -> bool
#   true iff static_type's class is CL_UNIQUE or CL_SHARED (or, once landed, the M9/M10
#   counted-str/dict/set/tuple/closure equivalents).

# Step 3a: build_cfg(instrs) -> list[Block]
#   Block = { id, instrs: list[Instr], succs: list[BlockId] }
#   (construction as in 3b above)

# Step 3: per function, after build_cfg:
tracked = { local | needs_drop(static_type(local)) }   # usually small
block_in  = { b.id: empty_set  for b in blocks }        # "maybe initialized" entering b
block_out = { b.id: empty_set  for b in blocks }        # "maybe initialized" leaving b

def transfer(block, in_set):
    state = copy(in_set)
    for instr in block.instrs:
        if instr is Assign(local, _) and local in tracked:
            state.add(local)                      # a fresh owned value now lives here
        elif instr is Move-out(local) and local in tracked:
            # local's value is consumed as an owned argument, a return value, or
            # explicitly dropped already — it no longer needs a drop on this path
            state.remove(local)
        elif instr is ExplicitRelease(local):       # if one already exists on this path
            state.remove(local)
    return state

# meet at a join point = intersection: a local is "maybe initialized" at the join only if
# initialized on EVERY incoming edge — this is the safe direction (MaybeInitializedPlaces-style,
# matching MEMORY.md 3.1's rule that a value needs exactly one release on every exit path: if any
# predecessor had already dropped it, treating it as still-live at the join would double-drop).

worklist = all block ids
while worklist not empty:
    b = worklist.pop()
    new_in = intersect(block_out[p] for p in predecessors(b))   # entry block: empty set
    if new_in != block_in[b]:
        block_in[b] = new_in
        block_out[b] = transfer(blocks[b], new_in)
        worklist.add_all(successors(b))   # may need to revisit, including loop back-edges

# Step 4: for each block b, for each local still in block_in[b] or made live inside b that is
# NOT in block_out[b] by the block's end (fell out of scope, consumed, or the block has no
# successors — i.e. it returns) — emit release(local) [CL_SHARED] or destroy(local) [CL_UNIQUE]
# at that point, using the existing classifier to choose which. A local live in block_out[b] but
# with no successor block at all (end of function, natural fall-off) is dropped at that point too
# — this is function-exit "locals in order of first binding", already specified in MEMORY.md 3.1.
```

Special cases to re-check against the 15 shapes already found in this investigation (see
`DaoMaiViewPhone-Tigr/docs/porting/PERFORMANCE_REPORT.md` for the full list) before trusting this
covers them:
- **Function parameters**: never start "initialized" for drop purposes in `block_in` of the entry
  block (MEMORY.md 3.1's D1: "a parameter is not an owner") — they are borrowed inputs, not
  tracked locals, *unless* the function itself reassigns the parameter name to a fresh owned
  value, at which point from that `Assign` onward it is tracked exactly like any other local.
- **Loop-rebound locals** (biến thể gây lỗi `bc49eb4`, "retain thừa khi gán lại biến vòng lặp từ
  `.replace()`"): handled for free by the dataflow once the loop body's `Assign` to the loop
  variable is just another `Assign` in the transfer function — the old shape-specific gate that
  got this wrong does not exist in this design.
- **Return value / value moved into another call as an owned argument**: both are "Move-out" in
  the transfer function above — the per-shape `temp_str`/`temp_list`/`lower_args_held` recognizers
  this redesign retires are exactly what currently decides this ad hoc; the dataflow instead sees
  "this local flows into something that consumes it" uniformly, regardless of whether that
  consumer is a `return`, a call argument, or a field store.
- **Field stores (`o.f = v`, the `CL_SHARED` gap, `ownership.tg:~5595-5609`)**: becomes a plain
  "Move-out of `v`'s local (if `v` was itself a tracked local) plus a release of the old field
  value" - the exact gap found is retired as a special case entirely, because the dataflow does
  not distinguish "stored into a field" from "stored into a local" as different kinds of move; it
  only asks "is this local still maybe-initialized after this instruction".
- **Exceptions / early return mid-function**: the `exc_label` pad and every `return` are just
  additional blocks/edges in the CFG (3b point 2) - the dataflow's join-point handling already
  covers "this local was dropped on the exception path but not the normal path" by including the
  pad as a predecessor of whatever block follows it, same as any other branch.
- **Closures/captures**: `MIR.md`'s closure representation was not re-read in this pass - flag as
  **unverified**, confirm against `MIR.md`'s closure section before relying on this design
  covering them; a closure's captured locals may need their own tracked-set entries distinct from
  the enclosing function's.

## 3d. Safe transition plan (sharper than section 4's "keep both, cross-check")

Add a build flag (not on the release path, no cost to `--mem-stats` runs already paying counting
overhead) that runs **both** mechanisms on the same compiled unit and does not change codegen
based on the new one at all in its first landed form:
1. The existing `m8_*`/`*_safe` family runs exactly as today and emits exactly as today -
   zero behavior change.
2. The new dataflow pass (steps 1-3, no step 4 yet) runs *after* lowering, purely as an
   **observer**: for every point the old mechanism emitted a `release`/`destroy`, and for every
   local the new pass's dataflow result says should have been dropped there, record both. Print
   a diagnostic line for every **disagreement** (old emitted but new says no drop needed here, or
   new says drop needed but old emitted nothing) with enough detail to find the source line
   (function, local, instruction offset).
3. Run this flag across the compiler's own self-compile and all of `compiler/tests/corpus/`,
   collect every disagreement into a list. Each disagreement is either: the 15th+ shape the old
   mechanism still gets wrong (expected — this is the whole point), or a bug in the new dataflow
   pass itself (also expected while step 3 is new code) - triage each one before trusting either
   side.
4. Only after the disagreement list is empty (or every remaining disagreement is understood and
   confirmed to be the old mechanism's bug, not the new pass's) does step 4 - switching codegen to
   the new path - become safe to attempt, and even then behind its own flag for one more round of
   the full self-hosting + probe-suite gate before touching `main`'s default path.

This turns "how many more shapes are there" from an open question answered one afternoon at a
time (as this investigation did, 15 times) into a single automated run that finds all of them
against the compiler's own corpus before any of them reach a downstream user.

## 4. Scope, acceptance, and how big this really is

This is not a one-sitting patch; it is roughly the size of one of the ADR-0023 M-steps already
catalogued in `compiler/MEMORY.md` section 8 (compare to M8's "counts for shared lists and
objects" in scope and risk), and arguably the one that makes the other, later M-steps (M9/M10
for `str`/`dict`/tuples/closures) land in a single place instead of needing their own
per-shape lowering-time logic the way M9 (`str`) already had to.

Rough shape of the work, as separable steps (each independently testable, matching the project's
own M-step convention):
1. Expose the type-level "needs drop" query (step 1 above) as a single function, used nowhere
   yet - no behavior change, pure refactor, trivially safe to land first.
2. Add the per-local MIR flag (step 2) and have the lowerer populate it, still *not* consuming
   it anywhere - again no behavior change yet, just data being recorded.
3. Implement the dataflow pass (step 3) and run it in a **report-only, non-emitting mode**:
   compare its conclusions against what the existing `m8_*`/`*_safe` machinery currently decides,
   on the compiler's own self-compile and on `compiler/tests/corpus/`, logging every
   disagreement. This step alone, if landed first, directly answers "how many more shapes are
   there" without touching codegen - the honest way to find out whether 14 was the end of the
   list or the middle of it.
4. Once disagreements are understood (either the new pass is right and the old one is the 15th
   bug, or vice versa), switch emission over (step 4) behind a build flag, keep the old path as
   a fallback for one release, then delete it.

Acceptance gate for the whole redesign, reusing work already done rather than inventing new
tests: self-hosting fixed point (compiler compiles itself to a stable point across generations -
already the discipline every one of the 14 individual fixes in this investigation was held to),
`compiler/tests/check_all.ps1` and `check_mem.ps1` passing, and - critically - **every one of
the 14+ regression probes accumulated during this investigation** (scattered through
`E:\github\Tigr\.scratch\mem9check\` and referenced throughout
`DaoMaiViewPhone-Tigr/docs/porting/PERFORMANCE_REPORT.md`) collected into the formal
`compiler/tests/` suite and passing with `live=0`, so this redesign is checked against every
concrete shape that has already bitten this codebase once, not just a few newly invented
cases.

Risk note carried over from the investigation itself: one of the 14 individual fixes
(`a9dd4ed`, the constructor-call-as-argument gate) came within one missed test of landing a
`STATUS_HEAP_CORRUPTION` bug in `main`, caught only because the self-hosting check was run for a
full three generations instead of two. A change of this scope - replacing the ownership
emission path wholesale - needs at least that level of scrutiny, applied for longer, before any
version of it reaches `main`.

## Status

Design only. No code written. Branch `feat/ownership-redesign-proposal`, not merged, not pushed.
