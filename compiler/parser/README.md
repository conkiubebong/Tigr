# Self-Hosting Stage 1 — Parser port

**Task:** ONO-0109  
**Stage:** 1 (parser, follows stage 0 lexer in `compiler/lexer/`)

## What

`compiler/parser/main.tg` is an Tigr-language port of the recursive-descent
parser from `crates/tigr_parser/src/`.  It reads a token stream (in the
tab-separated format produced by `compiler/lexer/main.tg`) and writes a
JSON array to stdout where each element is a top-level declaration AST node.

## Grammar coverage

The parser handles:

- Module-level function definitions (`def f(x: int) -> int:`)
- Simple statements: assign, annotated assign, augmented assign, return,
  `if/elif/else`, `while`, `for x in ...`, `pass`, `break`, `continue`
- Expressions: literals (int, float, str, fstr, bool, None), identifiers,
  binary operators, unary operators, calls, subscripts, attribute access,
  comparison chains, tuples, lists, dict displays, lambda
- Class definitions (structural, body consumed but not emitted in top-level
  output to keep JSON compact)
- Import statements (`import X`, `from X import Y`)

## Output format

A JSON array of AST node objects, one per top-level declaration.  Each object
has at minimum `"kind"`, `"name"` (where applicable), and `"start"` (byte
offset).  Additional fields depend on the node kind; see the docstring at the
top of `main.tg` for the full list.

## Usage

```sh
# Lex a source file, pipe the tokens to the parser
tigr dev tokens source.tg | tigr run compiler/parser/main.tg

# Or pass the token file as an argument
tigr dev tokens source.tg > tokens.txt
tigr run compiler/parser/main.tg -- tokens.txt
```

## Gate

`cargo test -p tigr_cli --test self_hosting_parser` runs 15 tests.
Tests PARSER-01 through PARSER-05 verify the file exists and is syntactically
valid.  Tests PARSER-06 through PARSER-15 are runtime tests: they compile and
run the parser on small token streams and verify the JSON output.  The runtime
tests skip gracefully when the bootstrap cannot yet compile the parser (stage-0
limitation: `import sys` / `from io import read_text` are not yet available,
error `E0290`; see `compiler/lexer/DISCREPANCIES.md` §D-06 for the
analogous lexer limitation).

## Discrepancies from the Rust parser

- **No error recovery:** the Tigr parser records errors in `self.errors` but
  does not implement the sophisticated recovery logic of the Rust parser.
- **Body not emitted:** function and class bodies are parsed (to consume the
  tokens) but not included in the top-level JSON output.
- **Comparison start offset:** the `start` field on `Cmp` / `CmpChain` nodes
  points to the token after the last operator rather than to the left operand
  (simplification).
- **Import:** dotted module names (`a.b.c`) are stored as a concatenated string
  rather than a list of name segments.
