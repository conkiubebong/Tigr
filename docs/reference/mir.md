# MIR of the G1 subset

> Command examples using the `tigr` executable in this reference refer to the Rust bootstrap. For current self-hosted usage, see [`daomai`](../../README.md#install).

**Revision 3 — 2026-11-29.** Added heap-aggregate (`New`, `FieldGet`, `FieldSet`) and list
(`ListNew`, `ListLen`, `ListGet`, `ListReplace`, `ListPush`, `ListPop`) operations to §4; added
verifier checks 5–7 (drop-liveness analysis, element-borrow safety, guard-dominance) to §7.

Crate `tigr_mir` (data model, lowering `lower` / `try_lower`, verifier `verify`, text dump
`dump_program`); consumed by the reference evaluator `tigr_eval` and the native code generator.
Contracts: `specs/type-system-g1.md` (revision 2; "§" below) and `docs/hir.md` (the input).

Implementation limits (Security Revision, SR-CB-007): `FnId`, `StrId`, `BlockId` and `LocalId` are
`u32` indices numbered with checked conversions. `try_lower(program, &limits)` returns
`tigr_span::LimitExceeded` instead of a program when the program needs more functions, more string
constants, or more blocks or locals in one function than `Limits::items` (default `u32::MAX`); the
driver reports it as `E0500` "program too large" (`docs/diagnostics.md`). The locals of a function
are its parameters and variables (taken from the HIR) and its temporaries; all of them count. A
per-function limit carries the span of its function in `LimitExceeded::span` (the name in the `def`
header, or the default expression of a default evaluator; none for `main`, whose body is the whole
file); the limits on the functions and string constants of the whole program carry none.
`lower(program)` uses the default limits and panics at a limit; it is for callers that cannot reach
one (tests).

The MIR is a typed control-flow graph. Everything the HIR states as a node's semantics that needs
control flow is explicit here: short-circuit operators, conditional expressions, comparison chains,
`for … in range` loops, `assert`, and every condition that raises `ZeroDivisionError` or
`ValueError`. What remains inside an operation is only its value and its **trap** conditions.

## 1. Program

| Item | Contents |
|---|---|
| `Program.functions: Vec<Function>` | `FnId` = index. `FnId(0)` is `main` (the module body). Then, in the order in which a lowered call first names them, one function per reachable HIR instance and one per shared default-argument evaluator. Unreachable instances produce no function |
| `Program.globals: Vec<Global>` | the module-level variables, same ids as the HIR `GlobalId`s: name, type |
| `Program.strings: Vec<String>` | string table (`StrId` = index), deduplicated, in order of first use. Every G1 `str` value is one of these |
| `Program.func_names` | the source `def` names by HIR `FuncId` (for `Type::Func` in messages) |

`Function { name, origin, param_count, ret, locals, blocks }`:

- `origin`: `Main`, `Instance(InstanceId)` or `Default(index)` (an evaluator of
  `hir::Program::defaults[index]`: no parameters, module scope, returns the default value; called
  afresh for each omitted argument, §5.1).
- `locals`: parameter `i` is `LocalId(i)`; for an instance the HIR locals keep their indices, then
  internal locals follow. Kinds: `Param`, `Var` (source variable or internal range counter — any
  number of assignments, assigned on every path before each use), `Temp` (exactly one definition, by
  an instruction or as a block parameter, which dominates every use). Locals of zero-sized types
  (`None`, `function f`) carry no data.
- `blocks`: `BlockId(0)` is the entry: no parameters, no predecessors. Every block is reachable.

`Block { params, insts, term }`. Block parameters are the only join mechanism (no phi
instructions): every `Goto` to a block passes one argument per parameter. `Branch` targets never
have parameters.

## 2. Instructions and operands

`Inst { dst, op, span }`. `dst` is `None` exactly for `StoreGlobal`, `Print` and `Drop`. For an
operation that can trap (`Op::can_trap`) `span` is the trap location (operator token, or the callee
of `abs`/`int`, §8.1); otherwise the source expression. For `Drop` (which prints, and so can hit the
write-failure trap) `span` is the drop point, used as the `print` location.

`Operand` is `Local(LocalId)` or `Const` (`Int(i64)`, `Float(f64)`, `Bool`, `Str(StrId)`, `None`,
`Func(FuncId)`). A source variable is used directly as an operand: no G1 expression stores to a
local, so its value cannot change between the point where the HIR reads it and the instruction that
uses it. Globals are read with `LoadGlobal` into a temporary at the point of the HIR read.

## 3. Evaluation order

Instructions execute in order; operands of an operation were produced before it, in source
evaluation order (§6.8). Call arguments are evaluated in the order written (then defaults) and
passed in parameter order. A callee expression with effects is evaluated (and discarded) before the
arguments. `print` arguments are all evaluated before the `Print` instruction.

## 4. Operations

| `Op` | Operands → result | Semantics |
|---|---|---|
| `Copy(a)` | T → T | |
| `Unary(op, a)` | HIR `UnaryOp` | `IntNeg`/`IntAbs` trap `integer overflow in '-'` / `in abs()` |
| `Binary(op, a, b)` | HIR `BinaryOp` (`int`×`int`→`int`, `IntTrueDiv`→`float`, `bool`×`bool`→`bool`, `float`×`float`→`float`) | semantics of `docs/hir.md` §4.3 **minus the exceptions** (guarded, §5 below). Traps: `IntAdd/Sub/Mul` overflow, `IntFloorDiv` `MIN // -1`, `IntPow` overflow or negative exponent, `IntShl` overflow, `FloatPow` overflow (`float overflow in '**'`) or complex result (`complex result in '**'`) |
| `Convert(op, a)` | `IntToFloat`, `BoolToInt`, `FloatToInt` | `FloatToInt` traps `float out of range in int()`; NaN is guarded |
| `Truth(kind, a)` | `int`/`float`/`str`/`None` → `bool` | never `TruthKind::Bool` (a `bool` is used directly) |
| `Compare(op, a, b)` | HIR `CmpOp` except `Static` → `bool` | exact mixed int/float comparison; `Static` links are constants (their operands are still evaluated) |
| `MinMax(op, cur, cand)` | T×T → T (`int`/`float`/`bool`) | one fold step: `cand` if strictly smaller (`min`) / greater (`max`) than `cur`, else `cur` |
| `RangeLen(start, stop, step)` | `int`³ → `int` | number of values of `range(...)`, an **unsigned** 64-bit count stored as its two's-complement bit pattern (it can exceed 2^63 − 1); `step != 0` is guarded |
| `CounterDec(n)` | `int` → `int` | `n - 1`, wrapping |
| `CounterAdvance(i, step)` | `int`×`int` → `int` | `i + step`, wrapping (the wrapped value after the last iteration is never observed) |
| `LoadGlobal(g)` / `StoreGlobal(g, a)` | | only `main` stores globals |
| `Call(fn, args)` | callee parameter types → callee return type | direct call |
| `Print { values, sep, end }` | values of any type but `function`; `sep`, `end`: `str` | §9; the text of each value is selected by its operand type; defaults `" "` and `"\n"` are explicit constants |
| `FixedBinary(op, mode, ty, a, b)` | `Fixed(ty)`×`Fixed(ty)` → `Fixed(ty)` or `bool` | fixed-width `+ - * // % & | ^` and comparisons (`docs/type-system-g2.md` §2.4); `mode` trap/wrap/saturate; `//`/`%` divisor-zero guarded, signed `MIN // -1` traps |
| `FixedShift(op, mode, ty, value, count)` | `Fixed(ty)`×`int` → `Fixed(ty)` | `<< >>` / `wrapping_shl`/`wrapping_shr`; negative count guarded (raise), `count >= bits` or a lossy `<<` traps, `wrapping_*` masks the count |
| `FixedUnary(op, mode, ty, a)` | `Fixed(ty)` → `Fixed(ty)` | `-a` (`Trap` traps the most-negative signed value) and `~a` |
| `FixedCast(kind, ty, a)` | source → `Fixed`/`int`/`float` | `W(x)` checked (traps out of range), `wrapping_into`/`cast_*` (never traps), `int(w)` (traps outside `i64`), `float(w)` (§2.5) |
| `FixedMethod(method, ty, recv, arg?)` | `Fixed(ty)` (+`int`) → `Fixed`/`u32`/`bool` | the §2.6 intrinsics returning `W`/`u32`/`bool`; `next_power_of_two` traps on overflow |
| `MakeTracked(a)` | `str` → `tracked` | construct an owned `tracked` value (ONO-0064) from its label; same representation as the `str` |
| `AggClone(a)` | value aggregate → same | copy a tuple/array with no owned element (ONO-0070): a fresh heap object with the same elements, freed by its own `Drop`. The verifier rejects it for a class instance or an owned-element tuple (copying would duplicate an owned value) |
| `IndexGet(base, index)` | array × (`int` \| `usize`) → element | bounds-checked read of an `Array[T, N]` element (ONO-0070); an index outside `0 .. N` (a negative `int` too) traps `index out of range`. A constant index is a `FieldGet` |
| `IndexSet { base, index, value }` | array × (`int` \| `usize`) × element → (no result) | bounds-checked store, same trap |
| `FixedBinary(MulHigh, Wrap, ty, a, b)` | `Fixed(ty)`² → `Fixed(ty)` | the high `bits` of the exact `2 * bits` product (`widening_mul`, ONO-0070); the low half is `Mul` in `Wrap` mode; the ≤64-bit widths only (the verifier rejects 128) |
| `Drop(a)` | `tracked` → (no result) | run the owned value's destructor (ONO-0064): the explicit drop point inserted by the ownership pass so every owned value is dropped exactly once on every path (`language-semantics.md` §5). A `tracked` value prints `drop <label>`. When a destructor can raise (classes with `__del__`, later), an escaping exception becomes the destructor-raise trap (status 70); the built-in `tracked` destructor never raises |
| `New(record, fields)` | `T₀ × … × Tₙ` → `Record` | allocate a heap aggregate and initialise its fields from `fields` (one operand per layout field, in order); always has a destination. The result is an owned handle when any field is owned (the verifier tracks this through `Type::is_owned`) |
| `FieldGet(base, index)` | `Record` → `Tᵢ` | read field `index` of the record handle `base`. The verifier rejects reads of owned fields (ADR-0011 exactly-once invariant): an owned field must be moved out, not aliased |
| `FieldSet { base, index, value }` | `Record` × `Tᵢ` → (no result) | write `value` into field `index` of `base`. No destination |
| `ListNew(list, items)` | `T*` → `List` | allocate a new list with the given element type (by `ListId`) and initialise it with `items`; the element type must not be zero-sized |
| `ListLen(list)` | `List` → `int` | number of elements, as a signed 64-bit integer |
| `ListGet(list, index)` | `List` × (`int` \| `usize`) → `T` | read element `index` from `list`. When the element type is owned the result is a **borrow** (the list retains ownership); the verifier enforces the borrow rule — `check_element_borrows` (§7 check 6) |
| `ListReplace { list, index, value }` | `List` × (`int` \| `usize`) × `T` → `T` | atomically replace element `index` with `value`; returns the displaced element. The lowering drops the displaced element when it is owned |
| `ListPush { list, value }` | `List` × `T` → (no result) | append `value` to the end of `list`. No destination |
| `ListPop(list)` | `List` → `T` | remove and return the last element of `list` |

The fixed-width widths are the ten ≤64-bit types of `docs/type-system-g2.md` §2 (ADR-0010); `i128`/`u128`
and the alternate floats are not constructed yet. Their overflow traps (`integer overflow in '+'`, …,
`integer out of range in W()`, `shift amount out of range`, `integer overflow in next_power_of_two()`)
and their raises (`ZeroDivisionError`, `ValueError: negative shift count`) are part of the run-time-check
catalogue and are identical in `tigr dev eval` and native code.

## 5. Exceptions are explicit guards

Operations never raise. Lowering emits, before the operation, a comparison and a `Branch` to a
block whose terminator is `Raise { exception, span }` (`span` = the operation's location):

| Operation | Guard (raises when true) | Exception |
|---|---|---|
| int `/`, `//`, `%` | `b == 0` | `ZeroDivisionError: division by zero` / `integer division or modulo by zero` / `integer modulo by zero` |
| float `/`, `//`, `%` | `b == 0.0` | `float division by zero` / `float floor division by zero` / `float modulo` |
| `<<`, `>>` | `n < 0` | `ValueError: negative shift count` |
| `IntPow` | `b < 0`, then `a == 0` | `ZeroDivisionError: 0.0 cannot be raised to a negative power` |
| `FloatPow` | `a == 0.0`, then `b < 0.0`, then `b > -inf` | same |
| `int(x)` | `x != x` (NaN) | `ValueError: cannot convert float NaN to integer` |
| `for … in range` | `step == 0` | `ValueError: range() arg 3 must not be zero` (span: the `for` statement) |

A guard is omitted only when the operand is a constant that makes it impossible (a non-zero
constant divisor, a non-negative constant shift count or exponent, a non-zero constant base for
integer or float exponentiation).

**Guard-dominance property** (enforced by verifier check 7): for every guarded operation, the
block containing it must have a strict dominator with a `Branch` that leads, directly or via a
chain of nested `Branch` terminators, to a `Raise` block for the correct exception.  `IntPow`
uses a 2-level guard (exponent-negative outer check, base-zero inner check); `FloatPow` uses a
3-level guard (base-zero, exponent-negative, exponent-finite).  The verifier reports
`guard not dominant` on a violation.

## 6. Terminators and control-flow lowering

`Goto { target, args }`, `Branch { cond, then, orelse }`, `Return(a)`,
`Trap { trap: Assert { message }, span }` (stderr `trap: assertion failed[: <text>]`, text escaped
to one line, location = the `assert` keyword, exit 70), `Raise { exception, span }` (stderr last
line `<Type>: <message>`, exit 1). `Unterminated` exists only while building and never verifies.

**Exceptions (ONO-0073).** A program with a `raise` or a `try` is lowered in the *propagating form*
(`tigr_mir::lower`, `raise.rs`); every other program is lowered exactly as above. An exception is the
triple *(class id `int`, class name `str`, message `str`)*. The guards of §5 then do not end the
program: the raising block jumps to the nearest enclosing handler region of the function, or leaves the
function. A handler region is a block with three parameters (the triple); an `except` dispatch tests the
class id against the ids of the clause (the clause lists its classes and every subclass: closed world,
integer compares). Leaving a function is the tagged return of `language-semantics.md` §7: four synthetic
globals `%exc.flag` (`bool`), `%exc.class` (`int`), `%exc.name` and `%exc.msg` (`str`) carry the triple,
the function stores them and ends with `Unwind` (the return value is unspecified and unused), and every
call of a function that **may raise** (least fixed point over the call graph) is followed by a test of
`%exc.flag` that takes the triple, clears the flag and raises it again from the call site. Any function
may store the `%exc.*` globals (other globals only `main`). `main` ends an exception that no handler
catches with `Uncaught { name, message }` (stderr `<Type>: <message>`, or `<Type>` for an empty message;
exit 1). `finally` is lowered once per exit path (normal completion, the exception path, and every
`return`/`break`/`continue` that leaves it); a returned value is copied into a temporary before the
`finally` bodies run. A trap is not an exception: it ends the process at once and runs no `finally`.

- `a and b` / `a or b`: evaluate `a`, test it (`Truth` unless `bool`), branch; the short path
  jumps to a join block with `a`, the long path evaluates `b` and jumps with `b`. The join block
  has one parameter: the result.
- `t if c else e`: branch on `c`; each arm evaluates its value and jumps to the join with it.
- comparison chain: a single link is one `Compare`. For several links each non-last result
  branches to the next link or to the join with `False`; the last link's result goes to the join.
  Each operand is evaluated once, later operands only if needed.
- `if`/`elif`/`else` and `while`: blocks and branches; `continue` jumps to the loop head (`while`)
  or latch (`for`), `break` to the exit.
- `for x in range(start, stop, step)`: `start`, `stop`, `step` evaluated once; `step` kept in a
  temporary; guard `step == 0`; `n = RangeLen(...)`, `i = start`; head: `n != 0` → body else exit;
  body: `x = i` (converted with `IntToFloat` for a `float` target), the statements, then the latch:
  `n = CounterDec(n)`, `i = CounterAdvance(i, step)`, back to the head. The count is exact for every
  argument combination; assigning `x` in the body does not affect the iteration.
- `assert c, m`: branch on `c`; the failing block evaluates `m` (only there) and ends in `Trap`.
- end of `main` and of a function returning `None`: `Return(None)`.

## 7. Verifier (`tigr_mir::verify`)

Run after lowering by `tigr dev mir` / `tigr dev eval` (a failure is an internal compiler error,
exit 2) and by the test suites. It fails closed. Checks:

1. `FnId(0)` is `main` without parameters returning `None`; parameters are exactly the first
   `param_count` locals.
2. Every block is terminated (no `Unterminated`); successors are in range; the entry block has no
   parameters and no predecessors; every block is reachable from the entry.
3. Types per operation (table §4), per terminator (`Branch` condition `bool`, `Return` value of the
   return type, `Goto` arguments match the target's parameters, `Branch` targets have no
   parameters), per call (argument count and types against the callee's parameters, result against
   the destination), constants in range, `print` values and `assert` messages are not functions,
   destination presence.
4. Definitions: every temporary has exactly one definition and it dominates every use (dominator
   tree by Cooper–Harvey–Kennedy, constant-time dominance queries); every parameter and variable is
   assigned on every path before each use (forward must-be-assigned analysis). Globals are not
   checked (definite assignment across functions is name-resolution §4.4).
5. Drop-liveness: an owned value must not be read after it has been dropped on any path reaching
   the read (`check_dropped_liveness`; forward may-analysis). Detects use-after-free from a
   mis-ordered scope-exit or overwrite drop (ADR-0011 pitfall 1 / ONO-0063 D).
6. Element-borrow safety: an `Op::ListGet` result of an owned-element type, or an `Op::FieldGet`
   result of an owned field type, is a borrow; it must be used only after its definition, only as
   the list/record base of an allowed operation (`FieldGet`, `FieldSet` as the base, `ListLen`,
   `ListGet`, list methods, the borrowed arguments of a `Call`), and with no barrier — a `Call`,
   a `Drop`, an `Unbind` or a list mutation — between definition and use **on any path**
   (`check_element_borrows`; ADR-0011, ONO-0072). A use in the defining block is checked by one
   linear scan. A use in a later block (ONO-0393) is the same borrow seen through a block
   boundary that a later operand introduced — the division-by-zero guard of `a % b` or `a // b`,
   a short-circuit `and`/`or` — and is checked along the control-flow graph
   (`cross_block_borrow_uses`): the borrow must be a temporary with a single definition that
   every use is reached through (walking back from the uses must stop at the defining block and
   never reach the function entry); "a barrier was passed" is propagated forwards over the blocks
   where the borrow is live to a fixed point (so a loop that passes a barrier and returns to a use
   is rejected); a terminator (a return value, a block argument) is never an allowed use.
   Allowed uses also include (ONO-0411) an argument of an `ExternCall` or a `MemCall`, a `print`
   value, and the source of `sorted`/`reversed`/a slice/a list text form; `ExternCall` is a barrier
   like `Call`.
   **Borrow variables** (ONO-0411): a named local of an owned type whose every definition is a
   `Copy` of such a borrow or of another borrow variable (`cur = xs[i]`, the variable of
   `for it in xs:`). Binding one is an allowed use of the borrow it copies. A borrow variable lives
   across statements, calls and blocks, so *when* it may be read is not re-derived here: that
   nothing freed or replaced what it borrows is proven by the ownership pass from the program's
   effect summaries (`docs/lists-g2.md` §3a), which MIR does not carry. What the verifier checks is
   that a borrow variable is never an owner: every use is one a borrow may have, an argument of a
   call, a comparison or a copy into another borrow variable or a temporary; it is never dropped,
   stored into a field, a list or a global, used to build a value, returned or passed as a block
   argument.
7. Guard-dominance: for every operation guarded by §5, some strict dominator of its block must
   have a `Branch` that leads — directly or via a chain of nested `Branch` terminators — to a
   `Raise` block for the correct exception (`check_guard_dominance`; the lookup uses a
   Branch-only DFS for `ZeroToNegativePower` to handle `IntPow`'s 2-level and `FloatPow`'s
   3-level guard chains; all other exceptions use a 1-hop check).  The check is skipped when a
   constant operand makes the exception impossible (non-zero divisor, non-negative shift count or
   exponent, non-NaN float, non-zero range step, non-zero constant base for `IntPow`/`FloatPow`).

## 8. Text dump (`tigr dev mir <file>`)

A deterministic developer and snapshot format (golden files `tests/fixtures/*/mir.txt`), not a
stable interface.

```
mir 1
str 0 " "
str 1 "\n"
fn 0 main -> None
  local _0: int temp
  bb0:
    _0 = call fn1 add(a: int, b: int)(const int 20, const int 22)
    print [_0] sep const str 0 end const str 1
    return const None
fn 1 add(a: int, b: int) -> int [instance 0]
  local _0: int param a
  local _1: int param b
  local _2: int temp
  bb0:
    _2 = int_add _0, _1 @2:14
    return _2
```

- Header lines: `global <id> <name>: <type>`, `str <id> "<text>"`, then per function
  `fn <id> <name> -> <ret>[ [instance N] | [default N]]`, its `local _<id>: <type> <kind>[ <name>]`
  lines and its blocks `bb<id>[(<params>)]:`.
- Instructions: `_<dst> = <op> <operands>`; operation names are the snake-case HIR names
  (`int_add`, `float_int_le`, `truth_str`, `int_to_float`) plus `copy`, `min_step`, `max_step`,
  `range_len`, `counter_dec`, `counter_advance`, `load_global g<id> <name>`,
  `store_global g<id> <name>, <a>`, `call fn<id> <name>(<args>)`,
  `print [<values>] sep <a> end <b>`. Operations that can trap end with ` @<line>:<column>`.
- Operands: `_<id>`, `const int 5`, `const float 0.5`, `const bool True`, `const str 0`,
  `const None`, `const func <name>`.
- Terminators: `goto bb<id>[(<args>)]`, `branch <c>, bb<t>, bb<e>`, `return <a>`,
  `trap assert[ <message>] @l:c`, `raise <Type>: <message> @l:c`.

## 9. Reference evaluator (`tigr_eval`, `tigr dev eval <file>`)

A **test oracle**, never shipped: it interprets verified MIR with the exact G1 semantics and
produces stdout, stderr and the exit status of a compiled program (§8.3): 0; 1 with the last stderr
line `<Type>: <message>`; 70 with `trap: <message>` and ` --> <path>:<line>:<column>`. Print text
comes from `tigr_fmt`. Float `**` is `tigr_math::pow` (a port of musl's `pow`), never the host's
`powf`: the runtime of compiled programs calls the same function, so both produce the same bits
(ADR-0009). Calls use an explicit frame stack; beyond 100 000 nested calls the evaluator
stops with `trap: stack overflow` (status 70) — not a G1 contract (§8.1: stack exhaustion is
platform-dependent).

## 10. Native code generation (`tigr_backend_cranelift`, `tigr build` / `tigr run`)

Every operation of §4 is lowered to Cranelift (`crates/tigr_backend_cranelift/src/mir.rs`);
`tigr build` writes a Windows x64 executable that imports kernel32 only. The lowering does not
rely on the guards of §5: each operation checks its own exception and trap conditions (zero
divisor, negative shift count, zero base with a negative exponent, NaN for `int()`, zero range
step) before any machine instruction that would misbehave. Trap locations are the `span` of the
instruction; the location of a write-failure trap is the `span` of the most recent `Print`
instruction (the `print` call). The contract with the runtime, the list of guarded backend
instructions, the location table and the stack probes are described in `docs/development/compiler-notes/backend/NOTES.md`.

Differences between a compiled program and `tigr dev eval` are test failures
(`crates/tigr_cli/tests/native_conformance.rs`, and the random differential of
`crates/tigr_eval/tests/gen_differential.py`), with two documented exceptions that no
conformance case asserts: stack exhaustion (the evaluator stops at 100 000 frames with its own
report; a compiled program is ended by the platform), and a failing standard output (only a
compiled program has one).
