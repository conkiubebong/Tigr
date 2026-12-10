# Tigr Type System — G2, v0.2 (draft for fold into `specs/`)

Status: **draft, normative target for G2** (task ONO-0062). This document extends
`specs/type-system-g1.md` (Revision 3 + Security Revision). It is authored in the `tigr-bootstrap`
repository (`docs/type-system-g2.md`) on branch `feat/ONO-0062-g2-types`; the lead folds it into the
control repository as the next revision of `specs/type-system-g2.md`. Owner: Language R&D.

Companions (G1, unchanged by this document except where a section says "supersedes"):
`type-system-g1.md` (the G1 base), `name-resolution.md`, `language-semantics.md`,
`g2-conformance-plan.md` (successor of `g1-conformance-plan.md`; cases `TY2-*`, `RT2-*`).

**Priority note (ONO-0062 dispatch; `module/ports/G2-REQUIREMENTS.md`).** The single most-requested
feature across the ten real port drafts is the **full fixed-width integer family** with
wrapping/saturating/checked arithmetic, bitwise operations, shifts, truncating casts and the integer
intrinsics. §2 makes it a first-class, normative part of the type system. The default `int` keeps the
G1 numeric and trap rules (`type-system-g1.md` §6, §8) unchanged.

**Relationship to sibling G2 tasks.** This document owns the *type system*: the type grammar, generics
and monomorphisation, inference, aliases, Optional/unions, tuples, fixed arrays, and the fixed-width
numeric types. It does **not** own class *bodies*, inheritance, properties, `@staticmethod` /
`@classmethod`, or `Enum`/`Flag` (ONO-0063 / G2-03); exceptions and `try` (G2-04); protocols as a
structural-typing mechanism (G2-06); generators (G2-05); or ownership / move / `__del__` (ONO-0064).
Where this document needs one of those, it defines the *type-level* interface and cites the owning task.

## 0. Decisions (G2 additions to the G1 decision table)

| # | Decision |
|---|---|
| G2-T1 | The unannotated numeric default stays `int` (64-bit, trapping on overflow, `type-system-g1.md` §6.1). The fixed-width types of §2.2 are opt-in through an annotation or an explicit constructor; a bare integer literal never infers to a fixed-width type. |
| G2-T2 | Fixed-width integer arithmetic with the ordinary operators (`+ - * // % **`, unary `-`) **traps on overflow and on out-of-range results**, exactly like `int`; it never silently wraps. Wrapping, saturating and checked results are reached only through the explicit methods of §2.4. |
| G2-T3 | A fixed-width integer is a distinct type from `int` and from every other width/signedness. There is no implicit widening or narrowing between them, and none between a fixed-width type and `int`/`float`; every conversion is an explicit constructor or cast (§2.5). This supersedes the G1 `int ⇝ float` convertibility only *within* its own operands — `int ⇝ float` is unchanged for the two G1 types. |
| G2-T4 | Generics are resolved **only** by monomorphisation (ADR-0005): one machine function or type layout per distinct tuple of type arguments. There is no run-time type dispatch, no boxing and no type erasure. A generic that is never instantiated is checked exactly as G1 checks an uninstantiated implicit-generic function (`type-system-g1.md` §5.2, ruling T-3). |
| G2-T5 | A type parameter may carry **bounds** written as protocols (`T: Hashable`, `K: Hashable + Eq`). Bounds are checked structurally at each instantiation (G2-06 owns the protocol mechanism); an unsatisfied bound is `E0340` at the instantiating call or constructor. An unbounded type parameter admits only the operations every type supports (binding, passing, returning, `==`/`!=` only when both sides are the same parameter and the parameter is bound by `Eq`). |
| G2-T6 | `Optional[T]` and `T | None` denote the same type: the union of `T` and `None`. A value of an optional type must be *narrowed* (§7.3) before the `T` operations are available. Narrowing is flow-sensitive and is the only flow-sensitive typing in G2. |
| G2-T7 | A tuple type `tuple[T1, …, Tn]` is a fixed-length, fixed-type product; a fixed array type `Array[T, N]` is a homogeneous fixed-length sequence with a compile-time length `N`. Both are plain value types (copied on assignment) in G2; growable sequences are a library type (G2-06+). |
| G2-T8 | A type alias introduces a new *name* for an existing type, never a new type (it is transparent: `Celsius = float` and `float` are the same type and interchangeable). A generic alias `Pair[T] = tuple[T, T]` is transparent after substitution. |
| G2-T9 | Every rule of this document is deterministic and backend-independent, and preserves the G1 obligation that the catalogue of run-time checks is identical in every build profile (`type-system-g1.md` §8.1, Security Revision). Fixed-width overflow traps are checks of that catalogue. |

## 1. Scope — what G2 adds over G1

A G2 program is still one module (the package/import system is G3). G2 adds, at the type-system level:

- the **fixed-width integer family** `i8 i16 i32 i64 u8 u16 u32 u64 isize usize` and the alternate float
  width `f32` (with `f64` as a spelling of the G1 `float`), §2;
- **explicit generics**: type parameters on `def`, `class` and type aliases, with bounds, resolved by
  monomorphisation, §5;
- **type inference** extended to generic argument deduction and to optional narrowing, §6;
- **type aliases**, §4;
- **`Optional[T]` / `T | None`** with flow-sensitive narrowing (general non-`None` unions are deferred to
  G2-06, §7);
- **tuple** and **fixed-array** types, §8;
- **user-defined types** at the type level (the class *as a type*; its body is ONO-0063), §3.

Everything G1 accepts, G2 accepts with the same meaning, except the three narrow supersessions noted in
§0 (G2-T3 scope, G2-T6 narrowing, and the operator-overflow rule for the new numeric types). No existing
G1 conformance case changes its expected outcome.

## 2. Fixed-width integer types (the port priority)

### 2.1 The family

| Type | Width (bits) | Signed | Range |
|---|---|---|---|
| `i8` | 8 | yes | −2⁷ … 2⁷−1 |
| `i16` | 16 | yes | −2¹⁵ … 2¹⁵−1 |
| `i32` | 32 | yes | −2³¹ … 2³¹−1 |
| `i64` | 64 | yes | −2⁶³ … 2⁶³−1 |
| `i128` | 128 | yes | −2¹²⁷ … 2¹²⁷−1 |
| `u8` | 8 | no | 0 … 2⁸−1 |
| `u16` | 16 | no | 0 … 2¹⁶−1 |
| `u32` | 32 | no | 0 … 2³²−1 |
| `u64` | 64 | no | 0 … 2⁶⁴−1 |
| `u128` | 128 | no | 0 … 2¹²⁸−1 |
| `isize` | pointer | yes | target-dependent (64-bit on the windows-x64 bootstrap target) |
| `usize` | pointer | no | target-dependent (64-bit on the windows-x64 bootstrap target) |

- `i64` has the same value range as the G1 `int` but is a **distinct type** (G2-T3): `int` traps on
  overflow and is the inference default; `i64` is reached only through an annotation or constructor and
  participates in the fixed-width operation set (§2.4). The two never mix without an explicit conversion.
- `isize`/`usize` have the width of a pointer; on every current and planned bootstrap target that is 64
  bits, but a program may not assume it (the width is `isize.BITS` / `usize.BITS`, §2.6). They are the
  index and length type of the sequence and container types (§8, G2-06+).
- `i128`/`u128` are **full, first-class members** of the family (128-bit two's-complement). The
  integer-formatting ports `itoa` and `ryu` are built **entirely** on `u128`, and `bytes` and `bitflags`
  also use 128-bit widths, so 128-bit integers are foundational, not deferred. Their arithmetic, methods,
  casts and intrinsics are exactly those of §2.4–§2.6 at width 128; §2.6 additionally specifies
  `widening_mul`, `.BYTES` and `ilog10`, the intrinsics `itoa`/`ryu` depend on. `i128`/`u128` do not fit
  the 64-bit G1 `int`, so `int(w)` on a 128-bit value out of the `i64` range traps (§2.5).
- `isize.BITS` / `usize.BITS` and the per-type `W.BITS` constant (§2.6) are the only way a program reads a
  width; no width is assumed by a literal.
- Displayed type names in diagnostics are the written names (`'u32'`, `'u128'`, `'isize'`).

### 2.2 Writing a fixed-width value

A fixed-width type has no literal syntax of its own (Tigr keeps Python's literal grammar). A value is
produced by:

- an **annotated slot** whose value is an integer literal in range: `k: u8 = 200` stores the `u8` 200;
  a literal out of the type's range at an annotated slot is `E0331` on the literal (not a trap — it is a
  compile-time constant that cannot be represented);
- an **explicit constructor** `u8(x)`, `i32(x)`, …: converts an `int`, `bool` or another fixed-width
  integer. The conversion **traps** (`trap: integer out of range in u8()`, status 70) when the value is
  outside the target range, mirroring the G1 `int(float)` out-of-range trap (`type-system-g1.md` §8.1).
  The truncating / wrapping conversions that never trap are the methods of §2.5;
- a **method result** of §2.4 whose result type is the same fixed-width type.

Convertibility (`⇝`, `type-system-g1.md` §2) is **not** extended to the fixed-width types: there is no
implicit `u8 ⇝ u16`, no `i32 ⇝ int`, no `int ⇝ i32`. Mixing a fixed-width operand with an `int`, a
`float`, a `bool` or a different fixed-width type in an operator is `E0332` (§2.7). This is the rule the
ports asked for: widths are explicit, so a truncation or a sign change is always visible in the source.

One exception (ONO-0412): an `int` **constant** operand (a literal or a constant-folded `int`
expression) beside a fixed-width operand in an arithmetic operator or a comparison takes the
fixed-width type, exactly as `W(c)` would; a constant outside `W`'s range is `E0331`. So `a > 100` and
`a + 1` with `a: u8` are accepted, while `a + n` with `n: int` is still `E0332`.

### 2.3 Default-`int` rules are unchanged

The G1 `int` (and `float`, `bool`) behave exactly as `type-system-g1.md` specifies, including the
overflow trap of §6.1, the division rules of §6.2, the `**` rules of §6.3 and the literal-fits rule of
§3. The fixed-width family is additive.

### 2.4 Arithmetic, bitwise and shift operations

For a fixed-width integer type `W` with both operands of type `W`:

| Form | Result | Semantics |
|---|---|---|
| `a + b`, `a - b`, `a * b`, unary `-a` | `W` | exact; a result outside the range of `W` **traps** (`integer overflow in '+'`, …). `-a` on the most-negative value of a signed `W` traps. Unary `-` on an **unsigned** `W` is **always** the compile error `E0345` (never conditioned on the run-time value of `a`); the message points to `a.wrapping_neg()` / `a.checked_neg()`. |
| `a // b`, `a % b` | `W` | floor division and the matching modulo, as `type-system-g1.md` §6.2 but within `W`; `b == 0` raises `ZeroDivisionError`; signed-`W` most-negative `// -1` traps. |
| `a ** b` | `W` | exact; result outside `W` traps; negative exponent as `type-system-g1.md` §6.3 rule 2 (traps / `ZeroDivisionError`). |
| `a & b`, `a \| b`, `a ^ b`, `~a` | `W` | two's-complement on the width of `W` (`~a` is the width-respecting complement: `~u8(0)` is `255`). |
| `a << n`, `a >> n` | `W` | `n` is an `int` or a `usize` count. `<<` traps when the result does not fit `W`; `>>` is arithmetic for signed `W`, logical for unsigned `W`; `n < 0` raises `ValueError`; `n >= W.BITS` is a trap (`shift amount out of range`), **not** a silent mask (the ports require defined, non-masking shifts, unlike the hardware instruction). |
| `a == b … a >= b` | `bool` | exact comparison within `W`. Comparing `W` with a different numeric type is `E0332`. |

The ordinary operators therefore **trap rather than wrap** (G2-T2). Wrapping / saturating / checked
results are the methods below, named as Rust and the ports expect:

- `a.wrapping_add(b)`, `wrapping_sub`, `wrapping_mul`, `wrapping_neg`, `wrapping_shl(n)`, `wrapping_shr(n)`
  — result type `W`, two's-complement wrap on the width of `W`, never traps;
- `a.saturating_add(b)`, `saturating_sub`, `saturating_mul` — result clamped to the range of `W`;
- `a.checked_add(b)`, `checked_sub`, `checked_mul`, `checked_div(b)`, `checked_rem(b)`, `checked_neg()`,
  `checked_shl(n)`, `checked_shr(n)` — result `Optional[W]` (§7): `None` on overflow or divide-by-zero;
  `a.wrapping_neg()` and `a.saturating_neg()` (signed only) are the never-`None` negation forms;
- `a.overflowing_add(b)`, … — result `tuple[W, bool]` (§8): the wrapped value and whether it overflowed.

A method called on a fixed-width receiver with the wrong argument type, the wrong arity, or a name that
is not one of §2.4–§2.6 is `E0335` (unknown numeric method) at the method name.

### 2.5 Casts and conversions

| Form | Result | Semantics |
|---|---|---|
| `W(x)` | `W` | checked constructor (§2.2): traps if `x` is outside the range of `W`. `x` may be `int`, `bool` or any fixed-width type. |
| `x.wrapping_into(W)` / `W.wrapping_from(x)` | `W` | **truncating / sign-aware** cast — the C/Rust `as` rule. Let the source type of `x` be `S`. **Narrowing** (`W.BITS < S.BITS`): keep the low `W.BITS` bits (two's-complement truncation). **Same width** (`W.BITS == S.BITS`): reinterpret the bits unchanged. **Widening** (`W.BITS > S.BITS`): **sign-extend** when `S` is signed, **zero-extend** when `S` is unsigned, then take the low `W.BITS` bits as the two's-complement of `W`. Never traps. |
| `x.cast_signed()` / `x.cast_unsigned()` | the sibling-signedness type of the same width | reinterprets the bits (same-width case above); never traps. |
| `int(w)` | `int` | the mathematical value of a fixed-width `w` as the G1 64-bit `int`. **Traps** when the value is outside the `i64` range (`type-system-g1.md` §8): `u64` above 2⁶³−1, and any `i128`/`u128` outside −2⁶³ … 2⁶³−1. All other widths are always representable. |
| `float(w)` | `float` | nearest `f64` (round to nearest even). |

No conversion is implicit (G2-T3): writing `a + b` with `a: u8`, `b: u16` is `E0332`; the program must
write `a.wrapping_into(u16) + b` or `u16(a) + b`.

Worked examples of `wrapping_into`, one per source×target signedness (the low bits are shown in hex):

| Expression | Source `S` → target `W` | Result |
|---|---|---|
| `u8(200).wrapping_into(u16)` | unsigned → unsigned, widening | `200` (zero-extend: `0x00C8`) |
| `u16(0x1234).wrapping_into(u8)` | unsigned → unsigned, narrowing | `0x34` = `52` |
| `i8(-1).wrapping_into(i16)` | signed → signed, widening | `-1` (sign-extend: `0xFFFF`) |
| `i8(-1).wrapping_into(u16)` | signed → unsigned, widening | `65535` (sign-extend `0xFFFF`, reinterpret) |
| `u8(255).wrapping_into(i16)` | unsigned → signed, widening | `255` (zero-extend: `0x00FF`) |
| `i8(-1).wrapping_into(u8)` | signed → unsigned, same width | `255` (reinterpret `0xFF`) |

### 2.6 Intrinsics and associated constants

Required by the ports (hashbrown, bytes, smallvec, bitmaps, encoders):

- constants `W.MIN`, `W.MAX`, `W.BITS` (the bit width, an `int`) and `W.BYTES` (the byte width,
  `W.BITS // 8`, an `int`); `W.BYTES` sizes the `to_le_bytes`/`from_le_bytes` arrays below;
- `a.widening_mul(b)` → `tuple[W, W]` (the low and high halves of the full 2·`W.BITS`-bit product; never
  traps) and `a.carrying_mul(b, carry)` → `tuple[W, W]`; `itoa`/`ryu` use `u64.widening_mul` and
  `u128` arithmetic for their fixed-point reciprocal-multiply digit extraction;
- `a.ilog10()` → `u32` (the base-10 logarithm floored; traps for `a == 0`, as Rust), `a.ilog2()`,
  `a.ilog(base)` → `u32`; `itoa`/`ryu` use `ilog10` to size the output buffer;
- `a.count_ones()`, `a.count_zeros()` → `u32` (popcount);
- `a.leading_zeros()`, `a.trailing_zeros()`, `a.leading_ones()`, `a.trailing_ones()` → `u32`;
- `a.rotate_left(n)`, `a.rotate_right(n)` → `W`;
- `a.swap_bytes()`, `a.reverse_bits()` → `W`;
- `a.is_power_of_two()` → `bool` (unsigned only), `a.next_power_of_two()` → `W` (traps on overflow),
  `a.checked_next_power_of_two()` → `Optional[W]`;
- `a.abs()` → `W` (signed; most-negative traps), `a.unsigned_abs()` → the unsigned sibling;
- byte access: `a.to_le_bytes()`, `a.to_be_bytes()`, `a.to_ne_bytes()` → `Array[u8, W.BYTES]`;
  `W.from_le_bytes(arr)`, `from_be_bytes`, `from_ne_bytes` → `W`.

Each intrinsic lowers to the backend's corresponding operation where one exists, and to a defined
scalar/SWAR fallback otherwise (the ports kept scalar fallbacks; SIMD is G9). The result is identical in
every build profile (G2-T9).

### 2.7 NonZero niches

`NonZero[W]` (for each unsigned and signed `W`) is the type of a `W` that is statically known not to be
zero. It is constructed by `NonZero(w)` — traps if `w == 0` — or `NonZero.new(w)` → `Optional[NonZero[W]]`
(the non-trapping form). `.get()` recovers the `W`. The type exists so that `Optional[NonZero[W]]` has
the same size as `W` (the zero bit-pattern is the `None` niche); this is a layout guarantee used by the
container ports and is realised by the monomorphised layout (§5), never observable except through size.

### 2.8 Diagnostics specific to the fixed-width family

| Code | Meaning; primary span |
|---|---|
| `E0330` | a fixed-width or alternate-float type that this bootstrap build does not yet construct; the annotation or the constructor name. **Transitional** (see §11): the type is normative G2, the bootstrap implements it in stages. **Emitted now** for the staged types `i128`/`u128` (→ ONO-0067) and `f32`/`f64`; the ten ≤64-bit integer widths are now constructed (ONO-0066, ADR-0010). |
| `E0331` | an integer literal at a fixed-width annotated slot (or a constant constructor argument) is outside the type's range; the literal. **Emitted now** (ONO-0066). |
| `E0332` | operands of mixed numeric types (a fixed-width type with `int`, `float`, `bool`, or a different fixed-width type); the operation. **Emitted now** (ONO-0066). |
| `E0335` | unknown method or intrinsic on a numeric value, or one called with the wrong arity/argument type; the method name. **Emitted now** (ONO-0066). |
| `E0345` | unary `-` on an unsigned fixed-width type; the operand. Message points to `wrapping_neg`/`checked_neg`. **Emitted now** (ONO-0066). |

## 3. User-defined types (type level)

A `class C:` introduces a **nominal type** `C`. At the type-system level (this document):

- `C` is a distinct type from every other class and from the built-in types; there is no structural
  subtyping between classes (structural typing is the protocol mechanism, G2-06). `C` is written in
  annotations by its name; `C | None` and `Optional[C]` are its optional forms (§7).
- An instance is produced by a call to the class (`C(args)`); the *construction and field rules* are
  ONO-0063. The type checker treats `C(args)` as a call whose result type is `C`.
- A generic class `class Box[T]:` is a type constructor; `Box[int]` is a type (§5). `Box` without
  arguments in a type position is `E0333` (missing type arguments) unless every parameter has a default.
- Single inheritance (`class D(C):`) makes `D` a subtype of `C` for the purposes of *assignment to a `C`
  slot* and *passing where `C` is expected*; the method/field resolution is ONO-0063. The type system
  records the one-parent edge and forbids multiple inheritance (`E0290` in the resolver, as today).

This document specifies only the type-level interface; see ONO-0063 for bodies, fields, methods,
properties, `@staticmethod`/`@classmethod`, `Enum`/`Flag`, and deterministic drop.

## 4. Type aliases

`Name = <type>` at module level, where the right-hand side is a type expression, introduces a
**transparent alias** (G2-T8). PEP 695 `type Name = <type>` is the preferred spelling and is accepted;
the bare-assignment spelling is accepted only when the right-hand side is unambiguously a type
expression (a type name, a subscripted type, a union, `Optional[…]`, `tuple[…]`, `Array[…]`).

- An alias is **not** a new type: `Celsius = float` makes `Celsius` and `float` the same type,
  interchangeable everywhere, with no conversion and no distinct diagnostics.
- A **generic alias** `Pair[T] = tuple[T, T]` is transparent after substitution: `Pair[int]` is
  `tuple[int, int]`.
- A **cyclic** alias (`A = B`, `B = A`, or `L = tuple[int, L]`) is `E0336` at the alias that closes the
  cycle. An alias whose right-hand side does not resolve to a type is `E0300` (as for any annotation).
- Aliases are resolved before type checking and never appear in the typed HIR (they are substituted
  away), so they cost nothing at run time and never change monomorphisation keys.

## 5. Generics and monomorphisation

### 5.1 Type parameters

Type parameters are written with PEP 695 syntax on `def`, `class` and `type`:

```python
def first[T](xs: Array[T, 3]) -> T: ...
class Box[T]: ...
type Pair[T] = tuple[T, T]
def index[K: Hashable, V](m: Map[K, V], k: K) -> Optional[V]: ...
```

A type parameter may carry a **bound** after a colon: a single protocol or an intersection of protocols
joined by `+` (`K: Hashable + Eq`). The bound names must resolve to protocols (G2-06); a non-protocol
bound is `E0341`. An unbounded parameter admits only the type-independent operations (G2-T5).

**Numeric bound-protocol hierarchy.** Generic numeric code bounds its type parameters with the numeric
protocols `Numeric` (⊇ `Integer` ⊇ {`Signed`, `Unsigned`}, and `Float`). Each fixed-width type of §2
satisfies the protocols of its kind, so `def sum[T: Integer](xs: Array[T, 3]) -> T` monomorphises over
any integer width. These protocol **names are reserved here** and are what the ports write; the protocol
*mechanism* and the exact method sets are owned by G2-06, which this document does not duplicate. Until
G2-06 lands, a numeric bound is accepted syntactically and checked structurally against §2's operation
set.

The **implicit** generics of G1 (a `def` with an unannotated parameter, `type-system-g1.md` §5) remain
valid and unchanged; an explicit `[T]` list and implicit genericity may coexist, and an unannotated
parameter of an explicitly generic function is itself an additional implicit parameter.

### 5.1a Value (const) type parameters

A type parameter may be a **value** parameter of a fixed-width or `int` type, written `N: usize` (or
another numeric type) in the parameter list. It is bound to a **compile-time constant** at each
instantiation and monomorphised per distinct value, exactly as a type argument is per distinct type:

```python
class ArrayVec[T, N: usize]:          # N is a compile-time length
    ...
def repeat[T, N: usize](x: T) -> Array[T, N]: ...
```

- the fixed-length array type `Array[T, N]` (§8) is the primary user: its length is a value parameter;
- a value argument that is not a compile-time constant of the declared type (a run-time value, or a
  constant of the wrong type) is `E0347` at the argument; a negative or out-of-range value for a
  `usize`/`uN` parameter is the same `E0347`;
- value parameters never carry protocol bounds (they are values, not types); only their declared numeric
  type constrains them.

The ports need value parameters for inline buffers (`arrayvec`, `smallvec`, `ArrayString`:
`[u8; CAP]`), so they are specified here rather than deferred.

### 5.2 Monomorphisation

Generics are resolved **only** by monomorphisation (G2-T4, ADR-0005), reusing and extending the G1
instantiation worklist (`type-system-g1.md` §5.4):

- the **instantiation key** of a generic function becomes `(function, type-arguments, value-parameter-types)`;
  the type arguments are deduced (§6) or written explicitly (`first[int](xs)`);
- a generic **class** `Box[T]` is monomorphised per distinct `T`: `Box[int]` and `Box[str]` are two
  distinct layouts and two distinct sets of machine methods. The layout of `Box[int]` is computed once;
- the 64-active-key limit (`E0312`) and the per-place "first failing instantiation" reporting of G1
  (`type-system-g1.md` §5.6) apply unchanged, counting monomorphised entities of every kind;
- a bound is checked at each instantiation: the type argument must satisfy every protocol of the bound
  (`E0340` at the instantiating site otherwise), and the body is then checked with the bound's operations
  available on the parameter;
- there is no run-time type information, no v-table for a generic parameter, and no boxing. A value of a
  bounded parameter type uses the monomorphised (statically selected) protocol operations.

### 5.3 Diagnostics specific to generics

| Code | Meaning; primary span |
|---|---|
| `E0333` | wrong number of type arguments to a generic type or missing type arguments where they cannot be deduced; the type application |
| `E0340` | a type argument does not satisfy the parameter's bound; the instantiating call or constructor |
| `E0341` | a type-parameter bound is not a protocol; the bound |
| `E0342` | a type argument cannot be deduced and was not written; the call |
| `E0347` | a value (const) argument is not a compile-time constant of the declared type, or is out of range; the argument |

## 6. Inference

G1 inference (one static type per variable; return-type inference by the bounded fixpoint;
`type-system-g1.md` §4, §5.3, §5.4) is unchanged and is the base. G2 adds:

- **Generic argument deduction.** At a call to a generic function, unwritten type arguments are deduced
  by matching the declared parameter types against the argument types, left to right, most-specific
  first. A parameter `T` bound to two incompatible argument types is `E0342` (ambiguous/conflicting
  deduction), with a note showing the two bindings. Explicit `f[int](…)` disables deduction for the
  written parameters.
- **Optional narrowing** (§7.3) is the only flow-sensitive typing in G2.
- **Fixed-width inference is off by default** (G2-T1): an unannotated local assigned the result of a
  fixed-width expression takes that fixed-width type (`c = a.wrapping_add(b)` with `a,b: u32` makes `c`
  a `u32`); but a bare integer *literal* never infers to a fixed-width type — `n = 1` is always `int`.

## 7. Optional and union types

### 7.1 Spelling — Optional only in G2

`Optional[T]` and `T | None` are the same type (G2-T6): the union of `T` and the singleton `None`.
**These are the only union types G2 accepts.** A general union of two or more non-`None` types
(`A | B`, `int | str`) is **rejected cleanly** with `E0346` ("general unions are a G2-06 feature"); it is
a deferral of a language feature, not a diagnosis of a bug in the program. This keeps G2 narrowing
decidable (§7.3): the only member to narrow against is `None`. A union is normalised before this check,
so `None | T` and `T | None | None` are `Optional[T]` (accepted), while `int | str` and `T | U` with two
non-`None` members are `E0346`.

### 7.2 Values

- `None` is a value of every `Optional[T]`.
- A value of type `T` is a value of `Optional[T]` (widening into the optional is implicit and free;
  narrowing out of it is checked, §7.3).
- The only operations on an un-narrowed `Optional[T]` value are: binding, passing, returning, `== None`
  / `!= None` / `is None` / `is not None`, the truth value when `T` has a truth value, and `print` when
  `T` is printable. Any `T`-specific operation on an un-narrowed value is `E0343` (value must be narrowed
  first), at the operation.

### 7.3 Narrowing

Narrowing is flow-sensitive. After a test that excludes a member on one branch, the value has the
narrowed type on that branch:

```python
def length(name: Optional[str]) -> int:
    if name is None:
        return 0
    return len(name)        # `name` is `str` here
```

- `x is None` / `x == None` narrows `x` to `T` on the false branch and to `None` on the true branch;
  `x is not None` / `x != None` the reverse.
- An `assert x is not None` narrows `x` to `T` for the rest of the block.
- Narrowing is reset by any assignment to `x` and does not cross function boundaries.

Because G2 accepts only `Optional[T]` (§7.1), the only narrowing target is `T`; narrowing a general union
to one of several non-`None` members (by `isinstance` or a protocol predicate) is a G2-06 feature and is
not specified here. There is therefore no undecidable-union case in G2.

### 7.4 Diagnostics specific to Optional

| Code | Meaning; primary span |
|---|---|
| `E0343` | a `T`-specific operation on an un-narrowed `Optional[T]` value; the operation |
| `E0346` | a general (non-`Optional`) union annotation `A \| B`; the annotation. Deferred to G2-06, not a program bug |

## 8. Tuples and fixed arrays

- `tuple[T1, …, Tn]` (n ≥ 1) is a fixed-length, heterogeneous product. `()` (empty tuple) has the type
  `tuple[()]`. Elements are read by a constant index `t[0]` (type `Ti`) and by unpacking
  `a, b = t` (ONO-0063 owns the unpacking *statement*; this document gives the element types). A tuple is
  a plain value type: copied on assignment, compared element-wise by `==` when every element type
  supports `==`.
- `Array[T, N]` is a homogeneous fixed-length array with a compile-time length `N` (an `int` literal or a
  `usize`-typed constant). Indexing `arr[i]` with an `int`/`usize` `i` has type `T` and **traps on an
  out-of-range index** (`index out of range`, status 70) — the bounds check is part of the run-time-check
  catalogue (G2-T9). Growable sequences (`list`) are a library type (G2-06+), not this document.
- `Uninit[T]` — uninitialized storage for a `T`, the `MaybeUninit` analog that the inline-buffer ports
  (`arrayvec`, `smallvec`, `ArrayString`) need to hold not-yet-written elements — is **deferred to the
  systems-layer decision** (G2 vs G3, `module/ports/G2-REQUIREMENTS.md`: unsafe / raw pointers /
  `MaybeUninit` / allocator API). Its use is `E0348` (systems-layer type not available) until that
  decision lands. An `Array[T, N]` of a non-`Uninit` `T` is fully specified here and is not deferred.
- A tuple or array type whose element types are not yet constructible by this build is `E0330`
  transitively (the whole annotation), see §11.

| Code | Meaning; primary span |
|---|---|
| `E0337` | a constant tuple/array index out of range, or a non-constant index to a `tuple`; the index |
| `E0338` | an `Array` length that is not a non-negative compile-time constant; the length |
| `E0348` | a systems-layer type (`Uninit[T]`, raw pointers) not available in G2; the annotation. Deferred to the systems-layer decision, not a program bug |

**Implementation status (ONO-0070, ADR-0012).** This build accepts, record-backed on the ADR-0011
substrate: `tuple[T1, …, Tn]` (n ≥ 1) of non-aggregate elements and `Array[T, N]` with an integer-literal
`N` ≤ 4096 of `int`/`float`/`bool`/`str`/fixed-width elements; construction (`(a, b)`; `[a, b]` only where
a declared `Array[T, N]` slot types it — a list display elsewhere is the `list` of ONO-0072 and stays
`E0290`), constant indexing, run-time `int`/`usize` array indexing (out of range **and any negative
index** traps `index out of range`; a *constant* out-of-range index is `E0337`), element stores
`a[i] = v` on an array variable, unpacking `a, b = t` (elements read before any target is written),
`len`, `for x in <array variable>`, and the fixed-width `widening_mul` (≤64-bit), `to_{le,be,ne}_bytes`
and `W.from_{le,be,ne}_bytes`. A tuple or array without an owned element is a plain value type (copied
on assignment, a parameter that the body writes is a private copy); a tuple with an owned element
(`tracked`, a class instance) is move-only like a class instance and cannot be unpacked (`E0407`).
Not built, rejected cleanly (`E0390`): nested aggregates, an array of non-scalars, `tuple[()]`,
`tuple[T, ...]`, a tuple/array as a class field, element-wise `==`, printing, slices, `for` over a tuple,
`widening_mul` of `i128`/`u128`, a named-constant or generic `N` (`E0338`). `Array` is accepted as a
type name in annotations without an import (imports are not implemented; name-resolution §7.5 lists it
under `tigr`).

## 9. Diagnostic code catalogue (E03xx)

G1 owns `E0300`–`E0312`, `E0320`–`E0322`, `E0390` (unchanged). G2 adds, in the unassigned G1 range
(`E0313`–`E0319`, `E0323`–`E0389`, `E0391`–`E0399`):

The **Emitted?** column states whether this bootstrap build emits the code today. The fixed-width
accept-path (ONO-0066, ADR-0010) added `E0330` for the staged types, `E0331`, `E0332`, `E0335` and
`E0345`; every other G2 code is still **deferred** — specified here and in `docs/diagnostics.md`, but not
emitted until its accept-path lands (§11). `diagnostics.md` carries the same marking (R6).

| Code | Section | Meaning | Emitted? |
|---|---|---|---|
| `E0330` | §2.8, §11 | fixed-width / alternate-float / structured type not yet constructed by this build (transitional) | **now** |
| `E0331` | §2.8 | integer literal out of range at a fixed-width slot | **now** |
| `E0332` | §2.8 | mixed numeric operand types | **now** |
| `E0333` | §5.3, §3 | wrong number of / missing type arguments | **now** for the `Array` arity only (ONO-0070); the generic cases are deferred |
| `E0335` | §2.4, §2.6 | unknown numeric method or intrinsic | **now** |
| `E0336` | §4 | cyclic type alias | deferred |
| `E0337` | §8 | tuple/array index out of range or non-constant tuple index | **now** (ONO-0070) |
| `E0338` | §8 | invalid `Array` length | **now** (ONO-0070) |
| `E0340` | §5.3 | type argument does not satisfy a bound | deferred |
| `E0341` | §5.3 | a bound is not a protocol | deferred |
| `E0342` | §6 | type argument cannot be deduced / conflicting deduction | deferred |
| `E0343` | §7.4 | `T`-operation on an un-narrowed `Optional[T]` | deferred |
| `E0345` | §2.8 | unary `-` on an unsigned fixed-width type | **now** |
| `E0346` | §7.4 | general (non-`Optional`) union annotation; deferred to G2-06 | deferred |
| `E0347` | §5.3, §5.1a | value (const) generic argument not a compile-time constant / out of range | deferred |
| `E0348` | §8 | systems-layer type (`Uninit[T]`, raw pointers); deferred to the systems-layer decision | deferred |

`E0334`, `E0339` and `E0344` are reserved (the latter freed when general unions moved to `E0346`);
`E0349`–`E0389` remain unassigned. Each deferred code gets at least one negative test in the owning crate
when its accept-path lands (§11).

## 10. Changelog

**v0.2 — 2026-11-28: ONO-0062 architect rulings R1–R6 (lead consolidated review).** Applied without
re-deciding: R1 — `i128`/`u128` are first-class family members (itoa/ryu are built on `u128`; bytes,
bitflags use 128-bit); the false "ports did not require them" justification removed; §2.6 gains
`widening_mul`, `.BYTES`, `ilog10`; `int(w)` traps outside the `i64` range (§2.5). R2 — §2.5 states the
full C/Rust `as` rule (narrow = truncate, same = reinterpret, widen = sign-extend if source signed else
zero-extend) with a worked example per source×target signedness. R3 — unary `-` on an unsigned type is
always the compile error `E0345` (never conditioned on a run-time value), message points to
`wrapping_neg`/`checked_neg`. R4 — G2 accepts only `Optional[T]`/`T | None`; a general non-`None` union
is the clean deferral `E0346` (G2-06); narrowing is therefore decidable and `E0344` is freed. R5 — value
(const) generic parameters specified (§5.1a, `E0347`); the numeric bound-protocol hierarchy named (§5.1);
`widening_mul`/`.BYTES`/`ilog10` specified (§2.6); `Uninit[T]` explicitly deferred to the systems-layer
decision (`E0348`). R6 — deferred codes marked in both this spec (§9 "Emitted?" column) and
`diagnostics.md`. **Control-repo follow-up for the lead:** `module/ports/G2-REQUIREMENTS.md` still records
itoa/ryu as "not written" and omits `u128` from the foundational list — correct it on fold (that file is
in the control repo, outside this worktree).

**v0.1 — 2026-11-28: ONO-0062 (G2 type system, initial draft).** First G2 type-system document.
Normative target for G2. Extends `type-system-g1.md` Revision 3. No expectation of any existing G1
conformance case changes (the three supersessions in §0 concern only the new types and the new
narrowing). New diagnostic codes `E0330`–`E0348` (catalogue §9). New conformance family `TY2-*` / `RT2-*`
to be added to `g2-conformance-plan.md`.

| Section | Change | Driver |
|---|---|---|
| §2 | Full fixed-width integer family with trapping default arithmetic and explicit wrapping/saturating/checked/overflowing methods, casts, intrinsics, NonZero niches | `module/ports/G2-REQUIREMENTS.md` (#1 ask) |
| §3 | User-defined types at the type level; class *bodies* deferred to ONO-0063 | packet objective 1 |
| §4 | Transparent type aliases, incl. generic aliases; cycle diagnostic | packet objective 1 |
| §5 | Explicit generics (functions, classes, aliases) with protocol bounds, resolved by monomorphisation; reuse of the G1 worklist | ADR-0005, packet objective 1 |
| §6 | Inference extended to generic deduction and optional narrowing; fixed-width inference off for bare literals | packet objective 1 |
| §7 | `Optional[T]` / `T \| None` / unions with flow-sensitive narrowing | packet objective 1 |
| §8 | Tuple and fixed-array value types with bounds-checked indexing | packet objective 1 |
| §11 | Staged implementation rollout and the transitional `E0330` | ADR-0003 (bootstrap discipline) |

## 11. Implementation rollout (bootstrap discipline)

The G2 type system is large; the bootstrap frontend implements it in stages, under the same gate
discipline as G1 (zero third-party crates, fmt/clippy clean, every code with a negative test). Until a
feature's full accept-path (frontend type, HIR representation, MIR lowering, Cranelift/eval codegen) has
landed and is conformance-tested, a program that uses that feature is **rejected**, never miscompiled:

- a fixed-width or alternate-float type in an annotation or constructor is `E0330` (§2.8) — the type is
  part of the G2 language but this build does not yet construct it. This is distinct from `E0390`
  ("planned for G2"): `E0330` asserts the type is G2-normative and names the staging. The first
  implementation step (this task) lands `E0330` for the sized-numeric annotation forms with a negative
  test; later steps replace it, type by type, with the accept-path of §2;
- the structured forms that are not yet staged (`Optional[…]`, unions, `tuple[…]`/`Array[…]` outside
  the §8 implementation status above,
  parameterized/generic applications, PEP 695 type-parameter lists) remain `E0390` until their
  accept-path lands, at which point they move to the semantic codes of §§3–8.

This keeps every intermediate build sound (the invariant of `type-system-g1.md` §8.1: a program is
accepted and correctly compiled, or rejected with a diagnostic — never miscompiled) while the family is
filled in. The rollout order follows the port priority (§2 first).
