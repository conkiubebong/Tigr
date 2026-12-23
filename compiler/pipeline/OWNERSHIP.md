# Ownership in the self-hosted compiler (ONO-0415)

**Pipeline naming:** the notes below name `pipeline_v2.tg`, the single file the
front end lived in when they were recorded. That code is now in `typeck/`
(`TypeInfo`, `TypeChecker`), `loader/core.tg` (`ModuleLoader`), `mir/lowering/`
(`MirLowerer`), `pipeline/driver.tg` (`compile_program`) and `ownership/`.

**Current table owners:** `OwnershipChecker.result` holds diagnostics, drops,
hoists, binding classifications, shared nodes/types, notes and runtime summaries.
`OwnershipChecker.flow` holds scope, effect, borrow, loop and finding work tables.
Their bounded owners are defined in `ownership_tables.tg`; scalar state remains
on the checker. For example, `oc.result.drops.drop_node` and
`oc.flow.borrows.brw_root` retain the row shapes described below. Callers borrow
these tables until the checker is released. Analysis order, drop order and
strict-mode decisions are unchanged.

The self-hosted pipeline (`pipeline.tg`: `Lexer` -> `Parser` -> `TypeChecker` ->
`MirLowerer`) allocates and never frees. This document describes the stage that makes
freeing possible: `ownership/core.tg`, a port of the Rust-hosted ownership checker
(`crates/tigr_sema/src/ownership.rs`, read at commit `b84c50f`) to the arena AST and the type
tables of the self-hosted front end (written against the then single-file front end at commit `aa6d0f6`).

ONO-0432 ported the reference's later relaxations (ONO-0411, `064dd36`, merged with ONO-0412
at `78ba435`): effect summaries, borrow bindings, element arguments and receivers, `for` over
objects, loop-stable re-binding and plain conditional moves (sections 4.3-4.5, 4.8).

Status (ONO-0442): the checker **is a stage of the pipeline**: every `tigrc` build runs it
between type checking and lowering (section 11). Nothing is freed yet: the drop points are
computed and can be dumped (`--emit-drops`), but the lowerer does not emit them (section 7,
parts A and D). Section 7 is the checklist of the remaining edits.

Status (ONO-0457, ADR-0023): the analysis is a **classifier**. Its findings stop nothing: they
are the reasons the values they concern are *shared*; every other list or class value is
*unique* (section 12). `--strict` turns every finding back into an error. The sections below
say "error" for a finding: that is what it is under `--strict`.

Contents: 1 model - 2 inputs and results - 3 hoisting temporaries - 4 transfer rules -
5 from drop points to MIR - 6 run-time requirements - 7 integration checklist - 8 tests -
9 rules ported and deferred - 10 open questions and risks - 11 integration, modes, the
merged front end and the drop dump (ONO-0442) - 12 the classifier (ONO-0457).

## 1. Model

**Owned types.** A value of a `list[T]` type or of a class type has exactly one owner and is
freed exactly once, when its owner gives it up without passing it on. `int`, `bool`, `None`
and `str` are plain values. A `dict[str, V]` handle is a plain value too (copyable, never
dropped - as in the reference), but a dict whose `V` is an owned type takes ownership of the
values stored into it. `owned(t)` in the code is `kind(t) == TK_LIST or kind(t) == TK_CLASS`.

**Owners.** A local variable, a parameter of a constructor that stores it, a module-level
variable, a field of an object, an element of a list, a value of a dict, a hoisted temporary
(section 3), or - for one statement - the expression statement that built the value.

**State of a variable ("slot") on a path.** One of five (`OWN_*`):

| State | Meaning | At a drop point |
|---|---|---|
| `NOTINIT` | never assigned on this path | nothing |
| `BORROWED` | a parameter: the caller owns the value | nothing; cannot be moved (E0403) |
| `MOVED` | the value was moved away or dropped | nothing; reading it is E0400 |
| `OWNED` | this scope owns the value | dropped |
| `CONFLICT` | owned on some paths, not on others | E0405 (reading it is E0400) |

**Join** where paths meet (`own_join`): equal states stay; `NOTINIT` with `MOVED` is `MOVED`
(both mean "nothing to drop"); anything else is `CONFLICT`. There are no run-time drop flags
(ADR-0008 Q9): the checker must know statically, at every drop point, whether a value is
there.

**Positions.** Every expression is checked in one of two positions:

- *moving* (`rhs`): the right-hand side of an assignment, a returned value, a value stored
  into a field, a list (`append`, `xs[i] = v`, a display item) or a dict, a constructor
  argument the constructor stores. A named owned value is moved out of its variable
  (`OWNED` -> `MOVED`); a fresh value (call result, display, constructor call, `pop()`, a
  list slice) goes to the new owner.
- *borrowing* (`check_value`): everything else - conditions, call arguments, operands,
  receivers, `len`, `print`. A variable must be readable (not `MOVED` / `CONFLICT`); an owned
  value built there has no owner and is E0406 unless section 3 bound it first.

## 2. Inputs and results

`OwnershipChecker.check(ast, root, info) -> int` runs on a module that `TypeChecker.check`
accepted. It reads `Ast` (node kinds, children, lines) and `TypeInfo` (`node_type`, the
function table `fn_*`, the variable table `var_*` with parameters first, classes and fields).
It does not rewrite the tree: everything it decides is in side tables.

| Result | Shape | Use |
|---|---|---|
| `errors`, `err_code`, `err_line` | `file:line: E04xx: message`, in the order found | reported instead of lowering |
| `hoist_tmp[node]` | temporary index, or -1 | the lowerer loads `__own_tN` instead of evaluating the node |
| `hoist_first[stmt]`, `hoist_count[stmt]`, `rec_stmt[r]`, `rec_node[r]` | the expressions to bind before `stmt`, in evaluation order | section 5.1 |
| `tmp_fn[N]`, `tmp_type[N]`, `tmp_node[N]` | the function, the type and the expression of temporary N | names / drop types |
| `drop_fn`, `drop_node`, `drop_kind`, `drop_slot`, `drop_name`, `drop_type`, `drop_line` | one row per drop point: (function, anchor node, `DK_*`, variable, type) | `drops_at(node, kind)` gives the rows to emit at one place, in order |
| `consumed[v]` | 1 for a constructor parameter that `__init__` moves into the object | callers move that argument |

Every function is checked on its own with one state vector: its variables (`fn_var_start` ..
`+ fn_var_count`, parameters first), then its temporaries. Function 0 is the module level.
Cost: one pass over each function body, plus one extra pass per loop body (which variables
does it touch) and per `__init__` (section 4.6).

## 3. Hoisting temporaries (pre-pass)

An owned value built in the middle of an expression (`len(make())`, `f(Box(1))`,
`make().get()`) has no owner. Where the value is evaluated exactly once, before anything
else of its statement that could observe a change of order, `hoist_block` binds it to a
synthetic variable `__own_tN` in front of the statement; the variable then behaves like a
user variable (dropped at scope exit, at the end of the iteration, ...). Everywhere else the
expression is E0406 "bind it to a variable first".

Producers (`temp_producer`): a call returning an owned value, a list display, a constructor
call, a dict display that takes ownership of an item, `sys.argv`.

Searched positions (unconditional, evaluated once): call arguments and the receiver; operands
of a binary operator or a comparison (including `in`); the operand of a unary operator; the
**left** operand of `and` / `or`; the object of a field read; the operand of `len`; the list
of `xs.append(v)` and, when `v` is a plain value computed by a call, `v` itself; arguments of
`print` and of host calls (`fs.*`); the value of `return`, of an assignment and of a field or
element store; the condition of the **first** arm of an `if`; a `for` over `sys.argv`.

Not searched (E0406 remains): the condition of a `while` and of an `elif` (evaluated more
than once / not first), the right operand of `and` / `or`, the base of an index or a slice
(except `sys.argv`), items of a list display, constructor arguments, arguments of `str` /
`ord` / `chr`, the value of a dict store.

Evaluation order is preserved (`hoist_operands`): when a later operand is hoisted, every
earlier operand that is order-sensitive and not owned is bound to a (plain) temporary too;
an owned operand that is read in place (a field, an element, a global) cannot be bound, so
nothing after it is searched. Hoist records are stored per statement in evaluation order.

## 4. Transfer rules

### 4.1 Statements

| Statement | Rule |
|---|---|
| `x = v`, `x: T = v` (name) | `v` in moving position first (it may read the old `x`); then if `x` is `OWNED`: drop point `DK_OLD`; if `CONFLICT`: E0405; `x` becomes `OWNED` |
| `o.f = v` | `v` moving; `o` borrowed in place. The value the field held is dropped by the store itself (section 5.2), not by a drop point |
| `xs[i] = v` | `v` moving; `xs` borrowed in place; `i` borrowing. Same for the displaced element |
| `d[k] = v` | `d`, `k` borrowing; `v` moving (the dict takes it) |
| `x += v` | both sides are reads (only `int` and `str` targets exist) |
| `xs.append(v)` as a statement | owned `v` is moved into the list; anywhere else appending an owned value is E0406 |
| expression statement | borrowing; a fresh owned value nobody binds (`make()`, `xs.pop()`) gets `DK_VALUE`: dropped right after it is evaluated |
| `return v` | `v` moving; then every `OWNED` slot of the function is dropped (`DK_RET`, reverse declaration order); a `CONFLICT` slot is E0405 |
| end of a function body | the same with `DK_END` anchored at the function |
| `break`, `continue` | the iteration-scoped slots of the innermost loop are dropped (`DK_JUMP`) |
| `if` / `while` / `for` | 4.3, 4.4 |

### 4.2 Expressions in moving position

A variable: `OWNED` -> `MOVED`; `BORROWED` -> E0403; `MOVED` / `CONFLICT` -> E0400; a
module-level variable read inside a function -> E0403; a module-level list that some
function reads -> E0403 when moved at module level. A call: arguments are borrowed, the
result is fresh. A constructor call: 4.6. A list display: each owned item is moved in. A
dict display with owned values: each value is moved in (the handle itself is plain).
`xs.pop()`: moves the last element out. `xs[a:b]`: fresh list, `xs` borrowed. `o.f` of an
owned type: E0407 (it would alias what the object still owns). `xs[i]` / `d[k]` of an owned
type: E0650.

### 4.3 `if` and joins

Every arm (and the path that takes no arm) is checked from the entry state; the states of
the arms that fall through are joined. Two refinements, both from the reference:

- an arm that ends in `return` / `break` / `continue` does not take part in the join;
- **block scoping** (`end_branch_scoped`): a variable that holds nothing before the `if` and
  is bound in only some arms would join to `CONFLICT`. Instead each arm that still owns it
  drops it at its own end (`DK_END` anchored at the `N_IF` / `N_ELIF` / `N_ELSE` node), so
  after the `if` the variable is empty on every path and a later read is E0400.

A value owned before the `if` and moved in only some arms (ONO-0411 / ONO-0432): if dropping
it can run no `__del__` (`drop_observable` is false - plain data, or classes without a
reachable destructor), block scoping extends to it: each arm that still owns it drops it at
its end (`DK_END`), and when the `if` has no `else` the path that takes no arm drops it too
(`DK_ELSE`, anchored at the `N_IF`). After the `if` it is empty on every path: a later read is
E0400. If its drop is observable it stays `CONFLICT` - E0405 at the next drop point, E0400 at
the next read - because the moment of the destructor would depend on the path (ADR-0008, no
drop flags).

### 4.4 Loops

The body is checked once, from a loop-head state that must hold on every iteration.
`collect_touched` finds the slots the body assigns or moves; for each:

- it holds nothing before the loop -> **iteration-scoped**: empty at the head, and dropped
  wherever an iteration ends while it is still owned (`DK_END` at the end of the body,
  `DK_JUMP` at `break` / `continue`). This covers every variable first bound in the body
  and every temporary hoisted there;
- it is `OWNED` before the loop and its only touch is one unconditional top-level
  `x = <fresh value>` (`safe_loop_slots`) -> stays `OWNED`: each iteration drops the old
  value (`DK_OLD`) and binds the new one;
- it is `OWNED` before the loop and the body only re-binds it (never moves it, also not by
  `return`) -> **loop-stable** (ONO-0411 `loop_stable_slots`): it stays `OWNED` at the head;
  every re-binding drops the old value (`DK_OLD`), conditional ones included. At the end of
  each iteration and at every `break` / `continue` (`check_loop_stable`) it must be `OWNED`
  again, otherwise E0405;
- otherwise -> `CONFLICT` for the whole loop and after it. So moving a value that was owned
  before the loop is an error inside the loop (E0400 at the move, E0405 where it would be
  dropped) - also when the body re-assigns the variable afterwards (section 10, item 5).

The state after the loop is the head state (the loop may run zero times). A `return` inside a
loop is an ordinary function exit. `for x in xs` borrows `xs` for the whole loop: changing
`xs` in the body is E0402; `for x in o.f` with `o` or `o.f` re-assigned in the body is E0407.
A `for` over a list whose elements are owned (ONO-0411 `for_list_borrow`): `x` is a borrow
binding (4.8) of each element; E0402 if the body may cut the path to the list (its effects,
4.8, hit the list's steps) or re-binds the list's root; `x` itself is ended after the loop.
At module level such a `for` is still E0390.

### 4.5 Fields, elements and dict values as places

An owned field `o.f`, element `xs[i]` or dict value `d[k]` can be *used in place* (a field
read, `len`, an index, `append` / `pop`, a method call on it): `borrow_operand` walks the
chain down to its root variable. Such a borrow is sound only while nothing that could free
the container's content runs before the use. Since ONO-0432 (reference ONO-0411) "could
free" is decided by effect summaries (4.8): when the place is a stable path (`root.f.g[i]...`,
indexes effect-free, `stable_borrow_path`), a later operand whose effects cannot hit the
path's steps is hoisted into a temporary before the statement (`hoist_operands`) and the
borrow stands; otherwise E0390 "bind the operands first".

An owned element (`xs[i]`, also of a nested field) may now be passed to a call or be the
receiver of a method call - it is borrowed in place for the call; E0402 when the callee's
effects may cut the path (`check_passed_borrows`, also for `__init__`). Binding it to a local
makes a borrow binding (4.8). Moving it out (`return xs[i]`, `x = xs[i]` with `x` an owned
variable) stays E0650. An owned dict value passed on stays E0390.

### 4.6 Calls and constructors

Arguments and the receiver of a call are borrowed; a parameter is `BORROWED` in the callee
and can never be moved or dropped there (E0403). An owned result is a fresh value for the
caller. The one exception is the constructor: an owned argument that `__init__` stores into
the object (directly or by passing it on to another constructor) is moved in. `check` finds
these parameters first: every `__init__` is run in a trial mode with its owned parameters
`OWNED`, and a parameter that is gone at an exit is recorded in `consumed`; the trial runs
repeat until nothing changes. In the real pass a consumed parameter starts `OWNED` in
`__init__` (so a path that does not store it is E0405) and moves the caller's argument; an
owned argument for a parameter that `__init__` never mentions is E0406; any other is a
borrow.

### 4.7 Module level

Module-level code is function 0; its variables are the globals. At program exit the live
class instances are dropped first, then the lists (`module_exit`, `DK_END` anchored at the
module node), so a `__del__` can still read a module-level list. A module-level list whose
elements run a destructor is E0390 (`check_global_lists`).

### 4.8 Effect summaries and borrow bindings (ONO-0432, from reference ONO-0411)

**Effects.** `fx_compute` gives every function a summary: the set of *steps* it may cut,
`Field(class, field)` (a store to the field), `Elems(list type)` (`pop`, element store,
`clear`, ...), `DictVals(dict type)`, `Order(list type)` (`append`, `insert`, ...), or
`FX_ALL` (unknown). Keys are `kind * STEP_SCALE + id`. Summaries are transitive over calls
and over the `__del__` that dropping a value may run (every owned local, every owned
expression value counts as dropped); stores to `self.f` inside `__init__` cut nothing. A
fixpoint over the call graph closes them. `fx_of_expr` / `fx_of_stmt` give the effects of an
expression or a statement.

**Borrow bindings.** A local that is only ever bound to an owned element or nested place
(`it = xs[i]`, `cur = o.items[0]`, `for it in xs`) is a *borrow slot* (`find_borrow_slots`).
Its value is a borrow `(root, root generation, steps)`; it is never dropped and can never be
moved, appended or returned (E0403). Each statement ends the borrows its total effects hit
(`end_borrows_hit_by`); a borrow read while its own statement may already cut it is E0402;
a later read of an ended borrow is E0403 (`check_borrow_use`). Re-binding the root, or a
merge of paths where the root's generation differs, ends the borrow too. Binding an owned
variable to an element (`cur = Item(0); cur = xs[0]`) is still E0650.

**State layout.** The state vector is `3 * nslots`: the `OWN_*` states, then the slot
generations (changed by every binding, at merges with different generations, and at a loop
head for the slots the body touches), then the borrow index (-1 for none) into `brw_root`,
`brw_gen`, `brw_steps`.

## 5. From drop points to MIR

### Checked replacement of unique module bindings

Writable managed module bindings add an owner link `Global(binding)`, encoded as
`STEP_GLOBAL * STEP_SCALE + canonical_module_var_index`. The index identifies the
binding across imported modules; a spelling or a type does not. Replacement and
deletion contribute this link to the existing transitive effect summaries,
including chained and unpacked targets. Variable, type and field tables must
all fit the encoding bound; otherwise the new protocol withholds every proof
rather than colliding with another key domain.

Plain global arguments, derived fields/elements and aliases retain this origin.
An ended borrow records an actual global cut separately from an ordinary field
cut; normal/exceptional joins retain the actual cut causes or ambiguous origins.
Negative generation tags name ended records only: `-1` is an actual global cut,
`-2` is an unresolved origin at a join. Neither is a live borrow. A later read,
a call that can cut the link,
a later argument that can cut it, and replacement during iteration participate
in the same check. A borrow that is never used again does not cause a conflict;
neither does a completed earlier call. Read-only bindings keep their historical
borrow rules. Erased/manual runtime routines keep their existing contracts.

These new conflicts are queued without `cl_finding`. After ordinary
classification, a conflict whose module type remains unique is an E0403 that
stops both permissive and strict compilations. It cannot promote its subject
to shared to evade the conflict. Existing findings outside this extension keep
their existing policy. Unknown function values, external/host calls and
incompletely summarized class/context-manager dispatch grant no unique proof.
`FX_GLOBAL_ALL` represents that uncertainty without changing the historical
effect keys for unrelated local borrows.

The checker approves only a simple fresh store with no unresolved borrow,
unsupported store/move or relevant unknown effect. Both the binding and type
must remain unique. Observable/FFI-preserved shapes, inherited or recursive
classes, fixed arrays and composite tuple/dict/function shapes are excluded. Export
then checks the actual `DropInfo` counted type and binding metadata too.
`DropStores.global_unique_node` records the exact target AST nodes that pass;
`DropInfo.own_clone` copies them. Missing metadata grants no reclamation. A
lowerer must consult `is_unique_global(target)` before destroying a displaced
unique global; a counted binding follows its separate retain/release protocol.
Retaining a borrow does not justify an unconditional unique destroy.

A checked final module deletion uses the existing `DK_DEL` path and does not
invalidate otherwise valid function-store proofs. Function-level deletion and
unsupported multi-target stores continue to withhold proof.

The MIR is a stack machine, so "evaluate the value, then drop, then store" needs no extra
temporaries: the value waits on the stack. A drop point is (anchor node, kind, variable):

| Kind | Anchor | Where the lowerer emits the drops |
|---|---|---|
| `DK_OLD` | `N_ASSIGN` / `N_ANNASSIGN` with a name target | after the value, before `store x` |
| `DK_OLD` | a hoisted expression node | after the expression, before `store __own_tN` |
| `DK_RET` | `N_RETURN` | after the returned value, before `return` |
| `DK_END` | `N_FUNCDEF` | after the body, before the implicit `none`, `return` |
| `DK_END` | `N_MODULE` | after the last module-level statement (program exit) |
| `DK_END` | `N_IF`, `N_ELIF`, `N_ELSE` | at the end of that arm, before `jump endif_N` |
| `DK_END` | `N_WHILE`, `N_FOR` | at the end of the body: before `jump while_N`, and for a `for` before `label forstep_K` (a `continue` has already dropped) |
| `DK_JUMP` | `N_BREAK`, `N_CONTINUE` | before the `jump` |
| `DK_VALUE` | `N_EXPR` | instead of the `pop` |
| `DK_ELSE` | `N_IF` without `else` | on the path that takes no arm: an implicit `else` block (`label else_N`, drops, then `label endif_N`); ONO-0432 |

Several drops at one place are emitted in table order (`drops_at`): reverse declaration
order, as in the reference. `tests/own_runner.tg` (`own_run_shapes`) checks on every
accepted test that no drop point has any other anchor.

### 5.1 Hoisted temporaries

Before lowering statement `s`, for `r` in `hoist_first[s]` .. `+ hoist_count[s]`:
lower `rec_node[r]` itself (not as a load), emit its `DK_OLD` drops, `store __own_tN`.
Wherever `lower_expr` meets a node with `hoist_tmp[node] >= 0` it emits `load __own_tN`
instead. Records are in evaluation order and may nest (an inner hoisted expression comes
first and is a load inside the outer one). The records of an `if` cover its first condition
and are emitted before the `if`; those of a `for` before the loop. `__own_tN` follows the
existing naming rule of `MIR.md` (a name stored in a function is a local, at module level a
global), so the back ends need no change for them; N is unique in the module.

### 5.2 Proposed MIR instructions

A *drop type* `D` names what is freed and is always known statically:

```
D ::= list          a list whose elements own nothing (int, bool, str, dict, None)
    | list.D        a list whose elements are owned values of drop type D
    | C             an instance of class C
```

Instructions the lowerer emits at drop points and at stores (stack effects as in `MIR.md`):

| Instruction | Stack | Meaning |
|---|---|---|
| `drop_local NAME D` | `->` | drop the value variable NAME holds (same as `load NAME`, `drop_value D`); the variable is not read again before it is stored |
| `drop_value D` | `v ->` | drop the value on top of the stack; replaces `pop` at a `DK_VALUE` |
| `set_attr_drop NAME D` | `v obj ->` | `set_attr NAME`, then drop the value the field held before |
| `list_set_drop D` | `v list int ->` | `list_set`, then drop the element that was there |
| `dict_set_drop D` | `v dict str ->` | `dict_set`; when the key existed, drop its old value |

The three `*_drop` stores have the stack shape of the store they replace; the lowerer picks
them when the static type of the field / element / dict value is owned. They store first and
drop afterwards, so a `__del__` never sees an object with a dangling field.

In all five, a value that is `None` (0) is skipped. That covers a class variable holding
`None`, a field not assigned yet (objects are allocated zero-filled) and a new dict key.

To drop a value of drop type `D` is to call its **drop glue**, a MIR function `__drop.D` with
one parameter that the lowerer emits once per `D` the program uses, in ordinary MIR plus two
primitives:

| Instruction | Stack | Meaning |
|---|---|---|
| `free_list` | `list ->` | release the slot array and the header of a list; the elements are not touched |
| `free_obj` | `obj ->` | release the block of an object; the fields are not touched |
| `free_str`, `free_dict` | | reserved names; not emitted (section 10: strings and dicts have no owner yet) |

```
func_begin __drop.Box v                 class Box: items: list[int]; inner: Inner; n: int
  load v  call Box.__del__ 1  pop       only when Box defines __del__ (the destructor runs first)
  load v  get_attr items  drop_value list
  load v  get_attr inner  drop_value Inner
  load v  free_obj
  none  return
func_end __drop.Box

func_begin __drop.list.Box v            list[Box]
  iconst 0  store i
  label drop_1  load i  load v  list_len  cmp_lt  branch_false drop_2
  load v  load i  list_index  drop_value Box
  load i  iconst 1  iadd  store i  jump drop_1
  label drop_2
  load v  free_list
  none  return
func_end __drop.list.Box
```

`__drop.list` is not a MIR function: `drop_value list` is a `None` test and `free_list`.
A back end thus implements destructors with two primitives; `call C.__del__ 1` is the
existing call instruction. The order inside the glue (fields in declaration order, elements
first to last) is a proposal: it is observable only through `__del__`, and it must be
compared with the Rust-hosted run time before `__del__` output is tested (not done here).

Example (`tests/own_test_break_scoped.tg`, drop points `demo:jump@9:t demo:end@10:t`):

```
while i < 3:                label while_1  ...  branch_false endwhile_2
    t: list[int] = [i]        load i  list_new 1  store t
    if i == 1:                ...  branch_false else_3
        break                 drop_local t list  jump endwhile_2
    i += 1                    ...
                              drop_local t list  jump while_1
                            label endwhile_2
```

## 6. Run-time requirements

- **An allocator that frees.** Windows: already there - `win_runtime.tg` allocates with
  `HeapAlloc` on the process heap and has a `free` routine (`WinEnv.l_free`, used today only
  for the old backing store of a growing list or dict). WebAssembly: `rt.alloc` is a bump
  allocator over global 0; it needs a free list (section 7, E1).
- **`free_list`**: free the slot array, then the header. **`free_obj`**: free the one block.
- **`None`-safe drops** (the test is in the five drop instructions, not in the glue).
- **Zero-filled allocation** (already the contract of both allocators) so that the first
  store into a field or a fresh slot finds `None`.
- A **trap** (run-time error) ends the process: nothing is unwound, no destructor runs. The
  language of the self-hosted subset has no exceptions.
- `sys.exit` ends the process without the module-level drops.

## 7. Integration checklist

Names are those at `aa6d0f6`; the working tree has moved (for example `compile_program`,
ONO-0409) but every function named here still exists. 33 edit points in 15 files:
the single-file front end 14, new or own files 3, callers 5, Windows back end 5, WebAssembly back
end 6.

**A. Front end (14; now `typeck/`, `loader/` and `mir/lowering/`)**

- [ ] A1 Declare `class OwnershipInfo` next to `TypeInfo`: the result tables of section 2
      (`hoist_*`, `rec_*`, `tmp_*`, `drop_*`, `drops_at`, `tmp_name`). It must live here
      because `ModuleLoader` rejects circular imports and `ownership.tg` imports this file.
- [ ] A2 `MirLowerer`: new field `own: OwnershipInfo`; `lower(ast, root, info, own)`.
- [ ] A3 `MirLowerer.lower`: after the module-level statements emit the `DK_END` drops
      anchored at `root`; then append the drop glue (A13).
- [ ] A4 `lower_stmt`, first thing: bind the hoist records of `stmt` (section 5.1).
- [ ] A5 `lower_expr`, first thing: a node with a temporary is `load __own_tN` (skipped for
      the node A4 is binding). `lower_branch` and `lower_call` reach operands through
      `lower_expr`, so this one test covers them.
- [ ] A6 `lower_stmt`, `N_ASSIGN` / `N_ANNASSIGN`: between the value and `lower_store` emit
      the `DK_OLD` drops anchored at `stmt`.
- [ ] A7 `lower_store`: `set_attr_drop NAME D` / `list_set_drop D` / `dict_set_drop D`
      instead of `set_attr` / `list_set` / `dict_set` when the stored type is owned.
- [ ] A8 `lower_stmt`, `N_EXPR`: `drop_value D` instead of `pop` when a `DK_VALUE` is
      anchored at `stmt`.
- [ ] A9 `lower_stmt`, `N_RETURN`: the `DK_RET` drops between the value and `return`.
- [ ] A10 `lower_function`: the `DK_END` drops anchored at the function node after the body.
- [ ] A11 `lower_stmt`, `N_IF`: after each arm's body (then, every `elif`, `else`) the
      `DK_END` drops anchored at that arm's node, before `jump end_label`. Changed by
      ONO-0432: an `if` without `else` that has `DK_ELSE` drops anchored at it needs an
      implicit else block - the false branch of the last condition jumps to a new label,
      emits those drops, and falls into `end_label`. Borrow bindings (4.8) never get a drop
      point; the lowerer needs no other change for them (they are ordinary loads/stores).
- [ ] A12 `lower_stmt`, `N_WHILE` / `N_FOR` / `N_BREAK` / `N_CONTINUE`: `DK_END` drops at
      the end of the body (for `for`: before `label for_step`); `DK_JUMP` drops before the
      jump of `break` / `continue`.
- [ ] A13 New methods `drop_type_text(info, t) -> str` and `lower_drop_glue(info, out)`:
      collect every `D` used by A3-A12 and emit `__drop.D` (section 5.2), transitively.
- [ ] A14 `compile_program` sequences the stages, so it must name `OwnershipChecker`: move
      it (with `Compilation`) out of this file into a new top module (B1) to keep the import
      graph acyclic. `Pipeline.compile` (the `main()` of this file, used by
      `tigr dev self-host-compile`) stays and passes an empty `OwnershipInfo`, which makes
      A3-A12 do nothing.

**B. New / own files (3)**

ONO-0442 did B1, B2 (the per-file line mapping; not `OwnershipInfo`) and C1 differently:
`compile_program` is split into `compile_front` / `compile_lower` (a hook in `pipeline.tg`)
and `ownership.tg` has `own_compile` (front, check, lower); `tigrc.tg` calls it (section 11.1).
A1-A14 (the lowerer), B3, C2-C5, D and E are still open.

- [ ] B1 New `pipeline/compile.tg`: `Compilation`, `compile_program` with the new stage -
      `oc.check(ast, root, checker.info)` after `checker.check`, its `errors` reported like
      type errors, `lowerer.lower(..., oc.out)`.
- [ ] B2 `ownership/core.tg`: move the result tables into `self.out: OwnershipInfo`
      (mechanical: `self.drop_*` -> `self.out.drop_*`, ...); give `err_at` the per-file line
      mapping of `ModuleLoader.sources` so that messages name the right file.
- [ ] B3 `MIR.md`: sections 5.1 and 5.2 of this file (instructions, glue, `__own_tN`), and
      the list of instructions the Rust bridge does not know.

**C. Callers of the front end (5)**

- [ ] C1 `tigrc.tg` and C2 `tests/win_native_driver.tg`: import `Compilation`,
      `compile_program` from `compile` instead of the compatibility shim.
- [ ] C3 `tests/win_selfhost_compiler.tg`, C4 `tests/win_selfhost_main.tg`,
      C5 `tests/wasm_driver.tg`: each sequences `TypeChecker` -> `MirLowerer` itself; add
      the checker between them.

**D. Windows back end (5)**

- [ ] D1 `native/win/codegen/core.tg` `win_scan`: register the field name of `set_attr_drop`
      like `get_attr` / `set_attr`; take the function name of `func_begin __drop.D` as is.
- [ ] D2 `win_cg_line`: `drop_local`, `drop_value` (`None` test, then `call` of the glue
      label, or of `l_free_list` for `D = list`), `free_obj` (`l_free`), `free_list`.
- [ ] D3 `win_cg_line`: `set_attr_drop`, `list_set_drop`, `dict_set_drop` (read the old
      value, store, `None` test, glue call).
- [ ] D4 `native/win/rtlib/core.tg`: `WinEnv.l_free_list` + `win_rt_declare`; the routine in
      `win_rt_emit_list` (two `l_free` calls); `dict_set` variant that returns the old value.
- [ ] D5 `win_runtime.tg` / `README_WIN.md`: the header comment "memory is never returned".

**E. WebAssembly back end (6)**

- [x] (done in the rewritten back end, `runtime/wasm_rt.tg` and `wasm/body.tg`; see `wasm/README_WASM.md`) E1 `wasm/wasm_runtime.tg` `wasm_rt_emit_core`: replace the bump `rt.alloc` with a
      free-list allocator (block header with the size; first fit or size classes; zero on
      reuse) and add `rt.free`.
- [x] E2 `WasmRt` + `wasm_rt_declare`: `f_free`, `f_free_list`; emit `rt.free_list`.
- [x] E3 `wasm_rt_emit_coll`: growing a list or dict frees the old backing store.
- [x] E4 `wasm/codegen.tg` `wasm_scan`: as D1 (`wasm_scan_field`).
- [x] E5 `wasm_cg_line`: the seven instructions, as D2 and D3.
- [x] E6 `README_WASM.md`: memory model.

**Order.** A1-A14, B, C can land first with the drop instructions switched off (a lowerer
flag): the checker then only reports errors, and both back ends keep working. D and E turn
the flag on per back end. `crates/tigr_cli/src/ir_bridge.rs` does not know the new
instructions (it records unknown ones without a stack effect): keep the flag off on that
path.

## 8. Tests

`tests/check_ownership.ps1` (prints `SUMMARY cases=N pass=N fail=N`):

1. `tests/own_driver.tg` concatenates the front end (frozen `aa6d0f6` by default, or
   `-FrontEnd <file>`), `ownership.tg` and `tests/own_runner.tg` into one program and runs it
   under `tigr run`. No edit of the compatibility shim is involved.
2. The program checks every `tests/own_test_*.tg` against its header: `# expect: accept` or
   `# expect: reject <code@line>...`, and for accepted cases `# drops:` (every drop point,
   in order, as `function:kind@line:variable`) and `# temps:` (number of temporaries).
3. Cross-check with the Rust-hosted checker: `tigr check` on the same file must give the
   same verdict and the same `code@line` set; `tigr dev hir` must contain the same multiset
   of drops per function. A documented difference is a `# rust:` line with a `# why:`.

Step 3 compares only functions the program reaches (the Rust-hosted compiler lowers no others)
and treats temporaries and dropped expression values by kind, not by name.

The cases are ports of the reference's sema tests (`crates/tigr_sema/tests/ownership.rs`)
into the self-hosted subset - lists and class instances instead of `tracked(...)` - plus
probes of each rule above: 130 files, 70 accepted and 60 rejected (expected diagnostics by
code: E0400 20, E0405 13, E0406 12, E0403 9, E0390 8, E0407 4, E0650 2, E0402 1).

ONO-0432 changed 14 headers to the reference's new verdicts (each has a `# ONO-0432: was ...`
line) and added 33 `own_test_brw_*.tg` cases modelled on the reference's ONO-0411 tests
(`crates/tigr_sema/tests/borrows.rs`, `ownership.rs`): 163 files, 98 accepted and 65
rejected (E0400 22, E0403 18, E0406 11, E0405 7, E0402 5, E0390 5, E0650 3, E0407 3).
`own_runner.tg` knows the `DK_ELSE` shape.

Measured on 2026-12-02 with the Rust-hosted `tigr.exe` of `.scratch\bin-sh2` (reference at
ONO-0411/0412): `RUST agree=159 documented=4 undocumented=0`, `DROPS same=94 different=0`,
`SUMMARY cases=163 pass=163 fail=0`; with `-SelfCheck`: `RUST agree=161 documented=4
undocumented=0`, `DROPS same=96 different=0`, `SUMMARY cases=165 pass=165 fail=0`. The older
`.scratch\bin-own` (reference at `b84c50f`) on the 130 earlier cases gives `pass=116 fail=14`:
exactly the 14 re-headed cases, each a ported relaxation. The measurements below are the
ONO-0415 ones.

Measured on 2026-12-02 (front end `aa6d0f6`, Rust-hosted `tigr.exe` of `.scratch\bin-own`):
`RUST agree=126 documented=4 undocumented=0`, `DROPS same=66 different=0`,
`SUMMARY cases=130 pass=130 fail=0`. The same 130 pass with the working-tree front end
(`-FrontEnd pipeline\pipeline.tg -NoRust`).

**Self-application** (`-SelfCheck`, minutes under the interpreter). The compiler's own
sources are two more cases: the front end at `aa6d0f6` (3,079 lines), and the front end
with `ownership.tg` appended. Measured on that date: `RUST agree=128 documented=4
undocumented=0`, `DROPS same=68 different=0`, `SUMMARY cases=132 pass=132 fail=0` (528 s for
the interpreter run). Both are accepted by both checkers with the same drops; for the front
end alone that is 43 drops and 13 temporaries, and a run by hand with `tests/own_runner.tg`
appended as well gave 139 drops in reachable functions, the same multiset. So the front end
and the checker pass the ownership check they implement.

Documented differences (4), none of them an ownership rule:

- `own_test_none_obj.tg`: the Rust-hosted type checker rejects `p: P = None` (E0308); the
  self-hosted language has `None` for class types.
- `own_test_ctor_if_body.tg`, `own_test_ctor_append_body.tg`, `own_test_ctor_local_body.tg`:
  the Rust-hosted compiler inlines `__init__` into the constructor expression and allows
  only field stores in it (E0390); in the self-hosted compiler `__init__` is a function.

## 9. Rules ported and deferred

Ported (emitted by `ownership.tg`):

| Code | Rule |
|---|---|
| E0400 | use of a variable after its value was moved (or while it is `CONFLICT`) |
| E0402 | the list a `for` iterates is modified in the body, or the body's effects may cut the path to it; a callee may cut an element or field passed to it in place; a borrow binding read in the statement that cuts it |
| E0403 | moving a borrowed parameter; moving a module-level value from inside a function; moving a module-level list that a function reads; moving, appending or returning a borrow binding; reading a borrow binding after it ended |
| E0405 | a value owned on some paths only reaches a drop point: overwrite, scope exit, end of iteration, program exit |
| E0406 | an owned value is an unbound temporary (every shape of section 3 that is not hoisted; an owned constructor argument no field uses; `append` of an owned value outside a statement) |
| E0407 | moving an owned field out of its object; re-assigning a field (or its object) while a `for` iterates it |
| E0650 | moving an owned element out by index, or an owned dict value out by key |
| E0390 | "not supported yet" shapes: an in-place borrow followed by an operand whose effects may cut it (or that is not on a stable path); an owned dict value passed on; a module-level `for` over a list of owned values; a module-level list of values with destructors |

Deferred (not in the self-hosted subset today, or a decision is open):

| Reference rule | Why deferred |
|---|---|
| E0404 (captured variable assigned while its closure is alive), E0390 owned capture | no closures / nested functions in the subset |
| unwinding drops, `try` / `raise` with owned values live | no exceptions in the subset |
| tuples and value aggregates, `set`, `tracked(...)`, `copy.copy` | not in the subset |
| `dict[str, any]` cannot own a value (E0390) | the self-hosted type checker has no `any` |
| recursive class types: drop glue restrictions (E0390) | section 10, question 4 |
| E0401 (aliasing a mutable owned value) | the reference does not emit it either |
| rules about `__del__` itself | the checker knows `__del__` only for the module-level list rule (4.7); what a destructor body may do was not ported and not compared with the reference |

## 10. Open questions and risks

1. SPEC-QUESTION(ONO-0415): a class variable assigned `None`. The checker treats `None` as a
   fresh value whose drop does nothing, so `p = None` after `p = P(1)` drops the instance.
   The reference has no such value.
2. SPEC-QUESTION(ONO-0415): `x += f(make())` hoists only when `x` is a local name (the
   reference also binds the old value of a global, field or element target). Stricter, never
   unsound.
3. SPEC-QUESTION(ONO-0415): strings and dicts. As in the reference they have no owner, so
   the self-hosted back ends will keep leaking them (and whatever a dict owns) after
   integration. Freeing them needs a decision (reference counts, or ownership with implicit
   copies); string constants are static data in the image, so `free_str` must tell them
   apart. Until then the checker removes list and object leaks only.
4. SPEC-QUESTION(ONO-0415): `xs[a:b]` of a list whose elements are owned is accepted (as in
   the reference), but `list_slice` copies the slots: two lists would own the same
   elements. Until a copying slice exists, A7's lowerer should refuse such a slice.
   ONO-0442: the port now rejects it (E0390, section 11.3); the reference still accepts it.
   Confirmed unsound in the reference (ONO-0432): `bin-own` and `bin-sh2` both accept
   `xs: list[Item] = [Item(1), Item(2)]; ys: list[Item] = xs[0:1]; ys[0].v = 9` with an `Item`
   that has a `__del__`; under `tigr run` the write is visible through `xs[0]` and the second
   drop fails with "internal evaluator error: drop of an invalid record handle". This port
   accepts it too (it follows the reference); the fix belongs in the reference first. The same
   holds for a recursive class (`next: Node`): the glue of section 5.2 handles it by
   recursion, with stack depth proportional to the chain.
5. The loop rule. The task description expected "moved in a loop is an error unless it is
   re-assigned before the next iteration"; at `b84c50f` the reference rejects that shape
   too (`tests/own_test_loop_move_reassign.tg`: E0400 and two E0405), and this port follows
   the reference. ONO-0411 (ported by ONO-0432) relaxed the loop-head rule only for slots
   the body re-binds and never moves (loop-stable, 4.4, conditional re-binding included); a
   move followed by a re-binding is still rejected by both checkers.
   Also still stricter than it could be: a borrow binding re-bound on only some paths inside
   a loop (`own_test_brw_loop_rebind.tg`, E0403) - the loop head changes its generation.
6. Not run end to end. The drop points are checked against the reference's drops per
   function (as multisets) and for shape, but no MIR with drops has been produced or
   executed: the lowerer and both back ends are outside this task.
7. Self-application covers the front end at `aa6d0f6` and `ownership.tg` (section 8). The
   back ends (`native/*.tg`, `wasm/*.tg`, `tigrc.tg`) and the working-tree front end have
   not been run through this checker; they pass the Rust-hosted one (they run under
   `tigr run`), so a rejection there would be a bug of this port.
8. Speed under the interpreter: about 3 minutes for the 3,079-line front end on a loaded
   machine, dominated by the lexer (string indexing is linear). The checker itself adds one
   pass per function; compiled natively it is not expected to matter.
9. Error positions are lines (`file:line`), as everywhere in the self-hosted front end; the
   line of an expression is that of its first token (`first_line`), which is what the
   reference reports in every ported test.

## 11. Integration, modes, the merged front end and the drop dump (ONO-0442)

### 11.1 Wiring

`pipeline.tg` keeps `compile_program(path, paths)` (used by the other callers) but splits
it into `compile_front` (module loader, parser, type checker; the `Compilation` keeps `root`,
`loader`, `checker`) and `compile_lower` (MIR lowering, unreachable-code pruning).
`ownership.tg` exports `own_compile`, `own_build_drops` and `own_build_counts`.
Callers import `OwnOptions` from `ownership_model` and `OwnershipChecker` from
`ownership_checker`. The compile stage runs `compile_front`, passes the loader's
source map to the checker, and runs `compile_lower` when the build can lower and
`opts.lower` is set. `opts.strict` makes ownership findings build errors.
`tigrc.tg` builds through `own_compile`; the errors are printed like type errors
(`file:line: E04xx: message`, then `tigrc: N error(s), nothing written`, exit 1). The codes are
those of the reference (E0390, E0400, E0402, E0403, E0405, E0406, E0407, E0650, ...).

### 11.2 Modes (ADR-0021; changed by ONO-0457 / ADR-0023)

| command | ownership |
|---|---|
| `tigrc <file> -o <exe>`, `--emit-mir`, `--emit-drops`, `--explain-shared` | analysed; a finding makes values shared and stops nothing (section 12) |
| `tigrc <file> --strict ...` | strict: every finding is an error and stops the build (before ONO-0457 this was the default) |
| `tigrc run [--native] <file>` | not analysed (nothing is freed yet, so the classes are not needed) |
| `tigrc run --strict [--native] <file>` | checked first (type and ownership, no lowering); errors: `tigrc: N error(s), not run`, exit 1 |
| `tigrc run --explain-shared [--strict] ...` | the shared values are listed first (12.5), then the program runs |

`--own-notes` prints the "not checked" notes (11.5) of a build; `--emit-drops <file>` writes
the dump (11.6, 12.4). Neither changes the generated code (the drops are not lowered yet).

ONO-0457 removed the per-file marker `# tigr: ownership=unchecked` (it kept a file's findings as
notes; 26 `win_test_*.tg` carried it). Under ADR-0023 a finding is a reason to share, in every
file.

### 11.3 The merged front end: what is analysed

| construct | treatment |
|---|---|
| `try` / `except` / `else` / `finally` | the body is checked from the entry state; the state before and after each body statement (and at each `raise`) is joined into the handlers' entry; each handler and the normal path (body, then `else`) are arms joined as an `if`; `finally` is checked from the join. Use in a handler of a value the body moved: E0400 |
| unwinding | as the reference's `rewrite_block` wrap: in a function that uses `raise` / `try`, every statement but `break` / `continue` gets DK_UNWIND rows for the values born in its block that are owned when it starts. E0390 for a function whose owned value is re-bound, bound in a loop, deleted or bound in a `try` with handlers and `finally`, and for any module-level owned value in a module body with `raise` / `try` (the reference's `reject_exceptions_with_owned_values`) |
| `raise v` | `v` is moved (a class name `raise KeyError` constructs; nothing moved) |
| `except E as e` | the name is not tracked (the reference binds the message, a `str`) |
| `assert c, m` | both read in place |
| `del x` / `del xs[i]` / `del d[k]` / `del o.f` | `x` owned: dropped (DK_DEL), then empty (a later use: E0400; the reference says E0201); `x` a borrowed parameter: only unbound; a container target is borrowed in place |
| `match` / `case` | the subject is read in place; pattern names bind borrows (a note) dropped at the end of the case; guards are read; the path with no matching case is an arm unless a case is a capture-all name |
| loop `else` | two arms: the `else` after a normal end, and the `break` paths (DK_ELSE at the loop) |
| comprehensions | only as the right-hand side of an assignment (elsewhere E0390, as the reference); the source is read in place; moving the comprehension's own owned target out: E0403; a moved outer variable: E0400; dict comprehensions are rejected by the type checker of the reference (E0290) |
| tuples | copied values; a tuple with an owned component (a list or class instance): E0390, as the reference |
| closures (`lambda`, nested `def`) | a capture of an owned variable: E0390 at the use; a lambda body is checked as an expression |
| built-in calls (`sorted`, `s.split()`, `list(...)`, `d.keys()`, ...) | a fresh owned value: unbound in a borrowing position E0406 (as the reference), except `sorted(xs)` / `reversed(xs)` as a call argument or `len` operand, which are bound to a temporary (the reference leaks them there); a container of owned values passed to a built-in that returns one: a note |
| `list(d.keys())` / `list(d.values())` | In a moving position, the built-in `list` forwards the fresh dictionary projection directly to its owner. The receiver is still checked. This rule excludes projections of move-only elements and leaves an unbound outer list subject to E0406. |
| `for x in <built-in>` | `range` / `enumerate` / `zip` / `reversed` / `d.keys()` / `d.values()` / `d.items()` are read lazily; another owned built-in result: E0406 |
| list slices | of a list whose elements are owned: **E0390** (the reference accepts it and frees the elements twice: 10.4) |
| fixed-width integers, `float`, `bytes` literals | copy values, never tracked |
| class fields (nullable, self-referential) | as section 4.5: a field is a place; `None` is a fresh value with an empty drop |
| chained assignment `a = b = v` | the first target owns, the others are borrows (a note) |
| `with` | not analysed: a note (the type checker of both compilers rejects it) |
| run-time support modules (`compiler/runtime/*.tg`) | analysed like user code since ONO-0468 (section 13); four functions carry a manual contract. Until then: not analysed, one note per function |

### 11.4 Not checked

Every construct the checker skips gives a located note, never an error and never a silent
pass: `file:line: note: ownership not checked: <what>: <detail>`, counted per `<what>`.
`tigrc --own-notes` prints them; the dump lists them and the counts. Over the 836 corpus
programs `tigrc` accepts: 7,796 notes for run-time support functions (169 programs) and one
for a jump out of `try` / `finally`; nothing else. The compiler's own sources (compiling
`tigrc.tg`): 0 errors, 40 notes (all `runtime/str.tg` functions), 726 drop points, 290
temporaries.

### 11.5 Drop kinds added

DK_RAISE (7) is reserved and not emitted (a `raise` drops nothing itself; the unwinding rows
of the statements that enclose it do). DK_DEL (8) is anchored at a `del x`. DK_UNWIND (9) is
anchored (a) at any statement of a function that uses `raise` / `try`: the listed values are
dropped when an exception leaves that statement, before it propagates, or (b) outside a
function only, at an `except` (or a handler-less `try`) for a value bound in the `try` body.
DK_END may now be anchored at an `except`, an `else` of a `try` or loop, a `try` (the end of
its body when it has no `else`) or a `case`; DK_ELSE at a loop (the `break` paths) or a `match`
(the no-case path). `tests/own_runner.tg` checks these shapes.

### 11.6 The drop dump (`tigrc <file> --emit-drops <out>`)

Text, one record per line, in table order:

    # tigr drop points v1 (ONO-0442): drop / temp / note lines
    drop <file>:<line> fn=<function> kind=<old|ret|end|jump|value|else|raise|del|unwind> anchor=<node>:<NodeKind> var=<name|-> type=<type>
    temp __own_t<n> fn=<function> node=<node> type=<type>
    note <the note line of 11.4>
    notes <what> <count>

`<node>` is the arena index of the anchor; `var=-` is a dropped expression value (DK_VALUE).
The dump is written only when the build has no error; it does not change the executable.
ONO-0457 made this format v2 (section 12.4); a finding is no longer an error unless `--strict`.

### 11.7 Cost

`tests/record_cost.ps1 -NoAppend`, compiling `tigrc.tg` (median of 5): the same compiler built
with `strict = False` 3.84 s, peak 564 MB; with the check 4.59 s (+0.75 s, +19 %), peak 607 MB
(+7.6 %). Measured on a busy machine; not a speed claim (ADR-0003).

### 11.8 Tests

`tests/check_ownership.ps1` now builds with the working-tree front end (`-FrontEnd frozen`
for the old copy) and runs the cases through `compile_front`; 189 cases (163 + 26
`own_test_x442_*`). A documented difference of drops is a `# rust-drops:` header with
`# why:` (one case: `sorted(xs)` as a call argument). The build path is also covered by every
`win_test_*.tg` (all compile) and by the corpus (`tests/check_corpus.ps1`).

## 12. The classifier (ONO-0457, ADR-0023)

### 12.1 What is classified

ADR-0023 makes `tigr run` and `tigr build` accept the same programs: the analysis of sections 1-11
stops being a gate. Every value of a list or class type is classified:

| class | meaning for the task that lowers drops |
|---|---|
| `CL_UNIQUE` (0) | one owner at a time: the static drops of sections 4-5, no count |
| `CL_SHARED` (1) | reference counted: a finding concerns it, or its type |
| `CL_UNCHECKED` (2) | in a function the analysis skips (none since ONO-0468; it was the run-time support, `rt/*.tg`) |
| `CL_PLAIN` (3) | not a list or class value (`int`, `str`, `dict`, `set`, tuple, function, ...): not tracked |

What carries a class: every *binding* (a slot of section 2: a variable or parameter of a function,
or a hoisted temporary `__own_tN`) of an owned type, in every analysed function; every *unbound
temporary* (an expression node) that an E0406 names; every *type* (a list type, a class) whose
values are shared wherever they are held. The class of a binding holds for the whole function
(it does not depend on the program point): the answer to "unique or shared at this point" is the
binding's class, or the class of the temporary's node, or of the value's type.

### 12.2 The rule

A finding is every error of section 9 (reported as an error only with `--strict`) and every
"not checked" note (11.4), in a run-time support function too since ONO-0468. Each finding belongs to
the statement being checked when it is found (none for a finding at a scope exit or a closure).

1. **Named slots.** The owned slots the finding's statement names (in its own expressions, not in
   nested blocks), its hoisted temporaries, the variable of a `for`, and the slot the finding is
   about (the moved, conflicting or borrowed variable) are shared, with the finding as reason.
   A finding with no statement and no slot (none occurs today) shares every owned slot of its
   function ("when in doubt, shared").
2. **Aliases.** Inside the function the shared slots are closed over alias edges: `b = a` (one
   value, two names), a borrow binding and the names its value is read from, a `for` variable and
   the names of the iterated expression, the names of a chained assignment. So after `b = a` and a
   use of `a` (E0400), `a` and `b` are both shared, whichever name is used later.
3. **Places.** A shared slot whose value was ever moved into a place - an element (`append`,
   display item, element store), a dict value, a field, a constructor that stores it, a returned
   value - makes its *type* shared: the place may be anywhere in the program.
4. **Findings about places.** E0402, E0403, E0407, E0650, E0390 and the notes concern a value held
   in a place, owned by a caller, or copied where the analysis cannot follow (a closure, a tuple,
   a slice, a built-in result, an unwinding path): every owned type of the statement (of every
   owned expression in it, and of every named slot) is shared. E0400 and E0405 concern one binding
   only (rules 1-3 suffice); so do the E0390s about unwinding drops and the module-level list with
   a destructor (only where a binding is dropped is in question).
5. **E0406** (an owned temporary nobody binds: `for k in [1, 2, 3]`, `print(list(d.keys()))`):
   the temporaries of the statement are shared (node level); the named slots by rule 1.
6. **Closure over types.** A shared type makes every type reachable from it shared: list
   elements, fields, dict values, tuple components; a shared class shares its whole inheritance
   family (a value of one class may be held as another). Built-in list concatenation and
   repetition share the element type. Both the operand and the resulting list can hold the
   same element, so the result retains each copied reference before releasing a temporary operand.
7. A binding is shared when rules 1-3 made it so or when its type is shared; a temporary when
   rule 5 made it so or its type is shared. Everything else is unique.

Shared is always safe; unique is a promise. The promise rests on one assumption: every way the
analysis lets a value get a second owner, or be read after its owner gave it up, is covered by
these rules. Findings include the "not checked" notes in sections 4 and 9. Then a unique binding
holds the only reference to its value at every point where the analysis says it owns it, and a
value reachable from it is unique unless its type is shared.

### 12.3 Limits

- **Conservative by construction.** Per binding and per function, not per program point; one
  finding about a field, an element or a parameter makes every value of that type in the program
  shared, with everything reachable from it. On the 30 test programs that have findings, 716
  values are shared and 700 unique (12.7). Precision is a later concern (`--explain-shared` says
  why, so a program can be changed).
- **The drop points of a shared binding are not frees.** After a finding the move states of the
  slots it concerns are wrong (a moved name is still in use), so their drop rows (section 5) are
  incomplete. The task that lowers drops must give a shared binding its own protocol: one count
  per binding, taken when it is bound and given back when it is re-bound or its scope ends (a
  borrow binding of a shared value counts too), whatever the move states say.
- **Parameters** never drop (section 4.6); their class follows their type and the findings of
  their own function. A value a caller passes stays the caller's.
- **Not classified:** `str`, `dict`, `set`, tuples and function values (`CL_PLAIN`; a dict
  handle is copied freely, as in the reference, and these values are never freed today).
- **Run-time support** (superseded by section 13, ONO-0468: the five functions below were made
  strict-clean and `rt/*.tg` is analysed). `rt/*.tg` stayed skipped (one note per function). Measured once with the
  skip disabled (over the 202 `win_test_*.tg` and the compiler's own build): 5 rt functions have
  findings - `rt_coll_list_iadd`, `rt_coll_list_imul` (E0403: they return their parameter),
  `rt_coll_set_op` (E0403, E0407), `rt_coll_pyrepr`, `rt_coll_set_eq` (E0406) - and through rule 6
  they would make `list[int]` and `RtCollDict` shared program-wide: 105 rt functions would hold
  shared values, and the compiler's own build would have 708 shared values in 380 functions. They
  must be made strict-clean before the run-time library is analysed (ADR-0023 decision 8).
- **Threads** (ADR-0023 decision 4): not checked here.

### 12.4 The drop dump, format v2

`tigrc <file> --emit-drops <out>` (11.6) now writes, after the v1 lines:

    # tigr drop points v2 (ONO-0457): drop / temp / note / bind / shared-temp / shared-type / classes lines
    drop ... type=<type> class=<unique|shared|unchecked|plain>     the class of the dropped value
    temp __own_t<n> ... type=<type> class=<unique|shared>
    note ... / notes ...                                           as in v1
    bind fn=<function> slot=<k> var=<name> type=<type> class=<unique|shared> [why=<code>]
    shared-temp <file>:<line> fn=<function> node=<node> type=<type> why=<code>
    shared-type <file>:<line> type=<type> why=<code>
    classes shared=<bindings and temporaries> unique=<bindings> functions=<m> types=<t>

One `bind` line per owned binding of every analysed function; `slot` is the numbering of
`drop_slot` (variables, parameters first, then temporaries). `why` is the E code of the reason
(`note` for a construct not analysed, `type` when only the type is shared). Without `--strict` the
dump is written whatever the findings are.

### 12.5 `--explain-shared`

One line per shared value on stdout, sorted by file, then line, then text, then a summary:

    <file>:<line>: shared: <name> (<type>) in <function>: <reason>
    <file>:<line>: shared: temporary <NodeKind> (<type>) in <function>: <reason>
    <file>:<line>: shared: values of type '<type>': <reason>
    shared: <n> value(s) in <m> function(s); unique: <k>

The reason is the finding (`E0400: use of 'a' after ...`, `not checked: ...`), `shares its value
with 'a': <finding>` (rule 2), `its type '<T>' is shared` (rule 7), `'x' was moved into a list, a
dict, a field or a returned value while shared: <finding>` (rule 3) or `reachable from a value of
type '<T>': <finding>` (rule 6). The line is the finding's line, or for a binding shared through
its type the line of its first binding. `n` counts the lines (bindings, temporaries and types),
`m` the functions they belong to, `k` the unique bindings. Names go through `mod_display`.

### 12.6 Queries (for the lowering of drops and counts)

`OwnershipChecker` after `check`: `binding_class(info, fi, slot)`, `temp_class(info, node)`,
`type_class(info, t)`, `drop_class(info, i)` (the value of drop row `i`), and the rows
`bind_first[fi]` + slot -> `bind_name`, `bind_type`, `bind_reason`, `tmp_row[N]` for `__own_tN`.

### 12.7 Tests and measurements (2026-12-03)

`tests/check_ownership.ps1 -Compiler <tigrc.exe>` (gate L4 passes L0's compiler), step 4:

- **strict**: each `own_test_*.tg` with `tigrc --strict` gives exactly its `# expect:` line (189/189);
- **classes**: each builds without `--strict`, and `--explain-shared` lists exactly the values of
  its trailing `# shared:` line (`<line>/<subject>/<code>`; none = nothing shared): 189/189, 80 of
  them with shared values (287 shared, 278 unique);
- **programs**: each `win_test_*.tg` gives exactly `win_shared_<name>.txt`, or nothing shared:
  202/202; 30 programs have shared values (the 26 that carried the marker and the 4
  `win_test_shared_*`), 716 shared and 700 unique values in total;
- **self**: `tigrc.tg --strict` has no error; 0 shared, 3,095 unique bindings.

`-UpdateShared` rewrites the `# shared:` lines and the `win_shared_*.txt` files from the compiler.

## 13. The run-time support functions (ONO-0468, memory design step M4)

### 13.1 Analysed like user code

`rt/*.tg` is no longer skipped: every function the program loads from it is checked by sections
4-12 (`check` runs `run_fn` for every function), and `--strict` applies to it. A strict-clean rt
function has the implicit summary of every function: its parameters are borrowed, an owned result
is fresh (E0403, E0407 and E0650 would fire otherwise). The five functions of 12.3 were changed,
not excused:

| function | finding | change |
|---|---|---|
| `rt_coll_list_iadd`, `rt_coll_list_imul` | E0403: returned their parameter | return `None`; `xs += ys` / `xs *= n` are calls whose result is dropped (`pop`) |
| `rt_coll_set_op` (codes 4..7) | E0403, E0407: returned `a`, moved the columns of a local set into `a` | new `rt_coll_set_iop(a, b, code, str_keys) -> None` changes `a` in place; `rt_coll_set_op` keeps codes 0..3 |
| `rt_coll_set_eq` | E0406: views bound to owning locals | passes `__rt_as_hd(a)` / `__rt_as_hd(b)` to the borrowing `rt_coll_set_same` |
| `rt_coll_pyrepr` | E0406: same | passes the view to `rt_coll_pyrepr_list` / `rt_coll_pyrepr_hd` |

The lowerer (`pipeline.tg`, `lower_stmt` N_AUGASSIGN, marked ONO-0468) no longer stores the
result of an in-place list or set operator back into its target; it does so only where the store
runs user code (a property setter, `__setitem__`), with the target's own value. Over the 237
`win_test_*.tg` and the compiler's own build no other rt function has a finding.

### 13.2 Manual contracts

Some routines cannot be written so that the analysis sees what they do to ownership: an element
travels as an `int` word (MEMORY.md 5.3), so copying element words looks like copying integers.
Those are *manual*: the analysis replaces what it would derive by a contract it knows by name.

Mechanism: one list in the analysis (`own_manual_names` in `ownership.tg`, with `own_manual_kind`
and `own_manual_from`), one comment line `# manual (ONO-0468): <contract>` right above each `def`,
and the recorded list `tests/rt_manual.txt`. Chosen over a decorator or a pragma because it needs
no new syntax and no front-end change (rt files are parsed strictly, other workers edit them), the
contract sits next to the code, and `check_ownership.ps1` (13.4) fails when the three disagree.

| function | contract | effect on a caller |
|---|---|---|
| `rt_coll_list_extend` (`runtime/collections.tg`) | takes no ownership; returns None; each element of `ys` gets a second owner (`xs`) | with owned elements: a "not checked" note, so the element type is shared (12.2 rule 4) |
| `rt_coll_list_iadd` | as `extend`, for `xs += ys` | the same note |
| `rt_coll_list_imul` | `xs *= n`: each element gets `n - 1` more owners (or loses its owner for `n <= 0`) | the same note |
| `rt_random_choice` (`runtime/random.tg`) | takes no ownership; returns an element word that `xs` still owns (a borrow) | binding it is E0406; used in place (`len(...)`, `for`) it is no hoisted temporary and is never dropped |

The other routines that move element words (`concat`, `repeat`, slices, `sorted`, `pop_at`, the
dict routines) are not manual: their results are fresh lists whose elements follow the
construction rules of section 4 at the call site; their element traffic is for the M8 audit.

### 13.3 Summaries from the rt code

- **Parameter changes** (`rt_mark`, a fixpoint before `fx_compute`): per rt function, a bit per
  parameter whose list is changed (element or slice store, `+=`, `del`, a changing list method, a
  local bound to a field or element of it, or a callee that changes it). A call of a built-in
  module (`EK_HOSTCALL`: `random.shuffle(rows)`) resolves to its rt function (`stdmod_pick`) and
  gets the effect keys of section 4.8 for the changed arguments (`hostcall_fx`), so a borrow of
  an element alive across it is E0403, as for a user function.
- **Results** are fresh unless the contract says otherwise (`fresh_owned`, `temp_producer`).
- **Classes.** A row of a clean rt function (no finding in any rt function of the program) is
  `CL_UNIQUE` (`rt_erased`): an rt type stands for every element type, and a clean function only
  borrows or owns fresh values, so a user type being shared does not reach into rt. The `unique:`
  counts of `--explain-shared` include these rows since ONO-0468 (the `win_shared_*.txt` files
  changed only there).

### 13.4 Gate and report

`tigrc --rt-report` prints `rt: files=K functions=F findings=E manual=N files:<rt files> manual:<names>`
for the rt code the program loads. `check_ownership.ps1` step e runs every `win_test_*.tg` with it
and prints `rt strict: findings=0, manual=4 (recorded 4: tests/rt_manual.txt), files=20/20 (...)`;
it fails on a finding, on a manual set other than the recorded one, on an rt file no program
loads, or on a manual name without its comment line. Tests: `own_test_x468_*` (6),
`win_test_rtown_inplace.tg`.

### 13.5 Examples (`--explain-shared`, before -> after)

    xs: list[list[int]] = [[1], [2]]; ys: list[list[int]] = [[3]]; xs += ys
      before: shared: 0 value(s)                      (the copy of element words was invisible)
      after:  shared: xs, ys, values of type 'list[list[int]]' and 'list[int]': not checked:
              `+=` of a list of owned values: the elements would be owned by both lists

    c: list[int] = random.choice(rows)
      before: shared: 0 value(s)                      (c was a unique owner of rows' element)
      after:  E0406: the element `choice` gives back is still owned by its list (run-time
              contract of rt_random_choice); c, rows and both types shared

    first = rows[0]; random.shuffle(rows); use(first)
      before: unique                                  after: E0403, shared

    print(len(random.choice(rows))); for x in random.choice(rows): ...
      before: two hoisted temporaries `__own_t0/1` (list[int], unique) dropped at the end of
              the function - at M5 they would free elements of `rows`
      after:  no temporary; only `rows` is dropped

### 13.6 For M5 and later

- The lowerer of drops must take `fresh_owned` from the checker: a manual borrowed result
  (`choice`) is never dropped.
- `rt_erased` assumes the whole rt code of the program is clean; a future rt finding makes its rows
  follow 12.2 again (and the gate fails first).
- The in-place operators call routines that return None; the lowerer block is in `pipeline.tg`
  (`lower_aug_inplace`, `aug_store_runs_code`, `set_op_call`).
