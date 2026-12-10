# AST dump format (`tigr dev ast`)

`tigr dev ast <file>` prints the syntax tree of a source file as indented S-expressions on
stdout. This document describes that output so that tests can assert tree shapes.

Status: **normative** (`specs/grammar.md` section 13). The dump format (node heads, field order,
atom syntax) is the interchange format for differential testing between compiler
implementations, and conformance tests may assert tree shapes with it. This file is the
bootstrap repository's copy of the specification and is published as `specs/ast-dump.md`.
**A change to the format requires a spec change** (a ruling or ADR that updates
`specs/ast-dump.md`); it is never made here alone. Such a change updates this document, the
dump code and the golden fixtures (`tests/fixtures/*/ast.txt`) in the same commit. The format is
versioned by the language version (0.2). `dev` subcommands as such stay outside the
compatibility guarantees of the CLI contract (flags, exit behaviour); the dump text is not.

**Scope.** The format is normative only for files that produce **no error diagnostics**. For a
file with errors `tigr dev ast` still prints a tree, but that partial tree is best-effort output
of the bootstrap compiler's error recovery and outside the normative format: statements may be
missing, a node may have fewer children than its table row states (a `match` without any `case`,
a `try` without handlers, an empty `body`), and `error` nodes stand for expressions that could not
be parsed. The cardinalities in sections 3 to 6 (`X+`, exactly one `X`) are guarantees for
error-free files only. Tests that compare implementations must use sources without errors.

Three unit tests of the crate `tigr_parser` keep the document exact:
`ast_dump_document_lists_exactly_the_node_heads_of_the_dump` fails when a node head is printed
that is not listed here, or listed here and never printed;
`ast_dump_document_examples_are_exact` compares every example that is written as a `python`
block directly followed by an `ast` block with the real dump, character for character; and
`every_documented_node_head_has_a_verbatim_example` requires each listed head to occur in at
least one of those examples.

Implementation: `crates/tigr_ast/src/dump.rs` (`dump_module`).

## 1. Properties

- **Deterministic.** The output depends only on the tree. Spans, comments, blank lines, spacing,
  line terminators and a leading BOM do not appear in it.
- **Total.** A tree is printed for every input that has tokens, also when diagnostics were
  reported (the tree is then partial and not normative; see "Scope" above). On `E0001` nothing
  is printed.
- **Linear.** The output size is linear in the input size; left-associative chains are printed
  flat (section 4), so indentation does not grow with the length of `a + b + c + ...`.
- Encoding: UTF-8. Lines end with `LF`. The output ends with one `LF`.

## 2. Notation

```ebnf
dump   = node LF ;
node   = "(" head { LF indent node } ")" ;      (* children in the order given below *)
head   = word { " " atom } ;                    (* the first word is the node name *)
atom   = NAME | operator | literal-text | quoted ;
indent = two spaces per nesting level ;
```

- Every node starts on its own line with `(` and its head; the children follow on the next
  lines, indented two spaces more than their parent. The closing `)` of a node is appended to the
  last line of that node, so a line can end with several `)`.
- A node without children is one line: `(name x)`, `(pass)`.
- `quoted` is a double-quoted string in which `"` is `\"`, `\` is `\\`, LF is `\n`, CR is `\r`,
  TAB is `\t` and any other control character is `\u{HEX}`; it never spans lines. The bidirectional
  and invisible format characters listed in `lexical-grammar.md` §1 are also `\u{HEX}` (Security
  Revision, SR-RS-021; they occur only in dumps of files with lexical errors, which are best-effort,
  because an error-free file cannot contain them raw). Everything else, including other non-ASCII
  characters, is printed as it is.
- Literals are printed as the **raw source text**: `(int 0x1F)`, `(float 1.5e3)`,
  `(str "r'a\\b'")` for the literal `r'a\b'` (the quotes and prefix of the literal are part of
  the text, and the text is then quoted as described above). Nothing is decoded, normalized or
  joined: adjacent literals stay separate children of one `strings` node (see the example in
  section 4).
- In the tables, `X?` is a child that is printed only when present, `X*` zero or more children,
  `X+` one or more; children are printed in exactly the order shown. `expr`, `stmt` and `pattern`
  stand for any node of sections 4, 3 and 6. A *wrapper* is a node whose only purpose is to
  label its children (`(test expr)`, `(body stmt*)`).

Example:

```python
def add(a, b):
    return a + b

print(add(20, 22))
```

```ast
(module
  (def add
    (params
      (param a)
      (param b))
    (body
      (return
        (chain
          (name a)
          (binary +
            (name b))))))
  (expr-stmt
    (chain
      (name print)
      (call
        (chain
          (name add)
          (call
            (int 20)
            (int 22)))))))
```

## 3. Module and statements

| Head | Children, in order | Source |
|---|---|---|
| `module` | `doc?` `stmt*` | the file; an empty file is `(module)` |
| `doc "raw"` | none | docstring of the enclosing `module`, `def` or `class`: the raw literal text (adjacent literals joined with one space). The docstring statement is also printed in the body |
| `expr-stmt` | `expr` | expression statement |
| `assign` | `target+` `value` | `a = b = v`: one `target` per `=`, in source order |
| `ann-assign` | `target` `annotation` `value?` | `x: T = v`, `x: T` |
| `aug-assign OP=` | `target` `value` | `x += v`; `OP` is the binary operator of section 4 (`aug-assign +=`, `aug-assign //=`) |
| `return` | `expr?` | |
| `raise` | `expr?` `from?` | `raise`, `raise e`, `raise e from c` |
| `pass` | none | |
| `break` | none | |
| `continue` | none | |
| `import` | `name+` | `import a.b as c, d` |
| `import-from MODULE` | `star?` `name*` | `MODULE` is the leading dots followed by the dotted module name (`import-from ..pkg.mod`, `import-from .`); `star` for `import *` |
| `assert` | `expr` `message?` | |
| `del` | `expr+` | one child per target |
| `if` | `branch+` `else?` | the `if` and every `elif` are one `branch` each (flat, not nested) |
| `while` | `test` `body` `else?` | |
| `for` | `target` `iter` `body` `else?` | also a comprehension clause (section 4) with `target` `iter` only |
| `try` | `body` `except*` `else?` `finally?` | |
| `with` | `item+` `body` | |
| `match` | `subject` `case+` | |
| `def NAME` | `decorator*` `type-params?` `params` `returns?` `doc?` `body` | `params` is always printed, also when empty |
| `class NAME` | `decorator*` `type-params?` `bases?` `doc?` `body` | `bases` only when the argument list is not empty |

Parts of statements:

| Head | Children, in order | Used in |
|---|---|---|
| `target` | `expr` | `assign`, `ann-assign`, `aug-assign`, `for` |
| `value` | `expr` | `assign`, `ann-assign`, `aug-assign`; also the value of a `dict-comp` |
| `annotation` | `expr` | `ann-assign`, `param` |
| `from` | `expr` | cause of `raise` |
| `message` | `expr` | `assert` |
| `name DOTTED` | none | one imported name: `name a.b`, or `name a.b as c` with an alias. The same head is the name expression of section 4 |
| `star` | none | `from m import *` |
| `branch` | `test` `body` | `if` |
| `test` | `expr` | `branch`, `while`, `if-exp` |
| `body` | `stmt*` | every block; in `lambda` its single child is an `expr` |
| `else` | `stmt*` | `if`, `while`, `for`, `try`; in `if-exp` its single child is an `expr` |
| `iter` | `expr` | `for` |
| `except` | `type?` `body` | handler; with a name the head is `except as NAME`; a bare `except:` has no `type` |
| `type` | `expr` | exception expression of `except` |
| `finally` | `stmt*` | `try` |
| `item` | `expr` `as?` | `with` item. The same head is an entry of a `mapping-pattern` (section 6) |
| `as` | `expr` | target of a `with` item |
| `subject` | `expr` | `match` |
| `case` | `pattern` `guard?` `body` | `match` |
| `guard` | `expr` | `case` |
| `decorator` | `expr` | `def`, `class`; one per decorator line, in source order |
| `returns` | `expr` | return annotation of `def` |
| `bases` | arguments (section 4, `call`) | `class` |
| `type-params` | `type-param+` | `def`, `class` |
| `type-param NAME` | `bound?` | `type-param T`, `type-param *Ts`, `type-param **P` |
| `bound` | `expr` | `type-param` |
| `params` | `param*` | `def`, `lambda` |
| `param NAME` | `annotation?` `default?` | `param a`, `param *args`, `param **kw`; the markers are `param /` and `param *` (no children) |
| `default` | `expr` | `param` |

## 4. Expressions

| Head | Children, in order | Source |
|---|---|---|
| `name NAME` | none | identifier |
| `int TEXT` | none | raw integer literal |
| `float TEXT` | none | raw floating-point literal |
| `strings` | (`str` \| `bytes` \| `fstring`)+ | one or more adjacent string literals |
| `str "raw"` | none | one non-bytes, non-formatted literal (raw text with prefix and quotes) |
| `bytes "raw"` | none | one bytes literal |
| `fstring` | (`text` \| `field`)* | one formatted literal (section 5) |
| `true` | none | `True` |
| `false` | none | `False` |
| `none` | none | `None` |
| `ellipsis` | none | `...` |
| `paren` | `expr` | `(e)`; parentheses are kept in the tree |
| `tuple` | `expr*` | `a, b`, `(a, b)`, `()`; a parenthesized tuple has no `paren` |
| `list` | `expr*` | |
| `set` | `expr+` | |
| `dict` | (`pair` \| `spread`)* | `{}` is `(dict)` |
| `pair` | `expr` `expr` | key, value |
| `spread` | `expr` | `**mapping` in a dict display |
| `list-comp` | `element` clauses | clauses: (`for` \| `if`)+ in source order |
| `set-comp` | `element` clauses | |
| `generator` | `element` clauses | also the unparenthesized generator argument of a call |
| `dict-comp` | `key` `value` clauses | |
| `element` | `expr` | comprehension element |
| `key` | `expr` | `dict-comp` |
| `if` | `expr` | comprehension condition (as a clause; the `if` statement is in section 3) |
| `unary OP` | `expr` | `OP` is `not`, `+`, `-` or `~` |
| `compare` | `expr` `op+` | a whole comparison chain `a < b <= c` is one node |
| `op OP` | `expr` | one comparison step; `OP` is `==` `!=` `<` `<=` `>` `>=` `in` `not in` `is` `is not` (two words where the operator has two) |
| `if-exp` | `test` `then` `else` | `a if c else b`: test first, then `a`, then `b` |
| `then` | `expr` | `if-exp` |
| `lambda` | `params` `body` | |
| `named NAME` | `expr` | `NAME := expr` |
| `slice` | `lower?` `upper?` `step?` | `a[i:j:k]`; `a[:]` is `(slice)` |
| `lower` | `expr` | `slice` |
| `upper` | `expr` | `slice` |
| `step` | `expr` | `slice` |
| `starred` | `expr` | `*e` |
| `error` | none | placeholder for an expression or pattern that could not be parsed; occurs only in the (non-normative) tree of a file with errors |
| `chain` | `expr` step+ | see below |
| `binary OP` | `expr` | chain step: the right operand. `OP` is `or` `and` `\|` `^` `&` `<<` `>>` `+` `-` `*` `/` `//` `%` `@` `**` |
| `attribute NAME` | none | chain step `.NAME` |
| `subscript` | `expr` | chain step `[index]`; the index is a `tuple` for `a[i, j]` and for a single starred item `a[*b]` |
| `call` | arguments | chain step `(args)` |
| `keyword NAME` | `expr` | argument `NAME=expr`. The same head is a keyword sub-pattern (section 6) |
| `star-arg` | `expr` | argument `*expr` |
| `double-star-arg` | `expr` | argument `**expr` |

**Chains.** Binary operators, attribute access, subscription and calls build left-leaning trees.
Such a left spine is printed flat: `(chain base step...)`, where `base` is the innermost left
operand and every step applies to the value of everything before it:

```python
a.b(c)[d] + e - f * g
```

```ast
(module
  (expr-stmt
    (chain
      (name a)
      (attribute b)
      (call
        (name c))
      (subscript
        (name d))
      (binary +
        (name e))
      (binary -
        (chain
          (name f)
          (binary *
            (name g)))))))
```

A right operand that is itself an operation is a nested `chain`, so precedence and
right-associativity stay visible:

```python
a ** b ** c
```

```ast
(module
  (expr-stmt
    (chain
      (name a)
      (binary **
        (chain
          (name b)
          (binary **
            (name c)))))))
```

A parenthesized left operand is a `paren` base. `or` and `and` are `binary` steps like the
arithmetic operators.

**Strings.** Every literal of a run of adjacent literals is one child of `strings`, in source
order, with its own raw text; the two literals below are not joined:

```python
x = 'it''s'
```

```ast
(module
  (assign
    (target
      (name x))
    (value
      (strings
        (str "'it'")
        (str "'s'")))))
```

**Arguments** of `call` and `bases` are printed in source order: a positional argument is its
`expr` directly, the others are `keyword NAME`, `star-arg` and `double-star-arg`.

## 5. Formatted strings

| Head | Children, in order | Source |
|---|---|---|
| `text "raw"` | none | literal text between fields, raw (escapes and `{{`/`}}` not decoded). An unterminated formatted string is one `text` with the whole token |
| `field` | `expr` `spec?` | replacement field. The head carries the markers in this order: ` =` for the self-documenting form and ` !r`, ` !s` or ` !a` for a conversion (`field`, `field =`, `field !r`, `field = !r`) |
| `spec` | (`text` \| `field`)* | format spec of a field |

The expression of a field whose text the scanner rejected (`E0012`), or that failed to parse, is
`(error)`.

```python
s = f"{a!r:>{w}} t {b=}"
```

```ast
(module
  (assign
    (target
      (name s))
    (value
      (strings
        (fstring
          (field !r
            (name a)
            (spec
              (text ">")
              (field
                (name w))))
          (text " t ")
          (field =
            (name b)))))))
```

## 6. Patterns

| Head | Children, in order | Source |
|---|---|---|
| `literal-pattern` | `expr` | number (a negative one is `unary -`), `strings`, `true`, `false`, `none` |
| `capture NAME` | none | |
| `wildcard` | none | `_` |
| `value-pattern` | `expr` | dotted name, printed as a `chain` of `attribute` steps |
| `group-pattern` | `pattern` | `(p)` |
| `sequence-pattern` | `pattern*` | `[a, b]`, `(a, b)`, `a, b`, `()` |
| `star-pattern NAME` | none | `*NAME`; `*_` is `star-pattern _` |
| `mapping-pattern` | `item*` `rest?` | each `item` has two children: the key `expr`, then the `pattern` |
| `rest NAME` | none | `**NAME` of a mapping pattern |
| `class-pattern` | `expr` then, per argument in source order, a `pattern` or `keyword NAME` | the first child is the class (a `name` or a `chain`); `keyword NAME` has one `pattern` child |
| `or-pattern` | `pattern+` | alternatives in source order (two or more) |
| `as-pattern NAME` | `pattern` | `p as NAME` |

```python
match p:
    case Point(x=0) | [1, *_] as q if q:
        pass
```

```ast
(module
  (match
    (subject
      (name p))
    (case
      (as-pattern q
        (or-pattern
          (class-pattern
            (name Point)
            (keyword x
              (literal-pattern
                (int 0))))
          (sequence-pattern
            (literal-pattern
              (int 1))
            (star-pattern _))))
      (guard
        (name q))
      (body
        (pass)))))
```

## 7. Asserting tree shapes

- Compare whole dumps, or whole node subtrees found by their first line; do not match on
  indentation alone.
- Names, operators and raw literals in heads are stable inputs of the tree; diagnostics are not
  part of the dump (they go to stderr).
- Golden files: `TIGR_BLESS=1 cargo test` rewrites `tests/fixtures/*/ast.txt`.

## 8. Reference examples

Every node head of sections 3 to 6 occurs in at least one checked example of this document
(unit test `every_documented_node_head_has_a_verbatim_example`). The examples below complete
the ones given in the sections above.

Simple statements, imports and the module docstring.

```python
"""module doc"""
import a, b.c as d
from . import e
from ..f import g as h, i
from j import *
x = y = 1
x: int = 2
z: int
x += 3
assert x, "m"
del x, y
pass
```

```ast
(module
  (doc "\"\"\"module doc\"\"\"")
  (expr-stmt
    (strings
      (str "\"\"\"module doc\"\"\"")))
  (import
    (name a)
    (name b.c as d))
  (import-from .
    (name e))
  (import-from ..f
    (name g as h)
    (name i))
  (import-from j
    (star))
  (assign
    (target
      (name x))
    (target
      (name y))
    (value
      (int 1)))
  (ann-assign
    (target
      (name x))
    (annotation
      (name int))
    (value
      (int 2)))
  (ann-assign
    (target
      (name z))
    (annotation
      (name int)))
  (aug-assign +=
    (target
      (name x))
    (value
      (int 3)))
  (assert
    (name x)
    (message
      (strings
        (str "\"m\""))))
  (del
    (name x)
    (name y))
  (pass))
```

Compound statements.

```python
if a:
    pass
elif b:
    pass
else:
    pass
while a:
    break
else:
    pass
for i in xs:
    continue
else:
    pass
try:
    raise E from e
except E as e:
    raise
except:
    pass
else:
    pass
finally:
    pass
with a as b, c:
    pass
```

```ast
(module
  (if
    (branch
      (test
        (name a))
      (body
        (pass)))
    (branch
      (test
        (name b))
      (body
        (pass)))
    (else
      (pass)))
  (while
    (test
      (name a))
    (body
      (break))
    (else
      (pass)))
  (for
    (target
      (name i))
    (iter
      (name xs))
    (body
      (continue))
    (else
      (pass)))
  (try
    (body
      (raise
        (name E)
        (from
          (name e))))
    (except as e
      (type
        (name E))
      (body
        (raise)))
    (except
      (body
        (pass)))
    (else
      (pass))
    (finally
      (pass)))
  (with
    (item
      (name a)
      (as
        (name b)))
    (item
      (name c))
    (body
      (pass))))
```

Function and class definitions.

```python
@dec
def f[T, *Ts, **P, U: int](a, /, b: int = 1, *args, c, **kw) -> int:
    "doc"
    return a
def g(*, k):
    return
class C[T](Base, *bs, metaclass=M, **kws):
    """doc"""
```

```ast
(module
  (def f
    (decorator
      (name dec))
    (type-params
      (type-param T)
      (type-param *Ts)
      (type-param **P)
      (type-param U
        (bound
          (name int))))
    (params
      (param a)
      (param /)
      (param b
        (annotation
          (name int))
        (default
          (int 1)))
      (param *args)
      (param c)
      (param **kw))
    (returns
      (name int))
    (doc "\"doc\"")
    (body
      (expr-stmt
        (strings
          (str "\"doc\"")))
      (return
        (name a))))
  (def g
    (params
      (param *)
      (param k))
    (body
      (return)))
  (class C
    (type-params
      (type-param T))
    (bases
      (name Base)
      (star-arg
        (name bs))
      (keyword metaclass
        (name M))
      (double-star-arg
        (name kws)))
    (doc "\"\"\"doc\"\"\"")
    (body
      (expr-stmt
        (strings
          (str "\"\"\"doc\"\"\""))))))
```

Every kind of pattern.

```python
match s:
    case 1 | "s" | -2.5 | None | True | False:
        pass
    case [p, *q] | (p, q):
        pass
    case [*_]:
        pass
    case {"k": v, **rest}:
        pass
    case K(p, k=q):
        pass
    case a.b:
        pass
    case (z) if z:
        pass
    case 1 as n:
        pass
    case _:
        pass
```

```ast
(module
  (match
    (subject
      (name s))
    (case
      (or-pattern
        (literal-pattern
          (int 1))
        (literal-pattern
          (strings
            (str "\"s\"")))
        (literal-pattern
          (unary -
            (float 2.5)))
        (literal-pattern
          (none))
        (literal-pattern
          (true))
        (literal-pattern
          (false)))
      (body
        (pass)))
    (case
      (or-pattern
        (sequence-pattern
          (capture p)
          (star-pattern q))
        (sequence-pattern
          (capture p)
          (capture q)))
      (body
        (pass)))
    (case
      (sequence-pattern
        (star-pattern _))
      (body
        (pass)))
    (case
      (mapping-pattern
        (item
          (strings
            (str "\"k\""))
          (capture v))
        (rest rest))
      (body
        (pass)))
    (case
      (class-pattern
        (name K)
        (capture p)
        (keyword k
          (capture q)))
      (body
        (pass)))
    (case
      (value-pattern
        (chain
          (name a)
          (attribute b)))
      (body
        (pass)))
    (case
      (group-pattern
        (capture z))
      (guard
        (name z))
      (body
        (pass)))
    (case
      (as-pattern n
        (literal-pattern
          (int 1)))
      (body
        (pass)))
    (case
      (wildcard)
      (body
        (pass)))))
```

Atoms, displays, calls and slices.

```python
r = f(a, k=1, *s, **d).b[c:d:e]
t = (1, 2.0, True, False, None, ..., [1], {1}, {1: 2, **m}, (p), b"x")
*a, b = c
```

```ast
(module
  (assign
    (target
      (name r))
    (value
      (chain
        (name f)
        (call
          (name a)
          (keyword k
            (int 1))
          (star-arg
            (name s))
          (double-star-arg
            (name d)))
        (attribute b)
        (subscript
          (slice
            (lower
              (name c))
            (upper
              (name d))
            (step
              (name e)))))))
  (assign
    (target
      (name t))
    (value
      (tuple
        (int 1)
        (float 2.0)
        (true)
        (false)
        (none)
        (ellipsis)
        (list
          (int 1))
        (set
          (int 1))
        (dict
          (pair
            (int 1)
            (int 2))
          (spread
            (name m)))
        (paren
          (name p))
        (strings
          (bytes "b\"x\"")))))
  (assign
    (target
      (tuple
        (starred
          (name a))
        (name b)))
    (value
      (name c))))
```

Comprehensions, operators, conditional, lambda and assignment expressions.

```python
u = [e for e in xs if e], {e for e in xs}, {k: v for k, v in xs}, (e for e in xs)
w = not a, -a + 1 < b <= c, a if b else c, lambda q, *r: q, (n := 1)
```

```ast
(module
  (assign
    (target
      (name u))
    (value
      (tuple
        (list-comp
          (element
            (name e))
          (for
            (target
              (name e))
            (iter
              (name xs)))
          (if
            (name e)))
        (set-comp
          (element
            (name e))
          (for
            (target
              (name e))
            (iter
              (name xs))))
        (dict-comp
          (key
            (name k))
          (value
            (name v))
          (for
            (target
              (tuple
                (name k)
                (name v)))
            (iter
              (name xs))))
        (generator
          (element
            (name e))
          (for
            (target
              (name e))
            (iter
              (name xs)))))))
  (assign
    (target
      (name w))
    (value
      (tuple
        (unary not
          (name a))
        (compare
          (chain
            (unary -
              (name a))
            (binary +
              (int 1)))
          (op <
            (name b))
          (op <=
            (name c)))
        (if-exp
          (test
            (name b))
          (then
            (name a))
          (else
            (name c)))
        (lambda
          (params
            (param q)
            (param *r))
          (body
            (name q)))
        (paren
          (named n
            (int 1)))))))
```

A partial tree, shown for illustration only: this source has diagnostics, so its dump is
best-effort and not normative (see "Scope"); `error` stands for what could not be parsed.

```python
z = f"{}" f"{a b}"
```

```ast
(module
  (assign
    (target
      (name z))
    (value
      (strings
        (fstring
          (field
            (error)))
        (fstring
          (field
            (error)))))))
```

## 9. Changelog

**Security Revision — 2026-11-27: ONO-0044 (ADR-0008).** §2 `quoted`: the bidirectional and invisible
format characters of `lexical-grammar.md` §1 are printed as `\u{HEX}` (SR-RS-021). This affects only
best-effort dumps of files with errors; the normative dump of every error-free file is unchanged.
