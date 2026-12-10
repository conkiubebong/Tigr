# Arithmetic / ownership semantics pin (P0-02, 2026-12-06)

Purpose: before any aggressive-optimizer work (register-allocator rewrite, SSA
range analysis, instruction selection) touches code that depends on these
behaviors, this records Tigr's *actual, currently implemented* behavior for
every item `Tigr_Optimization_Research/00_BASELINE_GATES.md`'s "ABI/semantic
contract" section lists, with a pointer to the source that implements it and
the regression test(s) that pin it. Nothing here is a new design decision —
where the current source is silent or two sources disagree, that is recorded
as an **open question** for the lead, not resolved by guessing (per the
research pack: "Dừng rewrite thiếu chứng minh", "Không suy diễn modulo pow2
cho số âm nếu khác rounding").

Scope note: all of this is about the semantics an optimization pass must
preserve for generated code (the native x64 self-hosted backend,
`compiler/native/*.tg`, and its bridge in `crates/tigr_cli/src/self_host.rs`
/ `ir_bridge.rs`), cross-checked against the Rust-hosted interpreter oracle
that the self-hosted test suite compiles its expected output against.

## 1. Integer overflow trap (`int` / `i64`, `+`, `-`, `*`)

**Current behavior**: checked by default. `+`/`-`/`*` on the plain `int`
(signed 64-bit) trap with process exit status 70 and message `integer
overflow in '+'` / `'-'` / `'*'`, unless the SSA range-analysis optimizer
(`ssa_range.tg`) has already proven the specific operation can't overflow for
the values it can see, in which case it tags the instruction `aux = 1` and
the trap-generating check in the code generator is elided
(`compiler/native/x64_emit.tg:1149-1153`, trap kinds `XE_T_OVF_ADD` /
`XE_T_OVF_SUB` / `XE_T_OVF_MUL`). This is an unconditional *trap*, not a
catchable exception (`xe_trap_is_exception` in `x64_emit.tg` does not list
these kinds) — status 70, not status 1.

Fixed-width types (`u8`/`i8`/`u16`/`i16`/`u32`/`i32`/`u64`/`i64`/`usize`/`isize`)
have the same checked-trap default for their own arithmetic *plus* an
explicit, non-trapping escape hatch: `.wrapping_add/_sub/_mul/_neg/_shl/_shr`
(wraps modulo the width) and `.saturating_add/_sub/_mul` (clamps to the
width's range). These never trap by design.

- Test: `compiler/tests/win_test_int_trap_add.tg`,
  `win_test_int_trap_sub.tg`, `win_test_int_trap_mul.tg`,
  `win_test_ssa_ovf_fold.tg`, `win_test_ssa_ovf_mul.tg`,
  `win_test_ssa_ovf_sub.tg`, `win_test_ssa_ovf_unused.tg` (the `aux = 1`
  proof-elision path specifically), `win_test_int_wrap.tg` (the
  wrapping/saturating escape hatch across every width), `win_test_int_limits.tg`.
- Status: **tested** (already pinned; no new test needed).

## 2. 128-bit (`i128`/`u128`, "wideint") overflow

**Current behavior**: the same checked-by-default convention, implemented in
software (no native 128-bit ALU), extended to 128 bits: `-(-2**127)`,
`u128(0) - 1`, `u128::MAX + 1`, and `i128` multiplication overflow all trap.

- Test: `win_test_wideint_trap_add.tg`, `_sub.tg`, `_neg.tg`, `_imul.tg`,
  `_i128.tg`, `_u128.tg`.
- Status: **tested**.

## 3. Division rounding and remainder sign (`//`, `%`)

**Current behavior**: `//` is floor division — rounds toward negative
infinity, i.e. Python semantics, *not* C/Rust truncating division. `%` takes
the sign of the **divisor**, not the dividend (also Python semantics).
Confirmed directly in the constant-division rewrite's own comment
(`compiler/native/ssa_div.tg:6-18`): for a power-of-two divisor `d = 2**k`,
`x // d` is `x >> k` (arithmetic shift, rounds down by construction) and
`x % d` is `x & (d-1)` (never negative); for a general constant divisor the
Granlund–Montgomery magic-multiply algorithm is used with an explicit sign
correction so the result matches `idiv`'s floor/sign-of-divisor convention
exactly. A zero divisor raises `ZeroDivisionError` — this is a catchable
*exception*, uncaught exit status 1, not a hard trap (`xe_trap_is_exception`
in `x64_emit.tg` lists `XE_T_DIV`/`XE_T_MOD`). `INT_MIN // -1` overflows (the
mathematical result `2**63` doesn't fit) and is a hard trap, status 70
(`XE_T_OVF_DIV`); `INT_MIN % -1` is defined as `0` (no overflow possible for a
remainder).

- Test: `win_test_trap_div.tg` (zero divisor, status 1),
  `win_test_int_trap_floordiv.tg` (`INT_MIN // -1`, `INT_MIN % -1`),
  `win_test_floordiv.tg`, `win_test_ssa_opt_divconst.tg` /
  `_divconst_var.tg` (constant-division rewrite correctness),
  `win_test_wideint_trap_div.tg` / `_zerodiv.tg` (128-bit equivalents).
- Status: **tested**.

## 4. Shift: negative count, count >= width

**Current behavior**: a negative shift count (`<<` or `>>`) raises
`ValueError: negative shift count` — a catchable exception, status 1
(`XE_T_SHIFT` is in `xe_trap_is_exception`'s list). A shift count `>=` the
operand's bit width (64 for `int`/`i64`/`u64`, the narrower width for the
other fixed-width types, 128 for wideint) is a hard trap, status 70
(`XE_T_SHL` covers `<<` whose *result* doesn't fit the width; a separate
runtime check covers `>>` by count). `.wrapping_shl`/`.wrapping_shr` take the
count modulo the width and never trap — the sanctioned escape hatch.

- Test: `win_test_trap_shift.tg`, `win_test_trap_shl.tg`,
  `win_test_int_trap_shiftrange.tg`, `win_test_wideint_trap_shiftrange.tg`,
  `_negshift.tg`, `_shl.tg`, `win_test_int_wrap.tg` (lines 67-76: masked
  wrapping shift across every width).
- Status: **tested**.

## 5. Checked negation of `INT_MIN`

**Current behavior**: unary `-` of `-9223372036854775808` overflows (the
positive result doesn't fit `i64`) and traps, status 70, reusing the `'-'`
overflow message (`XE_T_OVF_SUB`) rather than a separate message —
`x64_emit.tg:1181-1183`: "`-INT_MIN`: the message of `-`, as in `win_cg_line`
(`ineg`)" — unless `ssa_range.tg` has proven the operand can't be `INT_MIN`
(`aux = 1`), in which case the check is elided. The same pattern recurs for
`i128`'s `-(-2**127)`.

- Test: `win_test_int_trap_neg.tg`, `win_test_wideint_trap_neg.tg`,
  `win_test_ssa_ovf_neg.tg` (the proof-elision case).
- Status: **tested**.

## 6. Trap-observable ordering

**Current behavior**: every trap and every uncaught exception runs strictly
after the program's output from every `print()`/`eprint()` call that executed
before it in program order — a trap never discards or reorders output already
produced. This is not a separately implemented feature; it falls out of the
generated code simply executing statements in order and the runtime's I/O
being unbuffered-relative-to-trap-ordering by construction. It is, however,
exactly what every file in item 1-5 above actually exercises: each one prints
some values successfully and *then* triggers its trap, and `check_all.ps1`'s
`round` gate's pass/fail is a byte-exact comparison of the surviving stdout up
to and including that point (e.g. `win_test_trap_div.tg` prints `ratio(9,3)`
before the zero-division exception; `win_test_int_trap_add.tg`'s loop prints
the whole doubling sequence before the eventual overflow line).

- Test: distributed across essentially every `*_trap_*.tg` file above; no
  single file names this as its own subject, because it is a cross-cutting
  property of all of them, not a separate code path to exercise alone.
- Status: **tested** (by construction, across many files).

## 7. Evaluation order

**Current behavior**, confirmed from `crates/tigr_hir/src/lib.rs` doc comments
and `crates/tigr_mir/src/lower.rs`:

- Function-call arguments, `print()`/`eprint()` arguments, list/set displays,
  and tuple-unpacking RHS elements: evaluated once each, strictly left to
  right in source order. For a call with omitted defaulted parameters:
  explicit arguments first (left to right), then the default-value
  expressions of the omitted parameters in parameter order.
- Binary operators (`+ - * / // % ...`): **lhs evaluated before rhs**
  (`lower.rs`, `ExprKind::Binary`: `Task::Eval(rhs)` is pushed onto the
  (LIFO) task stack before `Task::Eval(lhs)`, so lhs is popped and runs
  first).
- `and` / `or`: lhs always evaluated; rhs evaluated only when needed
  (short-circuit).
- `target[index] = value` (`IndexSet`): **value evaluated first, then the
  index, then the base/target** — `lower.rs:1280-1284`, explicitly commented
  "Python order... (ONO-0070)". Note this is *value-before-index*, which
  is easy to get backwards from the way the syntax reads left to right.
- `base.field = value` (`FieldSet`): **value evaluated first, then the
  instance expression** — `lower.rs:1286-1288`, "Python order... (ONO-0263)".

- Test (call/print/display/unpack order): `win_test_print_order.tg`
  (ONO-0456), `win_test_calls_defaults.tg` (ONO-0470).
- Test (binary-operand order, short-circuit, `IndexSet`/`FieldSet` value-first
  order): **newly added** `win_test_eval_order_ops.tg` — this behavior was
  implemented (see the `lower.rs` lines cited above) but had no self-hosted
  regression test pinning it before this task; it is exactly the kind of
  "implemented but untested" gap item 2 of the task packet asked to close.
  Run against the oracle directly, the output confirms lhs-before-rhs,
  short-circuit skipping, and value-before-index exactly as predicted from
  `lower.rs` (`[..., val1, idx1]` / `[..., val2, idx2]`). Note: the
  target/base of an `IndexSet`/`FieldSet` must be a bound local (`E0406`
  rejects indexing or field-setting an unbound temporary directly), so the
  test can only observe the value-before-index/value-before-instance part of
  the order directly — the base/instance lookup itself is a side-effect-free
  local read either way, so this is not a loss of coverage, just a note on
  why the test binds `base1`/`base2` as locals first.
- Status: **tested** (call/print/display/unpack: already tested;
  binary-operand / short-circuit / index-set / field-set order: **newly
  tested** by `win_test_eval_order_ops.tg`).
- **Open question for the lead**: no source or test was found pinning the
  order between a *subscript read* used as a call/operator operand and a
  *sibling* operand with its own side effect (e.g. whether `f(a[g()], h())`
  evaluates `g()` before or after `h()` — both are plain "evaluate every
  child left to right" by the general rule above, but this specific shape
  was not independently traced through `lower.rs`'s generic expression-task
  dispatch to confirm no special case exists for subscript reads). Not
  invented here; flag for confirmation before an optimizer pass is allowed
  to reorder subscript reads relative to sibling operands.

## 8. Aliasing

**Current behavior**: enforced entirely at compile time by the ownership /
borrow checker (`crates/tigr_sema/src/ownership.rs`). Invariant: at most one
live, *owning* storage location for any unique owned object at a time; a
second owning path to the same owned value is a compile error (`E0401`
"aliasing a mutable owned value", `E0407` "would alias what the object still
owns"). Consequence for the optimizer: **after ownership-checking succeeds**,
owned-value pointers reached via distinct, live owning paths may be assumed
never to alias — equivalent to a `noalias` guarantee — without a separate
alias-analysis pass, *provided* the optimizing pass runs after
ownership-checking and does not itself synthesize a new owning path across a
call it doesn't model. `Borrowed` references are the explicitly tracked
exception: they're followed through "alias edges" (`compiler/pipeline/OWNERSHIP.md:742`,
`b = a`-style borrows) and must keep their own non-overlap proof — the
`noalias` assumption above applies to *owning* pointers, not to borrows.

- Test: the `own_test_*` family pins the compile-time rejection side
  (`own_test_brw_cond_move_del.tg`, `own_test_brw_loop_move_del.tg`,
  `own_test_global_list_del.tg`, etc.) — there is intentionally no *runtime*
  test of an actual alias, since a true alias past the checker is precisely
  what the checker exists to prevent from ever compiling.
- Status: **tested** (for the compile-time guarantee the optimizer actually
  gets to depend on).

## 9. Destructor side-effect ordering

**Current behavior**: at normal scope exit, locals drop in reverse
declaration order (standard stack-unwind convention). At module/process exit
(`crates/tigr_sema/src/ownership.rs:3982-3990`,
`module_exit_record_drops`): every live owned **record** global is dropped in
reverse declaration order (runs `__del__`, drops owned fields, frees exactly
once), and only *after every record* are module-level **lists** dropped —
deliberately ordered last so a record's `__del__` can still safely read a
global list while other records are being torn down. A module-level list is
defined to hold no value whose own drop is itself observable (no `__del__`,
no `tracked`, enforced by `check_global_lists`), so dropping it after every
record is unobservable by construction. A record global owned on only *some*
code paths at exit is rejected at compile time (`E0405`) rather than given an
ambiguous order.

- Test: `own_test_del_basic.tg`, `own_test_global_list_del.tg` (pins the
  "no `__del__`-having value may live in a module-level list" precondition
  via its `E0390` rejection), `own_test_brw_loop_move_del.tg`,
  `own_test_brw_cond_move_del.tg`, `compiler/tests/corpus/repro/del_destructor.tg`.
- Status: **tested**.

## 10. Thread publication rules

**Current behavior / open question**: implemented *only* in the Rust-hosted
interpreter runtime (`crates/tigr_rt/src/conc/{pool,parker,sys}.rs`,
`crates/tigr_eval/src/builtins/threading.rs`) — **not yet at all** in the
self-hosted native x64 backend. Two live discrepancies, neither resolved
here:

1. **Design doc vs. actual code.** `docs/architecture/14_MEMORY_CONCURRENCY.md`
   states the memory-ordering target as "initial seq_cst default;
   acquire/release internal publication". The actual Rust runtime code uses
   `Acquire`/`Release`/`AcqRel` throughout its pool/parker/handle-count state
   machine (and `Relaxed` for pure counters) — grep of
   `crates/tigr_rt/src/conc/*.rs` found **no** `SeqCst` at all. So the
   as-implemented default is acquire/release, not seq_cst-by-default as the
   architecture doc describes. The architecture doc is a forward design note
   (marked `[H/J]` — hypothesis/judgment, not `[R]` confirmed-from-source in
   its own convention), not a description of what ships today.
2. **No native-backend threading yet.** The self-hosted native backend
   (`compiler/native/*.tg`) has no thread/spawn/channel builtins at all.
   The only concrete artifact reserved for future threading there is register
   `r15`, set aside for "the per-thread run-time context" per ADR-0020
   (`compiler/native/x64_regalloc.tg:45`) — no cross-thread publication
   ordering is defined because nothing publishes across threads in that
   backend yet.

- Test: `crates/tigr_rt/src/conc/tests.rs` exercises the Rust runtime's
  *implementation* (concurrent counters, parking/waking), but does not pin a
  documented ordering *contract* against the architecture doc's "seq_cst
  default" claim — there is nothing to reconcile it against yet.
- Status: **open question for the lead** — do not let the register-allocator
  / instruction-selection work on the self-hosted native backend assume *any*
  cross-thread publication semantics exist to preserve (there are none there
  yet); separately, the lead should decide whether
  `docs/architecture/14_MEMORY_CONCURRENCY.md`'s "seq_cst default" line is
  updated to match the as-implemented acquire/release convention, or whether
  the Rust runtime is considered a deviation to fix. Not resolved here per
  "Dừng rewrite thiếu chứng minh" / "Không suy diễn".

## Summary table

| # | Item | Status |
|---|------|--------|
| 1 | int (64-bit) overflow trap: `+ - * ` and negation | tested (existing) |
| 2 | i128/u128 overflow trap | tested (existing) |
| 3 | `//` / `%` rounding and sign | tested (existing) |
| 4 | shift: negative / >= width | tested (existing) |
| 5 | checked negation of `INT_MIN` | tested (existing) |
| 6 | trap-observable ordering | tested (existing, distributed) |
| 7 | evaluation order (call/print/display/unpack) | tested (existing) |
| 7b | evaluation order (binary operand, short-circuit, IndexSet/FieldSet) | **newly tested** (`win_test_eval_order_ops.tg`) |
| 7c | evaluation order (subscript read vs. sibling operand) | **open question** |
| 8 | aliasing (ownership-checker noalias guarantee) | tested (existing) |
| 9 | destructor side-effect ordering | tested (existing) |
| 10 | thread publication rules | **open question** (doc/impl mismatch + no native-backend threading) |
