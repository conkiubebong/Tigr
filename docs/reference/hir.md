# Typed HIR of the G1 subset

> Command examples using the `tigr` executable in this reference refer to the Rust bootstrap. For current self-hosted usage, see [`daomai`](../../README.md#install).

Crate `tigr_hir` (data model, text dump); produced by `tigr_sema::analyze`. Contracts:
`specs/name-resolution.md` and `specs/type-system-g1.md` (revision 2) in `tigr-control`; section
numbers below refer to the type-system specification unless they say "NR".

The HIR is the only input of the reference evaluator and of the native code generator. It exists only
for a program **without any diagnostic** (`analyze` returns `None` otherwise), and it is fully
explicit: a consumer never infers a type, a conversion, an operator, a call target or an evaluation
order. If a consumer finds itself re-deriving one of these, that is a defect of the HIR: report it.

## 1. Guarantees

1. **Every expression is typed.** `Expr.ty` is one of `int`, `float`, `bool`, `str`, `None`,
   `function f` (`Type::Func`, a zero-sized value). There is no unknown type in a produced program.
2. **Operand types are exact.** The operands of every node already have the type the node works on:
   `IntAdd` has two `int` operands, `FloatDiv` two `float` operands, a `Call` argument has exactly the
   parameter type of the called instance, the value of an `Assign` has exactly the type of the
   variable, the value of a `Return` exactly the return type of the instance. All conversions are
   nodes (`Convert`, `Truth`).
3. **Definite assignment.** Every `Load` that can be evaluated is preceded by a store on every path
   (NR §4). No run-time "unassigned" check is needed.
4. **Only reachable statements are present** (control-flow graph of NR §4.1): statements after
   `return`/`break`/`continue`, after a `while True:` without `break`, the body of `while False:`,
   branches excluded by a literal `True`/`False` condition, are type-checked but dropped. The same
   holds inside expressions: an operand that a literal decides away (`False and x`, `True or x`,
   `a if True else b`, the message of `assert True, m`) is dropped.
5. **Monomorphic.** Functions exist only as instances: one per instantiation key `(function,
   parameter types)` (§5.2). Every call names its instance. There is no dynamic dispatch and no
   function pointer: a value of type `function f` carries no data.
6. **Deterministic.** Ids, instance order and the dump depend only on the source text.
7. **No recursion hazard in ownership.** Statement nesting is bounded (99 blocks; `if`/`elif` chains
   are flat). Expressions can be arbitrarily deep along their *first* child (`a + b + c + ...`):
   `Expr` has an iterative `Drop`, and `dump_program` is iterative. **A consumer that walks
   expressions recursively must loop along the first child** (`Binary.lhs`, `ShortCircuit.lhs`, the
   operand of `Convert`/`Truth`/`Unary`, `Compare.first`, `Call.callee`) instead of recursing into
   it; a 200 000-term sum is a valid program (`tests/robustness.rs`).

## 2. Program

```
Program { functions, globals, instances, body }
```

| Field | Contents |
|---|---|
| `functions: Vec<Function>` | the module-level `def`s in source order (`FuncId` = index): name, name span, parameter names. Not executable: for names in messages and for `Type::Func` |
| `globals: Vec<Global>` | the module-level variables in order of first binding (`GlobalId` = index): name, type, span |
| `instances: Vec<Instance>` | the function instances (`InstanceId` = index), in the order in which their keys were first requested: module statements in source order, calls depth-first, arguments left to right |
| `body: Vec<Stmt>` | the module's top-level statements; this is the program entry point |

`Instance { func, param_types, ret, locals, body, reachable }`:

- `locals`: parameter `i` is `LocalId(i)` (assigned on entry); the other locals follow in order of
  first binding. Each local has one type for the whole instance.
- `ret`: the return type. Falling off the end of `body` returns `None`; that can only happen when
  `ret` is `None`.
- `reachable`: whether the instance can be reached from `Program.body` through `Call` nodes. A fully
  annotated function that is never called is still checked (§5.2) and appears with
  `reachable = false`; it needs no machine code ("the number of machine functions equals the number
  of published keys reachable from the module's top level", §5.5).

A variable whose only mentions are in unreachable code may have the placeholder type `None`; no
statement refers to it. Variables of a zero-sized type (`None`, `function f`) need no storage, but
their stores still evaluate the stored expression.

`Place` is `Local(LocalId)` (a local of the enclosing instance) or `Global(GlobalId)`. Function bodies
read globals but never store to them. `Program.body` and default-argument expressions never contain a
`Local`.

## 3. Statements

`Stmt { kind, span }`; `span` is the source statement.

| Kind | Semantics |
|---|---|
| `Expr(e)` | evaluate, discard. Docstrings appear as `Expr(Str)` and have no effect |
| `Assign { target, value }` | evaluate `value`, then store (§6.8). `x op= e` is already `x = x op e`; an `int` stored in a `float` slot is already wrapped in `IntToFloat` |
| `If { branches, orelse }` | conditions (type `bool`) in order; first true branch runs, else `orelse` (empty when absent). At least one branch |
| `While { cond, body }` | `cond` has type `bool` |
| `ForRange { target, target_is_float, start, stop, step, body }` | `range` loop (§7.3). `start`, `stop`, `step` (`int`; defaults `0` and `1` are written out as constants) are evaluated once, in this order, before the first iteration; `step == 0` raises `ValueError: range() arg 3 must not be zero`. The iteration values are those of Python's `range`; the count must be computed without overflow for every argument combination (it can exceed 2^63). At the start of each iteration the value is stored in `target` — converted with `IntToFloat` when `target_is_float`. Storing to the target inside the body does not affect the iteration. After the loop the target keeps its last value |
| `Break`, `Continue` | innermost enclosing `While`/`ForRange` |
| `Return(e)` | a bare `return` carries the constant `None` |
| `Drop(place)` | run the destructor of the owned value in `place` (ONO-0064). Inserted by the ownership pass (`language-semantics.md` §5): at scope exit in reverse declaration order (before each `Return`, and at the end of a falling-through body), and before a reassignment that overwrites a still-owned location. `place` is always a definitely-owned owned-type location (not moved, not merely borrowed). A `tracked` value prints `drop <label>`. Never present in the parser's output; it exists only after ownership checking |
| `Assert { cond, message, keyword }` | if `cond` (type `bool`) is false: evaluate `message` if present, then trap `assertion failed` / `assertion failed: <text of message>` (§10; in the text LF, CR and backslash are written `\n`, `\r`, `\\`). The trap location is `keyword`. `message` is never a function value. Checked in every build profile |

`def` statements, `pass` and bare annotations produce no statement.

## 4. Expressions

`Expr { kind, ty, span }`; `span` is the source expression.

### 4.1 Leaves

| Kind | Type | Notes |
|---|---|---|
| `Int(i64)` | `int` | `-9223372036854775808` (a literal of magnitude 2^63 directly under a unary minus, §3) is the constant itself, not a negation |
| `Float(f64)` | `float` | the literal rounded to nearest; `1e999` is `inf` |
| `Bool(bool)`, `None` | `bool`, `None` | |
| `Str(String)` | `str` | decoded text (escapes applied, adjacent literals concatenated); `__name__` is `Str("__main__")` |
| `FuncRef(FuncId)` | `function f` | zero-sized |
| `Load(Place)` | the variable's type | |

### 4.2 Conversions

| Node | From → to | Semantics |
|---|---|---|
| `Convert { op: IntToFloat }` | `int` → `float` | nearest float, ties to even. Inserted at annotated slots (variable, parameter, return), for mixed arithmetic, for `float(x)` |
| `Convert { op: BoolToInt }` | `bool` → `int` | 0 or 1. Inserted wherever a `bool` is used as a number |
| `Convert { op: FloatToInt }` | `float` → `int` | `int(x)`: truncation toward zero; trap `float out of range in int()` if infinite or outside 64 bits; `ValueError: cannot convert float NaN to integer` |
| `Truth { kind }` | `int`/`float`/`str`/`None` → `bool` | `kind` says how (§6.6): `Int` ≠ 0; `Float` ≠ 0.0 (`-0.0` false, NaN true); `Str` non-empty; `None` always false (the operand is still evaluated). Never `Bool`: a `bool` is used directly |

A `bool` used with a `float` is `IntToFloat(BoolToInt(b))`.

### 4.3 Operators

`Unary { op, operand, at }`, `Binary { op, lhs, rhs, at }`; `lhs` is evaluated before `rhs`. `at` is
where a run-time failure of the node is reported (§8.1): the operator token (`+`, `//`; for an
augmented assignment the whole token, `//=`), or the callee name for `abs` and `int`.

| Operator | Operands → result | Failure (§8) |
|---|---|---|
| `IntAdd`, `IntSub`, `IntMul` | `int`, `int` → `int` | trap `integer overflow in '+'` (the operator) |
| `IntTrueDiv` | `int`, `int` → `float` | correctly rounded exact quotient, exact zero takes the sign of the quotient; `ZeroDivisionError: division by zero` |
| `IntFloorDiv` | `int`, `int` → `int` | floor; `ZeroDivisionError: integer division or modulo by zero`; trap `integer overflow in '//'` for minimum int `// -1` |
| `IntMod` | `int`, `int` → `int` | sign of the divisor, on mathematical integers (never traps); `ZeroDivisionError: integer modulo by zero` |
| `IntPow` | `int`, `int` → `int` | exact, `0 ** 0` is 1; trap `integer overflow in '**'`. Negative exponent at run time: base zero raises `ZeroDivisionError: 0.0 cannot be raised to a negative power`, any other base traps `negative exponent in int '**'` |
| `IntAnd`, `IntOr`, `IntXor` | `int`, `int` → `int` | two's complement |
| `IntShl`, `IntShr` | `int`, `int` → `int` | `ValueError: negative shift count`; `IntShl` traps `integer overflow in '<<'`; `IntShr` is floor of `a / 2^n` (counts ≥ 63 give 0 or -1) |
| `BoolAnd`, `BoolOr`, `BoolXor` | `bool`, `bool` → `bool` | `&`, `|`, `^` on two bools; both operands are always evaluated |
| `FloatAdd`, `FloatSub`, `FloatMul` | `float`, `float` → `float` | strict IEEE-754, no contraction |
| `FloatDiv`, `FloatFloorDiv`, `FloatMod` | `float`, `float` → `float` | CPython's algorithm for `//` and `%` (§6.2); `ZeroDivisionError: float division by zero` / `float floor division by zero` / `float modulo` |
| `FloatPow` | `float`, `float` → `float` | §6.3 rule 3. `int ** <negative integer literal>` is already lowered to this with both operands converted |
| `IntNeg` | `int` → `int` | trap `integer overflow in '-'` for the minimum int |
| `FloatNeg` | `float` → `float` | |
| `IntInvert` | `int` → `int` | `-x - 1` |
| `Not` | `bool` → `bool` | the operand is already a truth value |
| `IntAbs` | `int` → `int` | trap `integer overflow in abs()` |
| `FloatAbs` | `float` → `float` | |

Unary `+` produces no node (for a `bool` operand only the `BoolToInt`); `abs(bool)` is `BoolToInt`.

### 4.4 Comparisons

`Compare { first, links: [CompareLink { op, rhs, span }] }`, type `bool`, one link for `a < b`,
several for a chain `a < b < c`.

Evaluation: evaluate `first`; then for each link in order evaluate its `rhs` and compare it with the
previous operand value; if the result is false the whole expression is `False` and the remaining
links' operands are **not evaluated**. Every operand is evaluated at most once. Operands are already
converted: a `bool` operand of a numeric link is wrapped in `BoolToInt` once, for both links it takes
part in.

| `CmpOp` | Operands | Semantics (§6.5) |
|---|---|---|
| `Int(rel)` | `int`, `int` | `rel` is `Eq Ne Lt Le Gt Ge` |
| `Float(rel)` | `float`, `float` | IEEE; any comparison with NaN is false except `Ne` |
| `IntFloat(rel)` | `int` left, `float` right | **exact** comparison of the mathematical values: the int is not rounded to float first; infinities bound the finite domain; NaN as above |
| `FloatInt(rel)` | `float` left, `int` right | as `IntFloat` |
| `StrEq`, `StrNe` | `str`, `str` | equality of the code-point sequences |
| `Static(b)` | any | `None == None`, `None != None`, `x is None`, `x is not None`: both operands are evaluated (they may have effects), then the result is the constant `b`, decided from the static types |

### 4.5 Short-circuit and conditional

- `ShortCircuit { op, test, lhs, rhs }`: `lhs`, `rhs` and the result have the same type. `and`: if
  `lhs` is false the result is `lhs`, otherwise `rhs`; `or`: if `lhs` is true the result is `lhs`,
  otherwise `rhs`. `lhs` is evaluated once; `rhs` only when needed. `test` says how the truth of
  `lhs` is computed (`Bool`, `Int`, `Float`, `Str`, `None`, as for `Truth`). Where the source mixes
  operand types in a boolean context (`if n and name:`), both operands are already `Truth` nodes and
  the node is a `bool` one.
- `IfExp { cond, then, orelse }`: `cond` (type `bool`) first, then only the selected branch.

### 4.6 Calls

`Call { instance, callee, args }`, type = the instance's return type.

- `args: Vec<CallArg { param, is_default, value }>` is in **evaluation order**: the explicit
  arguments in the order written (positional and keyword interleaved), then the default expressions
  of the omitted parameters in parameter order (§5.1, §6.8). Evaluate them in list order and pass
  `value` as parameter `param`. Every parameter occurs exactly once. An omitted argument's
  `Default(id)` node evaluates the typed expression in `Program.defaults[id]` in module scope.
  Calls share the evaluator's HIR. Each omitted argument runs the evaluator afresh, including
  any conversion for the annotated parameter.
- `callee` is `Some` only when the callee was written as an expression that may have effects (for
  example `pick()(3)`): evaluate it **before** the arguments and discard its zero-sized value. For a
  call through a function name, a variable or a parameter it is `None`.
- The call is direct. Recursion is expressed by an instance calling itself or an earlier instance.

### 4.7 Builtins

- `Print { args: Vec<PrintArg { role, value }> }`, type `None` (§9.1). Evaluate all arguments in list
  order (the order written), then append the texts (§9.2) of the `Value` arguments, joined by the
  `Sep` argument (default `" "`) and followed by the `End` argument (default `"\n"`), to standard
  output. `value.ty` of each `Value` argument selects the text rule; it is never a function. `Sep`
  and `End` are `str` and occur at most once each.
- `MinMax { op, args }`: two or more operands of one type (`int`, `float` or `bool` = the type of
  the node), evaluated left to right. Start with the first; a later one replaces the current one
  only if it is strictly smaller (`min`) / greater (`max`), so `max(nan, 1.0)` is `nan` (§7.2).
- `int()`, `float()`, `bool()`, `abs()` are constants, conversion nodes, `Truth` or `IntAbs`/
  `FloatAbs` (§4.2, §4.3 above); `range` exists only as `ForRange`.
- `FsCall { method: FsMethodKind, args }`: a call into a host module — the `fs.*`/`path.*`
  functions and the two process services of `sys`. Arguments are evaluated left to right and only
  borrowed. Every later pass treats the node as one opaque, side-effecting operation (MIR
  `Op::FsCall`). The methods added by ONO-0393, all available under `tigr run` and in a built
  executable:
  - `WriteBytes` — `fs.write_bytes(path: str, data: list[int]) -> None`: create or truncate the
    file and write one byte per element, byte-exact (the counterpart of `fs.read_bytes`; there is
    no UTF-8 step). Every element is checked first: a value outside `0..=255` is a trap
    (`fs.write_bytes '<path>' failed: byte value out of range 0..255 at index <i>: <value>`,
    status 70) and nothing is written — never a truncation to the low 8 bits. An operating-system
    failure is a trap too (`fs.write_bytes '<path>' failed: os error <code>`).
  - `Argv(ListId)` — `sys.argv`, type `list[str]`: a **fresh** list on every evaluation.
    Element 0 is the program: the script path as given to `tigr run`, or the executable as it was
    invoked when built. The rest are the program's arguments: under `tigr run <file> [args…]`
    everything after the file that does not start with `-`, and everything after a `--`
    (`tigr run prog.tg -- -v x`); for a built executable the process command line split by the
    Windows C runtime rules (`tigr_rt::cmdline`). `tigr dev eval` passes no arguments, so
    `sys.argv` is the path alone.
  - `Exit` — `sys.exit()` / `sys.exit(code: int)`, type `None`: write out the buffered standard
    output, then end the process with status `code` (default 0). No scope-exit drop and no
    `__del__` runs, and the evaluator's end-of-run leak check does not apply. Any other
    `sys.<name>(...)` call is `E0390` (it used to disappear without a diagnostic).
  A host call that returns a list (`sys.argv`, `fs.read_bytes`, `fs.list_dir`) produces an owned
  value with no owner until it is bound; see `E0406` in `docs/diagnostics.md` for where the
  ownership pass binds it for you.

### 4.8 Fixed-width integers (G2, ONO-0066)

The ten ≤64-bit fixed-width integer types (`docs/type-system-g2.md` §2, ADR-0010) are their own
`Type::Fixed(IntTy)` and their own expression nodes, kept out of `BinaryOp`/`UnaryOp`/`CmpOp`:

- `FixedConst(u128)`: a constant (the value in the low `IntTy::bits`, two's complement; `ty` carries
  the width).
- `FixedBinary { op, mode, lhs, rhs }`: `+ - * // % & | ^` and the comparisons, both operands of the
  same width. `mode` is `Trap` (the ordinary operators), `Wrap` (`wrapping_*`) or `Saturate`
  (`saturating_*`). Comparisons are `bool`; the rest are the operand width.
- `FixedShift { op, mode, value, count }`: `<< >>` (and `wrapping_shl`/`wrapping_shr`), with an `int`
  count.
- `FixedUnary { op, mode, operand }`: `-a` (signed; `Trap` or `wrapping_neg`) and `~a`.
- `FixedCast { kind, operand }`: the checked constructor `W(x)`, the wrapping cast
  `wrapping_into`/`cast_signed`/`cast_unsigned`, and `int(w)`/`float(w)`; the target is the node type.
- `FixedMethod { method, recv, arg }`: the §2.6 intrinsics returning `W`/`u32`/`bool`
  (`count_ones`, `leading_zeros`, `trailing_zeros`, `rotate_left/right`, `swap_bytes`,
  `next_power_of_two`, `is_power_of_two`).

### 4.9 Owned values (ownership, ONO-0064)

`Type::Tracked` is the drop-logging owned value `tracked("label")`, the bootstrap test instrument for
the ownership model (`language-semantics.md` §5). It carries a `str` label at run time (represented
like a `str`), has move semantics, is borrowed (shared) when passed to a function, and has a
deterministic destructor (`StmtKind::Drop`, §3) that prints `drop <label>`.

- `MakeTracked { label }`: constructs a fresh owned value from its `str` label.

The move/borrow/drop rules and the inserted `Drop` points are the ownership pass's work
(`tigr_sema::ownership`); the HIR a consumer receives is already instrumented, so the evaluator and
the backend only run `MakeTracked` and `Drop`. Class instances with a `__del__` (ONO-0063) become
further owned types and reuse the same `Drop` machinery (class fields drop in declaration order after
the instance's own destructor, `language-semantics.md` §5).

### 4.10 Tuples and fixed arrays (ONO-0070)

`tuple[T1, ..., Tn]` and `Array[T, N]` are record-backed (`Type::Record`, ADR-0011): one
`RecordLayout` per distinct type, after the classes in `Program::records`, with a name that starts
with `%tuple[` / `%Array[` (`RecordLayout::is_aggregate`). A tuple or array with **no owned element**
is a *value aggregate* (`is_value_aggregate`): a plain value type, copied on assignment, never moved.
A tuple with an owned element (`tracked`, a class instance) is move-only like a class instance.

- Construction is `New` (a display `(a, b)` or `[a, b]` at an `Array` slot); a constant index is
  `FieldGet`; a run-time index of an array is `IndexGet { base, index, at }` (`int` or `usize`,
  out of range traps `index out of range` at `at`); `Len { operand, len }` is the constant length.
- `StmtKind::IndexSet { target, index, value, at }` stores an array element (value evaluated first,
  then the index); `StmtKind::Unpack { targets, source }` reads **every** element before assigning any
  target (`UnpackSource::Elements` for a display, `Aggregate` for any other tuple/array value, whose
  fresh object is dropped after the elements were read); `StmtKind::ForArray` iterates an array
  variable that the body never assigns.
- `AggClone { operand }` is the copy the ownership pass inserts where a value-aggregate variable
  flows into an owning position (an assignment, a `return`); `WideningMul { lhs, rhs }`, `ToBytes`
  and `FromBytes` are the fixed-width tuple/array intrinsics (`docs/type-system-g2.md` §2.6).
- The ownership pass gives value aggregates an invariant state instead of move tracking: a variable
  assigned inside a nested block starts the scope owning a zeroed object, a written parameter is
  copied on entry, and a default argument value of an owned type is rejected (`E0406`).

### 4.11 Exceptions (ONO-0073)

`StmtKind::Raise(RaiseKind)` and `StmtKind::Try { body, handlers, orelse, finalbody }` (an empty
`finalbody`/`orelse` means the clause is absent). An exception class is an id: the indices of
`BUILTIN_EXCEPTIONS` (`specs/error-handling-g2.md` §2.1), then the user classes
(`class E(Exception): pass`) in definition order. `RaiseKind::New { class, name, message }` raises a
new exception whose `str` message is evaluated first; `RaiseKind::Rethrow(None)` is the bare `raise`
and `Rethrow(Some(place))` is `raise e` (`place` is the `as` variable of the enclosing clause). An
`ExceptClause` has `classes: Option<Vec<u32>>` (the caught classes **and all their subclasses**;
`None` for a bare `except:`), `binding: Option<Place>` (a `str` variable that receives the message) and
a body. The statements never fall through when they `raise`; a `Try` completes normally when some
path does. Exception values are not expressions: they exist only as the operand of `raise` and in a
clause (`tigr_sema::exceptions`). The ownership pass rejects a program that uses `raise`/`try` and
owned values together (`E0390`, slice A).

## 5. Run-time failures

The HIR does not contain checks; each node's failure conditions are part of its semantics (tables
above; messages in §8.1 and §8.2). The location to report is `at` for `Unary`/`Binary`/`Convert`,
`keyword` for `Assert`, and the statement `span` for the `ValueError` of `ForRange`. A trap report is
`trap: <message>` and ` --> <path>:<line>:<column>` (§8.3) with the position of the start of that
span, in the line/column convention of `tigr_span::SourceMap`.

## 6. Text dump (`tigr dev hir <file>`)

`dump_program` prints a deterministic, line-oriented text; it is a developer and snapshot format, not
a stable interface (golden files: `tests/fixtures/*/hir.txt`).

```
hir 1
func 0 add(a, b)
global 0 n: int
instance 0 add(a: int, b: int) -> int
  local 0 a: int param
  local 1 b: int param
  return (int_add (local 0 a) (local 1 b))
main
  assign (global 0 n) = (int 20)
  expr (print (value int (call 0 add(a: int, b: int) -> int (arg 0 (global 0 n)) (arg 1 (int 22)))))
```

- Header lines: `func <id> <name>(<params>)`, `global <id> <name>: <type>`, then per instance
  `instance <id> <key> -> <ret>` (followed by ` (unreachable)` when `reachable` is false), its
  `local <id> <name>: <type>[ param]` lines and its body. Shared evaluators appear as
  `default <id>: <type> E` before `main` and the module body.
- Statements are indented two spaces per block level: `expr E`, `assign P = E`, `if E` / `elif E` /
  `else`, `while E`, `for P [int_to_float] in range E E E`, `break`, `continue`, `return E`,
  `assert E [message E]`.
- Expressions are S-expressions on one line: `(int 5)`, `(float 1.5)`, `(bool True)`, `(none)`,
  `(str "a\n")`, `(func 0 add)`, `(local 0 a)`, `(global 0 n)`, `(int_to_float E)`,
  `(bool_to_int E)`, `(float_to_int E)`, `(truth_int E)`, `(int_add L R)` … (snake-case operator
  names), `(compare E (int_lt E) (int_float_le E))`, `(and test=int L R)`, `(if_exp C T E)`,
  `(call <instance> <key> -> <ret> [(callee E)] (arg <param> E) (default <param> (eval-default <id>)))`,
  `(print (value <type> E) (sep E) (end E))`, `(min <type> E E)`.
- Strings are quoted with `\"`, `\\`, `\n`, `\r`, `\t` and `\u{HEX}` for every other control or
  non-ASCII character; floats are printed with the shortest digits that round-trip (`inf`, `-inf`).
- Spans are not printed.
