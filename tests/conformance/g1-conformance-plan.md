# Tigr G1 Conformance Plan — QA input

Status: **approved input for QA** (ONO-0011, Chief Architect 2026-11-27). Each case tests a rule of
`name-resolution.md` (NR) or `type-system-g1.md` (TS); the "Rule:" line names the section.
These are specifications of fixtures, not fixtures: QA owns their conversion into `tigr-qa`.
When this plan was approved no Tigr semantic stage existed and no case had been run against one. The
bootstrap now has a semantic frontend and a reference evaluator (`tigr check`, `tigr dev eval`);
what has been run through them is stated where it applies (§5a). No case has been run as a native
executable: no backend exists yet (`tigr capabilities` reports `"codegen":false`).

Total: 173 cases — 70 run-to-completion, 76 compile-time rejections, 16 traps, 11 uncaught exceptions
(Revision 3 added seven rejections: `NR-40`, `NR-41`, `TY-98`–`TY-102`).
The Security Revision (ONO-0044) adds 15 case ids in §5a, outside the totals above: 3 `run`, 2
`reject` families, 7 `trap`, 1 operand-form variant family (`SEC-06`) and 2 `smoke` cases. It changes no
expectation of the 173 cases.

## 0. Decisions (approved 2026-11-27)

| # | Decision | Cases it fixes |
|---|---|---|
| C-1 | A trap exits with status 70 | every `trap` case in §5 (16) |
| C-2 | Contractual failure text: the whole first stderr line for traps (`trap: <message>`), the whole last stderr line for uncaught exceptions (`<Type>: <message>`, exit status 1); the location line is checked only for presence | all of §5 |
| C-3 | `print` writes LF on every platform; the harness compares bytes without newline normalisation | all `run` cases |
| C-4 | An `int` in a `float`-annotated slot is converted (semantics §11 item 8) | `TY-21`, `TY-22` |
| C-5 | Default expressions are evaluated at each call; a default that reads a variable reassigned later is **not** diagnosed (semantics §11 item 2) | `NR-31` |
| C-6 | An unannotated variable assigned `int` then `float` is rejected (`E0301`) | `TY-20`, `TY-44` |
| C-7 | A generic function that is never called is not type-checked | `TY-63` |
| C-8 | QA runs every `run` and `raise` case through CPython as well and compares, except the cases marked "differs from CPython by design" | — |
| C-9 | `reject` fixtures use `tigr check <file.tg>`; execution fixtures are compiled with `tigr build <file.tg> -o <path>` and the produced executable is run by the harness itself (`diagnostics-and-cli.md` §7.1) | all |
| C-10 | Results that depend on the platform `pow` are compared numerically in a separate target-oracle list (§6). Stack exhaustion has no guaranteed report or status in G1, so no case asserts one; the only status a case rules out after stack exhaustion is 71, which fails every case (C-16) | `TO-01` |
| C-11 | Security Revision (SR-CB-011, SR-CB-004). For every row of TS §8.1 and §8.2 there is at least one program that must trap or raise and at least one boundary program that must not (`SEC-05`, `SEC-07`, `SEC-08`); each is also run in every operand form (`SEC-06`). **Every execution case is run in every build profile the CLI offers and must produce the identical outcome** (stdout, first stderr line for traps, last stderr line for exceptions, exit status). A profile or backend for which a case was not run is reported as "not run", never as passed. (G1 CLI: one profile, the default of `tigr build`.) | the trap, exception and boundary programs: §5 and §5a; the profile rule: every execution case (§3, §4, §5, §5a, §6) |
| C-12 | Security Revision (SR-CB-013). The full location line ` --> <path>:<line>:<column>` is asserted in `SEC-09`–`SEC-11`, `SEC-14` and `SEC-15`, where `<path>` is exactly the path string the harness passed to `tigr build`. C-2 is unchanged for the cases of §5 | `SEC-09`–`SEC-11`, `SEC-14`, `SEC-15` |
| C-13 | Security Revision (SR-PY-019, SR-CB-015). A program with 99 indentation levels, 64 active instantiation keys and 199 of the 200 expression levels — the deepest file the `SEC-03` generator produces — passes through every compiler phase and every `dev` dump without a crash (`grammar.md` §4). The 200th expression level is outside this plan: it is shown by the implementation's own maximal-depth test (`grammar.md` §4) | `SEC-03` |
| C-14 | Security Revision (SR-RS-021). Bidirectional and invisible format characters in literals and comments are `E0002`; the escaped form is accepted | `SEC-01`, `SEC-02` |
| C-15 | Security Revision (lead ruling of ONO-0044). A failed write to stdout traps; the harness provides a mode that runs the executable with stdout connected to a pipe whose read end is already closed, and stderr captured normally | `SEC-14`, `SEC-15` |
| C-16 | ADR-0009 (`diagnostics-and-cli.md` §1, §7). A compiled program that ends with exit status 71 (`internal error: <message>`, a failure inside the Tigr runtime) fails the case, whatever the case's kind — including `smoke` cases, whose exit status is otherwise not compared. No case expects status 71 | every execution case (§3, §4, §5, §5a, §6) |
 fix/ONO-0050-mir-followups

## 1. How to read a case

- **Source** is the complete file. The 166 sources of Revision 2 (and the target-oracle source) were run through the parser (`tigr check`, bootstrap
  `0.1.0-dev`; the seven Revision 3 sources run through the same check since ONO-0013, and the semantic stages now reject them): each exits 0, i.e. every case — including the ones the semantic stages must reject — is
  syntactically valid Tigr 0.2.
- **`run`** cases: compile and run; expected exit status 0 and exactly the stdout shown. The stdout was
  produced by running the same file with CPython and is labelled **checked on CPython 3.11.0**
  (`python -I`, CR LF normalised to LF). Cases marked "differs from CPython by design" give the text
  required by the Tigr rule; the note says what CPython prints.
- **`reject`** cases: `tigr check` (and `tigr build`) must report exactly one error — or the number the
  case states — with the given code whose primary span starts on the given line, and exit 1. No
  executable is produced. "Exactly one" is meaningful: diagnostics that merely depend on the root error
  must be suppressed (NR §1).
- **`trap`** cases: compile with `tigr build`, run the executable; stdout as shown; stderr line 1 is
  `trap: <message>` (one line, escaped as TS §8.1 says), line 2 starts with ` --> ` and names the source
  path given to the compiler; exit status 70.
- **`raise`** cases (uncaught exception): stdout as shown; the **last** stderr line and the exit status 1
  are labelled checked on CPython 3.11.0 for the same file.
- The language baseline is Python 3.12, which is not installed on the build host. Every oracle-derived
  expectation here was checked on CPython 3.11.0 and must be re-checked on 3.12 by QA when it is available;
  the exception messages of §5 are the texts most likely to differ between versions.

## 2. Coverage

Diagnostic codes exercised by `reject` cases:

| Code | Cases |
|---|---|
| `E0200` | `NR-02`, `NR-27` |
| `E0201` | `NR-04`, `NR-06`, `NR-08`, `NR-10`, `NR-11`, `NR-24`, `NR-30`, `NR-35`, `NR-37`, `NR-40` |
| `E0202` | `NR-13`, `NR-15`, `NR-32`, `NR-39` |
| `E0203` | `NR-16`, `NR-17` |
| `E0204` | `NR-34` |
| `E0210` | `NR-20` |
| `E0220` | `NR-19` |
| `E0290` | `NR-21`, `NR-26`, `TY-71`, `TY-93`, `TY-99`, `TY-102` |
| `E0300` | `TY-41` |
| `E0301` | `TY-19`, `TY-20`, `TY-44`, `TY-69` |
| `E0302` | `TY-11`, `TY-30`, `TY-62`, `TY-64`, `TY-67`, `TY-70`, `TY-75`, `TY-77`, `TY-83`, `NR-41`, `TY-98` |
| `E0303` | `TY-35`, `SEC-04` |
| `E0304` | `TY-26`, `TY-27`, `TY-47`, `TY-86` |
| `E0305` | `TY-29` |
| `E0306` | `TY-31` |
| `E0307` | `TY-33` |
| `E0308` | `TY-23`, `TY-24`, `TY-61` |
| `E0309` | `TY-25` |
| `E0310` | `TY-17`, `TY-18` |
| `E0311` | `TY-15`, `TY-101` |
| `E0312` | `TY-92` |
| `E0320` | `TY-37`, `TY-38`, `TY-76`, `TY-78` |
| `E0321` | `TY-40` |
| `E0322` | `TY-34` |
| `E0390` | `TY-42`, `TY-72`, `TY-73`, `TY-74`, `TY-88`, `TY-94`, `TY-95`, `TY-96`, `TY-97`, `TY-100` |

Codes with no G1 case, and why: `E0211`–`E0214`, `E0230`, `E0240`–`E0242` (need imports, classes or
comprehensions, G2); `E0400`–`E0404` (ownership, G2); `E0500`, `E0501` (no realistic program reaches
the limits, and `E0501` is never reported for windows-x64: their negative tests use a test-only
build option of the implementation — a lowered limit for `E0500`, a target treated as non-probing
for `E0501` — `diagnostics-and-cli.md` §1; `SEC-13` only
names `E0501` as an allowed outcome on other targets); `E0903`, `E0904` (they depend on the linker of
the host, not on the source file: their negative tests are driver tests of the implementation).
`E0290`/`E0390` are sampled, not enumerated: QA adds one case per row of TS §12.1. The lexical code
`E0002` of `SEC-01` is outside this table, which starts at the semantic codes.

Rules without a case here, to be covered when their statements are enabled (G2): NR §3.1; NR §4.3 for
`try`, `with`, `match`, walrus; NR §8 visibility.

Suggested fixture layout: one directory per case id containing `main.tg` and an `expect` file with the
fields `kind`, `stdout`, `exit`, `code`, `line`, `stderr_first`, `stderr_last`.

## 3. Name resolution and definite assignment

### NR-01 — G1 reference program: builtin, module function, generic call
Rule: NR 2.2, TS 5.2
```python
def add(a, b):
    return a + b

print(add(20, 22))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
42
```

### NR-02 — undefined name
Rule: NR 2.2
```python
x = 1
print(y)
```
Expect: compile error `E0200`, primary span on line 2; exactly one error; nothing is compiled.

### NR-03 — assigned in both branches, read after
Rule: NR 4.3 (if)
```python
c = 3
if c > 2:
    label = "big"
else:
    label = "small"
print(label)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
big
```

### NR-04 — assigned in one branch only
Rule: NR 4.3 (if)
```python
c = 3
if c > 2:
    label = "big"
print(label)
```
Expect: compile error `E0201`, primary span on line 4; exactly one error; nothing is compiled.

### NR-05 — assigned before the loop, updated inside, read after
Rule: NR 4.3 (while)
```python
n = 0
i = 0
while i < 4:
    n = n + i
    i += 1
print(n, i)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
6 4
```

### NR-06 — loop variable read after a loop that may run zero times
Rule: NR 4.3 (for)
```python
for i in range(3):
    pass
print(i)
```
Expect: compile error `E0201`, primary span on line 3; exactly one error; nothing is compiled.

### NR-07 — loop variable also assigned before the loop
Rule: NR 4.3 (for)
```python
i = -1
for i in range(3):
    pass
print(i)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
2
```

### NR-08 — assigned only in a while body
Rule: NR 4.3 (while)
```python
k = 0
while k < 2:
    last = k
    k += 1
print(last)
```
Expect: compile error `E0201`, primary span on line 5; exactly one error; nothing is compiled.

### NR-09 — `while True` exits only through `break`
Rule: NR 4.1 (literal True), 4.3 (break)
```python
n = 0
while True:
    n += 1
    seen = n
    if n == 3:
        break
print(seen)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3
```

### NR-10 — assignment after the `break` is not on the exit path
Rule: NR 4.3 (break)
```python
n = 0
while True:
    n += 1
    if n == 3:
        break
    seen = n
print(seen)
```
Expect: compile error `E0201`, primary span on line 7; exactly one error; nothing is compiled.

### NR-11 — a name assigned in a function is local everywhere in it (Python: UnboundLocalError)
Rule: NR 2.2 (local by assignment), 4.5
```python
x = 1

def f():
    print(x)
    x = 2

f()
```
Expect: compile error `E0201`, primary span on line 4; exactly one error; nothing is compiled.

### NR-12 — function reads a module variable assigned before the call
Rule: NR 4.4
```python
def area():
    return width * 2

width = 21
print(area())
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
42
```

### NR-13 — function used before the module variable it reads is assigned (Python: NameError at the call)
Rule: NR 4.4
```python
def area():
    return width * 2

print(area())
width = 21
```
Expect: compile error `E0202`, primary span on line 4; exactly one error; nothing is compiled.

### NR-14 — callee defined later in the file but before the first call
Rule: NR 4.4
```python
def f():
    return g() + 1

def g():
    return 41

print(f())
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
42
```

### NR-15 — call happens before the `def` of a function it needs has executed
Rule: NR 4.4
```python
def f():
    return g() + 1

print(f())

def g():
    return 41
```
Expect: compile error `E0202`, primary span on line 4; exactly one error; nothing is compiled.

### NR-16 — a `def` name bound twice
Rule: NR 5
```python
def f():
    return 1

def f():
    return 2

print(f())
```
Expect: compile error `E0203`, primary span on line 4; exactly one error; nothing is compiled.

### NR-17 — a `def` name rebound by assignment
Rule: NR 5
```python
def f():
    return 1

f = 5
print(f)
```
Expect: compile error `E0203`, primary span on line 4; exactly one error; nothing is compiled.

### NR-18 — a variable may shadow a builtin, as in Python
Rule: NR 7.3
```python
max = 3
print(max)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3
```

### NR-19 — Python builtin that Tigr never provides
Rule: NR 7.2
```python
print(eval("1"))
```
Expect: compile error `E0220`, primary span on line 1; exactly one error; nothing is compiled.

### NR-20 — module that does not exist
Rule: NR 6
```python
import numpy
```
Expect: compile error `E0210`, primary span on line 1; exactly one error; nothing is compiled.
Note: Unknown absolute module (NR 6.1); primary span: the module name.

### NR-21 — known module, imports not available in G1
Rule: NR 6 (G1)
```python
import sys
```
Expect: compile error `E0290`, primary span on line 1; exactly one error; nothing is compiled.
Note: Known module (alias table, NR 6.1); primary span: the module name. `import std`, `import tigr` and relative imports are `E0290` as well.

### NR-22 — `__name__` in the root module
Rule: NR 7.4
```python
def main():
    print("main")

if __name__ == "__main__":
    main()
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
main
```

### NR-23 — a branch that returns does not reach the merge
Rule: NR 4.3 (return)
```python
def pick(c):
    if c:
        return 0
    else:
        x = 5
    return x

print(pick(True), pick(False))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0 5
```

### NR-24 — augmented assignment reads the name first
Rule: NR 4.3 (augmented)
```python
count = 0

def bump():
    count += 1

bump()
```
Expect: compile error `E0201`, primary span on line 4; exactly one error; nothing is compiled.

### NR-25 — parameters are assigned on entry and may be reassigned
Rule: NR 3
```python
def clamp(n):
    if n < 0:
        n = 0
    return n

print(clamp(-5), clamp(7))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0 7
```

### NR-26 — conditionally defined nested function is not supported
Rule: NR 2.5 (a `def` directly in a function body is a non-escaping closure since ONO-0325; one
nested in a compound statement of the function is still rejected)
```python
def outer(c):
    if c:
        def inner():
            return 1
    return 0

print(outer(True))
```
Expect: compile error `E0290`, primary span on line 3; exactly one error; nothing is compiled.

### NR-27 — name resolution runs on every function body, called or not
Rule: NR 2.2, TS 5.2
```python
def unused(a):
    return a + missing

print(1)
```
Expect: compile error `E0200`, primary span on line 2; exactly one error; nothing is compiled.

### NR-28 — assignment before `continue` reaches the loop exit
Rule: NR 4.3 (continue)
```python
i = 0
last = 0
while i < 3:
    i += 1
    last = i
    if i == 2:
        continue
print(last)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3
```

### NR-29 — `x: T` declares the type and assigns nothing
Rule: NR 3 (bare annotation)
```python
total: int
total = 4
print(total)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
4
```

### NR-30 — bare annotation does not assign
Rule: NR 3 (bare annotation)
```python
total: int
print(total)
```
Expect: compile error `E0201`, primary span on line 2; exactly one error; nothing is compiled.

### NR-31 — default expression is evaluated at each call
Rule: NR 4.4 (defaults), semantics 11 item 2
```python
n = 5

def f(a, b=n):
    return a + b

print(f(1))
n = 7
print(f(1))
```
Expect: exit 0 — **differs from CPython by design**; stdout:
```text
6
8
```
Note: CPython prints `6` twice (default evaluated once). Semantics 11 item 2; no diagnostic is issued for a default that reads a variable reassigned later (decision C-5).

### NR-32 — default expression needs a module variable not yet assigned at the call
Rule: NR 4.4 (defaults)
```python
def f(a, b=n):
    return a + b

print(f(1))
n = 7
```
Expect: compile error `E0202`, primary span on line 4; exactly one error; nothing is compiled.

### NR-33 — underscore names are ordinary inside their own module
Rule: NR 8
```python
_limit = 3

def _helper(n):
    return n < _limit

print(_helper(2))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
True
```

### NR-34 — `__name__` is a constant
Rule: NR 7.4
```python
__name__ = "x"
```
Expect: compile error `E0204`, primary span on line 1; exactly one error; nothing is compiled.

### NR-35 — `elif` chain without `else` leaves a path unassigned
Rule: NR 4.3 (if/elif)
```python
v = 2
if v == 1:
    s = "one"
elif v == 2:
    s = "two"
print(s)
```
Expect: compile error `E0201`, primary span on line 6; exactly one error; nothing is compiled.

### NR-36 — code after `return` is not an error and is not flow-checked
Rule: NR 4.1 (unreachable)
```python
def f():
    return 1
    print(never_assigned_local)
    never_assigned_local = 0

print(f())
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1
```

### NR-37 — a bare annotation makes the name local and shadows the module variable (Python: UnboundLocalError)
Rule: NR 2.2, 3 (bare annotation declares)
```python
x = 1

def f():
    print(x)
    x: int

f()
```
Expect: compile error `E0201`, primary span on line 4; exactly one error; nothing is compiled.

### NR-38 — operands that cannot be evaluated are not reads for definite assignment
Rule: NR 4.1 (expression edges, constant conditions)
```python
x: bool
y: int
print(False and x)
print(True or x)
print(1 if True else y)
assert True, y
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
False
True
1
```
Note: Each skipped operand is still resolved and type-checked.

### NR-39 — two missing bindings give two E0202 on the same reference
Rule: NR 4.4 (emission)
```python
def f():
    return a + b

print(f())
a = 1
b = 2
```
Expect: compile error `E0202`, primary span on line 4; exactly 2 errors (see note); nothing is compiled.
Note: Exactly two errors, both `E0202` with primary span on `f` in line 4: first the one for `a` (bound at line 5), then the one for `b` (line 6). No typing diagnostic (root-cause rule).

### NR-40 — `assert False` does not end a path for definite assignment
Rule: NR 4.1 (`assert`), 4.3 (Revision 3, ruling R10)
```python
x: int
assert False
print(x)
```
Expect: compile error `E0201`, primary span on line 3; exactly one error; nothing is compiled.
Note: CPython raises `AssertionError` at line 2 and never reads `x`; Tigr rejects the program at compile time by design.

### NR-41 — unreachable code is fully type-checked, independently of earlier checks
Rule: NR 4.1 (unreachable code), TS 5.2 (Revision 3, ruling R8)
```python
def identity(x):
    return x

if False:
    y = identity(1) + "a"
```
Expect: compile error `E0302`, primary span on line 5; exactly one error; nothing is compiled.
Note: The result is the same with `print(identity(1))` inserted before the `if` (the key already exists). CPython runs the file without output.

## 4. Types, inference, operators, printing

### TY-01 — literals and their printed form
Rule: TS 3, 9
```python
print(1, 1.5, True, None, "s")
print(0x10, 0b101, 0o17, 1_000)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1 1.5 True None s
16 5 15 1000
```

### TY-02 — int/float mixing, true division, floor division and modulo on ints
Rule: TS 6.1, 6.2
```python
print(1 + 2.0, 7 / 2, 6 / 3, 7 // 2, -7 // 2, 7 // -2)
print(7 % 2, -7 % 2, 7 % -2, -7 % -2, 6 % -3)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3.0 3.5 2.0 3 -4 -4
1 1 -1 -1 0
```

### TY-03 — floor division and modulo on floats follow CPython's algorithm
Rule: TS 6.2 (float)
```python
print(7.5 // 2, -7.5 // 2, 7.5 % -2, -7.5 % 2)
print(1.0 // 0.1, 1.0 % 0.1, 6.0 % -3.0, 7 // 2.0)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3.0 -4.0 -0.5 0.5
9.0 0.09999999999999995 -0.0 3.0
```

### TY-04 — power: int, literal negative exponent, exactly representable float results, precedence
Rule: TS 6.3
```python
print(2 ** 10, 2 ** -1, 4 ** 0.5, (-2) ** 3, 0 ** 0)
print(2 ** 3 ** 2, -2 ** 2, 10 ** -2, 2.0 ** 3, (-2.0) ** -3)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1024 0.5 2.0 -8 1
512 -4 0.01 8.0 -0.125
```

### TY-05 — chained comparison: operands evaluated at most once, short-circuit
Rule: TS 6.5 (chains)
```python
def t(n):
    print(n, end=" ")
    return n

print(t(1) < t(0) < t(5))
print(t(1) < t(2) < t(3))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1 0 False
1 2 3 True
```

### TY-06 — int/float comparison is mathematically exact
Rule: TS 6.5 (exact int/float)
```python
big = 9007199254740993
print(big == 9007199254740992.0, big > 9007199254740992.0, big < 9007199254740994.0)
print(1 < 1.5, 2 == 2.0, True == 1, 1 < 1e999)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
False True True
True True True True
```

### TY-07 — `and`/`or` return an operand
Rule: TS 6.6
```python
print(0 or 5, 3 and 0, 2 and 7, 0.0 or 1.5, "" or "d", "a" and "b")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
5 0 7 1.5 d b
```

### TY-08 — truth value of each G1 type
Rule: TS 6.6 (truthiness)
```python
nan = 1e999 - 1e999
if not 0: print("0 false")
if not 0.0: print("0.0 false")
if not -0.0: print("-0.0 false")
if nan: print("nan true")
if not "": print("empty false")
if "0": print("'0' true")
if not None: print("None false")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0 false
0.0 false
-0.0 false
nan true
empty false
'0' true
None false
```

### TY-09 — bool in arithmetic is an int; bitwise on two bools stays bool
Rule: TS 6.1 (bool)
```python
print(True + True, True * 3, True / 2, -True, ~False)
print(True & False, True | False, True ^ True, True & 1)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
2 3 0.5 -1 -1
False True False 1
```

### TY-10 — one generic function, three instantiations
Rule: TS 5.2
```python
def add(a, b):
    return a + b

print(add(1, 2), add(1.5, 2), add(1, 2.5))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3 3.5 3.5
```

### TY-11 — error inside an instantiation: primary span in the body, call site as label
Rule: TS 5.6
```python
def add(a, b):
    return a + b

print(add(1, 2))
print(add(1, "x"))
```
Expect: compile error `E0302`, primary span on line 2; exactly one error; nothing is compiled.
Note: Required label: line 5 (`called here as add(a: int, b: str)`). Reported once even if several call sites produce the same instantiation.

### TY-12 — identity instantiated for str, int, None, bool
Rule: TS 5.2
```python
def ident(x):
    return x

print(ident("a"), ident(1), ident(None), ident(True))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
a 1 None True
```

### TY-13 — recursive generic function: return type from the non-recursive return
Rule: TS 5.4
```python
def fact(n):
    if n <= 1:
        return 1
    return n * fact(n - 1)

print(fact(20))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
2432902008176640000
```

### TY-14 — mutual recursion without annotations
Rule: TS 5.4
```python
def is_even(n):
    if n == 0:
        return True
    return is_odd(n - 1)

def is_odd(n):
    if n == 0:
        return False
    return is_even(n - 1)

print(is_even(10), is_odd(7))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
True True
```

### TY-15 — every return depends on the recursion
Rule: TS 5.4
```python
def loop(n):
    return loop(n - 1)

print(loop(3))
```
Expect: compile error `E0311`, primary span on line 1; exactly one error; nothing is compiled.

### TY-16 — a return annotation makes any recursion checkable in one pass
Rule: TS 5.4
```python
def depth(n) -> int:
    return depth(n - 1) + 1 if n > 0 else 0

print(depth(5))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
5
```

### TY-17 — inferred return type differs between paths (Python would return either)
Rule: TS 5.3
```python
def half(n):
    if n % 2 == 0:
        return n // 2
    return n / 2

print(half(4))
```
Expect: compile error `E0310`, primary span on line 4; exactly one error; nothing is compiled.

### TY-18 — one path returns a value, another falls off the end (Python: None)
Rule: TS 5.3
```python
def first_positive(a, b):
    if a > 0:
        return a
    if b > 0:
        return b

print(first_positive(1, 2))
```
Expect: compile error `E0310`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the `def` name (the implicit `return None` has no token).

### TY-19 — one static type per variable
Rule: TS 4
```python
x = 1
x = "a"
print(x)
```
Expect: compile error `E0301`, primary span on line 2; exactly one error; nothing is compiled.

### TY-20 — int accumulator updated with a float (Python habit `total = 0`)
Rule: TS 4
```python
total = 0
for i in range(3):
    total += 0.5
print(total)
```
Expect: compile error `E0301`, primary span on line 3; exactly one error; nothing is compiled.
Note: Message must suggest `total = 0.0` or `total: float = 0`.

### TY-21 — `float` annotation converts an int
Rule: TS 4 (annotated slot), semantics 11 item 8
```python
total: float = 0
for i in range(2):
    total += 1
print(total)
x: float = 1
print(x)
```
Expect: exit 0 — **differs from CPython by design**; stdout:
```text
2.0
1.0
```
Note: CPython prints `2` and `1` (annotations are not enforced). Semantics 11 item 8.

### TY-22 — int argument for a `float` parameter is converted
Rule: TS 5.1 (annotated parameter)
```python
def double(r: float) -> float:
    return r * 2

print(double(2))
```
Expect: exit 0 — **differs from CPython by design**; stdout:
```text
4.0
```
Note: CPython prints `4`. Semantics 11 item 8.

### TY-23 — float into an int-annotated variable
Rule: TS 4
```python
x: int = 2.5
```
Expect: compile error `E0308`, primary span on line 1; exactly one error; nothing is compiled.

### TY-24 — float argument for an int parameter
Rule: TS 5.1
```python
def f(n: int) -> int:
    return n

print(f(1.5))
```
Expect: compile error `E0308`, primary span on line 4; exactly one error; nothing is compiled.

### TY-25 — return value does not match the declared type
Rule: TS 5.3
```python
def f() -> int:
    return 1.5

print(f())
```
Expect: compile error `E0309`, primary span on line 2; exactly one error; nothing is compiled.

### TY-26 — conditional expression with int and float branches
Rule: TS 6.7
```python
c = True
x = 1 if c else 2.5
print(x)
```
Expect: compile error `E0304`, primary span on line 2; exactly one error; nothing is compiled.

### TY-27 — `or` with operands of different types used as a value
Rule: TS 6.6
```python
a = 0
y = a or 2.5
print(y)
```
Expect: compile error `E0304`, primary span on line 2; exactly one error; nothing is compiled.

### TY-28 — mixed operand types are fine where only the truth value is used
Rule: TS 6.6 (boolean context)
```python
n = 3
flag = True
name = "x"
if n and flag and name:
    print("all true")
while n and not flag:
    n -= 1
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
all true
```

### TY-29 — equality between unrelated types (Python: always False)
Rule: TS 6.5
```python
print(1 == "a")
```
Expect: compile error `E0305`, primary span on line 1; exactly one error; nothing is compiled.

### TY-30 — ordering between unrelated types (Python: TypeError)
Rule: TS 6.5
```python
print(1 < "a")
```
Expect: compile error `E0302`, primary span on line 1; exactly one error; nothing is compiled.

### TY-31 — identity test on numbers
Rule: TS 6.5 (is)
```python
a = 1000
b = 999 + 1
print(a is b)
```
Expect: compile error `E0306`, primary span on line 3; exactly one error; nothing is compiled.

### TY-32 — `is None` / `is not None` are decided by the static type
Rule: TS 6.5 (is None)
```python
def nothing():
    pass

r = nothing()
n = 5
print(r is None, r is not None, n is None, n is not None)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
True False False True
```

### TY-33 — a function has no useful truth value (Python: always true)
Rule: TS 6.6 (truthiness)
```python
def ready():
    return False

if ready:
    print("go")
```
Expect: compile error `E0307`, primary span on line 4; exactly one error; nothing is compiled.

### TY-34 — a function value cannot be printed (Python prints an address)
Rule: TS 9
```python
def f():
    return 1

print(f)
```
Expect: compile error `E0322`, primary span on line 4; exactly one error; nothing is compiled.

### TY-35 — int literal outside 64 bits
Rule: TS 3
```python
x = 9223372036854775808
```
Expect: compile error `E0303`, primary span on line 1; exactly one error; nothing is compiled.

### TY-36 — extreme int literals
Rule: TS 3
```python
print(9223372036854775807, -9223372036854775808)
print(-9223372036854775807 - 1, 9223372036854775806 + 1)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
9223372036854775807 -9223372036854775808
-9223372036854775808 9223372036854775807
```

### TY-37 — missing argument
Rule: TS 5.1
```python
def add(a, b):
    return a + b

print(add(1))
```
Expect: compile error `E0320`, primary span on line 4; exactly one error; nothing is compiled.

### TY-38 — unexpected keyword argument
Rule: TS 5.1
```python
def add(a, b):
    return a + b

print(add(1, c=2))
```
Expect: compile error `E0320`, primary span on line 4; exactly one error; nothing is compiled.

### TY-39 — defaults, keyword arguments, keyword-only parameter
Rule: TS 5.1
```python
def f(a, b=2, *, c=3):
    return a * 100 + b * 10 + c

print(f(1), f(1, 5), f(1, c=9), f(b=4, a=2))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
123 153 129 243
```

### TY-40 — calling a non-function
Rule: TS 5.7
```python
x = 1
x()
```
Expect: compile error `E0321`, primary span on line 2; exactly one error; nothing is compiled.

### TY-41 — annotation that is not a type
Rule: TS 2
```python
n = 3
x: n = 1
```
Expect: compile error `E0300`, primary span on line 2; exactly one error; nothing is compiled.

### TY-42 — operation defined in Python and planned, but not in G1
Rule: TS 12
```python
print("a" + "b")
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the whole operation `"a" + "b"` (deferred `str` overload, TS 6 precedence rule 1).

### TY-43 — augmented assignments that keep the variable's type
Rule: TS 4 (augmented)
```python
i = 7
i //= 2
i **= 2
i %= 5
i <<= 3
f = 1.5
f /= 2
f += 1
print(i, f)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
32 1.75
```

### TY-44 — `/=` on an int variable (`/` always gives float)
Rule: TS 4 (augmented)
```python
i = 7
i /= 2
print(i)
```
Expect: compile error `E0301`, primary span on line 2; exactly one error; nothing is compiled.
Note: Message must suggest `//=`.

### TY-45 — conversions
Rule: TS 7.1
```python
print(int(2.9), int(-2.9), int(True), float(7), bool(0.0), bool(-1))
print(int(), float(), bool(), float(True), int(-0.5))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
2 -2 1 7.0 False True
0 0.0 False 1.0 0
```

### TY-46 — abs, min, max
Rule: TS 7.2
```python
nan = 1e999 - 1e999
print(abs(-5), abs(-2.5), abs(True), min(2, 1, 3), max(1.5, 2.5))
print(max(nan, 1.0), max(1.0, nan), min(0.0, -0.0), min(-0.0, 0.0))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
5 2.5 1 1 2.5
nan 1.0 0.0 -0.0
```

### TY-47 — min/max with int and float arguments (result type would depend on values)
Rule: TS 7.2
```python
print(max(1, 2.5))
```
Expect: compile error `E0304`, primary span on line 1; exactly one error; nothing is compiled.

### TY-48 — range forms
Rule: TS 7.3
```python
for i in range(3):
    print(i, end=" ")
for i in range(5, 0, -2):
    print(i, end=" ")
for i in range(2, 2):
    print(i, end=" ")
print()
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0 1 2 5 3 1 
```

### TY-49 — assigning the loop variable does not change the iteration
Rule: TS 7.3
```python
n = 0
i = -1
for i in range(3):
    i = 10
    n += 1
print(n, i)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
3 10
```

### TY-50 — function passed as an argument: instantiated per function
Rule: TS 5.7
```python
def twice(f, x):
    return f(f(x))

def inc(n):
    return n + 1

def half(n):
    return n / 2

print(twice(inc, 5), twice(half, 5))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
7 1.25
```

### TY-51 — evaluation order: operands and arguments left to right
Rule: TS 6.8
```python
def t(n):
    print(n, end=" ")
    return n

x = t(1) + t(2) * t(3)
print()

def g(a, b):
    return a

g(b=t(1), a=t(2))
print()
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1 2 3 
1 2 
```

### TY-52 — bitwise and shifts
Rule: TS 6.4
```python
print(5 & 3, 5 | 3, 5 ^ 3, ~5, -5 & 3)
print(1 << 62, -1 >> 70, 5 >> 1, -5 >> 1, 1 >> 64)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1 7 6 -6 3
4611686018427387904 -1 2 -3 0
```

### TY-53 — a function without `return` returns None
Rule: TS 5.3
```python
def f():
    pass

def g():
    return

print(f(), g())
print(print("x"))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
None None
x
None
```

### TY-54 — float formatting: shortest round-trip, CPython layout
Rule: TS 9.2
```python
print(0.1 + 0.2, 1 / 3, 100.0, 2.5, 1.1 * 1.1)
print(1e15, 1e16, 9999999999999998.0, 1e22, 123456789012345678.0)
print(0.0001, 0.00001, 0.00012345, 1e-7)
print(5e-324, 1.7976931348623157e308, 9007199254740993.0, 2.0 ** 63)
print(0.0, -0.0, 3.0, -1.5e-10)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0.30000000000000004 0.3333333333333333 100.0 2.5 1.2100000000000002
1000000000000000.0 1e+16 9999999999999998.0 1e+22 1.2345678901234568e+17
0.0001 1e-05 0.00012345 1e-07
5e-324 1.7976931348623157e+308 9007199254740992.0 9.223372036854776e+18
0.0 -0.0 3.0 -1.5e-10
```

### TY-55 — inf and nan
Rule: TS 9.2
```python
inf = 1e999
print(inf, -inf, inf - inf, -(inf - inf), 1e-999)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
inf -inf nan nan 0.0
```

### TY-56 — print: no arguments, sep, end
Rule: TS 9.1
```python
print()
print("a", "b", sep="")
print(1, 2, 3, sep=", ", end=".\n")
print(True, None, 1.0, "x y")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text

ab
1, 2, 3.
True None 1.0 x y
```
(stdout is exactly `'\nab\n1, 2, 3.\nTrue None 1.0 x y\n'`.)

### TY-57 — int / int is the correctly rounded quotient, not float(a) / float(b)
Rule: TS 6.2 (int / int)
```python
print(4813907391681975675 / 6009884435798102114)
print((2 ** 62 + 1) / 3, 1 / 3, -7 / 2)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0.8009983291871231
1.5372286728091292e+18 0.3333333333333333 -3.5
```

### TY-58 — int operand is converted to the nearest float
Rule: TS 6.1
```python
print(9007199254740993 + 0.0, 9223372036854775807 * 1.0, float(9007199254740993))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
9007199254740992.0 9.223372036854776e+18 9007199254740992.0
```

### TY-59 — str values: assignment, passing, equality, truthiness
Rule: TS 2 (str)
```python
def pick(flag, a, b):
    if flag:
        return a
    return b

s = pick(True, "yes", "no")
print(s, s == "yes", s != "yes", not s)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
yes True False False
```

### TY-60 — an omitted unannotated parameter takes the type of its default
Rule: TS 5.1 (default on unannotated parameter)
```python
def scale(x, k=2):
    return x * k

print(scale(3), scale(3, 1.5), scale(1.5))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
6 4.5 3.0
```

### TY-61 — bool into an int-annotated variable (Python would print True)
Rule: TS 4 (no bool to int conversion)
```python
y: int = True
print(y)
```
Expect: compile error `E0308`, primary span on line 1; exactly one error; nothing is compiled.

### TY-62 — None in arithmetic
Rule: TS 6.1
```python
x = print(1) + 1
```
Expect: compile error `E0302`, primary span on line 1; exactly one error; nothing is compiled.

### TY-63 — a generic function that is never called is not type-checked
Rule: TS 5.2
```python
def never_called(a, b):
    return a - "x" + b

print("ok")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
ok
```
Note: A generic body gets name resolution and definite assignment only, until it is instantiated.

### TY-64 — a fully annotated function is checked even when never called
Rule: TS 5.2
```python
def never_called(a: int, b: str):
    return a + b

print("ok")
```
Expect: compile error `E0302`, primary span on line 2; exactly one error; nothing is compiled.

### TY-65 — comparison results
Rule: TS 6.5
```python
print(1 < 2, 1 == 1.0, 2 >= 3, 1 != 1, "a" == "a", None == None)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
True True False False True True
```

### TY-66 — conditional expression evaluates one branch
Rule: TS 6.7
```python
def t(n):
    print("eval", n)
    return n

print(t(1) if True else t(2))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
eval 1
1
```

### TY-67 — error two calls deep: primary span in the innermost body
Rule: TS 5.6
```python
def inner(a, b):
    return a - b

def outer(x):
    return inner(x, "one")

print(outer(1))
```
Expect: compile error `E0302`, primary span on line 2; exactly one error; nothing is compiled.
Note: Required labels, in this order: line 5 (`inner(a: int, b: str)`), line 7 (`outer(x: int)`).

### TY-68 — assert that holds; the message is not evaluated
Rule: TS 10
```python
def msg():
    print("evaluated")
    return "m"

assert 1 + 1 == 2, msg()
print("ok")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
ok
```

### TY-69 — one static type per variable applies to function values
Rule: TS 5.7
```python
def inc(n):
    return n + 1

def dec(n):
    return n - 1

op = inc
op = dec
print(op(1))
```
Expect: compile error `E0301`, primary span on line 8; exactly one error; nothing is compiled.

### TY-70 — unsupported operand in a monomorphic expression
Rule: TS 6.1
```python
print(1 + "a")
```
Expect: compile error `E0302`, primary span on line 1; exactly one error; nothing is compiled.

### TY-71 — tuple (G2) in a return
Rule: TS 12
```python
def pair():
    return 1, 2

print(pair())
```
Expect: compile error `E0290`, primary span on line 2; exactly one error; nothing is compiled.

### TY-72 — `for` over something that is not `range(...)` in G1
Rule: TS 7.3
```python
for ch in "abc":
    print(ch)
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the iterable expression `"abc"`.

### TY-73 — `range` shadowed by a user function is not the builtin
Rule: TS 7.3, NR 7.3
```python
def range(n):
    return n

for i in range(2):
    print(i)
```
Expect: compile error `E0390`, primary span on line 4; exactly one error; nothing is compiled.
Note: Primary span: the iterable expression `range(2)`.

### TY-74 — a builtin used as a value
Rule: TS 5.7, 7
```python
p = print
p(1)
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the name `print`. Exactly one error (the call `p(1)` depends on it).

### TY-75 — wrong type for a builtin keyword argument
Rule: TS 7 (builtin operand type)
```python
print(1, sep=2)
```
Expect: compile error `E0302`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the argument `2`.

### TY-76 — builtin called with too few arguments
Rule: TS 7 (builtin arity)
```python
print(abs())
```
Expect: compile error `E0320`, primary span on line 1; exactly one error; nothing is compiled.

### TY-77 — builtin argument of a type it does not accept
Rule: TS 7 (builtin operand type)
```python
print(float(None))
```
Expect: compile error `E0302`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the argument `None`.

### TY-78 — `range` takes no keyword arguments
Rule: TS 7, 7.3 (builtin keywords)
```python
for i in range(stop=1):
    print(i)
```
Expect: compile error `E0320`, primary span on line 1; exactly one error; nothing is compiled.

### TY-79 — exact zero quotient keeps the sign; infinities bound the integers
Rule: TS 6.2 (sign of zero), 6.5 (infinities)
```python
print(0 / -1, 1 < 1e999, -1e999 < 1, 0 == -0.0)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
-0.0 True True True
```

### TY-80 — two equally near shortest candidates: the even final digit wins
Rule: TS 9.2 rule F (tie)
```python
print(1000000000000000.25)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
1000000000000000.2
```

### TY-81 — magnitude 2^63 under unary minus in another radix, with separators and parentheses
Rule: TS 3
```python
print(-(0x8000_0000_0000_0000))
print(-0b1000000000000000000000000000000000000000000000000000000000000000)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
-9223372036854775808
-9223372036854775808
```

### TY-82 — `is None` does not eliminate its operand
Rule: TS 6.5 (identity operands are evaluated)
```python
print(print("side effect") is None)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
side effect
True
```

### TY-83 — an error behind a recursive call into a not-yet-known return type is still reported
Rule: TS 5.4 (worklist; annotated body stays pending)
```python
def f(n):
    if n == 0:
        return 1
    return g(n - 1)

def g(n: int) -> int:
    return f(n) + "x"

print(f(2))
```
Expect: compile error `E0302`, primary span on line 7; exactly one error; nothing is compiled.
Note: Required labels: line 4 (`g(n: int)`), line 9 (`f(n: int)`).

### TY-84 — assigning an int to a float-annotated parameter converts
Rule: TS 4 (assignment to an annotated parameter)
```python
def f(x: float) -> float:
    x = 1
    return x

print(f(2))
```
Expect: exit 0 — **differs from CPython by design**; stdout:
```text
1.0
```
Note: CPython prints `1`. Semantics 11 item 8.

### TY-85 — a float-annotated `for` target receives converted values
Rule: TS 4, 7.3 (annotated loop target)
```python
i: float = 0
for i in range(2):
    print(i)
```
Expect: exit 0 — **differs from CPython by design**; stdout:
```text
0.0
1.0
```
Note: CPython prints `0` and `1`. Semantics 11 item 8.

### TY-86 — conditional expression with different branch types is rejected even as a condition
Rule: TS 6.7 (every context)
```python
c = True
if 1 if c else 0.0:
    print("yes")
```
Expect: compile error `E0304`, primary span on line 2; exactly one error; nothing is compiled.

### TY-87 — operand selection and conditional expression on str
Rule: TS 2 (str in type-independent forms)
```python
name = ""
print(name or "default")
print("a" if name else "b")
print(name is None, name is not None)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
default
b
False True
```

### TY-88 — unsupported annotation form: E0390 on the whole annotation, not E0290
Rule: TS 2 (annotation position)
```python
x: list[int] = 1
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: `list[int]`. Exactly one error.

### TY-89 — remainders whose textbook formula would overflow
Rule: TS 6.2 (`%` without intermediate traps)
```python
print(9223372036854775807 % -2)
print((-9223372036854775807 - 1) % -1)
print((-9223372036854775807 - 1) % 9223372036854775807)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
-1
0
9223372036854775806
```

### TY-90 — an int is never rounded to float before comparison
Rule: TS 6.5 (mixed comparison procedure)
```python
print(9223372036854775807 == 9223372036854775808.0)
print(9223372036854775807 < 9223372036854775808.0)
print(-9223372036854775807 - 1 == -9223372036854775808.0)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
False
True
True
```

### TY-91 — 64 keys active at once is allowed (generated: f0 ... f63)
Rule: TS 5.2 (active-key limit)
```python
def f0(x): return f1(x)
def f1(x): return f2(x)
def f2(x): return f3(x)
def f3(x): return f4(x)
def f4(x): return f5(x)
def f5(x): return f6(x)
def f6(x): return f7(x)
def f7(x): return f8(x)
def f8(x): return f9(x)
def f9(x): return f10(x)
def f10(x): return f11(x)
def f11(x): return f12(x)
def f12(x): return f13(x)
def f13(x): return f14(x)
def f14(x): return f15(x)
def f15(x): return f16(x)
def f16(x): return f17(x)
def f17(x): return f18(x)
def f18(x): return f19(x)
def f19(x): return f20(x)
def f20(x): return f21(x)
def f21(x): return f22(x)
def f22(x): return f23(x)
def f23(x): return f24(x)
def f24(x): return f25(x)
def f25(x): return f26(x)
def f26(x): return f27(x)
def f27(x): return f28(x)
def f28(x): return f29(x)
def f29(x): return f30(x)
def f30(x): return f31(x)
def f31(x): return f32(x)
def f32(x): return f33(x)
def f33(x): return f34(x)
def f34(x): return f35(x)
def f35(x): return f36(x)
def f36(x): return f37(x)
def f37(x): return f38(x)
def f38(x): return f39(x)
def f39(x): return f40(x)
def f40(x): return f41(x)
def f41(x): return f42(x)
def f42(x): return f43(x)
def f43(x): return f44(x)
def f44(x): return f45(x)
def f45(x): return f46(x)
def f46(x): return f47(x)
def f47(x): return f48(x)
def f48(x): return f49(x)
def f49(x): return f50(x)
def f50(x): return f51(x)
def f51(x): return f52(x)
def f52(x): return f53(x)
def f53(x): return f54(x)
def f54(x): return f55(x)
def f55(x): return f56(x)
def f56(x): return f57(x)
def f57(x): return f58(x)
def f58(x): return f59(x)
def f59(x): return f60(x)
def f60(x): return f61(x)
def f61(x): return f62(x)
def f62(x): return f63(x)
def f63(x): return x
print(f0(0))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0
```

### TY-92 — the 65th active key (generated: f0 ... f64)
Rule: TS 5.2 (active-key limit)
```python
def f0(x): return f1(x)
def f1(x): return f2(x)
def f2(x): return f3(x)
def f3(x): return f4(x)
def f4(x): return f5(x)
def f5(x): return f6(x)
def f6(x): return f7(x)
def f7(x): return f8(x)
def f8(x): return f9(x)
def f9(x): return f10(x)
def f10(x): return f11(x)
def f11(x): return f12(x)
def f12(x): return f13(x)
def f13(x): return f14(x)
def f14(x): return f15(x)
def f15(x): return f16(x)
def f16(x): return f17(x)
def f17(x): return f18(x)
def f18(x): return f19(x)
def f19(x): return f20(x)
def f20(x): return f21(x)
def f21(x): return f22(x)
def f22(x): return f23(x)
def f23(x): return f24(x)
def f24(x): return f25(x)
def f25(x): return f26(x)
def f26(x): return f27(x)
def f27(x): return f28(x)
def f28(x): return f29(x)
def f29(x): return f30(x)
def f30(x): return f31(x)
def f31(x): return f32(x)
def f32(x): return f33(x)
def f33(x): return f34(x)
def f34(x): return f35(x)
def f35(x): return f36(x)
def f36(x): return f37(x)
def f37(x): return f38(x)
def f38(x): return f39(x)
def f39(x): return f40(x)
def f40(x): return f41(x)
def f41(x): return f42(x)
def f42(x): return f43(x)
def f43(x): return f44(x)
def f44(x): return f45(x)
def f45(x): return f46(x)
def f46(x): return f47(x)
def f47(x): return f48(x)
def f48(x): return f49(x)
def f49(x): return f50(x)
def f50(x): return f51(x)
def f51(x): return f52(x)
def f52(x): return f53(x)
def f53(x): return f54(x)
def f54(x): return f55(x)
def f55(x): return f56(x)
def f56(x): return f57(x)
def f57(x): return f58(x)
def f58(x): return f59(x)
def f59(x): return f60(x)
def f60(x): return f61(x)
def f61(x): return f62(x)
def f62(x): return f63(x)
def f63(x): return f64(x)
def f64(x): return x
print(f0(0))
```
Expect: compile error `E0312`, primary span on line 64; exactly one error; nothing is compiled.
Note: Primary span: the call `f64(x)` in line 64, which requests the 65th active key.

### TY-93 — an unused generic function is still gated for unsupported forms
Rule: NR 1, TS 5.2 (form gating on every body)
```python
def unused(a):
    return 1, 2

print("ok")
```
Expect: compile error `E0290`, primary span on line 2; exactly one error; nothing is compiled.

### TY-94 — deferred str overload wins over the generic ordering error
Rule: TS 6 (precedence rule 1)
```python
print("a" < "b")
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the whole comparison.

### TY-95 — deferred operator in an augmented assignment
Rule: TS 6 (precedence; augmented assignment)
```python
x = 1
x @= 1
```
Expect: compile error `E0390`, primary span on line 2; exactly one error; nothing is compiled.

### TY-96 — `in` is deferred whatever the operand types
Rule: TS 6 (precedence rule 1)
```python
print(1 in 2)
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.

### TY-97 — a `print` keyword that G1 defers
Rule: TS 7 (deferred keyword)
```python
print(1, flush=True)
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the call.

### TY-98 — a default is type-checked at its `def`, even when no call omits it
Rule: TS 5.1 (Revision 3, ruling R9)
```python
def f(x: int = 1 + "a"):
    return x

print(f(1))
```
Expect: compile error `E0302`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the default expression `1 + "a"`. CPython raises `TypeError` when the `def` executes.

### TY-99 — parenthesized annotated target with a value
Rule: NR 3, TS 12.1 (Revision 3, ruling 2)
```python
(x): int = 1
```
Expect: compile error `E0290`, primary span on line 1; exactly one error; nothing is compiled.

### TY-100 — `print(sep=None)` is a deferred overload
Rule: TS 9.1 (Revision 3, ruling 4)
```python
print(1, 2, sep=None)
```
Expect: compile error `E0390`, primary span on line 1; exactly one error; nothing is compiled.
Note: Primary span: the call (not `E0302` on the argument). CPython prints `1 2`.

### TY-101 — base case only inside a conditional expression is uninferable
Rule: TS 5.4 (Revision 3, ruling 6)
```python
def f(x):
    return f(x - 1) if x else 0

print(f(3))
```
Expect: compile error `E0311`, primary span on line 1; exactly one error; nothing is compiled.
Note: Accepted with `def f(x) -> int:`. CPython prints `0`.

### TY-102 — a rejected argument silences the call
Rule: TS 7 (Revision 3, ruling 7)
```python
print(min([1, 2]))
```
Expect: compile error `E0290`, primary span on line 1; exactly one error; nothing is compiled.
Note: Only the list display's `E0290`; no `E0390` for the one-argument `min` form.

## 5. Run-time failures and termination

### RT-01 — int addition overflow
Rule: TS 8.1
```python
big = 9223372036854775807
print("before")
print(big + 1)
```
Expect: stdout `'before\n'`; stderr line 1 `trap: integer overflow in '+'`; exit status 70.

### RT-02 — int multiplication overflow
Rule: TS 8.1
```python
x = 4611686018427387904
print(x * 2)
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in '*'`; exit status 70.

### RT-03 — negating the minimum int
Rule: TS 8.1
```python
m = -9223372036854775807 - 1
print(-m)
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in '-'`; exit status 70.

### RT-04 — abs of the minimum int
Rule: TS 8.1
```python
m = -9223372036854775807 - 1
print(abs(m))
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in abs()`; exit status 70.

### RT-05 — minimum int floor-divided by -1
Rule: TS 8.1
```python
m = -9223372036854775807 - 1
d = -1
print(m // d)
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in '//'`; exit status 70.

### RT-06 — minimum int modulo -1 is 0 and does not trap
Rule: TS 6.2
```python
m = -9223372036854775807 - 1
d = -1
print(m % d)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
0
```

### RT-07 — int power overflow
Rule: TS 8.1
```python
print(2 ** 63)
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in '**'`; exit status 70.

### RT-08 — int ** int with a negative exponent known only at run time
Rule: TS 6.3, 8.1
```python
n = -2
print(2 ** n)
```
Expect: stdout `''`; stderr line 1 `trap: negative exponent in int '**'`; exit status 70.
Note: CPython prints `0.25`. Semantics 11 item 1.

### RT-09 — left shift overflow
Rule: TS 8.1
```python
print(1 << 63)
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in '<<'`; exit status 70.

### RT-10 — int true division by zero
Rule: TS 8.2
```python
z = 0
print("before")
print(1 / z)
```
Expect: stdout `'before\n'`; last stderr line `ZeroDivisionError: division by zero`; exit status 1 (message checked on CPython 3.11.0).

### RT-11 — int floor division by zero
Rule: TS 8.2
```python
z = 0
print(1 // z)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: integer division or modulo by zero`; exit status 1 (message checked on CPython 3.11.0).

### RT-12 — int modulo by zero
Rule: TS 8.2
```python
z = 0
print(1 % z)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: integer modulo by zero`; exit status 1 (message checked on CPython 3.11.0).

### RT-13 — float division by zero
Rule: TS 8.2
```python
z = 0.0
print(1.0 / z)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: float division by zero`; exit status 1 (message checked on CPython 3.11.0).

### RT-14 — float floor division by zero
Rule: TS 8.2
```python
z = 0.0
print(1.0 // z)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: float floor division by zero`; exit status 1 (message checked on CPython 3.11.0).

### RT-15 — float modulo by zero
Rule: TS 8.2
```python
z = 0.0
print(1.0 % z)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: float modulo`; exit status 1 (message checked on CPython 3.11.0).

### RT-16 — zero to a negative literal power (typed float)
Rule: TS 6.3 rule 1, 8.2
```python
z = 0
print(z ** -1)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: 0.0 cannot be raised to a negative power`; exit status 1 (message checked on CPython 3.11.0).

### RT-17 — negative shift count
Rule: TS 8.2
```python
n = -1
print(1 << n)
```
Expect: stdout `''`; last stderr line `ValueError: negative shift count`; exit status 1 (message checked on CPython 3.11.0).

### RT-18 — range step of zero
Rule: TS 8.2
```python
s = 0
for i in range(1, 5, s):
    print(i)
```
Expect: stdout `''`; last stderr line `ValueError: range() arg 3 must not be zero`; exit status 1 (message checked on CPython 3.11.0).

### RT-19 — float too large for int
Rule: TS 8.1
```python
print(int(1e19))
```
Expect: stdout `''`; stderr line 1 `trap: float out of range in int()`; exit status 70.
Note: CPython prints `10000000000000000000`.

### RT-20 — infinity to int (Python: OverflowError)
Rule: TS 8.1
```python
print(int(1e999))
```
Expect: stdout `''`; stderr line 1 `trap: float out of range in int()`; exit status 70.

### RT-21 — NaN to int
Rule: TS 8.2
```python
nan = 1e999 - 1e999
print(int(nan))
```
Expect: stdout `''`; last stderr line `ValueError: cannot convert float NaN to integer`; exit status 1 (message checked on CPython 3.11.0).

### RT-22 — float power overflow (Python: OverflowError)
Rule: TS 8.1
```python
print(2.0 ** 1024)
```
Expect: stdout `''`; stderr line 1 `trap: float overflow in '**'`; exit status 70.

### RT-23 — float multiplication and addition overflow to inf silently, as in Python
Rule: TS 6.1 (float)
```python
print(1e308 * 10, -1e308 * 10, 1e308 + 1e308)
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
inf -inf inf
```

### RT-24 — negative base to a fractional power (Python: complex)
Rule: TS 6.3, 8.1
```python
b = -2.0
print(b ** 0.5)
```
Expect: stdout `''`; stderr line 1 `trap: complex result in '**'`; exit status 70.
Note: CPython prints a complex number. Semantics 11 item 1.

### RT-25 — failed assert with message
Rule: TS 10
```python
x = 1
print("before")
assert x == 2, "x must be 2"
print("after")
```
Expect: stdout `'before\n'`; stderr line 1 `trap: assertion failed: x must be 2`; exit status 70.
Note: CPython: `AssertionError: x must be 2`, exit 1.

### RT-26 — failed assert without message
Rule: TS 10
```python
assert 1 == 2
```
Expect: stdout `''`; stderr line 1 `trap: assertion failed`; exit status 70.

### RT-27 — overflow inside a loop: output before the trap is delivered
Rule: TS 8.1
```python
n = 1
for i in range(70):
    n = n * 2
    if i == 61:
        print(n)
print("unreachable")
```
Expect: stdout `'4611686018427387904\n'`; stderr line 1 `trap: integer overflow in '*'`; exit status 70.

### RT-28 — normal termination: exit status 0
Rule: TS 8.3
```python
print("done")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
done
```

### RT-29 — zero to a negative power computed at run time (typed int)
Rule: TS 6.3 rule 2, 8.2
```python
n = -1
z = 0
print(z ** n)
```
Expect: stdout `''`; last stderr line `ZeroDivisionError: 0.0 cannot be raised to a negative power`; exit status 1 (message checked on CPython 3.11.0).

### RT-30 — multi-line assert message is escaped to one line
Rule: TS 8.1 (message text), 10
```python
assert False, "one\ntwo\\three"
```
Expect: stdout `''`; stderr line 1 `trap: assertion failed: one\ntwo\\three`; exit status 70.
Note: The message value is `one`, LF, `two`, backslash, `three`. stderr line 1 contains the two characters `\n` and the two characters `\\`; line 2 is the location, at the `assert` keyword (1:1).

## 5a. Security Revision cases (ONO-0044, ADR-0008)

These cases come from the adoption of the NOW security rules. None has been run as a native Tigr
executable yet; the sources of `SEC-02` and `SEC-05` were run with CPython 3.11.0 (`python -I`) for
their stdout, and the `SEC-03` file was generated and run through the bootstrap's `check`, `dev` dumps
and reference evaluator (see its note).
Notation: in a source, `<U+XXXX>` stands for the UTF-8 encoding of that single code point (the fixture
file contains the character itself; this document never contains it raw). Generated cases describe
their generator; QA writes the generator, not the expanded files, into `tigr-qa`.

Kinds used only here: **`smoke`** — the harness asserts only what the case states (termination within
the per-case time limit, and absence of the given text in stdout); exit status and stderr are recorded,
not compared (TS §8.1, C-10), with one exception: exit status 71, the runtime-internal failure of
`diagnostics-and-cli.md` §7, fails a `smoke` case as it fails every other case (C-16). **Variant family** — generated programs whose expectation is copied from
the case they are derived from.

### SEC-01 — bidirectional and invisible format characters in literals and comments (generated)
Rule: lexical §1 (SR-RS-021)
Generator: for each code point `C` of U+061C, U+200B, U+200C, U+200D, U+200E, U+200F, U+202A, U+202B,
U+202C, U+202D, U+202E, U+2060, U+2066, U+2067, U+2068, U+2069 (16), three files (48 in total):
```python
# a<C>b
print(1)
```
```python
x = "a<C>b"
print(x)
```
```python
x = """a<C>b"""
print(x)
```
Expect: `reject`; exactly one `E0002` with primary span on line 1 covering the character; the
diagnostic message contains `U+XXXX` for that code point (four uppercase hexadecimal digits, as
lexical §1 writes it; JSON `message` field); exit 1. In the human format the excerpt line shows the
character as `\u{HEX}`, never raw; `HEX` is the code point in lowercase hexadecimal without leading
zeros (lexical §1), so three digits for U+061C and four for the other fifteen.

### SEC-02 — the escaped form of a bidirectional character is accepted
Rule: lexical §1, §2.3 (SR-RS-021)
```python
x = "a\u202eb"
print(x == "a\u202eb")
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
True
```

### SEC-03 — nesting one expression level below the limit, through every phase (generated)
Rule: grammar §4 "Depth limits for every phase", TS §5.2 (SR-PY-019, SR-CB-015)
Generator: functions `f0` … `f63` (64 active keys, as `TY-91`). Each `fi(x)` has a body of 98 nested
`if x:` statements (with the `def` body, 99 indentation levels, the most `grammar.md` §4 accepts).
The innermost statement is `return E`, where `E` is the text `(1 + ` repeated `p` times, then `CALL`,
then `)` repeated `p` times. `CALL` is `f{i+1}(x)` for `i < 63` and `x` for `f63`; nothing else is
parenthesized. For `p = 2`: `f0` ends with `return (1 + (1 + f1(x)))` and `f63` with
`return (1 + (1 + x))`. All 64 functions use the same `p`. After the outermost `if` each body ends
with `return 0`. The module ends with `print(f0(1))`.
`p` is defined on the **complete 64-function file**, never on a shortened one: it is the largest value
for which `tigr check` reports no `E0109` for that file. (A shortened file gives a wrong `p`: the
call `f{i+1}(x)` opens a nesting level that a one-function file, whose `CALL` is `x`, does not have.)
The generator records `p` in the fixture, fails if `p < 95` (the depth the bootstrap's robustness
tests already reach), and fails unless the file built with `p + 1` is rejected with exactly one
`E0109`.
Expect: `run`; exit 0; stdout is one line, the output of `tigr dev eval` on the generated file (lead
ruling F), which must equal the decimal text of `64 · p + 1` followed by LF (each `fi` adds `p` to the
value of its `CALL`, and `f63` returns `p + 1`); for the measured `p = 99` below:
```text
6337
```
In addition `tigr check`, `tigr dev ast` and `tigr dev hir` (and every later `dev` dump) exit 0 on
the file; none exits 2.
Note: `p` and the stdout were measured, not derived by hand (lead ruling of 2026-11-27, ADR-0008
Amendment 1 item F). On 2026-11-27 a script generated the files and ran the lead's build of
tigr-bootstrap main (`tigr 0.1.0-dev (bootstrap)`): the complete file is accepted for `p = 99` and
rejected for `p = 100` (exit 1, one `E0109` at 100:906), although a one-function file still accepts
`p = 100`. The `p = 99` file has 1,345,333 bytes and 6,465 lines; `tigr check`, `dev tokens`,
`dev ast`, `dev hir` and `dev mir` exit 0 on it; `tigr dev eval` exits 0 with stdout `6337`
(= 64 · 99 + 1) and empty stderr; CPython 3.11.0 prints `6337` for the same file. Review round 1
measured the same `p` and stdout at tigr-bootstrap `5aaa2bd`. If a later parser accepts a different
`p`, the generator's `p` and `64 · p + 1` replace the two numbers above.
What the case reaches, measured on the same build: 99 indentation levels, 64 active keys and 199 of
the 200 expression levels of `grammar.md` §4. Each `(1 + ` opens two levels (the parenthesis and the
right operand of `+`) and the argument list of the call opens one, so `f0` … `f62` are at
2 · 99 + 1 = 199 levels and `f63`, whose `CALL` is `x`, at 198. Measured: one further pair of
parentheses around the innermost `x` of `f0` … `f62` is still accepted and two are rejected (`E0109`
at 100:903); around the `x` of `f63` two are accepted and three rejected. The generator of ruling F
gives `f0` … `f62` the depth 2 · `p` + 1, which is always odd, so it cannot produce the 200th level. That is what
`grammar.md` §4 and C-13 state: this case shows every phase at 199 expression levels, and the 200th
level is shown by the implementation's own maximal-depth test (for the bootstrap, follow-up FU-04 of
`reports/security/integration.md`), not by a case of this plan.

### SEC-04 — integer literals of 10^6 digits are rejected in linear time
Rule: TS §3 (SR-PY-003)
Two files: `x = 1000…0` (the digit `1` followed by 999,999 zeros) and `x = 0x1000…0` (`0x1` followed by
999,999 zeros), each followed by a newline.
Expect: `reject`; exactly one `E0303` on line 1; exit 1. Time: the harness also checks a control file of
the same byte length consisting of the line `x = 1` repeated, and fails the case if `tigr check` takes
more than 10 times as long on the literal file as on the control file; both times are recorded.
Note: the control file is the slower one on the bootstrap, because it has about 167,000 statements
and each literal file has one token of 10^6 digits. Measured on 2026-11-27 with the lead's build of
tigr-bootstrap main (best of three runs): 0.018 s for the decimal file, 0.019 s for the hexadecimal
file, 0.566 s for the control file; review round 1 measured 0.021 s, 0.026 s and 0.609 s at `5aaa2bd`.
With these numbers the threshold is reached only when a literal file takes several seconds, about 300
times its present time. The case therefore detects a quadratic literal check (10^12 digit steps) but
not a small constant-factor regression; it is a complexity check, not a performance budget.

### SEC-05 — boundary values that must not trap
Rule: TS §6.1–§6.4, §7.1, §8.1 (SR-CB-011, SR-RS-005)
```python
print(9223372036854775806 + 1)
print(-9223372036854775807 - 1)
print(4611686018427387903 * 2)
print(-(-9223372036854775807))
print(abs(-9223372036854775807))
print((-9223372036854775807) // -1)
print((-2) ** 63)
print(2 ** 62)
print(1 << 62)
print(-1 << 63)
print(1 >> 64)
print(-1 >> 100)
print(0 << 100)
print(int(9.2e18))
print(int(-9.223372036854775808e18))
```
Expect: exit 0 (stdout checked on CPython 3.11.0); stdout:
```text
9223372036854775807
-9223372036854775808
9223372036854775806
9223372036854775807
9223372036854775807
9223372036854775807
-9223372036854775808
4611686018427387904
4611686018427387904
-9223372036854775808
0
-1
0
9200000000000000000
-9223372036854775808
```
Note: `1 >> 64`, `-1 >> 100` and `0 << 100` catch a lowering that uses the backend's masked shift count
(TS §8.1 "Lowering obligation").

### SEC-06 — operand forms of every failing and boundary operation (variant family, generated)
Rule: TS §8.1 "Constant operands" (SR-CB-004, SR-CB-011)
Generator: for each `trap` and `raise` case of §5 whose failing operation is a binary operator, and for
each line of `SEC-05` and `SEC-07` with a binary operator, four programs with the operand values of the
original: both operands literal constants (`print(A op B)`); left a variable (`a = A` / `print(a op B)`);
right a variable (`b = B` / `print(A op b)`); both variables (`a = A` / `b = B` / `print(a op b)`). A
negative operand is written `(-N)`, the minimum `int` as `(-9223372036854775807 - 1)`. For unary
operations and one-argument builtins (`-a`, `abs(a)`, `int(x)`), in the same cases of §5, in `SEC-05`
and in `SEC-08`: the literal form and the variable form.
For `range(a, b, s)` (`RT-18`): the step as a literal and as a variable. Lines printed before the failing
operation in the original case are kept before it. `assert` cases are excluded, and so are `RT-08`,
`RT-16` and `RT-29`, because whether the exponent of `**` is a negative literal changes the rule that
applies (TS §6.3 rule 1), so their operand forms are different programs, not variants.
Edges (review round 1, follow-up 8): an operand that has no literal form keeps the statements that
compute it and has only the variable form — the NaN of `RT-21` (`nan = 1e999 - 1e999`), so `RT-21`
contributes one variant, which is the case itself. `RT-27` is excluded: its failing operand is the
running value of a loop, and what the case tests is the output delivered before the trap, not an
operand form.
Expect: each variant has exactly the expectation of the case or line it is derived from (stdout, first
stderr line for a trap, last stderr line for an exception, exit status).

### SEC-07 — left shift by the full width traps
Rule: TS §8.1, "Lowering obligation" (SR-RS-005)
```python
print(1 << 64)
```
Expect: stdout `''`; stderr line 1 `trap: integer overflow in '<<'`; exit status 70.
Note: CPython prints `18446744073709551616`. A masked shift would print `1`.

### SEC-08 — the float nearest to the maximum int is out of range
Rule: TS §7.1, §8.1 (SR-RS-005)
```python
print(int(9.223372036854775807e18))
```
Expect: stdout `''`; stderr line 1 `trap: float out of range in int()`; exit status 70.
Note: the literal's value is 2^63 exactly; CPython prints `9223372036854775808`.

### SEC-09 — full location of an operator trap, column counted in code points
Rule: TS §8.1 "Location" (SR-CB-013); diagnostics §2
```python
x = 9223372036854775807
y = 1
print("a")
print("é", x + y)
```
Expect: stdout `'a\n'`; stderr line 1 `trap: integer overflow in '+'`; stderr line 2 exactly
` --> <path>:4:14`; exit status 70.
Note: `é` is two bytes and one column; the arguments of `print` are evaluated before anything is written.

### SEC-10 — full location of a builtin trap inside a function body
Rule: TS §8.1 "Location" (SR-CB-013)
```python
def f(v):
    return int(v)

print(f(1e19))
```
Expect: stdout `''`; stderr line 1 `trap: float out of range in int()`; stderr line 2 exactly
` --> <path>:2:12`; exit status 70.

### SEC-11 — full location of a failed assert inside a function
Rule: TS §8.1 "Location", §10 (SR-CB-013)
```python
def check(n):
    assert n > 0, "n must be positive"
    return n

print(check(1))
print(check(0))
```
Expect: stdout `'1\n'`; stderr line 1 `trap: assertion failed: n must be positive`; stderr line 2 exactly
` --> <path>:2:5`; exit status 70.

### SEC-12 — unbounded recursion ends without running further user code
Rule: TS §8.1 "Stack exhaustion", "Stack probing" (SR-CB-014)
```python
def down(n: int) -> int:
    return down(n + 1) + 1

print("start")
print(down(0))
print("after")
```
Expect: `smoke`; the process terminates within the per-case time limit and stdout does not contain
`after`. Exit status and stderr are recorded, not compared, except that exit status 71 fails the case
(C-16).

### SEC-13 — unbounded recursion with a frame of several pages (generated)
Rule: TS §8.1 "Stack probing" (SR-CB-014)
Generator: as `SEC-12`, but the body of `down` first assigns 1,000 locals `a0 = n + 0` … `a999 = n + 999`,
then `r = down(n + 1)`, then `return r + a0 + a1 + … + a999`, so that every local is live across the
recursive call and the frame is larger than one page.
Expect: `smoke`, as `SEC-12`. On windows-x64 the file must compile (`E0501` is not an allowed outcome
there); on another target `E0501` on line 1 is an allowed outcome until probing is implemented for it.

### SEC-14 — writing to a closed stdout traps (large output)
Rule: TS §8.1 write-failure row and "Write failure" (lead ruling of ONO-0044); C-15
```python
for i in range(1000000):
    print(i)
```
Run with stdout connected to a pipe whose read end is closed before the program starts.
Expect: stderr line 1 `trap: write to stdout failed`; stderr line 2 exactly ` --> <path>:2:5`; exit
status 70.
Note: CPython reports `BrokenPipeError` and exits with status 1 (semantics §11 item 4).

### SEC-15 — writing to a closed stdout traps (failure at the flush at termination)
Rule: TS §8.1 write-failure row and "Write failure"; C-15
```python
print("x")
```
Run as `SEC-14`.
Expect: stderr line 1 `trap: write to stdout failed`; stderr line 2 exactly ` --> <path>:1:1`; exit
status 70.

## 6. Target-oracle cases (numerical comparison, not byte comparison)

These results depend on the platform `pow` (TS §6.3 rule 3, semantics §11 item 6). The fixture passes if stdout,
parsed as a float, is within 1 unit in the last place of the reference value; exit status 0. They are not part
of the byte-compared corpus and not counted in the total above.

### TO-01 — square root through `**` (platform `pow`)
Rule: TS 6.3 rule 3; semantics 11 item 6
```python
print(2 ** 0.5)
```
Expect: exit 0; stdout is one float within 1 ulp of `1.4142135623730951` (value checked on CPython 3.11.0, this host).

## 7. Changelog

**Security Revision — 2026-11-27: ONO-0044 (adoption of the NOW security rules, ADR-0008;
SR-RS-021, SR-PY-019, SR-CB-015, SR-PY-003, SR-CB-011, SR-CB-004, SR-RS-005, SR-CB-013, SR-CB-014,
SR-CB-029 and the lead ruling on write failures).**
- New §0 rows C-11 (every profile, boundary programs, operand forms, "not run" is never "passed"),
  C-12 (full location line in new cases only), C-13 (maximal depth through every phase), C-14
  (bidirectional characters), C-15 (closed-stdout harness mode).
- New §5a with `SEC-01`–`SEC-15`; header note on totals.
- **Changed expectations: none.** C-2 still checks only the presence of the location line in the cases
  of §5; the full line is asserted only in the new cases `SEC-09`–`SEC-11`, `SEC-14`, `SEC-15`. The
  all-constant trap cases `RT-07`, `RT-09`, `RT-19`, `RT-20`, `RT-22`, `RT-26` keep their expectations;
  TS §8.1 "Constant operands" now states the rule they already relied on.
- **Review round 1** (`reports/reviews/ONO-0044-0048-w4-r1-specs.md`, findings B1 and B2; lead rulings
  D and F of ADR-0008 Amendment 1; same date):
  - `SEC-03` rewritten. The reviewed text described the expression ambiguously ("`p` opening
    parentheses") and took `p` from a one-function file; under one reading the stated stdout
    `64 · p + 1` was wrong, under the other the parser rejected the 64-function file (`E0109`). Now
    the expression is spelled out (`(1 + ` × `p`, `CALL`, `)` × `p`) and `p` is defined on the
    complete 64-function file, exactly as lead ruling F states it (no further generator parameter).
    The expected stdout formula `64 · p + 1` is unchanged; `p` and the stdout were obtained by
    generating the file and running it through `tigr check` and `tigr dev eval` (note in the case:
    `p = 99`, stdout `6337`; CPython 3.11.0 prints the same). The note also records that the file
    stays one expression level below the parser's limit.
  - New §0 row C-16 and one sentence in the `smoke` definition, `SEC-12`: exit status 71 (ADR-0009)
    fails every case, `smoke` cases included.
  - §2: `SEC-04` listed under `E0303`; "no case, and why" entries for `E0500`, `E0501`, `E0903`,
    `E0904`. §5a header: says what has been run.
  - Follow-ups 3, 8 and 12 of the same review, in SEC cases only: `SEC-01` states the digits of the
    `\u{HEX}` escape (lowercase, no leading zeros, as lexical §1 now says) instead of suggesting four;
    `SEC-06` names `SEC-08` as a source of the one-argument forms, gives `RT-21` only the variable
    form (NaN has no literal) and excludes `RT-27` (operand produced by a loop); `SEC-04` has a note
    with the measured times and what the 10× threshold can and cannot detect. Not done: follow-up 2
    (a `run` case that fails when stack probes are missing) and the further contexts of follow-up 3
    (bytes literals, formatted and raw strings, U+FEFF in `SEC-01`); both add cases and are left to
    the lead.
  - No expectation of the 173 cases changes. SEC expectations changed in this round: `SEC-03`
    (generator and note; formula unchanged), `SEC-01` (escape digits stated), `SEC-06` (family
    membership at the three edges above), `SEC-12` (status 71 fails the case).
- **Review round 2** (`reports/reviews/ONO-0044-0048-w4-r2-specs.md`, finding B1 and follow-ups 2, 3,
  8, 9; same date):
  - `SEC-03`, C-13 and `grammar.md` §4 now say the same thing. `grammar.md` §4 and C-13 called the
    case "maximal" (200 expression levels) while the case as lead ruling F defines it reaches 199.
    Ruling F is unchanged (no further generator parameter). Corrected instead: C-13, the case title
    and `grammar.md` §4 state what the case reaches (99 indentation levels, 64 active keys, 199
    expression levels), and the 200th level is assigned to the implementation's own maximal-depth
    test. The note of the case gives the measurement and the reason (the depth is 2 · `p` + 1, always
    odd) and no longer carries a remark addressed to the lead. Generator, `p = 99` and stdout
    `6337` are unchanged; re-measured at tigr-bootstrap `d196f12`.
  - §0 wording only: C-1 counts 16 `trap` cases in §5 (it said 15; `RT-30` was added in Revision 2);
    C-10 and C-16 are consistent about stack exhaustion (no case asserts its report or status, and
    status 71 still fails the case); the third column of C-11 and C-16 names every section that has
    execution cases (§3 and §4 were missing). The header sentence "no case has been run against an
    Tigr semantic stage" is replaced by what is true now. §2: the negative test of `E0501` needs a
    target treated as non-probing, not a lowered limit.
  - No expectation of any case changes.

**Revision 3 — 2026-11-27: ONO-0013 rulings** (NR and TS Revision 3; rulings 1–7 from the ONO-0013
implementer's questions, R8–R10 from `reports/reviews/ONO-0013-review2.md`).

- New `reject` cases: `NR-40` (R10), `NR-41` (R8), `TY-98` (R9), `TY-99` (ruling 2), `TY-100` (ruling 4),
  `TY-101` (ruling 6), `TY-102` (ruling 7). Totals and the §2 coverage table updated.
- Expectations of all Revision 2 cases are unchanged; `NR-36` and `NR-38` (unreachable code / skipped
  operands) now also follow from the "unreachable code is fully type-checked" rule of NR §4.1.

**Revision 2 — 2026-11-27: review `reports/reviews/ONO-0011-codex-review.md`.**

- New cases: `NR-37`, `NR-38`, `NR-39`, `TY-73`, `TY-74`, `TY-75`, `TY-76`, `TY-77`, `TY-78`, `TY-79`, `TY-80`, `TY-81`, `TY-82`, `TY-83`, `TY-84`, `TY-85`, `TY-86`, `TY-87`, `TY-88`, `TY-89`, `TY-90`, `TY-91`, `TY-92`, `TY-93`, `TY-94`, `TY-95`, `TY-96`, `TY-97`, `RT-29`, `RT-30`, and target-oracle case `TO-01`.
- Changed cases: `TY-04` (`2 ** 0.5` replaced by the exactly representable `4 ** 0.5`; the square root moved to `TO-01`);
  `RT-16` (title: literal exponent; the computed exponent is `RT-29`); `TY-42`, `TY-72` (primary span stated);
  `NR-20`, `NR-21` (rule and span stated). Expectations of all other revision-1 cases are unchanged.
- Unchanged expectations now derived from new text: `NR-13`, `NR-15`, `NR-24`, `NR-32` (root-cause rule, NR §1);
  `NR-30` (a bare annotation declares the name); `RT-06` (`%` without intermediate traps); `TY-06` (infinities).
- §0 rows C-9 and C-10, §1 wording on commands, error counts and stack exhaustion.

