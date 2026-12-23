# The owned-subexpression-release gap, and a static check for it (2026-12-14)

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: the AST shapes are recognized in `compiler/mir/lowering/` (`m8_owned_expr`).

## The bug class

Found chasing a real RAM leak in a downstream application (DaoMaiViewPhone-Tigr,
using DaoMaiUI): a call that produces a fresh, counted value (`str`, `list`, ...) leaks
one retain whenever the lowerer fails to recognize the call's result, used directly as
a sub-expression, as "owned, needs a release after its consumer is done" (MEMORY.md
3.1's "temporary" row, D1's argument-release rule). Three shapes found and fixed or in
progress as of this commit:

1. `sorted(xs)` / `xs.copy()` / `xs[a:b]` on a `list` of unboxed elements, called as a
   top-level expression — `2dd9abe`, merged `main`. Root cause: `m8_owned_expr` asked
   `m8_refs_list(t)` (do the *elements* need counting) instead of `m8_counted(t)` (does
   the *list itself* need counting) — always false for `list[int]`.
2. `h.label()` / `h.label_list()` — a user method called on an object reached through
   an expression (not a bare local), its result passed straight into another call
   (`sink(h.label())`) — `d28e813`, branch `fix/nested-call-arg-release`, not yet
   merged. Root cause: `temp_str()`/`temp_list()` recognized only str-builtin-methods or
   list-display/slice/comprehension as owned temporaries, not a call to a user method.
3. `label_text(s)` — a free function (not a method) returning `str`, called as a direct
   argument of another call — found, fix in progress downstream (see
   `fix/nested-call-arg-release` follow-up work); same family, different AST shape
   (`N_CALL` whose callee is a plain name, not an attribute access).

All three are variations on one theme: **a classifier function somewhere in
`compiler/pipeline/v2.tg` enumerates the AST shapes it recognizes as "this
call's result is an owned temporary", and misses a shape.** The miss is silent: no
trap, no wrong output, no crash — the program runs correctly and leaks slowly. It was
only found by running a real workload under `--mem-stats` and noticing `str free=0`
long after the fact. A regression test (`win_mem9_owned_subexpr.tg`, this branch) now
covers the three shapes above, but by construction a test suite can only catch shapes
someone thought to write a test for — the next shape (list comprehension result passed
to a method, a dict literal built in an argument position, a ternary whose branches are
both owned calls, ...) could just as easily be missed the same way.

## Why a test suite isn't the complete answer

A `win_mem9_*` test is a *dynamic* check: it proves a specific program's specific
*runtime* behavior is correct, for whatever inputs that program happens to exercise.
It says nothing about the *next* program a Tigr or DaoMaiUI author writes that hits an
unrecognized shape — that one leaks silently again, exactly like this one did, until
someone happens to run it under `--mem-stats` for long enough to notice. For an
ecosystem owner shipping both the compiler and widely-used modules (DaoMaiUI), the
better question is "can the *compiler itself* tell the difference between 'I correctly
decided this is borrowed' and 'I don't actually know, so I defaulted to borrowed and
might be leaking'?" — a question the current classifier can't answer about itself,
because every path through it returns a definite `True`/`False`, never "unsure".

## Proposed static check: an internal consistency assertion in the lowerer

The idea (not yet implemented — this is the design to pick up from): for every call
site, the lowerer already decides "is this result consumed in a way that needs a
`release`/`destroy` later, or is it discarded/returned/stored immediately and someone
else's problem?" What it does *not* currently do is cross-check that decision against
a structural fact that's easy to state and check without understanding the program's
semantics at all: **every value the classifier calls "owned" must have, on every
control-flow path out of the enclosing statement, exactly one `release`, `destroy`, a
store into a binding that itself will be released, or a `return`/`raise` that hands it
to the caller.** A value with zero such paths is the exact bug class above. A value
with more than one (double-release) would be an equally serious bug the current test
suite would already have caught via `--mem-debug`'s use-after-free trap, so the
asymmetry is real: *under*-counting is silent, *over*-counting traps.

Mechanically, this only needs bookkeeping the lowerer mostly has already: for every
MIR value the classifier marks `owned`, record its creation point; after lowering the
enclosing function, walk every emitted `retain`/`release`/`destroy`/`return` and
confirm each recorded owned value reaches exactly one of them on every path (a simple
forward dataflow over the already-built MIR, not a new analysis framework — reuse
whatever "under"/"can" reachability machinery `MIR.md:726-737` already describes for
exception padding, since it's answering a structurally similar question). Gate it
behind a new build flag, say `--own-notes` (already exists per `daomai build --help`
for a related purpose — read what it prints today before reusing the name; if it's
not free, pick a new one, e.g. `--check-owned-release`), so it costs nothing in a
normal release build and nothing in `--mem-stats` runs that are already paying the
counting overhead. Running it over the compiler's own self-compile and over
`compiler/tests/corpus/` would be the acceptance gate for this feature: zero
"an owned value has no release path" findings on code that today passes
`check_mem.ps1` with `live=0`, and at least one finding on each of the three
regressed-until-fixed shapes in `win_mem9_owned_subexpr.tg` if you temporarily revert
their fixes.

## Status

Not implemented in this pass — scoped as a design only, per instruction to not land a
half-working static analysis on a branch. `win_mem9_owned_subexpr.tg` (this branch,
`feat/leak-gate-infra`) is the dynamic half of the safety net and is real, verified,
and ready to go green the moment `fix/nested-call-arg-release` (and the free-function
variant) merge. The static half above is the harder, more valuable half for actually
preventing a fourth shape from reaching another downstream user silently: it is a
reasonable next compiler milestone, scoped at roughly the size of one of the ADR-0023
M-steps (`compiler/MEMORY.md` section 8), not a one-sitting patch.
