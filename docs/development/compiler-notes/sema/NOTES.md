# Semantic analysis notes (crates `tigr_hir`, `tigr_sema`)

Contracts (in `tigr-control`): `specs/name-resolution.md` and `specs/type-system-g1.md`
(revision 2), [bootstrap CLI diagnostics](../../bootstrap/specifications/cli-diagnostics.md), `specs/g1-conformance-plan.md` (166 cases, copied to
`tests/conformance/` and run by `crates/tigr_sema/tests/conformance.rs`). HIR reference:
`docs/hir.md`. Diagnostic reference: `docs/diagnostics.md`. Same crate rules as the frontend
(`skills/frontend/NOTES.md`): zero third-party crates, `#![forbid(unsafe_code)]`, docs on public
items, no panics on any input that parses, deterministic output.

## Dependency order

```
tigr_span <- tigr_hir <----------------------\
tigr_span <- tigr_ast, tigr_diagnostics <- tigr_sema <- tigr_cli
```

`tigr_sema` does not depend on the lexer or the parser (only its tests do).

## tigr_hir

- Data only: `Program { functions, globals, instances, body }`, statements, typed expressions,
  `dump_program`. No analysis lives here.
- Everything a backend needs is explicit (see `docs/hir.md` §1). Adding a node or a field means
  updating `docs/hir.md`, the dump (`dump.rs`), `detach_children` (iterative `Drop`) and the golden
  `tests/fixtures/*/hir.txt` (`TIGR_BLESS=1 cargo test -p tigr_cli`).
- `Expr` implements `Drop` iteratively: fields cannot be moved out of an `Expr`; build nodes with
  `Expr::new` and match on `&expr.kind`. Expressions are arbitrarily deep along the first child;
  never recurse into it.

## tigr_sema

Entry point: `analyze(&ast::Module, &SourceMap, FileId) -> (Option<hir::Program>, Vec<Diagnostic>)`.
The tree must come from a file without syntax errors. The program is `Some` exactly when there is
no diagnostic. The analysis runs on its own 256 MiB thread (`ANALYSIS_STACK_BYTES`).

Pipeline (`lib.rs`): `resolve::resolve` (all of name-resolution, including definite assignment)
then `check::check` (types and instantiation); diagnostics are merged and sorted.

Implementation limits (Security Revision, SR-CB-007; diagnostics-and-cli §1 and §4.1; `E0500`):
- `analyze` = `analyze_with_limits(.., &Limits::DEFAULT)`. Only the `E0500` tests pass lowered limits.
- The file size is checked first (`Limits::source_bytes`, position-less `E0500`). That check is what
  makes every per-file count (module names, locals, parameters, functions, regions, default
  expressions) fit a `u32`: each counted item occupies at least one source byte.
- Those counts are converted with `crate::id32` (a `try_from`), **never with `as`**. `id32` records
  a failure in a thread-local flag and `conclude` then returns `E0500` and no program, so a truncated
  id cannot leave the analysis even if the bound above were wrong. A new counter that the source
  size does **not** bound must not use `id32`: number it with `Limits::next_id` and report `E0500`
  at the construct, as `Checker::request` does for instantiation keys (`function instantiations`,
  span = the call, or the `def` name for a function checked without a call).
- Instantiation keys stay below `u32::MAX` (`Limits::items`); the diagnostic order `inst + 1` and
  the `u32::MAX` sentinels of the resolver (`read_stamp`, `verified`) rely on that.

### resolve.rs

- `gate_stmt` / `gate_expr` are the single definition of "form not in G1" (`E0290`). The resolver
  reports; the checker calls the same functions and skips silently. Keep both in sync by going
  through these two functions only.
- A rejected construct is not descended into. Names bound anywhere inside it (targets, `as` names,
  walrus targets, pattern captures, nested `def`/`class`, imports) are bound as *poisoned*: their
  uses give no `E0200`/`E0201` and are silently untyped in the checker.
- Scopes: module (`ModEntry`, kind `Func`/`Var`/`Poison`) and one per module-level `def`
  (`FuncInfo.locals`, parameters first). A bare `x: T` declares the name; `(x): T` declares nothing.
- Definite assignment is one structured pass per body over bit sets (`state: Option<BitSet>`,
  `None` = unreachable). Valid because G1 has no `del`: facts only grow along a path, so the single
  pass computes the converged solution. **When `del` or `try` is enabled this must become a real
  fixpoint** (name-resolution §4.2). Literal `True`/`False` conditions cut edges at `if`, `while`,
  `assert`, `and`/`or`, conditional expressions. `E0201` is reported once per (scope, name).
- `Needs(f)` (§4.4) is not materialized: `needs_check` searches the reference graph breadth first
  from each module-level reference and memoizes "all needs assigned" per *region* (a straight-line
  part of the module body at one nesting level); a mark is valid while its region is active.
  `Reads(f)` is syntactic (unreachable reads and defaults count).
- `Resolved::bad_reads` lists the reads with `E0201` and the references with `E0202`: the checker
  types them as failed (root-cause rule), so nothing that depends on them is reported.

### check.rs, expr.rs, call.rs

- `R = Result<hir::Expr, Fail>`. `Fail::Unresolved` is the `⊥` of type-system §5.4 (keeps a body
  pending); `Fail::Error` means "already diagnosed, or depends on something diagnosed". Both are
  absorbing: **a node with a failed operand reports nothing**. For calls this includes arity and
  keyword errors (`typed_arguments`, `reject_call`).
- Variables: `VarState` per scope instance. Annotations are applied by `prescan` before the body is
  typed (the annotation may stand anywhere in the scope). `check_store` implements §4: annotated
  slot conversion (`E0308`), same type otherwise (`E0301`), unannotated parameters fixed.
- Instantiation is the worklist of §5.4: `request` (create + depth-first `pass`, or read `ret`),
  `pass` (one body pass, diagnostics buffered in the `Frame`), `settle` (drain the worklist in key
  order after each module-level request, then `E0311` for pending keys with unresolved `ret`).
  At most `MAX_ACTIVE_KEYS` = 64 frames (`E0312`). A pass is incomplete iff a request returned `⊥`.
- Diagnostics of a pass go through `emit`, which adds the call-chain labels from
  `Inst::requested_by` (first request). Published diagnostics are deduplicated by (code, primary
  span) in key order at the end (`finish`). Signature diagnostics (`sig`) are final at once.
- Literal-skipped expressions type-check their callees and suppress runtime call edges. The
  reachability walk follows edges through function instances and shared default evaluators.
- Argument binding reuses the resolver's parameter indices and records the destination slot for
  each explicit argument. Omitted arguments reference shared evaluators in `Program.defaults`.
  Each evaluator runs in module scope after the explicit arguments.
- Expression typing is iterative along the left spine of `Binary` and of calls with a computed
  callee (`Checker::expr`); every new recursive path must keep that property.
- `operator_span` finds the operator token between two operands (for run-time failure locations);
  it skips comments.
- If `finish` finds no diagnostic but an untyped reachable read or an unpublished key, it reports a
  defensive `E0390` instead of accepting the program. No specification rule leads there; reaching
  it is a bug to fix.

### `match` and closures (ONO-0068, G2-08 slice A, ADR-0012)

No new HIR/MIR/backend construct: both features are lowered in sema to existing statements, so native
code and the reference evaluator run the same lowering.

- `patterns.rs`: pure, syntactic. `normalize` turns a case pattern into `Pat` (Any, Bool, None, a
  literal key, a class product by field name, Or); `useful` / `exhaustive` / `missing` are the Maranget
  usefulness analysis (bool = two constructors, a class = one product constructor, `int`/`str` literals
  never exhaustive). Bounded to `ROW_LIMIT` rows (`E1031`). The resolver (reachability after the
  statement, for definite assignment) and the checker (`E1000`, `E1001`, `completes`) both call it,
  so they cannot disagree. Keep it type-free: the checker has already rejected type mismatches (`E1002`).
- `resolve/ext.rs` (child of `resolve`, sees its private state): `collect_match` binds pattern captures
  as ordinary locals (poisoned when the pattern form is unsupported) and the hidden `%match.N.s`
  (subject temp, when the subject is not a name) / `%match.N.m` (guard flag) variables; `walk_match`
  gives each case the state after the subject plus its captures and meets the case ends (plus the state
  after the subject unless exhaustive). Closures: `lambda_stubs` pre-builds one synthetic `def` stub per
  `name = lambda ...` statement (the function table holds `&'a FuncDef`); `collect_lambda_binding`
  registers the closure as a `FuncInfo` with `lambda: Some(LambdaInfo)`; `finalize_lambdas` (after all
  scopes are collected) builds its parameters (lambda parameters, then the captured locals of the
  enclosing function in order of first use), and reports `E1026` (name not bound exactly once, closure
  capturing a closure), `E1020` (self reference) and `E0404` (captured variable assigned after the
  closure statement). A module variable is never captured: it is read when the closure is called.
- `check/matching.rs` (child of `check`): the subject is evaluated once (a name is read in place, any
  other value is stored in the hidden temp; an owned temporary is `E0406`); a pattern compiles to a list
  of test conjuncts plus capture assignments (`E1002`, `E1003`, `E1004`, `E1005`, `E1008`, `E1030`);
  cases become one `if`/`elif` chain, or - when a guard exists - a flat sequence behind the hidden flag
  so a failed guard falls through. When the cases are exhaustive and every body diverges the last case
  runs unconditionally (no reachable fall-through edge: MIR leaves such a block unterminated and the
  verifier would reject it - the same reason `while True: return x` is not accepted as a function end).
- `check/closures.rs`: a closure binding statement produces no code; `name(args)` is a direct call of
  the synthetic function (generic per argument-type tuple like an unannotated `def`) with the captured
  locals passed as trailing arguments. `name_value` rejects any other use of the name (`E1026`).
  Anything not `name = lambda plain_params: expr` keeps the `E0290` `'lambda'` gate.
- **ONO-0148 (sequence patterns)**: `[p0, p1, *_]` on `list[T]` subjects. `compile_sequence_pattern`
  in `check/matching.rs` builds a `ListLen` test plus `ListIndex` reads for each fixed element;
  captures use a new `Step::ListIdx(index, elem_ty)` path step.  Named rest captures (`*name`) emit
  `E1030` (needs `ListSlice`, not yet in HIR).  `pattern_supported` in `resolve/ext.rs` now returns
  `true` for a `Sequence` whose items have no `Star(Some(_))`, so element captures are bound as
  ordinary `Assign` locals (not poisoned).  Sequence patterns are silently skipped by exhaustiveness
  analysis (they have no `Pat` representation in `patterns.rs`).
- Not in this slice (rejected cleanly): mapping/value/`as`/star patterns, named rest captures,
  float and bytes literals, nested class patterns, or-patterns that bind names, owned captures,
  escaping closures, nested `def` closures, `move(...)`, `nonlocal`.

### Specification rulings (Revision 3 of the specs; no open questions remain)

- Unreachable code is always fully type-checked and instantiates keys exactly as live code does (NR 4.1, TS 5.2); it is never lowered and does not affect definite assignment. The skipped `assert` message follows the same rule.
- Every default is type-checked once at its `def` (`check_defaults_at_def`), in module scope, errors at the default expression; omitted defaults reuse the shared evaluator.
- `assert` is not control flow for definite assignment: `assert False` does not end a path.
- `(x): T = e` is `E0290`; `print(sep=None)`/`end=None` is `E0390` on the call; `E0311` at the default for an unannotated recursive default.
- Known cost: when a skipped dependency needs a global typed later, `check` re-runs the whole module pass (`needs_later_globals`), discarding the first pass.

## Tests

- `crates/tigr_sema/tests/conformance.rs`: every case of the plan (69 rejections with code, line
  and count; all other cases must be accepted).
- `resolution.rs`, `typing.rs`: negative and near-miss cases per code, operator tables, recursion.
- `hir.rs`: evaluation order, defaults, failure locations, determinism.
- `review.rs`: skipped call typing, diagnostic spans and wording, grouped callees, recursive
  defaults and wide argument binding.
- `robustness.rs`: 200 000-term chains, 64 nested instantiations at the parser's nesting limits,
  mutation sweep over the conformance sources, scaling.
- `limits.rs` (generator `tests/support/sec03.rs`), each program through parse, check, `dev ast` and
  `dev hir` dumps: the program of `SEC-03` (64 active keys × 99 indentation levels × `p`
  parenthesized additions, `p` the largest value the complete file accepts; measured `p = 99`, which
  is 199 of the parser's 200 expression levels); the maximal-depth program of FU-04 (the same file
  with the innermost `x` in `q` further pairs of parentheses, `q` the largest accepted value;
  measured `q = 1`, the 200th level; `q + 1` is exactly one `E0109`); the deepest-tree variant (the
  largest accepted number of unary minus signs, measured 197; one more is `E0109`). Also the `E0500`
  negatives with lowered limits. `p`, `q` and the number of minus signs are searched by the
  generator on every run, never written down in a test.
- `crates/tigr_cli/tests/cli.rs`: `check-diagnostics.jsonl` and `hir.txt` golden files per fixture.

## Tuples and fixed arrays (ONO-0070)

- Types: `tuple[T1, ..., Tn]` and `Array[T, N]` are `Type::Record` ids after the classes
  (`classes.len() + index`), interned by `check/aggregate.rs` (`AggregateTable`); the layout name starts
  with `%tuple[` / `%Array[` (`RecordLayout::is_aggregate`). `type_name`, `build_records` and
  `annotation_type` know them; every other place that indexes `res.classes` by a record id must guard
  with `is_aggregate` (attribute reads and method calls do).
- Value aggregate = no owned element (`is_value_aggregate`): copied on assignment (`ExprKind::AggClone`
  inserted by `ownership::own_value`), never moved. `with_value_prologue` makes its ownership state
  invariant: a variable assigned in a nested block starts the scope owning a zeroed object, a written
  parameter is cloned on entry; `collect_touched` skips value slots, so assigning them in loops is fine.
  A tuple with an owned element is move-only (the class rules); reading/unpacking an owned element is
  `E0407`. A default argument of an owned type is `E0406` (it would be an unbound temporary).
- Resolver: tuple displays and subscripts are no longer gated; a list display is walked (not gated) only
  as the direct value of an assignment / `return`, and the checker decides (`Array` slot or `E0290`).
  Assignment targets: a name, `a, b` (plain names) and `name[index]` (`resolve::assign_target`).
  `Array` is a type name in annotations without an import.
- Checker entry points (all in `check/aggregate.rs`): `aggregate_annotation`, `expr_expecting`
  (declared-slot element types), `subscript_apply`, `index_set_stmt`, `unpack_stmt`, `for_array`,
  `call_len`, `widening_mul_call`, `type_to_bytes`, `type_from_bytes`.
- Tests: `tests/aggregates.rs` (accept + every diagnostic), `tigr_eval/tests/aggregates.rs`,
  `tigr_cli/tests/aggregates_native.rs` (native == eval, own writer, kernel32-only).

## Exceptions (ONO-0073)

- `exceptions.rs`: `raise` and `try` typing and `E0600`-`E0607`. An exception value exists only as the
  operand of `raise` and in a clause; `except ... as e` binds a plain `str` variable that is allowed
  only as a direct `print` argument or `raise e` (`exception_variable_misuse`), and is unassigned after
  its clause (resolver: `try_stmt`, `BitSet::remove`).
- `resolve.rs`: `class E(Exception): pass` is an exception class (`ClassInfo::exc`, never a record, ids
  after `BUILTIN_EXCEPTIONS`); `Resolved::exc_family` is the closed-world subclass set a clause lists.
- `ownership.rs`: `reject_exceptions_with_owned_values` (`E0390`) keeps unwinding of owned values out of
  slice A; do not remove it before the per-raise-site drop lists exist.
## Lists (ONO-0072, `docs/lists-g2.md`)

- `list.rs` types displays, `len`, subscripts, `append`/`pop`, `for` over a list; the checker interns
  list types (`Checker::list_id`, carried over when the module is re-checked) and the expectation of a
  list display comes from the variable, the annotation or the declared return type (`expr_expect`).
- Ownership (`ownership.rs`): owned elements are never aliased (`E0650`, borrow only for the instant of a
  field read / `len` / index / list method with effect-free operands), a `for` loop borrows its list
  (`E0402`), moves into lists are tracked in loops (`touch_expr_moves`), global lists must be silent to
  drop and are dropped after the records (`check_global_lists`, `module_exit_record_drops`), a default
  argument cannot build an owned value.
- Tests: `crates/tigr_sema/tests/lists.rs` (accept-path and one negative test per emitted code).

## Self-hosted Windows C interop (ONO-0502)

- The self-hosted checker accepts `i32`, `u16`, `i16`, `u8`, and `i8` as `@extern("C")`
  and `@callback("C")` parameters. Extern scalar arguments use one ABI word each.
  The Windows back end extends narrow extern results and incoming callback parameters.
