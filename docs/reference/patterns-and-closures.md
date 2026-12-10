# Patterns and closures, slice A (ONO-0068, G2-08)

Implementation status of `specs/patterns-and-closures-g2.md` (control repository) in this build,
narrowed by ADR-0012. Everything outside the slice is **rejected with a diagnostic, never
miscompiled**. Diagnostics: `docs/diagnostics.md` ("Patterns and closures"). No HIR, MIR or backend
construct was added: both features are lowered in `tigr_sema` to existing statements, so native code
and `tigr dev eval` run the same program (differential tests: `crates/tigr_cli/tests/patterns_native.rs`).

## `match`

| Supported | Rejected (code) |
|---|---|
| subjects `int`, fixed-width integers, `bool`, `str`, `None`, and a class instance (class patterns) | a function, class or owned temporary as subject (`E0390`, `E0406`) |
| literal, capture, wildcard `_`, group `(p)`, or-pattern (alternatives bind no name), guard `case p if g` | sequence, mapping, value (`a.b`), `as`, star, float and bytes literal patterns, or-patterns that bind names, class patterns of built-in types (`E1030`) |
| class pattern `C(x=p, ...)` on the subject's own class over copyable fields; positional `C(p, ...)` on a `@dataclass` | nested class patterns and property sub-patterns (`E1030`); unknown field (`E1003`); positional on a plain class / too many (`E1004`); head not a class (`E1005`); other class (`E1002`) |
| captures of copyable values | a capture of an owned value (`E1008`) |
| exhaustiveness required for `bool` and for a class with a `bool` field (`E1000`); unreachable case is an error (`E1001`, ADR-0012); analysis bounded to 4096 rows (`E1031`) | |

Semantics: the subject is evaluated once; cases are tried in order; a capture is assigned after its
pattern matched and before the guard, and stays bound when the guard fails (Python); a name bound by
every case of an exhaustive `match` is definitely assigned after it. A non-exhaustive `match` that
selects nothing does nothing; a value produced by the cases then needs a final irrefutable case (the
ordinary `E0201` / `E0309` rules). A literal never matches across types (`1` against `1.0`, `True`
against an `int` are `E1002`).

Lowering: `if`/`elif` chain of comparisons (compare-chain, spec §5/Q10: no jump tables before a
benchmark report); guards use a hidden `int` "selected case" variable (`-1`: none) set by a first pass and read by an
`if`/`elif`/`else` dispatch; when the cases are exhaustive the last (unguarded) case is the `else`, so
a name assigned by every case is definitely assigned for MIR too; when every body also diverges the
last case simply runs unconditionally. Hidden variables are named `%match.<offset>.s|.m`.

## Closures

Supported: `name = lambda p1, p2: expr` with plain parameters (no defaults, `*`, `**`, `/`). The lambda
is a synthetic function (`<lambda>`), generic per tuple of argument types like an unannotated `def`; the
only operation on the name is the direct call `name(args)` (positional and keyword arguments). It
captures **by copy** the locals of the enclosing function that its body reads, at creation; module
variables are not captured but read when the closure is called (Python).

| Rule | Code |
|---|---|
| a captured variable assigned after the closure statement | `E0404` |
| a captured variable not definitely assigned at the closure statement | `E0201` |
| capturing an owned value | `E0390` |
| the closure used as a value (passed, returned, stored, printed, aliased), bound more than once, or captured by another closure | `E1026` |
| a closure that refers to itself (also mutual recursion) | `E1020` |
| any other lambda form (default/star parameters, a lambda that is an argument or called in place) | `E0290` (`'lambda'`, unchanged) |

Not in the slice: escaping closures, closures capturing owned values, nested `def` closures,
`move(...)`/`@move`, `nonlocal`, comprehension closures, thread closures, `Callable` types
(`callables-g2`).

## Open questions answered (ADR-0012)

* Dead case: **error** (`E1001`).
* Capture default: **copy** for copyable values; borrowed/owned capture is deferred. Assigning a captured
  variable after the closure is created is `E0404`, which is what makes copy equal Python's late binding.
