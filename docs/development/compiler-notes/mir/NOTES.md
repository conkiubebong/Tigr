# MIR, verifier and reference evaluator notes (crates `tigr_mir`, `tigr_eval`)

Reference: `docs/mir.md`. Input: the HIR (`docs/hir.md`). Same crate rules as the frontend: zero
third-party crates, `#![forbid(unsafe_code)]`, docs on public items, deterministic output.

## Dependency order

```
tigr_hir, tigr_span <- tigr_mir <- tigr_eval (+ tigr_fmt) <- tigr_cli
```

## Invariants

- `FnId(0)` is `main`; other functions exist only when reachable from it (instances and default
  evaluators, created in first-request order). Block 0 is the entry and has no predecessors; every
  block is reachable (lowering prunes dead blocks).
- Joins use block parameters only. `Branch` targets have no parameters.
- Temporaries: exactly one definition, dominating every use. Params/vars: assigned on every path.
- Operations never raise. Every ZeroDivisionError/ValueError is an explicit guard + `Raise`
  terminator (`docs/mir.md` §5). Operations may trap; `Inst.span` is then the trap location.
- `RangeLen` yields an unsigned count in an `int` local; `CounterDec`/`CounterAdvance` wrap.
- Lowering of expressions is iterative (task stack + value stack); never recurse along the first
  child of an HIR expression. The verifier, the dump and the evaluator are flat loops; the
  evaluator uses an explicit frame stack (call depth limit `MAX_CALL_DEPTH`, not a G1 contract).
- Identifiers are numbered with checked conversions (Security Revision, SR-CB-007): `FnId`, `StrId`,
  `BlockId` and `LocalId` come from `checked_id` (`tigr_span::Limits::next_id`), never from an `as`
  cast. `try_lower(program, &limits)` returns `LimitExceeded` (`E0500`: `functions`, `string
  constants`, `blocks in one function`, `locals in one function`) and no partial program; `lower`
  is `try_lower` with `Limits::DEFAULT` and panics at a limit, so drivers call `try_lower`. A new
  identifier type must be numbered the same way and get a lowered-limit test.
- Position of that `E0500` (diagnostics-and-cli §1: "the construct that crosses the limit, or
  position-less when it is the whole file"): a per-function limit gets `LimitExceeded::span` =
  the function being lowered (`lower_body`: `def` name of an instance, the default expression of a
  default evaluator, nothing for `main`). The program-wide limits (`functions`, `string constants`)
  carry no span; that reading is marked `SPEC-QUESTION(ONO-0052)` above `impl Ctx`. Every local of
  a function goes through `Builder::local`, the HIR's parameters and variables included; never
  push to `builder.locals` directly.
- `RangeLen` stores an unsigned count as the bit pattern of an `int`; the `as i64` in the evaluator
  is that reinterpretation, not a narrowing.

## Changing the MIR

Adding an `Op` or terminator means updating: `lib.rs` (docs, `can_trap`, `overflow_message`),
`lower.rs`, `verify.rs` (types and `op_operands`/`term_operands`), `dump.rs`, `tigr_eval`,
`docs/mir.md`, and the golden `tests/fixtures/*/mir.txt` / `eval.txt`
(`TIGR_BLESS=1 cargo test -p tigr_cli --test cli`).

## Tests

- `crates/tigr_cli/tests/eval_conformance.rs`: every run/trap/raise case of the plan through
  `tigr dev eval` (byte-exact stdout, exit status, stderr contract) and the target-oracle case.
- `crates/tigr_mir/tests/mir.rs`: every accepted plan program lowers to verified, deterministic MIR;
  deep expressions; verifier negatives.
- `crates/tigr_eval`: numeric unit tests (`num.rs`) and end-to-end tests (`tests/eval.rs`).
- `crates/tigr_mir/tests/limits.rs`, `crates/tigr_eval/tests/limits.rs`: the program of `SEC-03`
  (`p` on the complete file; 199 of the 200 expression levels), the maximal-depth program (the same
  with `q` further pairs of parentheses around the innermost `x`: the 200th level, FU-04) and the
  deepest-tree variant (the largest accepted number of minus signs) through lowering, the verifier,
  the `dev mir` dump and the evaluator, on the default stack of a test thread; the `E0500` negatives
  of lowering with their spans.
- `crates/tigr_eval/tests/gen_differential.py`: seeded CPython differential of the numeric
  operators (dev script, needs CPython; not run by `cargo test`):
  `python -I crates/tigr_eval/tests/gen_differential.py --tigr <tigr.exe> --seeds 1-5`.

## Tuples and fixed arrays (ONO-0070)

- New ops: `AggClone` (copy a value aggregate; the verifier rejects owned-element tuples and classes),
  `IndexGet` / `IndexSet` (bounds-checked array access, `int` or `usize` index, trap
  `index out of range`; `Op::can_trap` is true) and `FixedBinary(MulHigh, ..)` (`widening_mul`).
- Lowering: `Unpack` reads every element into a fresh temporary before assigning any target and drops a
  fresh aggregate source afterwards; `ForArray` is a counted loop over `IndexGet`; `WideningMul`,
  `ToBytes` and `FromBytes` expand to existing fixed-width ops (`Mul`/`MulHigh`, shifts, wrapping casts,
  `FieldGet`/`New`), so only `MulHigh` is new to the backends.
- Verifier: array layouts are checked once per program (`array_elements`), so one access is O(1).

## Exceptions (ONO-0073)

- A program with a `raise` or `try` is lowered in the propagating form (`raise.rs` decides: it also
  computes, as a least fixed point, which instances and default evaluators may raise). All other
  programs are lowered as before; keep it that way (the G1/G2 goldens depend on it).
- An exception is `(class id: int, name: str, message: str)`. Leaving a function stores it in the
  `%exc.*` globals (`EXC_FLAG`, `EXC_CLASS`, `EXC_NAME`, `EXC_MESSAGE`) and ends with
  `Terminator::Unwind`; call sites of may-raise functions test the flag (`Builder::check_pending`).
  `main` ends with `Terminator::Uncaught`. Only `%exc.*` globals may be stored outside `main`.
- `Builder::scopes` (loops, `Catch` handler regions, `Finally` bodies) replaces the old loop stack;
  `return`/`break`/`continue` run the `finally` bodies they leave (`run_finally_above`), each lowered
  once per exit path. `try` with `finally` inside a `finally` is rejected by sema (bounded duplication).
- Owned values are not unwound yet: sema rejects `raise`/`try` together with owned values. The
  per-raise-site drop lists, temporaries of an interrupted statement and a `return` through a
  `finally` with owned locals are the missing half of slice A.
## Guard-dominance verifier check (ONO-0050)

- Verifier check 7 (`check_guard_dominance` in `verify.rs`): for every guarded operation (§5 of
  `docs/mir.md`) the idom chain of the operation's block must include a block whose `Branch`
  targets a `Raise` block for the correct exception type.
- Helper `op_requires_guard(op) -> Option<Exception>`: returns the required exception for ops
  that need a guard; returns `None` for unguarded ops or when the operand is a constant that rules
  out the exception (non-zero divisor, non-negative shift count/exponent, non-NaN float, non-zero
  range step, any float constant for `FloatToInt`). IntPow/FloatPow also return `None` for a
  non-zero constant base (a negative exponent with a non-zero base traps, not raises).
- Guard lookup: 1-hop (direct Branch→Raise) for all exceptions except `ZeroToNegativePower`.
  `ZeroToNegativePower` uses a Branch-only DFS from each branch target because IntPow uses a
  2-level guard and FloatPow uses a 3-level guard; a fixed hop depth would miss the deeper levels.
- The check runs after `check_element_borrows` and only when no earlier errors remain. It recomputes
  the idom array (the same Cooper–Harvey–Kennedy algorithm as `check_definitions`).
- Error message: `"bb{N}: guard not dominant: {op_name} operation requires a dominating guard for
  {exception:?} on every path, but none was found (docs/mir.md §5)"`.
- Unit test: `verifier_rejects_unguarded_division` in `crates/tigr_mir/tests/mir.rs`.
- Conformance count: 112 accepted programs (98 original Revision 3 + 14 from Security Revision §5a).

## Lists (ONO-0072)

- `Type::List(ListId)` with the element type in `Program::lists`; operations `ListNew`, `ListLen`,
  `ListGet`, `ListReplace` (returns the displaced element; the lowering drops it afterwards when owned),
  `ListPush`, `ListPop`. `for x in xs` lowers to a counted loop that re-reads `ListLen` each iteration.
- Verifier rule (defence in depth, `check_element_borrows`): `ListGet` of an **owned** element is a
  borrow, usable only in its own block, only as the base of `FieldGet`/`ListLen`/`ListGet`/list methods,
  with no `Call`, `Drop`, `ListReplace`, `ListPush` or `ListPop` between definition and use.
- Tests: `crates/tigr_mir/tests/lists.rs` (types, borrow rule, lowering), `crates/tigr_eval/tests/lists.rs`
  (semantics, traps, exactly-once drops through the evaluator's leak/double-free check).
