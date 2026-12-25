# Compiler Diagnostic Reference

> Command examples using the `tigr` executable in this reference refer to the Rust bootstrap. For current self-hosted usage, see [`daomai`](../../README.md#install).

## DaoMai JSON Lines

`daomai run --diagnostics json --no-cache --path app app/run.tg` emits a `compiler-message` record per compiler error. Records include `file`, `line`, `level`, `kind`, `detail`, and `suggestion`. The `message` field preserves the text diagnostic. Locations are null when the compiler cannot identify a source location. The failure ends with a `run-finished` record containing the error count. These records cover compilation before the program starts.

`daomai build --diagnostics json` selects the existing JSON build stream. Its compiler error records have the same fields.

DaoMai accepts a quoted string with the same delimiter as the enclosing f-string inside a replacement field. A dictionary display such as `{**defaults, "limit": 30}` copies entries in source order. The mapping operands must be Tigr dictionaries with compatible key types and `int` values. Reports for other value types identify the dictionary spread at its source location.

Every diagnostic code implemented by the bootstrap compiler, with an example that triggers it.
Codes are stable and never reused. See the [bootstrap CLI contract](../development/bootstrap/specifications/cli-diagnostics.md) for historical diagnostic formats and exit codes.
Each code has at least one negative test (unit and integration tests of the owning crate and the
golden fixtures under `tests/fixtures/`).

## Lexical (`E0001`–`E0099`) — crate `tigr_lexer`

### E0001 — source is not valid UTF-8

Reported once, with a one-byte span at the end of the longest valid UTF-8 prefix; its column is
1 + the number of characters in the valid prefix of that line. No tokens are produced (not even
`Eof`), so `dev tokens` and `dev ast` print nothing.

```
x = 1
<byte 0xFF>
```

### E0002 — unexpected character

A stray BOM, a lone `CR`, a control character, a non-ASCII character outside string literals and
comments, or an unknown symbol (`!` alone, `?`, `$`, backquote). The character is skipped. Inside
string literals and comments a stray BOM and C0 controls other than `TAB` are still reported, also
when the character is consumed by an invalid escape.

```python
price = 10 $ 2
café = 1
```

**Bidirectional and invisible format characters** (Security Revision, SR-RS-021, "Trojan Source";
`specs/lexical-grammar.md` §1). Inside string literals, bytes literals, formatted string literals and
comments these 17 code points are `E0002` as well: U+061C, U+200E, U+200F, U+202A–U+202E,
U+2066–U+2069 (bidirectional formatting) and U+200B–U+200D, U+2060, U+FEFF (zero-width and
invisible; a BOM at the very start of the file stays permitted). Each occurrence is one diagnostic
whose span is that character and whose message names the code point (`bidirectional or invisible
format character U+202E in string literal`); in a bytes literal the character is also `E0011`. Write
the character as an escape in the string instead (a backslash, `u` and its four hexadecimal digits).

No tool prints these characters raw. In the human format, every message, label, note, suggestion,
path and source excerpt shows them as `\u{hex}` (lowercase hexadecimal; the caret line accounts for
the width of the escape), so a diagnostic can never reorder or hide text on the terminal. `tigr dev
ast` prints them as `\u{hex}` too. The JSON format and the `dev tokens`, `dev hir` and `dev mir` dumps
escape every non-ASCII character anyway. The output of a program (`dev eval`) is not a diagnostic and
is written as the program produced it.

### E0003 — tab character in indentation

Tigr requires spaces for indentation. Reported at the first tab of the leading whitespace; for
recovery each tab counts as one column.

```python
if ready:
	go()        # the line starts with a TAB
```

### E0004 — inconsistent dedent

The indentation of a line does not match any enclosing indentation level.

```python
if a:
        b = 1
    c = 2       # neither 0 nor 8 columns
```

### E0005 — malformed numeric literal

Leading zeros (`007`), misplaced underscores (`1__0`, `1_`), missing digits (`0x`), a digit invalid
for the radix (`0b12`, `0o8`), or a literal immediately followed by an identifier character
(`12abc`, `1.5e`, `10j`, `0i64`, `1.real`). One error covers the whole run; no token is produced.

```python
count = 007
size = 0i64
```

### E0006 — unterminated string literal

A short string reaches the end of the line, or a triple-quoted string reaches the end of the file.
A `Str`/`FStr` token covering the erroneous span is still produced. An unterminated formatted
string is not decomposed (no `E0012`, no syntax errors from its fields), but its complete
replacement fields are still lexed, whole and for lexical diagnostics only, whether or not the
statement around it parses: `x = f"{?}` at the end of a line is `E0006` and `E0002`, and
`f"{b'é\n'}` is `E0006` and `E0011`. A field without its closing `}` is not lexed.

```python
name = 'abc
```

### E0007 — invalid escape sequence

Any escape outside the table of the lexical grammar: unknown letters, octal escapes other than `\0`,
`\N{...}`, malformed `\x`/`\u`/`\U`, `\u`/`\U` in bytes literals. In a non-raw formatted string the
literal text is checked by the lexer too, so `dev tokens` reports it, also when the literal is
unterminated (`E0006` and `E0007` are both reported). The character after the backslash is still
subject to `E0002`/`E0011`.

```python
path = "C:\q"
data = b"\u0041"
```

### E0008 — stray line-continuation backslash

A backslash outside string literals and comments must be immediately followed by a line terminator.

```python
total = 1 + \ 
    2           # there is a space after the backslash
```

### E0009 — unclosed delimiter at end of file

Reported at each opening bracket that is still open at the end of the file.

```python
values = (1, [2, 3
```

### E0010 — unmatched or mismatched closing delimiter

A closing bracket without an opener (it is kept as a token and ignored for nesting), or one that
does not match the innermost opener (it closes that opener).

```python
x = 1)
y = (1]
```

### E0011 — non-ASCII character in bytes literal

Also reported for a character consumed by an invalid escape (`b"\é"` is `E0007` and `E0011`).

```python
data = b"café"
```

### E0012 — malformed formatted string

Reported while the parser decomposes an `FStr` token: a single `}` in literal text, an unterminated
field, an empty expression, a backslash or `#` inside a field expression, a conversion other than
`r`/`s`/`a`, fields nested more than one level inside a format spec, or a nested string literal that
uses the quote character of the enclosing (triple-quoted) formatted string. Errors in the field
expression itself use the ordinary codes, with positions inside the source file. A field with a
structure error is not parsed, but the part of its expression before the offending backslash, `#`
or nested string is still lexed (`f"{?#}"` is `E0002` for `?` and `E0012` for `#`); a blank or
unterminated field is not lexed at all. An unterminated formatted string never gets `E0012` (see
`E0006`). `dev tokens` runs the lexer only and does not report `E0012`.

```python
a = f"{value!x}"
b = f"total: }"
c = f"{}"
```

## Syntax (`E0100`–`E0199`) — crate `tigr_parser`

Root-cause rule: a syntax diagnostic `E0100`–`E0106` that starts at or after the first lexical
error of its logical line is not reported (`x = 12abc` is only `E0005`); one that starts before it
is independent and is reported (`1 = 0; ?` is `E0105` and `E0002`). Lexical errors inside f-string
replacement fields count for their enclosing logical line in the same way (`f"{x y ?}"` is `E0100`
and `E0002`; `f"{?x}"; y =` is only `E0002`). Every diagnostic is reported exactly once.

Lexical errors are reported for the whole file, also in code that the parser skips while it
recovers from a syntax error: the replacement fields of a skipped formatted string are still
lexed (`x = ; f"{?}"` is `E0102` and `E0002`), also when that string is unterminated
(`x = ; f"{?}` is `E0102`, `E0006` and `E0002`). Structure errors of a skipped formatted string
(`E0012`) and syntax errors in skipped code are not reported.

### E0100 — unexpected token

Generic syntax error; the message names what was expected. Also used for the Python rules that have
no dedicated code: a starred expression where none is allowed, mixing bytes and non-bytes literals,
a repeated keyword argument, an unparenthesized generator argument that is not the only argument
(`f(x for x in y,)` included), an assignment expression as a slice bound (`a[x := 0:1]`), a bare
`except:` that is not last, a compound statement in a one-line suite, pattern errors (`as _`,
`**_`, `**rest` not last, formatted strings, more than one star), and Python syntax that has no
dedicated code (`type X = int`, `u"text"`).

Also the context-sensitive rules of grammar section 9a, which CPython checks only after parsing.

A `case` pattern gets exactly one diagnostic, whatever is wrong with it: the first in source
order among the errors of parsing it (any of `E0100`-`E0106`, including what follows the pattern
instead of its guard or `:`: `case [x, x] +:` is the duplicate `x`, `case [x, y] +:` is the `+`)
and the three pattern rules below. `case C(k=0, [x, x])` is only
`E0106`, `case [x, x, C(k=0, y)]` is only the duplicate `x`, `case [C(k=0, x), D(k=0, y)]` is one
`E0106`. The choice is made before the root-cause rule is applied, so a later error never takes
the place of a chosen one that the rule then drops. Lexical errors inside the pattern, guards and
case bodies are outside this budget.

- a name bound more than once in one pattern (`case [x, x]`, `case [x] as x`), reported at the
  name token of the second binding (for a name bound by an or-pattern: its token in the first
  alternative);
- alternatives of an or-pattern that bind different names (`case [x] | [y]`), reported at the
  first alternative that differs from the first one;
- an irrefutable pattern (a capture or `_`, also parenthesized or with `as`) in a case that is
  not the last one and has no guard, or as an alternative of an or-pattern that is not its last
  (`case _ | 1`), reported at the capture or wildcard;

- `__debug__` in a position that binds a name and is neither a target (`E0105`) nor a parameter
  (`E0104`): function or class name, keyword argument (`f(__debug__=1)`), `import` binding,
  `except ... as`, pattern capture, `*`/`**` pattern name, `as` pattern, class-pattern keyword.

`None`, `True` and `False` are keywords, so they can never be a keyword-argument name or any
other name: `f(None=1)` is `E0100` at `None`, other positions (`def f(True): pass`,
`import a as None`) are the ordinary `E0100`, and where a target is expected it is `E0105` at the
token (`None = 1`, `(None := 1)`).

```python
total = 1 2
if ready
    go()
match command:
    case other:      # makes the next case unreachable
        pass
    case "quit":
        pass
```

### E0101 — expected an indented block

```python
if ready:
go()
```

### E0102 — expected an expression

```python
x =
y = 1 +
f(,)
```

### E0103 — unexpected indent

```python
x = 1
    y = 2
```

### E0104 — invalid parameter list

A parameter without a default after one with a default (before `*`); more than one `/`, `*` or
`**kwargs`; `/` first or after `*`; anything after `**kwargs`; a bare `*` not followed by a named
parameter; a default on `*args`/`**kwargs`; a duplicate parameter name; a parameter named
`__debug__`. Lambda parameter lists follow the same rules (`/` and `*` markers are allowed).

```python
def f(a=1, b): pass
def g(*, **kwargs): pass
```

### E0105 — invalid assignment / deletion / loop / `with` target

A parenthesized annotated target is valid (`(x): int = 1`). `None`, `True` and `False` are
literals and therefore invalid targets. `__debug__` cannot be assigned or deleted: as a name in
any target (assignment, augmented and annotated assignment, `del`, `for`, `with ... as`,
comprehension `for`, also inside tuples and lists) and as the target of an assignment expression;
an attribute named `__debug__` cannot be stored (`x.__debug__ = 1`, reported at the attribute
name; reading, deleting and augmented assignment are allowed, as in CPython).

Not reported by the parser: CPython's restrictions on assignment expressions in comprehensions
(`:=` in a comprehension iterable, `:=` that rebinds an iteration variable, `:=` inside the
comprehension's own `for` target). They depend on scopes and private-name mangling and belong to
name resolution (grammar section 9a, "Not parser rules"); the parser accepts
`[(i := 1) for i in xs]`.
```python
with a as *b: pass
del *a
f() = 1
a + b = 1
x, y += 1
*a, *b = values
del f()
for 1 in items: pass
```

### E0106 — positional argument follows keyword argument

In calls (also anything positional after `**mapping`) and in class patterns. `*iterable` after
`name=value` is permitted, as in Python.

```python
f(key=1, 2)
f(**options, 3)
```

### E0107 — Python construct not supported in this Tigr version

`async def`/`async for`/`async with`, `await`, `yield`, `global`, `nonlocal`, `except*`.

```python
async def fetch(): pass
def gen():
    yield 1
```

### E0108 — statement outside its valid context

`return` outside a function, `break`/`continue` outside a loop, `from m import *` inside a
function or class body. The `else` block of a loop is outside that loop; a class body inside a
function is outside that function. The context is kept during error recovery, so the error is
still reported inside a block whose header was malformed; the suite after a malformed `else`
header of a loop is outside that loop (`while c:` / `pass` / `else` without colon / `break` is
`E0100` and `E0108`).

```python
return 1
if done:
    break
def f():
    from m import *
```

### E0109 — nesting too deep

More than 200 nested levels of brackets, prefix operators, `**` chains, conditional expressions,
lambdas or patterns (one shared counter; reported at the token that opens the 201st level: the
bracket, the prefix or binary operator, `**`, the `if` of a conditional expression, `lambda`, the
`{` of a replacement field of a formatted string), or
100 nested indentation levels (99 are accepted; reported at the first token of the line that opens
the 100th). Parsing stops at this error. Long left-associative chains (`a + b + c + ...`) are not
nesting.

```python
x = ((((( ... 201 levels ... )))))
```

## Name resolution and definite assignment (`E0200`–`E0299`) — crate `tigr_sema`

Contract: `specs/name-resolution.md` (revision 2). These stages run only on a file without lexical
or syntax errors, on every body of the module — called or not, reachable or not. Negative and
near-miss tests: `crates/tigr_sema/tests/resolution.rs`; the cases of
`specs/g1-conformance-plan.md` run in `crates/tigr_sema/tests/conformance.rs`. Codes `E0211`–`E0214`,
`E0230` and `E0240`–`E0242` cannot occur in G1 (they need imports, classes or comprehensions, which
are `E0290`) and are not implemented yet.

### E0200 — undefined name

A name that is neither local, nor a module-level name, nor a builtin. Primary span: the use (one
diagnostic per use). For the names Tigr programs import (`shared`, `dataclass`, `Optional`, …) the
diagnostic carries a suggestion with the import line to add.

```python
x = 1
print(y)
```

### E0201 — name may be unassigned here

A read that is not preceded by an assignment on every path (definite assignment, §4). Reported once
per name and scope, at the first such read. A label or note says which situation applies: assigned
on some paths only, assigned only in a loop (which may run zero times), a local that shadows a
module-level name (Python: `UnboundLocalError`), or a bare annotation `x: T` that assigns nothing.
Operands that a literal `True`/`False` decides away, and code after `return`, are not flow-checked.

```python
c = 3
if c > 2:
    label = "big"
print(label)
```

### E0202 — function used before a module-level name it needs is assigned

At module level, a reference to a function (a call or a use as a value) while a module-level name
that the function reads — directly, in a default expression, or through the functions it refers
to — is not yet assigned. Primary span: the reference; one diagnostic per missing name, with labels
on the read inside the function and on the first binding of the name. The check is conservative:
every read written in the body counts.

The self-hosted checker (`compiler/typeck/flow.tg`) demands only the globals of the file that
holds the reference (those of imported files are assigned by then), and reports E0201, E0202,
E0309 and the unassigned-field form of E0352 as a message that ends with the code.

It makes E0201, E0202 and E0352 errors only when the read is unassigned on **every** path that
reaches it. When only some path leaves it unassigned (a branch, a loop that may not run, a field
assigned at one iteration or set by the owner after `__init__`), the program builds with a warning,
`file:line: warning: ... (W0201)`, `(W0202)` for a module variable read through a call, or `(W0352)`
for a field, and gets a run-time check:

- A reference (`str`, `bytes`, list, dict, set, tuple, object, function) is tested for null where
  it is read. An unassigned one ends the program with exit status 70 and
  `trap: UnboundLocalError: ... is read before it is assigned (file:line)`.
- An `int`, `bool`, fixed-width or `float` local starts at zero, so an unassigned one reads as 0.
- `T | None`, a name or attribute the program assigns `None`, and an operand of a comparison with
  `None` are not tested: the unassigned value is `None`.

Reads that are proven assigned get no code. E0309 is always an error. After a `del x` that only
some path runs, a number (and, under `--interpret`, any value) still reads as before.

```python
def area():
    return width * 2

print(area())
width = 21
```

### E0203 — a `def` name is bound a second time

A name bound by `def` may have no other binding in its scope (another `def`, an assignment, a `for`
target, a bare annotation). Primary span: the second binding; label on the first.

```python
def f():
    return 1

f = 5
```

### E0204 — `__name__` is read-only

Binding `__name__` by any form (assignment, annotation, `for` target, parameter, `def`).

```python
__name__ = "x"
```

### E0210 — no such module

An import of a module the SDK does not know. Primary span: the module name. (Every import is
rejected in G1; a known module is `E0290`.)

```python
import numpy
```

### E0220 — Python builtin that Tigr does not provide

A builtin of Python 3.12 that is not in the Tigr builtin namespace: the reflection builtins
(`eval`, `exec`, `type`, `getattr`, …) and the ones not provided in 0.2 (`hex`, `format`,
`frozenset`, most exception classes, …).

```python
print(eval("1"))
```

### E0290 — construct not supported yet

A statement or expression form that parses but that G1 does not implement. The message is
`<construct> is not supported yet (planned for G2)`; the primary span is the construct (for an import:
the module name). The construct is not analysed further, and names it binds produce no further
diagnostics. Forms: `import` of a known or relative module, `class`, decorators, `lambda`, conditional
`def`, type parameters, `*args`/`**kwargs`, tuple/list/set/dict displays, comprehensions,
generator expressions, subscripts, slices, attribute access, starred expressions and arguments, `:=`,
`...`, f-strings, chained or non-name assignment targets, `(x): T = e`, `for … else`, `while … else`,
`try`, `raise`, `with`, `match`, `del`.

Nested `def` (ONO-0325): a `def` that is a direct statement of a function body is accepted as a
non-escaping closure (the ONO-0068 `name = lambda ...` mechanism with a statement body: it captures
the enclosing locals it reads by copy, is only ever called, and is generic per call like an
unannotated `def`; its parameters and return type may be annotated). Still `E0290`:

* `a conditional nested function definition`: a `def` inside an `if`/`while`/`for`/`try`/`match`
  suite of the function body;
* `a recursive nested function definition`: a nested `def` whose body names itself (primary span: that
  use) — the closure's captures are read from the enclosing function at each call site, which its own
  body cannot do, and an unannotated return type would have to be inferred from the instance being
  computed; define a recursive helper at module level instead;
* a nested `def` with a parameter default, `*args`, `**kwargs`, a `/` or `*` marker, type
  parameters, a decorator, or `async` (primary span: that parameter, type parameter, decorator or name).

The other closure rules apply unchanged (`E0390` owned capture, `E0404` captured variable assigned
after the `def`, `E1026` closure used as a value, bound twice or capturing another closure).

```python
def outer(c):
    if c:
        def inner():
            return 1
    return 0
```

## Types (`E0300`–`E0399`) — crate `tigr_sema`

Contract: `specs/type-system-g1.md` (revision 2). A function body is checked once per instantiation
(a generic function that is never called is not type-checked; a fully annotated one always is). A
diagnostic inside an instantiation has one label per call of the chain that first requested it,
innermost first: `called here as add(a: int, b: str)`; for a given code and primary span only the
first failing instantiation is reported. An expression that already has a diagnostic produces no
further ones. Negative and near-miss tests: `crates/tigr_sema/tests/typing.rs`.

### E0300 — annotation is not a type

The annotation resolves to something that is not a type: a variable, a function, a builtin function.
Primary span: the annotation.

```python
n = 3
x: n = 1
```

### E0301 — one variable, two types

An unannotated variable is assigned values of different types, an unannotated parameter is assigned
a value of another type than the one of its instantiation, or a variable has two different
annotations. Primary span: the later assignment (for a `for` target: the target); label on the first.
For `total = 0` … `total += 0.5` the message proposes `total = 0.0` or `total: float = 0`; for `i /= 2`
on an `int` it proposes `//=`.

```python
x = 1
x = "a"
```

### E0302 — unsupported operand type(s)

An operator applied to operand types it is not defined for, with Python's wording (`unsupported
operand type(s) for +: 'int' and 'str'`, `'<' not supported between instances of …`, `bad operand type
for unary -: 'str'`), or a builtin argument of a type the builtin does not accept (`float(None)`,
`print(1, sep=2)`, `range(1.5)`). Primary span: the operation, or the argument of the builtin.

```python
print(1 + "a")
```

### E0303 — integer literal does not fit `int`

A literal above 2^63 − 1. A literal of magnitude exactly 2^63 is accepted only as the direct operand
of a unary minus (`-9223372036854775808`, `-(0x8000_0000_0000_0000)`).

```python
x = 9223372036854775808
```

### E0304 — the type would depend on run-time values

Branches of a conditional expression with different types, `and`/`or` operands with different types
outside a boolean context, `min`/`max` arguments with different types. Primary span: the expression.

```python
c = True
x = 1 if c else 2.5
```

### E0305 — `==`/`!=` between unrelated types

Equality is defined between numbers (`int`, `float`, `bool`), between two `str`, and between `None`
and `None`. For a comparison with `None` the diagnostic suggests `is None`.

```python
print(1 == "a")
```

### E0306 — `is`/`is not` without `None`

Identity tests are only supported against the literal `None`.

```python
a = 1000
b = 999 + 1
print(a is b)
```

### E0307 — type has no truth value

A function value used as a condition, as an operand of `not`/`and`/`or`, or as the argument of
`bool()`. Primary span: the condition.

```python
def ready():
    return False

if ready:
    print("go")
```

### E0308 — value not convertible to the annotated type

A value stored in an annotated variable or passed for an annotated parameter whose type is not the
annotated type (the only conversion is `int` to `float`; there is none from `bool` to `int`). Primary
span: the value or the argument (for a default: the default expression).

```python
x: int = 2.5
```

### E0309 — return does not match `-> R`

A `return` whose value is not convertible to the declared return type, a bare `return`, or a
reachable end of the body (then the primary span is the `def` name) in a function declared to return
something other than `None`.

```python
def f() -> int:
    return 1.5
```

### E0310 — paths return different types

In a function without return annotation, two `return` statements with different types (primary span:
the second differing `return`), or a value on some paths and a reachable end of the body (primary
span: the `def` name). Label on the first `return`.

```python
def half(n):
    if n % 2 == 0:
        return n // 2
    return n / 2

print(half(4))
```

### E0311 — cannot infer the return type of a recursive function

Every `return` of the instantiation depends on a call whose return type is itself not known.
Reported at the `def` name, for every key that is still unresolved when the worklist of §5.4 is
empty. Fix: add `-> T`.

```python
def loop(n):
    return loop(n - 1)

print(loop(3))
```

### E0312 — more than 64 instantiation keys active at once

Reported on the call that requests the 65th active key, for example in a chain of 65 different
functions each calling the next. A call to a key that is already active (recursion) does not count.

```python
def f0(x): return f1(x)
# ... f1 to f63 alike ...
def f64(x): return x
print(f0(0))
```

### E0320 — call does not match the signature

Too many or too few arguments, an unknown keyword, a parameter given twice, a keyword for a
positional-only parameter, a positional argument for a keyword-only parameter; also a wrong number
of arguments or an unknown keyword for a builtin (`abs()`, `range(stop=1)`). Primary span: the call.

```python
def add(a, b):
    return a + b

print(add(1))
```

### E0321 — value is not callable

A call of a value that is not a function. Primary span: the callee.

```python
x = 1
x()
```

### E0322 — value has no text form

A function value passed to `print` or used as an `assert` message. Primary span: the argument.

```python
def f():
    return 1

print(f)
```

### E0330 — fixed-width numeric type not available in this build

A **staged** numeric type name in annotation position: `i128`/`u128` (→ ONO-0067) or the alternate
floats `f32`/`f64` (`docs/type-system-g2.md` §2.1). These types are **normative G2** and are being staged
into the bootstrap (type-system-g2 §11), so they get this dedicated transitional code rather than the
generic `E0390` "planned for G2": the type is part of the language, this build does not construct it yet.
The ten ≤64-bit integer widths (`i8 i16 i32 i64 u8 u16 u32 u64 isize usize`) are now implemented
(ONO-0066, ADR-0010) and are accepted. Primary span: the whole annotation. Only the bare name is `E0330`;
a structured form whose head is such a name (`u128[0]`) is the ordinary deferred-annotation-form `E0390`,
and the name used as a value (`x = i128`) is `E0390` like any deferred type. A shadowing binding
(`i128 = 5`) makes the name an ordinary variable, so a later `x: i128` is `E0300`.

```python
x: i128 = 1
```

### E0331 — integer literal out of range at a fixed-width slot

An integer literal at a fixed-width annotated slot, or a constant fixed-width constructor argument, that
is outside the type's range (`docs/type-system-g2.md` §2.2). Primary span: the literal. A run-time
(non-constant) value out of range traps instead (`integer out of range in W()`), status 70.

```python
x: u8 = 300
```

### E0332 — mixed numeric operand types

An operator (or a comparison) whose operands mix a fixed-width type with `int`, `float`, `bool` or a
different fixed-width type (`docs/type-system-g2.md` §2.4, §2.7). Widths are explicit: convert with a
constructor or `wrapping_into` first. Primary span: the operation.

```python
a: u8 = 1
b = a + 1
```

### E0335 — unknown or misused fixed-width method

A method or intrinsic name on a fixed-width receiver that is not one of `docs/type-system-g2.md`
§2.4–§2.6, or one called with the wrong arity or argument type. Primary span: the method name.

```python
a: u8 = 1
b = a.bogus()
```

### E0345 — unary minus on an unsigned fixed-width type

Unary `-` applied to an unsigned fixed-width value; it is always a compile error, never conditioned on
the run-time value (`docs/type-system-g2.md` §2.4). The message points to `wrapping_neg()` /
`checked_neg()`. Primary span: the operand.

```python
a: u8 = 1
b = -a
```

**Deferred G2 type-system codes.** `docs/type-system-g2.md` §9 specifies the rest of the G2 type-system
codes — `E0333`, `E0336`, `E0337`, `E0338`, `E0340`, `E0341`, `E0342`, `E0343`, `E0346`, `E0347`,
`E0348` — but **this build does not emit them yet**: each lands with its accept-path (the staged rollout
of type-system-g2 §11) and gets its negative test then. `E0330`, `E0331`, `E0332`, `E0335` and `E0345`
above are emitted today (ONO-0066). `E0334`, `E0339` and `E0344` are reserved. This reference lists only
codes the compiler actually emits, so those deferred codes are intentionally absent until implemented.

### E0390 — type, operation or builtin not supported yet

Something Python defines and G1 defers; the message is `<construct> is not supported yet (planned for
G2)`. Primary span: the whole operation for an operator or overload (`in`, `not in`, `@`, the `str`
overloads of `+ * % < <= > >=`); the whole annotation for an annotation form (`list[int]`,
`int | None`, a string annotation; a bare fixed-width name such as `u8` is `E0330` instead); the call
for a builtin overload or keyword (`int("12")`, `str(x)`,
`min(xs)`, `print(…, file=…, flush=…)`, `range` outside a `for`); the name for a builtin that G1 does
not implement (`len`, `sum`, `list`, …) or for a builtin used as a value (`p = print`); the iterable
for a `for` over anything but a call of the builtin `range`; the literal for a bytes literal.

```python
print("a" + "b")
```

## Ownership (`E0400`–`E0499`) — crate `tigr_sema`

The move/borrow/drop checker (`tigr_sema::ownership`, ONO-0064) runs after a clean type-check and
enforces the ownership model of `language-semantics.md` §5 on **owned** values — currently the
drop-logging value `tracked("label")` (type `tracked`), the bootstrap test instrument; owned class
instances (ONO-0063) and collections join the same checker with no new rule set. An owned value has
move semantics (`b = a` moves it, `a` is then unusable), is borrowed (shared) when passed to a
function, and has a destructor run deterministically at scope exit in reverse declaration order (a
`tracked` value prints `drop <label>`). The pass inserts the explicit drop points (`tigr_mir`
`Op::Drop`) so that every owned value is dropped exactly once on every path, and it fails closed:
where ownership is not statically determinate the program is rejected rather than compiled with
run-time drop flags.

The code range is allocated by `language-semantics.md` §5 (`E0400`–`E0404`) and completed by the G2
ownership specification. This build emits `E0400`, `E0402`, `E0403`, `E0404`, `E0405`, `E0406` and
`E0407`; `E0401` (aliasing a mutable owned value) is specified but not emitted yet. `E0404` (a
captured variable assigned while its closure is alive) is emitted since ONO-0068 (see below).
`E0405` and `E0406` are new codes this task adds to the range (a lead spec-sync should record them in
`specs/language-semantics.md` §5 and `docs/development/bootstrap/specifications/cli-diagnostics.md`).

### E0400 — use of a value after it was moved

An owned value is used after it was moved out of its location (`language-semantics.md` §5). A value is
moved by binding it to another name (`b = a`) or by returning a local; passing it to a function is a
shared **borrow**, not a move. Primary span: the use. Copy it before the move if both are needed.

```python
def demo():
    a = tracked("a")
    b = a
    c = a
```

### E0403 — a borrow outlives its owner

A borrowed value is moved out: returning a `tracked` parameter, or binding one to a new owner. A
parameter is a shared borrow whose owner is the caller, so moving it out would let the reference
outlive its owner (`language-semantics.md` §5). Primary span: the moved value. (With references into
locals this is also the "returning a slice of a local" case of semantics §5; those arrive with
collections.)

```python
def ident(t):
    return t
```

### E0402 — a borrowed value may be freed while it is in use

A list is changed while a `for` loop iterates it (`specs/collections-g2.md` §3.2), or — since
ONO-0411 — a borrowed field or list element may be freed by the very code that uses it
(`docs/lists-g2.md` §3a):

* an argument read in place (`f(bag.items)`, `f(xs[i])`) whose callee may reassign that field or
  remove that element, directly or through anything it calls;
* a statement that reads a borrow binding and may also cut it (`peek2(cur, bag.drop_last())`);
* a `for` loop over a list of objects whose body may replace the list it iterates (reported on the
  `for`).

```python
def clear_and_count(bag: Bag, items: list[Item]) -> int:
    bag.reset()                 # frees the list `items` borrows
    return len(items)


print(clear_and_count(b, b.items))      # E0402
```

Make the callee not change the container, or do the change in a separate statement after the last
use of the borrow.

### E0403 — a borrow binding is used after its container may have changed

(The same code as "a borrow outlives its owner" above.) A local that only ever holds a field or an
element read (`cur = xs[i]`, `tags = cur.tags`, the variable of `for it in xs:`) is a borrow: it is
never dropped, and it cannot be moved, returned, stored or appended. It is dead once the variable
it was read through is reassigned or moved, or code ran that may free or replace the borrowed value
(a store into the field, a `pop`, an element store, or a call that may do one of these), and where
it is bound on only some paths. Read the field or element again after that code.

```python
cur = xs[0]
xs.pop()
print(cur.n)        # E0403: the element may have been freed
```

### E0405 — ownership is not statically determinate

An owned value is owned on some execution paths but not others at a drop point — a conditional move or
a conditional construction, or a move inside a loop. This build rejects it (fail closed) rather than
emitting run-time drop flags (ADR-0008 Q9). Primary span: the drop point (the scope exit or the
overwriting assignment). Bind the value unconditionally, or restructure so each path owns it or none.

```python
def demo(c: bool):
    a = tracked("a")
    if c:
        b = a
```

Two shapes need no flag and are accepted (ONO-0411), in a function that has no `try`/`raise`:

* **Re-binding inside a loop.** A value owned when the loop starts and only ever re-bound in the body
  (never moved) is owned at every point of every iteration: a path either keeps it or drops it and
  binds a new one.

  ```python
  b = make(0)
  while i < 3:
      if i != 1:
          b = make(i)         # accepted: `b` is owned on both paths
      i = i + 1
  ```

* **A conditional move of plain data.** When a value whose destruction nothing can observe (no
  `tracked`, no `__del__` anywhere inside it: a `list[int]`, a record of numbers) is moved in one
  branch of an `if`, the branches that keep it drop it at their end. It is moved after the `if` on
  every path (a later read is `E0400`). A value with an observable destructor keeps `E0405`: dropping
  it early would change when its destructor runs.

  ```python
  keep: list[int] = []
  ...
  if len(keep) != len(self.items):
      self.items = keep       # accepted: the other path drops `keep` here
  ```

A `return` of an owned local inside a loop is **not** such a move (ONO-0393): it leaves the function,
so it can never reach the loop head again and the value keeps its state there. The exception is a
`return` nested in a `try` (around the loop or inside it), which keeps the conservative rule.

```python
def first_three(limit: int) -> list[int]:
    out: list[int] = []
    i = 0
    while i < limit:
        if len(out) == 3:
            return out          # accepted
        out.append(i)
        i = i + 1
    return out
```

### E0406 — an owned value is an unbound temporary

An owned value appears as a temporary that is not bound to a variable (a call argument, an expression
statement, or a complex owned expression such as a conditional). This build requires owned values to
flow through named variables; dropping unbound temporaries at the end of the enclosing statement
arrives with collections/classes. Primary span: the temporary. Bind it to a variable first.

```python
def peek(t):
    pass


peek(tracked("x"))
```

A list returned by a host-module call — `sys.argv`, `fs.read_bytes(p)`, `fs.list_dir(p)`,
`net.recv_bytes(..)`, `database.query(..)` — is such a temporary too: every evaluation builds a new
list. The ownership pass binds it to a synthetic variable for you wherever it is evaluated exactly
once before anything else of its statement (ONO-0393): as a call or `print` argument, the operand of
`len`, an operator operand, the base of an index or a slice (`sys.argv[1]`, `sys.argv[1:]`), the
condition of the first branch of an `if`, and the iterable of a `for`. Elsewhere it is `E0406`
(it used to be accepted and the list was never freed): a `while` condition (evaluated on every
iteration), an `elif` condition and the right operand of `and`/`or` (evaluated only on some paths).

```python
import sys

n = 0
while n < len(sys.argv):    # E0406: bind `args = sys.argv` before the loop
    n = n + 1
```

### E0404 — a captured variable is assigned after the closure was created

`name = lambda ...` copies the local variables of the enclosing function that its body reads when the
closure is created (`specs/patterns-and-closures-g2.md` §6.4). A closure always observes what Python's
late binding would only if the variable is not assigned again while the closure can still be called, so
any assignment of a captured variable that follows the closure's creation in the source is rejected.
Primary span: the later assignment; a label points at the capture. Module variables are not captured
(they are read when the closure is called), so they are not affected.

```python
def g():
    x = 1
    f = lambda: x + 1
    x = 2
    print(f())
```

## Patterns and closures (`E1000`–`E1049`) — crate `tigr_sema`

`match` statements and non-escaping closures (ONO-0068, G2-08 slice A, ADR-0012; normative target
`specs/patterns-and-closures-g2.md`). Supported: `match` over `int`, fixed-width integers, `bool`, `str`
and `None` with literal, capture, wildcard, group, or- (binding no name) and guard patterns, and class
patterns on the subject's own class (keyword sub-patterns; positional ones on a `@dataclass`) over
copyable fields; and `name = lambda params: expr` closures that are only ever called, capture locals by
copy and read module variables at call time. Everything else is rejected, never miscompiled. Codes of
the spec range that are not listed here (`E1009`, `E1010`, `E1021`–`E1024`) are not emitted by this
build.

### E1000 — non-exhaustive `match`

A `match` whose subject is a `bool`, or a class with a `bool` field, must cover every value (spec §4.1).
The message lists the missing patterns. Other subjects need no wildcard (a `match` that selects nothing
does nothing), but a value produced by the cases then needs a final irrefutable case (`E0201`,
`E0309`). Primary span: the subject.

```python
b = True
match b:
    case True:
        print("t")
```

### E1001 — unreachable `case`

A `case` whose pattern matches nothing that the unguarded cases before it do not already match (a
repeated literal, or a wildcard after `True` and `False`). It is an error, not a warning
(`specs/patterns-and-closures-g2.md` §4.3, ADR-0012). A guarded case never makes a later one
unreachable. Primary span: the pattern.

```python
n = 1
match n:
    case 1:
        print("a")
    case 1:
        print("b")
```

### E1002 — pattern type incompatible with the matched value

A literal of another type than the subject (no `1` against `1.0`, `True` or a `str`), an integer
literal outside the range of a fixed-width subject, or a class pattern of a class that is not the type of
the matched value. Primary span: the pattern.

```python
n = 1
match n:
    case "a":
        print("s")
```

### E1003 — unknown or repeated field in a class pattern

A keyword sub-pattern that names no field of the class, or a field matched twice. Primary span: the
keyword (or the repeated sub-pattern).

```python
@dataclass
class Point:
    x: int


p = Point(1)
match p:
    case Point(w=1):
        print("o")
```

### E1004 — too many positional sub-patterns, or no `__match_args__`

Positional sub-patterns exist for a `@dataclass` (its fields in declaration order); a class without
`__match_args__` takes keyword sub-patterns only. Primary span: the extra sub-pattern.

```python
@dataclass
class Point:
    x: int


p = Point(1)
match p:
    case Point(1, 2):
        print("o")
```

### E1005 — value pattern does not resolve to a comparable value

The head of a class pattern is not a class. Primary span: the head.

```python
def f(x: int) -> int:
    return x


n = 1
match n:
    case f(1):
        print("o")
```

### E1008 — a capture would move an owned value out of the subject

The subject of a `match` stays borrowed by it, so a capture of an owned value (a `tracked` value, a class
instance, an owned field) would move it out from under its owner. Only `_` matches an owned part.
Primary span: the capture.

```python
def f():
    t = tracked("x")
    match t:
        case x:
            print("c")
```

### E1020 — a closure refers to itself

A closure that calls itself (directly, or through another closure) needs a return type that cannot be
inferred, and a closure cannot be annotated. Use a recursive `def` with a return annotation. Primary
span: the self-reference (or the closure for mutual recursion).

```python
f = lambda n: f(n - 1)
```

### E1026 — a closure is used as a value

A closure has a unique anonymous type, so this build only lets it be called: passing, returning,
storing, printing or aliasing it, binding its name more than once, or capturing it in another closure
needs the callable types of `specs/callables-g2.md` (transitional, removed by that work). Primary span:
the use.

```python
f = lambda: 1
g = f
```

### E1030 — pattern feature not supported yet

A pattern form outside this build's slice: sequence, mapping, value (dotted name), `as` and star
patterns, float and bytes literals, class patterns of the built-in types (`int(x)`), a class pattern
nested in a field, a sub-pattern on a property, and an or-pattern whose alternatives bind names. The
message names the form. Primary span: the pattern.

```python
n = 1
match n:
    case [a, b]:
        print("s")
```

### E1031 — `match` too complex to check

The exhaustiveness analysis is bounded (4096 pattern-matrix rows, spec §4.2); a `match` that exceeds it
is rejected rather than checked partially. Primary span: the subject.

Other uses of existing codes by this feature: `E0201` for a capture or a closure-captured variable that
is not definitely assigned, `E0301` for a capture whose type differs from the variable's, `E0320` for a
closure call that does not fit its parameters, `E0390` for capturing an owned value in a closure (a
lambda form other than `name = lambda plain_parameters: expression` keeps the `E0290` `'lambda'` gate;
a nested `def` is the same kind of closure since ONO-0325, see `E0290`),
`E0406` for an owned temporary as a `match` subject.

## Implementation limits (`E0500`–`E0599`) — crates `tigr_sema`, `tigr_mir`, `tigr_span`

### E0500 — program too large

The program exceeds an implementation limit of the compiler (`docs/development/bootstrap/specifications/cli-diagnostics.md` §1 and
§4.1, SR-CB-007). The message is `program too large: more than <limit> <what>`. No identifier or
count of the compiler is ever wrapped or truncated: the conversions are checked, and crossing a limit
is this diagnostic, never wrong output and never a crash.

| Limit (`tigr_span::Limits::DEFAULT`) | Message ends with | Position |
|---|---|---|
| 4294967295 bytes in one source file | `bytes of source` | none (the whole file) |
| 4294967295 function instantiations | `function instantiations` | the call that requests one more (the `def` name for a function that is checked without a call) |
| 4294967295 functions in the MIR | `functions` | none (the whole program; see below) |
| 4294967295 string constants in the MIR | `string constants` | none (the whole program; see below) |
| 4294967295 blocks in one MIR function | `blocks in one function` | the function that crosses the limit: the name in its `def` header, or the default expression when the function evaluates a parameter default; none for the module body (the whole file) |
| 4294967295 locals in one MIR function (parameters, variables and temporaries) | `locals in one function` | as for blocks |
| 4294967295 files in one `SourceMap` | `files` | none (reported by the caller of `SourceMap::try_add_file`) |

The position follows `docs/development/bootstrap/specifications/cli-diagnostics.md` §1: "the construct that crosses the limit, or
position-less when it is the whole file". `tigr_span::LimitExceeded::span` carries it from the phase
to the driver. Open question (marked `SPEC-QUESTION(ONO-0052)` in `crates/tigr_mir/src/lower.rs`):
the limits on the functions and on the string constants of the whole MIR program are read as limits
that concern the whole file and are reported without a position; the other reading would be the call
or the literal that requests the first item beyond the limit.

Every other count of the analysis (names, parameters, functions, regions, default expressions) is
bounded by the number of source bytes, which is checked first; should such a count nevertheless not
fit, the analysis reports `more than 4294967295 items of one kind` and returns no program.

No realistic program reaches these limits, so no example is given. The negative tests pass a
`Limits` value with lowered limits to `tigr_sema::analyze_with_limits`, `tigr_mir::try_lower` and
`SourceMap::try_add_file` (`crates/tigr_sema/tests/limits.rs`, `crates/tigr_mir/tests/limits.rs`,
the unit tests of `tigr_span` and `tigr_sema`). The compiler always uses the default limits; no
command-line option changes them.

```
error[E0500]: program too large: more than 2 function instantiations
 --> main.tg:6:7
```

With the limit lowered to 6 items, `def f(a, b, c, d, e, g, h, i):` (eight locals) is reported at the
name of the function (unit test of `tigr_cli`):

```
error[E0500]: program too large: more than 6 locals in one function
 --> main.tg:1:5
```

## Driver and I/O (`E0900`–`E0999`) — crate `tigr_cli`

### E0900 — cannot read file

```
$ tigr check missing.tg
error[E0900]: cannot read file 'missing.tg': file not found
```

### E0901 — invalid command-line usage

Unknown command, unknown option (also on a planned command: `tigr build --bogus`), missing or
surplus argument, arguments to `version`/`help`/`capabilities`, `--diagnostic-format` given twice,
before the command word, without a value or with a value other than `human`/`json`.

```
$ tigr frobnicate
error[E0901]: unknown command 'frobnicate'
```

### E0902 — feature not implemented in this SDK version

A command family that is recognized but not implemented yet. It never pretends to succeed and
writes no output file. (`tigr build` also answers `E0902` if a code generator reports an operation
it does not implement; the Cranelift backend lowers every G1 operation, so no G1 program gets it.)

```
$ tigr test
error[E0902]: command 'test' is not implemented in this SDK version
```

### E0903 — no linker found

`tigr build`/`tigr run` found no usable linker: neither `TIGR_LINKER`, nor `ld`/`ld.lld` on
`PATH`, nor `<TIGR_TOOLCHAIN_ROOT>\mingw64\bin\ld` with `libkernel32.a` next to it. The message
lists every location tried, in order. Position-less; nothing is written
(diagnostics-and-cli §1, ADR-0009).

A linker is never looked up through the current directory: `TIGR_LINKER` and
`TIGR_TOOLCHAIN_ROOT` must be absolute paths, and entries of `PATH` that are not absolute (`.`,
an empty entry, `tools\bin`) are skipped. On Windows the linker must be an `.exe` file; a `.cmd`
or `.bat` file is refused. When `TIGR_LINKER` is set but unusable, nothing else is tried.

```
$ tigr build a.tg
error[E0903]: no linker found: tried ld and ld.lld in the absolute directories of PATH (not found); TIGR_TOOLCHAIN_ROOT (not set); install MinGW-w64 binutils or set TIGR_LINKER
$ TIGR_LINKER=tools\bin\ld.exe tigr build a.tg
error[E0903]: no linker found: TIGR_LINKER is set but unusable: tools\bin\ld.exe (not an absolute path)
```

### E0904 — link failed or the executable could not be written

The link step failed: the linker's own message is attached as a note (on one line). Or the
executable could not be created or replaced. Position-less; nothing is written and an existing
output file is left untouched (diagnostics-and-cli §1, ADR-0009).

```
$ tigr build a.tg -o no/such/dir/a.exe
error[E0904]: cannot write no/such/dir/a.exe: The system cannot find the path specified. (os error 3)
$ tigr build a.tg
error[E0904]: the link step failed (linker: C:\tools\bin\ld.exe)
  = note: ld.exe: cannot find -lkernel32
```

### E0905 — no such user module

`tigr check`/`tigr dev eval`/`tigr run`/`tigr build` resolve `import`/`from X import Y` for a
module that is not one of the builtin/stdlib names (`import_g1`'s dispatch list, e.g. `sys`,
`math`, `ed25519`) to a sibling `.tg` file. For an absolute import (`from X import Y`, no leading
dots) the search order is: next to the importing file, then next to the entry file, then —
only if neither of those has it — each directory listed in the `TIGR_PATH` environment variable,
in the order it lists them (first match wins). A relative import (`from .X import Y`) is
unaffected by `TIGR_PATH` and always resolves purely against the importing file's own package
directory, as before. Reported at the import statement when no such file exists in any of the
searched locations, or it cannot be read.

`TIGR_PATH` is an OS-path-separator-delimited list of directories (same convention as
`PATH`/`PYTHONPATH`/`NODE_PATH`: `;`-separated on Windows, `:`-separated elsewhere), meant for a
module that lives in a genuinely separate directory from both the importing file and the entry
file — e.g. a shared helper library used by several otherwise-unrelated `.tg` programs. It is
read once per invocation; unset or empty is a no-op (today's exact "next to the importing file,
then next to the entry file" behavior, unchanged). The error message names which locations were
actually tried, including every `TIGR_PATH` directory, so a bad or missing `TIGR_PATH` is
debuggable from the message alone:

```
$ tigr dev eval main.tg
error[E0905]: no module named 'helpers' (looked for 'helpers.tg' next to the importing file, next to the entry file; TIGR_PATH is not set)
$ TIGR_PATH=C:\libs tigr dev eval main.tg
error[E0905]: no module named 'helpers' (looked for 'helpers.tg' next to the importing file, next to the entry file, and in TIGR_PATH (C:\libs))
$ TIGR_PATH=C:\shared-libs tigr dev eval main.tg
# resolves 'helpers.tg' from C:\shared-libs, merged in exactly like a same-directory import
```

### E0906 — circular import

Module `a` imports `b` which (directly or transitively) imports `a` again. Reported once, at
the import statement that closes the cycle, naming the whole chain; never a hang or a stack
overflow.

```
$ tigr dev eval cyc_a.tg
error[E0906]: circular import: cyc_a.tg -> cyc_b.tg -> cyc_a.tg
```

### E0907 — a file defines a name and imports another thing under it

Every file has its own top-level namespace (ONO-0411): a function, class, exception or variable
that another file does not import is private to the file that defines it, so two files of one
program may use the same name for different things, under `tigr run` and `tigr build` alike. What
is left is a conflict *inside one file*: it defines a top-level name and also imports a different
thing under that name.

```
$ tigr run main.tg
error[E0907]: name 'clamp' is imported from 'a.tg' and also defined in 'main.tg'; a file cannot both define a name and import another module's (rename one, or import it under another name with 'as')
```

Diagnostics and uncaught-exception reports always show a name as it is written in the source.
(The loader still merges the files into one compilation unit; a name that more than one file binds
gets a private spelling per file, which is removed again wherever a name is shown.)

Not a collision:

- **The same name in two files.** `helper` defined in `a.tg` and in `b.tg`, `import math as m`
  in one file and `import json as m` in another, `from tls import connect` against `from
  websocket import connect`: each file sees its own. To use both in one file, import them under
  two aliases.

- **The same built-in import in several files.** `import random` (or `from random import
  randint`, or `import random as rng`) written in two libraries and in the entry file binds the
  same built-in module or member everywhere, so the bindings merge into one. Different aliases
  of one built-in (`import random as a_random` / `import random as b_random`) are different
  names and all keep working.
- **The same module file found at two paths.** A second file with the same file name and
  byte-identical content (the same `hexcodec.tg` copied into two library directories) is the
  same module: it is loaded once, and every import of either path refers to that one copy. The
  comparison is exact (a changed comment or line ending makes the files different, see
  `E0910`), and the file name must match too: identical content under two different file names
  is two modules, each with its own names.

### E0908 — namespace-style import of a user module not supported

A bare `import mymodule` (or a relative `from . import mymodule` / `from .. import mymodule`)
naming a user-defined module, not a builtin one. The multi-file loader merges a module's
definitions into the global scope directly; it has no namespace-object representation to bind
`mymodule` to, so `mymodule.thing` could never resolve correctly afterward. Use `from mymodule
import thing` instead.

```
$ tigr dev eval main.tg
error[E0908]: 'import helpers' is not supported for the user-defined module 'helpers' (no namespace-object support yet); use 'from helpers import <name>' instead
```

### E0909 — import names both a built-in module and a user file

`from X import ...` where `X` is a built-in module name (`random`, `time`, `binformat`, ...,
the reserved list in `crates/tigr_cli/src/modloader.rs`) and a file `X.tg` also exists in the
ordinary search locations (next to the importing file, next to the entry file, `TIGR_PATH`), and
the imported names do not settle which of the two is meant.

The rule for a reserved module name:

1. No `X.tg` in the search locations: the built-in module, as always.
2. `X.tg` exists: each imported name is looked at. A name that `X.tg` defines at its top level
   and the built-in does not provide selects the file. A name that `X.tg` does not define selects
   the built-in, so a program importing a real built-in keeps working whatever unrelated `X.tg`
   happens to be on the search path. A name that both provide is ambiguous.
3. If every name of the statement selects the file, the file is loaded like any other user
   module (`from binformat import encode_tag` with a `binformat.tg` that defines `encode_tag`).
   If every name selects the built-in, the statement is the built-in import. Otherwise (a name
   both provide, or one statement mixing names from each side) the statement is rejected with
   `E0909`, located at the import and naming the built-in module and the file's path.
4. `from X import *` loads the file when one exists (no dispatch built-in supports `import *`);
   for `typing` and the other deferred modules it stays the built-in.
5. A bare `import X` always means the built-in (a user module cannot be imported that way,
   `E0908`).

Two separate statements may therefore use both (`from random import randint` and `from random
import my_helper`), but the reliable fix is to rename the file: a user module should not share a
built-in module's name. "The built-in provides the name" is decided from a list of each
dispatch module's members kept in `modloader.rs` (`builtin_module_provides`); the deferred
modules (`typing`, `dataclasses`, `enum`, `tigr`, `std`, `threading`, `queue`, `concurrent`) are
taken to provide every name. A name that neither side provides goes to the built-in and gets
its usual diagnostic there (`E0390`).

```
$ tigr dev eval main.tg
error[E0909]: 'from random import ...' is ambiguous: 'random' is a built-in module and also the user module file 'C:\proj\random.tg' (both provide 'randint'); rename the file so that it does not share a built-in module's name
 --> main.tg:1:1
```

### E0910 — two different files with the same module file name collide

Two files with the same file name but different content were both loaded (each importer finds
the copy next to itself first) and define the same top-level names: typically a helper module
copied into two library directories whose copies have drifted apart. Reported once per pair of
files, with both paths and the first few shared names, instead of one `E0907` per name.
Byte-identical copies are not an error (they are loaded once, see `E0907`), and two files that
merely share a file name without sharing any top-level name (`pkg_a/util.tg`, `pkg_b/util.tg`)
load normally.

```
$ tigr dev eval main.tg
error[E0910]: two different files named 'hexcodec.tg' were loaded: 'C:\libs\zip\hexcodec.tg' and 'C:\libs\deflate\hexcodec.tg'; their contents differ and both define 'hex_char_to_nibble', 'hex_to_bytes', and 5 more. Keep one copy (identical copies are loaded once) or rename one of the modules
```

## Implementation limits (`E0500`–`E0599`)

### E0501 — stack frame too large for this target

The code generator needs a frame above one page (4096 bytes) for a function on a target where
stack probing is not implemented and tested. Never reported for Windows x64, the only target
`tigr build` compiles for today, so no command line produces it yet; the backend reports it for
the other object targets (`BackendErrorKind::FrameTooLarge`). It is position-less in this version
(the MIR records no span per function; the spec asks for the `def` name).

## Exit statuses of a compiled program

| Status | Meaning |
|---|---|
| 0 | the top-level statements completed |
| 1 | uncaught exception; last stderr line `<Type>: <message>` |
| 70 | trap; stderr `trap: <message>` and ` --> <path>:<line>:<column>`. A failed write to standard output is the trap `write to stdout failed`, located at the most recent `print` |
| 71 | failure inside the Tigr runtime; stderr `internal error: <message>`. Always a defect of Tigr (ADR-0009) |

Stack exhaustion is outside this table in G1: the platform ends the process (on Windows with status
`0xC00000FD`), with no report; no user code runs after it.
