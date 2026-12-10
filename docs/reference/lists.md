# Tigr `list[T]` — G2-05 slice A (implementation note)

Status: implemented by ONO-0072 on the ADR-0011 aggregate substrate. The normative text is
`specs/collections-g2.md` of the control repository (§2.1 `list[T]`, §3 element ownership, §4.2 `for`,
§8 bounds and failure) as narrowed by `adr/0012-g2-fanout-wave1-scope.md`; this note records what the
bootstrap compiler accepts, how it is represented, and the rules that keep it sound.

## 1. What is accepted

| Form | Meaning |
|---|---|
| `xs: list[T]`, `-> list[T]`, `def f(a: list[T])` | the type; `T` is `int`, `float`, `bool`, `str`, a fixed-width integer, `tracked`, a class, or a `list[...]`. `None`, a function type and an unsupported element type are `E0390`. |
| `[a, b, c]` | a list display; element type unified (`[1, 2.5]` is `list[float]`); `E0652` when the items do not unify |
| `xs: list[T] = []`, `xs = []` after `xs` has a list type, `obj.field = []` for a field declared `list[T]` (in any function, ONO-0393), `return []` with a declared list return | the empty display takes its element type from the variable, the field or the declared return type; otherwise `E0651` |
| `len(xs)` | `int` |
| `xs[i]`, `xs[i] = v` | `i` is `int` (Python negative indexing, `-len <= i < len`) or `usize`; anything else is `E0656`; out of range traps `list index out of range` (status 70) |
| `xs.append(v)`, `xs.pop()` | `v` is moved in; `pop` moves the last element out (empty list traps `pop from empty list`) |
| `for x in xs` | a **named** list of **non-owned** elements; the target is assigned once per iteration; `break`/`continue`; the length is re-read each iteration. A list returned by a host call (`for a in sys.argv`, `for name in fs.list_dir(p)`) is bound to a synthetic variable before the loop (ONO-0393); any other unnamed list is `E0406` |

Everything else about lists is rejected with `E0390` (or the earlier `E0290` for syntax the front end
does not take: slices, comprehensions, augmented subscript assignment): `print(xs)`, `if xs:`, `xs == ys`,
`xs + ys`, `xs * n`, `x in xs`, `xs.extend/insert/remove/clear/index/count/sort/reverse/copy/…`,
`xs.pop(i)`, `list()`, `min(xs, ys)`, an assert message that is a list, a list of `None` or functions.

## 2. Representation (ADR-0011)

* Type: `Type::List(ListId)`, with the element type in `Program::lists` (HIR and MIR), interned so one id
  per distinct element type. `Type::is_owned()` is true.
* Native: a handle is the address of a 24-byte header `{ data: ptr @0, len: u64 @8, cap: u64 @16 }`
  allocated zeroed by `tigr_rt_alloc`; the header never moves, so the handle stays valid across
  appends. The element block (`cap * stride` bytes, `stride` = element size rounded up to its alignment)
  grows geometrically (capacity at least doubles, at least 4) with kernel32 `HeapAlloc`/`HeapReAlloc`
  (`HEAP_ZERO_MEMORY`). Evaluator: a side table of `Vec<Value>`.
* Runtime routines (`tigr_rt::ffi`, the only `unsafe` added; located, so a failure traps with the
  source location): `tigr_rt_list_reserve`, `_push` (grow + count + slot address), `_pop`, `_slot`
  (bounds-checked element address). The arithmetic (`slot_index`, `grow_plan`: checked sizes,
  `capacity overflow` above `isize::MAX` bytes, `out of memory` on allocation failure) is safe code in
  `tigr_rt::list`, unit tested on the host. The image imports `HeapReAlloc` besides the three heap
  routines of ADR-0011: kernel32 only, no compiler-rt libcall (the own PE writer and the no-libcall
  check of the backend are exercised by `tigr_cli/tests/lists_native.rs`).
* MIR operations: `ListNew`, `ListLen`, `ListGet`, `ListReplace` (store, returning the displaced element,
  which the lowering drops afterwards when owned), `ListPush`, `ListPop`; `Op::Drop` of a list drops each
  owned element in index order, then frees the element block and the header, exactly once.
* HIR: `ListNew`, `ListLen`, `ListIndex`, `ListAppend`, `ListPop`; statements `ListStore` (value, list,
  index evaluated in that order) and `ForList`.

## 3. Ownership rules (ADR-0011 binding requirement)

1. A list is an owned, move-only value: `ys = xs` moves; a parameter list is borrowed (returning it or
   appending it elsewhere is `E0403`); an owned value appended, stored or placed in a display is a move
   (`E0400` afterwards). Moves into a list inside a loop are rejected (`E0405`/`E0400`), like any move;
   `return xs` inside a loop is not such a move (it leaves the function, ONO-0393).
2. **No element of an owned type is ever owned twice.** `xs[i]` of an owned element (and `obj.field`
   of an owned field) is a *borrow*: the list still owns the element. Returning, storing or
   appending it is a move out of an index: `E0650`. What a borrow may be used for, and for how long,
   is §3a. The MIR verifier checks again that a borrow is never an owner (`docs/mir.md` §7 check 6).
3. A displaced element is dropped after the store (`xs[i] = v`); a `pop`ped element belongs to the binder
   (an unbound owned pop is `E0406`).
4. A `for` loop borrows its list: appending, popping, storing into or reassigning it in the loop body is
   `E0402`. A change of the elements through a call is accepted and follows Python (length and element
   re-read each iteration, memory safe); a body that may *replace the list itself* — reassign a field
   on the way to it, directly or through a call — is `E0402` when the elements are owned (§3a).
5. Evaluation hazards: a return value or reassignment whose expression reads a list (`len`, index, `pop`,
   `append`) is evaluated into a temporary before the scope-exit / overwrite drops run (ADR-0011 pitfall 1).
6. Module level: a global list is dropped at process exit after every record global (so a `__del__` may
   read it). A global list of values whose drop prints or runs user code (`tracked`, a class with
   `__del__`) is deferred (`E0390`): no destructor may run while the list that holds the value it
   destroys is reachable. A global list that a function reads cannot be moved (`E0403`). A default
   argument cannot build an owned value (`E0406`).
7. A class that owns a list of itself (even through other classes) is `E0390`: its drop glue would
   recurse without end. A class field of list type is stored and dropped with its owner; reading it is
   `E0407` like any owned field.

## 3a. Borrows of fields and elements (ONO-0411)

The ownership pass knows, for every function, which **owner links** it may cut: reassign an owned
field of a class (`Field(C, f)`), remove or replace an element of a list type (`Elems(list[T])`),
overwrite a value of a dict that owns its values. The summary (`tigr_sema::effects`) is by type, not
by object, and is transitive: it includes every function the body can call, the destructors it can
run (a drop of a value of type `T` runs every `__del__` reachable from `T`), `__hash__`, default
arguments, the callbacks an extern call may run and, at a suspension point, every task body. A
borrow is valid as long as no code that may cut one of the links *it was read through* has run.

Accepted, in a function body:

| Form | Example |
| --- | --- |
| a list field as a receiver | `self.raw.resize(n)`, `self.raw.write_u16_le(0, v)`, `self.items.append(x)` |
| a field or element as an argument | `total(self.items)`, `peek(xs[i])`, `mem.address_of(self.raw)`, an `@extern` argument, `print(self.tags)` |
| an element as a receiver | `xs[i].bump(1)`, `xs[i].n = 3`, `xs[i].tags.append(1)` |
| a loop over owned elements | `for it in xs:` / `for it in self.bag.items:` with method calls and field writes on `it` |
| a borrow binding | `cur = xs[i]`, `tags = cur.tags`, `row = rows[1]` |
| a field of a call result | `make().n`, `make().bump(1)` (the result is bound to a hidden local of the function) |
| a call in a later operand | `self.box.add(self.next())` when `next` cannot reassign `self.box` |

Rules:

* **An argument** read in place (`f(a.items)`, `f(xs[i])`) is borrowed by the callee for the whole
  call: the call is `E0402` when the callee may cut a link the argument was read through.
* **A borrow binding** is a local whose *every* binding is a field read, an element read or a loop
  over owned elements (a local that also owns a value at some point is an ordinary owner, and
  `c = xs[0]` into it stays `E0650`). It is never dropped and cannot be moved, returned, stored or
  appended (`E0403`). It dies — a later read is `E0403` — when a statement that may cut one of its
  links has run, when the variable it was read through is reassigned or moved, at the head of a
  loop that binds it, and where it is bound on only some paths. A statement that reads it and may
  itself cut it (`peek2(cur, bag.drop_last())`) is `E0402`. Reading the element again is the fix.
* **A loop over owned elements** binds its variable as a borrow of the element on every iteration,
  re-reading the list. The body may not cut a link on the way to the list (`E0402`, reported on the
  `for`); removing elements through a call only ends the loop variable for the rest of that
  iteration. The variable is dead after the loop.
* **A later operand** that runs a call or changes a list while a field or element is borrowed for
  the same node is evaluated first when its effects cannot touch the borrowed path; otherwise it is
  still `E0390` ("bind the operands first").

Not accepted (yet): borrow bindings and loops over owned elements at module level (the binding stays
`E0650`, the loop is `E0390`: a module variable's borrows would have to be tracked across every
function; `xs[i].method()` works there); `for inner in xs[0]:` (bind
`row = xs[0]` first); `enumerate`/`zip`/`map`/`filter` over owned elements; a call in the index of
an element read (`xs[0][pick()]`). The analysis is by type: `self.left.insert(v)` is rejected when
`insert` may reassign the `left` field of *any* object of that class.

## 4. Diagnostics

Emitted: `E0402`, `E0650`, `E0651`, `E0652`, `E0655`, `E0656` (each with a negative test in
`crates/tigr_sema/tests/lists.rs`), plus the existing `E0290`, `E0331`, `E0390`, `E0400`, `E0403`,
`E0405`, `E0406`. Still deferred: `E0653`, `E0654`, `E0657`–`E0670`.

## 5. Known gaps (slice B and later)

Augmented `xs[i] += v`; negative-step/`range` slices (`Span`); `pop(i)`, `insert`, `extend`, `+`, `*`,
`in`, `==`, `sort`, `copy`; comprehensions; `list()`; printing and truthiness; a `list` argument or constructor argument that is
an empty display (`f([])`, `C([])`); inference of an empty list from a later use; `xs.size()` → `usize`.
