# Tigr Classes — G2-02, v0.1 (draft for fold into `specs/`)

Status: **draft, normative target for G2** (task ONO-0063). This document owns the *bodies* of
user-defined classes: fields and layout, construction (`__init__`), instance and class methods,
`self`/`cls` typing, properties, dataclasses / value types, nested classes, method resolution,
single inheritance under static dispatch, and the deterministic-drop interface to ownership
(ONO-0064). It is the companion of `docs/type-system-g2.md`, which owns the class *as a type*
(§3 there): the nominal type `C`, its optional forms, generic class type constructors, and the
one-parent subtype edge. Where the two overlap this document is authoritative for behaviour and
`type-system-g2.md` for the type-level interface; neither re-decides the other.

Companions (unchanged except where a section says "supersedes"): `type-system-g2.md` (G2 types),
`type-system-g1.md` (the G1 base), `name-resolution.md`, `language-semantics.md`,
`adr/0005-python-syntax-subset.md` ("classes with fixed fields and static dispatch"),
`reports/spec-issues/dead-code-and-nested-classes.md` (the nested-class ruling),
`g2-conformance-plan.md` (cases `TY2-*`, `RT2-*`).

Authored in the `tigr-bootstrap` repository (`docs/classes-g2.md`); the lead folds it into the
control repository as part of the next `specs/` revision. Owner: Language R&D.

## 0. Decisions (G2-02 additions to the G2 decision table)

| # | Decision |
|---|---|
| G2-C1 | A class has a **statically fixed set of fields**. The field set is the union of the annotated fields of the class body (dataclass/`@value` form) and the `self.<name> = …` assignments of `__init__`; it is closed after the class is checked. Assigning `self.x` to a name not in that set, or anywhere but `__init__` for a non-declared name, is `E0352`. No field is ever added, removed or retyped at run time. |
| G2-C2 | Each field has **one static type** (G1's one-type-per-variable rule, `type-system-g1.md` §4, lifted to fields): the annotation if written, else the type of the value assigned in `__init__`. A later assignment to the field must match that type (slot conversion as for an annotated local); a mismatch is `E0353`. |
| G2-C3 | **Dispatch is static** (ADR-0005; no vtable, no RTTI, no boxing). Every attribute and method reference resolves at compile time from the **static type** of the receiver. A value stored in a base-class slot therefore uses the base class's members (there is no run-time override lookup). This is the memory-safe-native dispatch model; dynamic dispatch, if ever added, is a separate protocol/`virtual` mechanism (post-G2). |
| G2-C4 | A **method is an ordinary monomorphic function** whose receiver is passed explicitly. An instance method `C.m(self, …)` is lowered to a function `m` taking the instance as its first parameter; `obj.m(args)` is the call `m(obj, args)`. There is no bound-method value and no closure over an instance. `@staticmethod` takes no receiver; `@classmethod` takes the class as a zero-sized `cls` token (G2-C9). |
| G2-C5 | A **plain class is an owned value type** with deterministic drop (the mechanism is ONO-0064). Binding or passing an instance **moves** it unless the class is a **copy value type** (G2-C6). A moved-from binding is dead (ONO-0064 enforces this; until that task merges, the bootstrap lays fields out as owned values and does not yet emit move/drop — see §10). Instances have **no identity** that a program can observe (`is` on two class instances is not part of G2; `==` is value equality, G2-C6). |
| G2-C6 | `@dataclass` and `@value` mark a **copy value type**: binding and passing **copy** the instance field-by-field (every field type must itself be copyable — a `str`, a number, a `bool`, or another copy value type; a field of a move-only class makes the dataclass move-only and is `E0357`). A `@dataclass` gets a generated `__init__` (one parameter per field, in declaration order), and structural `==`/`!=` comparing field-by-field (`type-system-g2.md` §3; `08`/`09` examples). `@value` is the same copy/move rule with a user-written `__init__` and no generated `==` unless `eq=True` is requested (deferred; see §6.3). |
| G2-C7 | A **nested class** `Outer.Inner` is a type **namespaced** under `Outer`, with **no implicit outer-instance capture** (the ruling in `reports/spec-issues/dead-code-and-nested-classes.md`). `Inner` is an independent type whose lifetime is independent of any `Outer` instance; it is written and constructed as `Outer.Inner(…)`. An `Inner` method that references an enclosing `Outer` *instance* implicitly (there is none to capture) is `E0359`. Referencing `Outer`'s class-level members by their qualified name is allowed. |
| G2-C8 | **Generic classes** (`class Box[T]:`) are normative G2 and resolved by monomorphisation (`type-system-g2.md` §5), one layout and one set of methods per distinct type argument tuple. They are **staged**: until the monomorphised-class accept-path lands, a type-parameter list on a `class` is the transitional `E0358` (the same discipline as `E0330` for staged numeric types, `type-system-g2.md` §11). Non-generic classes are the subject of the first accept-path (this task's narrowed scope). |
| G2-C9 | Every rule here is **deterministic and backend-independent** and preserves the soundness invariant of `type-system-g1.md` §8.1: a program is accepted and compiled with these semantics, **or** rejected with a diagnostic — never miscompiled. The native code generator and the reference evaluator (`tigr dev eval`) produce identical observable behaviour for every accepted class program. |

## 1. Scope

G2-02 adds class *bodies* to the nominal class *type* of `type-system-g2.md` §3. In scope for the
spec: non-generic and generic classes; fields and layout; `__init__`; instance methods;
`@staticmethod`/`@classmethod`; properties; dataclasses / `@value` value types; nested classes;
method/attribute resolution; single inheritance under static dispatch. Out of scope (owned
elsewhere, cited where needed): generics *mechanism* (`type-system-g2.md` §5), protocols
(G2-06), exceptions / `raise` / exception base classes (G2-04), `Enum`/`Flag` (G2-03), ownership
move/borrow and `__del__` drop *mechanism* (ONO-0064), the systems layer (`Uninit`, raw memory,
allocator — `specs/systems-layer-g2.md`).

The **first bootstrap accept-path** (ONO-0063 implementation, narrowed wave) targets a sound
subset: a non-generic class with fields, an `__init__` (or a `@dataclass`-generated one), instance
methods with `self`, and nested classes — compiled end to end (HIR → sema → MIR → backend) with
native behaviour equal to `tigr dev eval`. Everything beyond that subset is **rejected cleanly**
with the codes of §9 under the staged-rollout discipline (§10), never miscompiled.

## 2. Class declaration

```python
class C:                       # a nominal type C (type-system-g2 §3)
    """Optional docstring."""
    field: T                   # an annotated field (dataclass / value form)
    def __init__(self, a: A):  # construction
        self.field = a
    def method(self, x: X) -> R:
        return ...
```

- A `class` statement is allowed at **module level** and **nested inside another class** (§7). A
  class defined inside a function body is **not** in G2 (`E0290`, as the resolver reports today for
  nested `def`); classes are module- or class-scoped.
- The class name binds the type `C` in its scope. Redefining a name as a class, or a class name
  that collides with another binding, follows name-resolution §2 (`E0203` redefinition).
- The body contains: a docstring (optional), **annotated field declarations**, **method `def`s**
  (incl. `__init__`, dunder methods), **property `def`s** (`@property` and its setter),
  **nested `class`es**, and `pass`. Any other statement in a class body (a bare expression, a loop,
  an `if`, a module-level-style assignment that is not an annotated field) is `E0357` / `E0351`
  as appropriate — a class body is declarations, not executable statements, in G2.
- **Decorators on the class**: `@dataclass`, `@dataclass(...)` (keyword args: `eq`, `frozen`,
  `order` — see §6), `@value`, `@value(...)`. An unknown or unsupported class decorator is `E0355`.
- **Bases / inheritance**: `class D(C):` — exactly one base class (single inheritance,
  `type-system-g2.md` §3). Two or more bases is multiple inheritance, rejected `E0290` (the
  resolver's existing code). A base that is not a class type is `E0351`. Inheriting from a builtin
  exception type (`class E(ValueError):`) is an **exception class** and belongs to G2-04 (rejected
  `E0390` until that accept-path lands). Inheritance semantics under static dispatch: §8.

## 3. Fields and layout

- The **field set** is fixed (G2-C1): the annotated fields in body order, followed by any
  `self.<name> = …` names first assigned in `__init__` that were not already annotated, in order of
  first assignment. A name assigned to `self` that is not in this closed set — or assigned outside
  `__init__` when it was never declared — is `E0352`.
- Each field has **one static type** (G2-C2): its annotation, else the type of its first `__init__`
  assignment. A reassignment (in any method) uses slot conversion to that type; a value of an
  incompatible type is `E0353`. A field annotated with a type the build cannot construct is the
  transitive `E0330`/`E0390`/`E0358` of that annotation (`type-system-g2.md` §11).
- **Layout** is nominal and deterministic: fields are laid out in the fixed field-set order; a base
  class's fields come **before** the derived class's own fields (§8). Fields hold **owned values**
  (G2-C5). The layout of a generic class is computed once per monomorphisation (`type-system-g2.md`
  §5.2). A field whose type is zero-sized (`None`, a function, a field-less class) occupies no
  storage, exactly as a zero-sized local (`tigr_hir::Type::is_zero_sized`).
- There are **no class variables** (shared mutable class-level state) in G2: a class-body assignment
  `x = <value>` (not an annotated field) is `E0357`. Class-level **constants** are deferred with
  `Enum`/`Flag` (G2-03).

## 4. Construction (`__init__`)

- An instance is produced by **calling the class**: `C(args)` (`type-system-g2.md` §3). The result
  type is `C`. The call binds `args` to the parameters of `__init__` after `self` (G1 argument
  binding, `type-system-g1.md` §5.3 / call rules): arity, keyword and default handling are the
  function rules, applied to `__init__` minus its `self`. A wrong number or type of constructor
  argument is `E0354`.
- `__init__` must assign **every** field of the fixed field set on **every** path before it returns
  (definite assignment of fields, the analogue of `name-resolution.md` definite assignment for
  locals). A field possibly unassigned at the end of `__init__` is `E0352` (reported at the `def
  __init__`); the self-hosted compiler reports it as warning `W0352` and tests each later read of
  the field (diagnostics.md, E0202). `__init__` returns `None` implicitly; an explicit non-`None` `return` is `E0350`-class
  (a constructor returns nothing).
- A `@dataclass` with **no** explicit `__init__` gets a **generated** `__init__` with one parameter
  per annotated field, in declaration order, each parameter typed by the field's annotation, with
  the field's default (if the annotation carried `= default`) as the parameter default (`09`
  example: `Point(x: float, y: float)`). An annotated field **without** a default that follows one
  **with** a default is `E0357` (the dataclass argument-ordering rule).
- Construction of a **nested** class is `Outer.Inner(args)` (§7).

## 5. Methods, `self`, resolution

- An **instance method** is a `def` in the class body whose first parameter is `self`. `self` has
  static type `C` (the enclosing class, or its monomorphisation). A method whose first parameter is
  not named `self` (and that is not a `@staticmethod`/`@classmethod`) is `E0350`.
- A **method call** `obj.m(args)` resolves `m` from the **static type** of `obj` (G2-C3): the method
  of that class, else of its single base, else `E0351` (unknown attribute). The call lowers to the
  monomorphic function for `m` with `obj` as the receiver argument followed by `args` (G2-C4).
- **Attribute read** `obj.f` resolves `f` as a field (then its field type) or a property getter
  (§6) or a method value. A method used as a *value* (not immediately called), e.g. `g = obj.m`,
  is **not** in G2 (no bound-method values, G2-C4): `E0390`. An attribute neither field nor method
  of the static type (nor its base) is `E0351`.
- **Attribute write** `obj.f = v` is allowed only when `obj` is `self` inside the class's own
  methods (field set per §3) or `f` is a settable property (§6); a write to a field of an arbitrary
  instance from outside the class is governed by ownership/visibility (ONO-0064; conservatively
  `E0352` in this build outside `self`).
- Resolution is **unambiguous and static**: a name defined both as a field and a method, or twice,
  is `E0361` (duplicate member) at the second definition. `self` is otherwise an ordinary local of
  the method; it may be read, its fields read/written, and it may be passed where `C` is expected.

## 6. Class methods, static methods, properties

### 6.1 `@staticmethod`
A `def` decorated `@staticmethod` takes **no** receiver (no `self`/`cls`); it is a plain function
namespaced under the class, called `C.f(args)` or `obj.f(args)` (the receiver, if written, is
evaluated and discarded — it is not passed). A `@staticmethod` that declares `self`/`cls`, or is
also `@classmethod`, is `E0355`.

### 6.2 `@classmethod`
A `def` decorated `@classmethod` takes `cls` as its first parameter; `cls` denotes the class as a
**zero-sized token** (no RTTI, G2-C3), whose only operation is construction `cls(args)` (the class's
own `__init__`) and reference to the class's static members. It is called `C.f(args)` or
`obj.f(args)`; `cls` is bound to `C` statically (for a subclass call, to the **static** class, since
dispatch is static — G2-C3). A `@classmethod` whose first parameter is not `cls`, or that is also
`@staticmethod`, is `E0355`. (`smallvec`'s `@classmethod full(cls, …)` is the motivating case.)

### 6.3 Properties
`@property` on `def f(self) -> R` defines a **getter**: reading `obj.f` runs the getter and yields
`R`. An optional `@f.setter` on `def f(self, value: R)` defines the **setter**: `obj.f = v` runs it.
A getter with parameters beyond `self`, a setter without exactly `(self, value)`, or a setter whose
`value` type differs from the getter's `R`, is `E0356`. A property name may not also be a field or a
method (`E0361`). Properties are resolved statically like methods (G2-C3).

A `@dataclass(eq=…, frozen=…, order=…)` / `@value(eq=…)` keyword that this build does not yet honour
is accepted-as-specified here but **deferred** in the bootstrap (`E0357` with a "not yet" note) until
its accept-path lands; the default `@dataclass` (generated `__init__` + structural `==`) is the
first target.

## 7. Nested classes

Per the ruling (`reports/spec-issues/dead-code-and-nested-classes.md`, G2-C7):

- A `class Inner:` in the body of `class Outer:` defines the type **`Outer.Inner`**, namespaced
  under `Outer`. It is written in annotations as `Outer.Inner` and constructed as `Outer.Inner(…)`.
- `Outer.Inner` is **independent** of any `Outer` instance: constructing an `Inner` does **not**
  require or capture an `Outer` instance, and an `Inner`'s lifetime is independent of any `Outer`'s
  (Python-style). There is **no implicit outer-instance capture**: an `Inner` method that uses an
  `Outer` instance it never received is `E0359` (it must take what it needs as an explicit
  parameter).
- `Inner` may be referenced by its qualified name from anywhere `Outer` is visible. Nesting may be
  deeper (`Outer.Mid.Inner`) under the same rule. A nested class is otherwise an ordinary class
  (fields, methods, `__init__`, decorators all apply).

## 8. Single inheritance under static dispatch

- `class D(C):` makes `D` a **subtype** of `C` for assignment to a `C` slot and passing where `C` is
  expected (`type-system-g2.md` §3). `D`'s layout is `C`'s fields followed by `D`'s own (§3).
- Resolution of `d.m()` / `d.f` is static (G2-C3): a member of `D` shadows the same-named member of
  `C`; otherwise `C`'s member is used. Because dispatch is static, a `D` value stored in a `C`-typed
  slot uses **`C`'s** members for subsequent `C`-typed accesses (no run-time override). This is the
  memory-safe-native model of ADR-0005; it differs from CPython's dynamic dispatch and is recorded
  in `specs/python-compatibility.md`.
- **SPEC-QUESTION(ONO-0063):** static dispatch with overriding gives *slicing* semantics that can
  surprise a Python programmer (an overridden method is not called through a base-typed slot). The
  conservative choice until the owner rules is to **defer overriding across an inheritance edge**:
  accept single inheritance that only *adds* members, and reject a `D` member that **re-defines** a
  `C` member (`E0361`) with a note pointing here. This keeps every accepted program's dispatch
  unsurprising and sound; it can be relaxed to full static-override semantics without breaking
  accepted programs. The first accept-path implements **no inheritance** at all (rejected `E0390`),
  so this question does not gate this task.

## 9. Diagnostics (class codes, E035x)

New codes in the unassigned G2 range (`type-system-g2.md` §9 leaves `E0349`–`E0389` open; this
document claims `E0350`–`E0359` and reserves `E0360`–`E0362`). **Status: the non-generic class
accept-path has landed (ONO-0063), so `E0350`–`E0359` are now _emitted_, each with a negative test
(`crates/tigr_sema/tests/classes.rs`).** The `Emitted?` column records this. A construct that this
staged build still does not build — a generic class is `E0358`; inheritance, `@staticmethod` /
`@classmethod`, a property setter, printing an instance, and a class or method value are `E0390` —
is **rejected, never miscompiled** (`type-system-g2.md` §11; `docs/diagnostics.md` R6).

In addition, a class instance is an owned heap record (ADR-0011), so the ownership pass
(`tigr_sema/src/ownership.rs`) enforces the exactly-once record invariant on surface class syntax:
moving an owned value into a field during construction is a move (`E0400` on a later use of the
source), and reading an owned field out is forbidden (`E0407`, never a silent alias); a defence-in-depth
check in `tigr_mir/src/verify.rs` rejects an `Op::FieldGet` of an owned field.

| Code | Section | Meaning; primary span | Emitted? |
|---|---|---|---|
| `E0350` | §4, §5 | a method's receiver is wrong: an instance method's first parameter is not `self`; a constructor returns a non-`None` value; the parameter / `return` | **now** |
| `E0351` | §2, §5 | access to an attribute (field, method or property) the static type does not define; a non-class base class; the attribute / base | **now** |
| `E0352` | §3, §4 | a `self` assignment names a field outside the fixed field set, or a field is possibly unassigned at the end of `__init__`, or a field write from outside the class; the assignment / the `def __init__` | **now** |
| `E0353` | §3 | a field is assigned a value whose type does not match its static type; the assignment | **now** |
| `E0354` | §4 | wrong number or types of arguments to a constructor `C(…)`; the call | **now** |
| `E0355` | §2, §6 | `@staticmethod`/`@classmethod`/class-decorator misuse (unknown class decorator; an unsupported method decorator); the decorator / parameter | **now** |
| `E0356` | §6.3 | a property getter or setter has the wrong signature; the `def` | **now** |
| `E0357` | §2, §3, §4, §6 | `@dataclass`/`@value` misuse: a non-field executable statement or class variable in the body; a non-defaulted field after a defaulted one; a copy value type with a move-only field; the offending item | **now** |
| `E0358` | §2 (G2-C8) | a generic class (type-parameter list on `class`) — normative G2, not yet constructed by this build (transitional, like `E0330`); the type-parameter list | **now** |
| `E0359` | §7 | a nested class implicitly uses an enclosing-class instance (no implicit outer capture); the reference | **now** |
| `E0360`–`E0362` | — | **reserved** (`E0361` emitted for a duplicate/ambiguous member, §5/§8) | — |

The ownership pass additionally emits `E0400` (use of an owned value after it was moved into a
constructor) and `E0407` (reading an owned field out of a record would alias it) for class syntax
(ADR-0011); these belong to the ONO-0064 ownership range, not the class range above.

Multiple inheritance stays `E0290` (resolver, `type-system-g2.md` §3). A class as a *value* used
where the build has no accept-path, and any member value form G2 excludes (bound-method value), stay
`E0390` like any deferred construct.

## 10. Implementation rollout (bootstrap discipline)

As `type-system-g2.md` §11: until a feature's full accept-path (frontend type + HIR representation +
MIR lowering + backend/eval codegen) has landed and is conformance-tested, a program that uses it is
**rejected, never miscompiled**. For classes:

1. **This task (narrowed) — DONE (ONO-0063):** a non-generic class with fields, a user `__init__`
   restricted to straight-line `self.<field> = <parameter-or-literal>` (or a `@dataclass`-generated
   one), instance methods + `self`, property getters, and nested classes — accepted and compiled end
   to end (HIR → sema → MIR → Cranelift and `tigr dev eval`, byte-for-byte identical). A class
   instance is an owned heap record (ADR-0011): move-on-bind, shared-borrow at a method call, and a
   deterministic drop that runs `__del__` first, then the owned-field drops in declaration order,
   then frees exactly once. `print` of an instance is rejected `E0390` (its text form is not ready).
   Generic classes are `E0358`; inheritance, `@staticmethod` / `@classmethod`, a property setter, a
   class or method value, and an `__init__` outside the restricted form are `E0390` — rejected, never
   miscompiled.
2. **Ownership integration (ONO-0064, parallel):** fields are laid out as **owned values** now; the
   move-on-bind / deterministic-drop (`__del__`) mechanism integrates at that merge. Until then the
   bootstrap does not emit moves or drops (a copy value type copies; a plain class is treated
   conservatively — see the task report). This is the "simplest sound thing" placeholder of the
   packet; it never makes an accepted program observably wrong, only more conservative.
   **SPEC-QUESTION(ONO-0064):** the exact move-vs-copy boundary for a *plain* (non-`@value`) class
   and the drop order of fields are owned by ONO-0064; this document fixes only that fields are
   owned and that `@dataclass`/`@value` copy.
3. **Generics (G2-C8):** the monomorphised-class accept-path replaces `E0358` with real layouts and
   methods per type argument, reusing the generics worklist of `type-system-g2.md` §5.

This keeps every intermediate build sound (`type-system-g1.md` §8.1) while the feature is filled in.

## 11. Changelog

**v0.2.1 — 2026-11-28: ONO-0063 review fix round.** Correctness fixes for records made
surface-reachable: module-level record globals get process-exit drops (run `__del__`, drop owned
fields, free — else a leak the native build silently skips); a drop/overwrite of a global lowers with
the global's actual type; ownership scope is decided by an explicit flag, not `locals.is_empty()` (a
no-local function no longer moves a borrowed global out); a `return`/RHS that reads a field of a
soon-dropped owner is evaluated into a temporary before the drop runs, with a MIR-verifier
use-after-drop liveness check as a backstop; a constructor evaluates **every** argument once in source
order (side effects preserved) and initializes fields from the resulting values; method / property
getter / `__del__` bodies participate in the module-level initialization (Needs) check; the evaluator
frees a parent's heap block after its field drops (aligned with the backend); a decorated `__init__`,
a method parameter default, and `@staticmethod`/`@classmethod` misuse are rejected; the move-only
diagnostic for a `@dataclass`/`@value` instance names the staged limitation.

**v0.2 — 2026-11-28: ONO-0063 accept-path landed.** The non-generic class accept-path is
implemented end to end on the ADR-0011 record substrate (declaration, fields laid out as a record,
user/`@dataclass`-generated `__init__` via `Op::New`, instance methods + `self`, property getters,
nested `Outer.Inner`, static dispatch only). Instances are owned heap records with a deterministic
drop (`__del__` first, then owned-field drops, then free). `E0350`–`E0359` are now **emitted** (§9),
each with a negative test; the ownership pass enforces move-into-construction (`E0400`) and
forbid-alias-on-field-read (`E0407`), with a defence-in-depth `Op::FieldGet`-of-owned check in the
MIR verifier. Deferred, cleanly rejected: generic classes (`E0358`), inheritance, `@staticmethod` /
`@classmethod`, property setters, instance `print`, and class/method values (`E0390`).

**v0.1 — 2026-11-28: ONO-0063 (G2-02 class bodies, initial draft).** First normative class-body
document, companion to `type-system-g2.md` §3. Decisions G2-C1…G2-C9 (fixed fields, one field type,
static dispatch, methods as monomorphic functions, owned/copy value semantics, nested-class
namespacing per the ruling, staged generic classes, soundness). New diagnostic codes `E0350`–`E0359`
(catalogue §9; reserved `E0360`–`E0362`), all **deferred** (emitted with their accept-path, §10).
Open questions recorded as `SPEC-QUESTION(ONO-0063)` (static-override slicing — conservatively defer
overriding) and `SPEC-QUESTION(ONO-0064)` (plain-class move-vs-copy boundary and field drop order).
No existing G1 or G2 conformance case changes outcome; new cases join the `TY2-*`/`RT2-*` families.