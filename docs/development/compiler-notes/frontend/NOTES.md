# Frontend notes (crate boundaries and invariants)

Contracts: `specs/lexical-grammar.md`, `specs/grammar.md`, [bootstrap CLI diagnostics](../../bootstrap/specifications/cli-diagnostics.md), ADR-0003
(all in `tigr-control`). Every crate: zero third-party dependencies, `#![forbid(unsafe_code)]`,
`///` docs on every public item (`missing_docs` is a workspace lint, so a missing doc breaks the
"no warnings" build gate; `cargo fmt --all -- --check` and
`cargo clippy --workspace --all-targets -- -D warnings` are gates too), no panics on any input, deterministic output.

## Dependency order

```
tigr_span  <-  tigr_diagnostics  <-  tigr_lexer  <-  tigr_parser  <-  tigr_cli (binary `tigr`)
tigr_span  <-  tigr_ast  <------------------------------/
```

Lower crates never depend on higher ones. The semantic stages (`tigr_hir`, `tigr_sema`) sit between
`tigr_ast`/`tigr_diagnostics` and `tigr_cli`; their notes are `skills/sema/NOTES.md`.

## tigr_span

- `Span` = `FileId` + half-open byte range into the original file bytes (BOM included in offsets).
- `SourceMap::line_col`: 1-based line, 1-based column = 1 + scalars that end at or before the offset
  on its line (so the E0001 offset after a valid prefix counts the whole prefix). `LF` ends a line
  (`CRLF` is one terminator); a lone `CR` does not. A leading BOM does not occupy a column.
- Lookups are `O(log lines + 64)`: every file has column checkpoints every 64 bytes. Never
  reintroduce a scan from the start of the line (grammar section 11 performance rule).
- Position queries clamp out-of-range offsets and accept arbitrary (non-UTF-8) bytes.
- Untrusted text (Security Revision, SR-RS-021; lexical-grammar §1): `is_bidi_or_invisible` is the one
  definition of the 17 bidirectional / invisible format code points; `push_display_char` and
  `escape_display` write them (and control characters other than TAB) as `\u{hex}`. Every place that
  prints source-derived text for people goes through them (diagnostics renderer, AST dump, the CLI's
  `printable`). **KI-016:** never type such a character, or a backslash-u escape of one, in a source
  file, a test or an edit; build it with `char::from_u32(0x202E)`. `tests/` and `crates/` are scanned.
- Implementation limits (Security Revision, SR-CB-007; diagnostics-and-cli §1, §4.1): `Limits`
  (`source_bytes`, `items`; `Limits::DEFAULT` is `u32::MAX` for both) and `LimitExceeded` (its
  `message()` is the `E0500` text `program too large: more than N <what>`; its `span` is the
  construct that crosses the limit, `None` when the limit concerns the whole file — the counters
  return `None` and the phase that knows the construct adds it with `at(span)`). `Limits::next_id(len,
  what)` is the checked way to number a new item: identifiers are `0..items`, so `u32::MAX` is
  never an id (sentinels and `id + 1` stay safe). Limits are a value passed to the entry points
  that take one, never global state; only tests pass lowered limits. **No `as` narrowing of an
  index, count, offset or identifier anywhere**: use `try_from`/`Limits::next_id`, or state in an
  adjacent comment why the value is in range (widening needs nothing).
- `SourceMap::add_file` returns `FileId(u32::MAX)` (resolves to nothing) when even the default limit
  is exceeded; `try_add_file(path, bytes, &limits)` returns the `LimitExceeded` instead.

## tigr_diagnostics

- `Diagnostic.code` is a `&'static str` (`E` + 4 digits); codes are never reused.
- `Diagnostic.span` is `None` only for driver diagnostics (`E09xx`).
- Callers must call `sort_diagnostics` (file, start offset, code; stable) before rendering.
- `render_human`: first two lines are contractual; the location line is always one space + `-->`,
  whatever the gutter width. The excerpt is presentation: lines longer than 160 bytes are shown as a
  window around the span (`... text ...`), so the cost per diagnostic is bounded. Ends with
  `error: aborting due to N error(s)` when any error is present. The framing is fixed
  (diagnostics-and-cli §2): after the location line only excerpt lines matching `^ *[0-9]* *\|`,
  then attachment lines that start with exactly two spaces and `= ` (`ATTACHMENT_PREFIX`:
  `  = label: `, `  = note: `, `  = help: `; never aligned to the gutter), then one empty line.
  Every text that goes into a line passes through `one_line`/`excerpt_text`, so nothing can add
  a line. A unit test parses rendered output with a small framing checker; keep it passing when
  the excerpt changes.
- Display of untrusted text (diagnostics-and-cli §4.1): `one_line` (message, label, note,
  suggestion, path) and `excerpt_text` (source excerpt) also write the bidirectional and invisible
  format characters as `\u{hex}`; control characters stay `?` (TAB is kept in excerpts). The caret
  line uses `display_width`, so carets stay under the text they mark when an escape is wider than
  the character. JSON needs nothing: it is pure ASCII.
- `render_json`: one object per line, key order fixed by the spec, no summary line; span-less
  diagnostics use `"file":""` and zero positions.
- `push_json_string` emits pure ASCII (`\uXXXX`, surrogate pairs above the BMP). Use it for all JSON.

## tigr_lexer

- `lex(file, bytes)`: invalid UTF-8 gives exactly one `E0001` and **no tokens**; otherwise the
  stream always ends with balanced `Dedent`s and `Eof`. Diagnostics are returned unsorted.
- Indentation is applied lazily, when the first token of a logical line is produced. A physical line
  that yields no token (blank, comment-only, or only skipped error characters) produces no
  `Indent`/`Dedent`/`Newline`.
- `Newline` is emitted only at bracket depth 0, outside a backslash continuation, and only when the
  logical line has tokens. At EOF a zero-width `Newline` closes a line in progress.
- Malformed numbers produce no token; unterminated strings produce a token with `malformed = true`.
- Bracket recovery: an unmatched closer is emitted and ignored for depth; a mismatched closer pops the
  innermost opener (both `E0010`).
- Diagnostic ownership for formatted strings: the lexer owns `E0007` (it runs `scan_fstring_body` on
  every non-raw `FStr`, terminated or not, and reports only `escape_diagnostics`), the parser owns
  `E0012` (it reports only `diagnostics`). Character checks (C0 controls, stray BOM) for everything
  inside an `FStr`, fields included, are owned by the lexer scan of the literal. The public
  `lex_fragment` reports everything; only `lex_scanned_field` (used by the parser for fields of
  tokens that came from `lex`) skips exactly those characters. `parse_file` additionally
  removes diagnostics with identical code and span as a safety net. `lex_fragment` lexes a field expression from the original text
  (fragment mode: no logical lines).
- `FStringField::lexable_end` says how far the expression of a field can be lexed when it is not
  parsed: up to the first backslash, `#` or misquoted nested string of a terminated field, nothing
  for a blank or unterminated field. `FStringField::terminated` tells whether the closing `}` of
  the field was found. `scan_unterminated_fstring` scans a `malformed` (`E0006`)
  `FStr` token, whose body runs to the end of the token; `scan_fstring` is for terminated tokens
  only.
- `check_inner_char` is applied to every source character of a comment or literal, including the
  character consumed by an invalid escape: C0 controls, a stray BOM and the other bidirectional and
  invisible format characters (lexical-grammar §1, Security Revision; `tigr_span::is_bidi_or_invisible`)
  are `E0002`, one per occurrence, span = the character, message with the code point as `U+XXXX`;
  non-ASCII in bytes is `E0011` in addition. `already_checked_by_literal_scan` must stay in step
  with it (same character set), or a replacement field reports a character twice or not at all.
  Lexer messages never embed such a character: they name the code point or use `escape_display`.
  Tests: `crates/tigr_lexer/tests/security.rs`, `crates/tigr_parser/tests/security.rs` (`SEC-01`,
  `SEC-02`).
- `dump_tokens` is the `tigr dev tokens` format; `text` is JSON-escaped to pure ASCII.

## tigr_ast

- Raw source text is stored for literals; nothing is decoded. Docstrings (`Doc`) are recorded on
  `Module`, `ClassDef`, `FuncDef` and the docstring statement also stays in the body.
- `elif` chains, comparison chains, chained assignment targets and adjacent strings are flat `Vec`s.
- **Left-spine invariant:** `Binary.lhs`, `Attribute.value`, `Subscript.value`, `Call.func` chains are
  built by loops and can be arbitrarily long. `Expr` has an iterative `Drop` and `dump_module` walks
  the spine iteratively. Any new recursive pass over `Expr` must do the same (see crate docs).
- Because `Expr` implements `Drop`, fields cannot be moved out of an `Expr`; match on `&expr.kind`.
- Dump: a left spine is printed flat as `(chain base step...)` (steps: `binary OP`, `attribute NAME`,
  `subscript`, `call`), so output is linear in the input. The format (node heads, field order,
  atom syntax) is **normative** (grammar §13): `docs/ast-dump.md` is this repository's copy of
  `specs/ast-dump.md` (normative for files without error diagnostics only; partial trees after
  recovery are best-effort), and a change to the dump needs a spec change first, then the document,
  the dump code and `tests/fixtures/*/ast.txt` together. Three parser unit tests tie the
  document to the code: the documented heads are exactly the heads the dump prints, every
  `python` + `ast` example is the exact dump, and every head occurs in such an example.

## tigr_parser

- `parse_file` = lex + parse + sorted diagnostics. `parse` runs the descent on its own 32 MiB thread
  (`PARSER_STACK_BYTES`), so callers need no special stack.
- Error protocol: a failing function reports its diagnostic and returns `Err(Bail)`; only statement
  level functions catch it. `Bail::MidLine` = skip to the next `NEWLINE`; `Bail::LineStart` = the
  cursor is already at a line start, do not skip. Block-level functions never fail.
- Recovery (grammar §11): after a broken compound header the following `INDENT` block is parsed
  normally and trailing `elif/else/except/finally` headers are skipped; an indented group after a
  broken simple statement is accepted without `E0103`. The function/loop context is preserved and
  adjusted by the known header kind (`Recovery`: def, class, loop; a decorated statement is
  classified by the keyword after its decorator lines; the classification is cached per decorator
  run in `Parser::decorator_run`, never rescanned per line), so `E0108` is still reported. A recovered
  loop `else` suite is outside the loop.
- AST shape follows CPython: `a[*b]` has a one-element tuple index, like `a[*b,]`.
- Two limits, both `E0109`, both abort the parse (cursor jumps to `Eof`, later diagnostics
  suppressed): the nesting counter (`enter`/`leave`, `MAX_NESTING` = 200) for every expression and
  pattern recursion cycle (brackets, call/subscript, prefix operators, `**` right side, binary right
  side, conditional expression, lambda, bracketed pattern and class-pattern arguments, f-string
  field), reported at the token that opens the level (`enter` after consuming that token,
  `enter_here` when it is still the current token: `lambda`, pattern brackets); and the indentation counter (`bump_indent`, `MAX_INDENTATION` = 99) that bounds block
  recursion. Blocks do not use `enter`. A compound statement in a one-line suite is an error and is
  skipped, never parsed recursively. Every new recursive rule must pass through one of the two.
- Targets are parsed as expressions and validated afterwards (`check_target`, `E0105`); `for`,
  comprehension, `del` and `with ... as` targets are parsed at `bitor_expr` level so `in` is not eaten.
- `with (` is parsed speculatively as a parenthesized item list and rolled back (position, depth,
  diagnostics) if it is not followed by `:`. This is the only backtracking point.
- Soft keywords: `match` statement detection is `looks_like_match` (grammar §7); `case` only inside
  a match block. `type` is not a soft keyword: `type X = ...` is a generic `E0100` (grammar §9, the
  one exception to the `E0107` rule).
- f-strings: `scan_fstring` gives the structure, each field expression is lexed with
  `lex_scanned_field` from the original text and parsed by a sub-parser that shares the nesting
  depth and nothing else (no per-field copies of parser context). The field's `{` is
  the opener of its nesting level (`enter_at`), so `E0109` points at the brace.
- Skipped formatted strings (ONO-0020): tokens that recovery skips are never parsed, so
  `skip_to_newline` and the field sub-parser (for the tokens left after its error) call
  `salvage_fstring`, which lexes the fields and reports **only lexical** diagnostics (and records
  them in `field_lexical`). `E0012` and syntax errors of skipped code are not reported. Every
  token is either parsed or salvaged, never both; any new code that drops tokens must salvage.
  The same routine handles what the normal path does not parse: an unterminated `FStr` token
  (`parse_fstring` salvages its complete fields, so the result does not depend on recovery; in
  such a token every field with `FStringField::terminated` is lexed whole, whatever `expr_ok`
  says, because the literal is never decomposed: lexical grammar §2.3) and, in a terminated
  token, a field with a structure error (`salvage_field` lexes `[expr_start, lexable_end)` and
  drops the `E0009` that cutting the expression would invent).
- Loop `else` recovery (ONO-0020): `parse_loop_else` sets `Parser::loop_else_failed` when the
  `else` header of a `while`/`for` is malformed; `parse_compound_into` then recovers with
  `Recovery::Keep` (the suite is outside the loop, in the enclosing context).
- Context-sensitive rules of grammar §9a (ONO-0020; the language baseline is CPython **3.12**:
  where 3.11 and 3.12 differ, 3.12 wins, and such tests say that they are source-traced):
  - patterns, checked per `case` after the whole `match` is parsed (`check_pattern`): duplicate
    binding, alternatives binding different names, irrefutable pattern that is not last
    (`allow_irrefutable` is false for a non-last alternative and for a non-last case without
    guard; sub-patterns of sequences, mappings and classes always allow it): `E0100`. Bindings
    are kept as name -> span of the name token, so a duplicate is reported at a name also when it
    comes up through an or-pattern (the token of the first alternative). **Exactly one
    diagnostic per `case` pattern**: `parse_case` removes the `E0100`-`E0106` diagnostics that
    parsing the pattern produced (`take_pattern_candidates`; an unexpected token after the
    pattern counts as one) and hands them to `parse_match`, `check_pattern` adds its findings to
    `Parser::pattern_candidates`, and `report_first_pattern_diagnostic` emits the one with the
    smallest start offset (structural first on a tie). This happens while parsing, i.e. before
    `drop_cascades`, as §9a requires. A case that is dropped although its pattern is complete (a
    bad token after the pattern, a malformed guard) goes through `report_dropped_case_pattern`:
    the rules are checked there too (with irrefutable patterns allowed, the case's position
    being unknown) before the earliest candidate is picked, so `case [x, x] +:` reports the
    duplicate `x`, not the `+`;
  - assignment expressions in comprehensions are **not** parser rules (grammar §9a "Not parser
    rules"): `:=` in a comprehension iterable, rebinding an iteration variable, or inside the
    comprehension's own target need scopes, private-name mangling and type-parameter scopes and
    belong to name resolution. The parser has no comprehension, lambda or class context for
    names and must not grow one; it accepts `[(i := 1) for i in xs]`. The only `:=` rules here
    are about the target token: `__debug__` and `None`/`True`/`False` (`parse_named_expr`);  - `__debug__` (`DEBUG_NAME`): `E0105` as a target (`check_debug_target`; attributes named
    `__debug__` only for plain stores, not `del` or augmented assignment, reported at the
    attribute name so that the root-cause rule sees its real position), `E0104` as a parameter,
    `E0100` in every other binding position (`forbid_debug_name`);
  - `None`/`True`/`False`: as a target `E0105` (`target_problem`, and `NONE := ...` in
    `parse_named_expr`), as a keyword-argument name `E0100` at the constant (`parse_args`),
    elsewhere the ordinary `E0100`.
- `parse` and `parse_file` both end with `dedupe_diagnostics` (same code and span = one
  diagnostic); `parse_file` repeats it over the lexer's and the parser's diagnostics together.
- Root-cause filter (`drop_cascades`): `E0100`–`E0106` that start at or after the first lexical error
  of their logical line are dropped; earlier ones are kept. One rule for the whole file: lexical
  errors found while lexing replacement fields (`Parser::field_lexical`) are included, and field
  sub-parsers do no filtering of their own.
- Duplicate keyword-argument and parameter names are detected with a `BTreeSet` (no linear rescans).
- `E0108` also covers `from m import *` inside a function or class body (`scope_depth > 0`).

## tigr_cli

- `COMMANDS` and `DEV_SUBCOMMANDS` are the tables behind dispatch, `help` and `capabilities`; add
  commands there only. Names in each table are unique; the manifest always has every field of
  diagnostics-and-cli §6 and its `implemented`/`planned` lists are disjoint (unit-tested).
- `check`, `dev tokens`, `dev ast`, `dev hir` take exactly one file plus optional `--diagnostic-format human|json`.
- `check` and `dev hir` share `analyze_source`: lex + parse, and `tigr_sema::analyze` only when there is
  no lexical or syntax diagnostic. `dev hir` prints the dump only for an accepted file. Fixture goldens:
  `diagnostics.jsonl` (`dev ast`), `check-diagnostics.jsonl` (`check`), `hir.txt` (`dev hir`).
- `FEATURES`: `name_resolution`, `type_check` and (since ONO-0015) `codegen` are `true` (G1 subset);
  `codegen` is tied to `tests/native_conformance.rs` (see `docs/development/compiler-notes/backend/NOTES.md`).
  Driver errors (`E0900`–`E0904`) honour a well-formed `--diagnostic-format json` anywhere in the arguments.
- A flag on a planned command is `E0901`; only a flag-free invocation of a planned command is `E0902`.
- `--diagnostic-format <v>` may also stand between `dev` and its subcommand; before the command word
  or given twice it is `E0901`.
- Build profile (`Cargo.toml`): `codegen-units = 1`, `incremental = false` (keeps the MinGW link line
  short; a response file breaks on non-ASCII checkout paths) and `opt-level = 1` for `dev` (the
  acceptance binary is `target/debug/tigr` and large inputs must stay fast).
- `run` returns an `Outcome` (stdout text, stderr text, exit code) and performs no process I/O.
- `run_guarded` is the panic boundary (exit 2) and runs the job on a 64 MiB worker thread; all
  compiler work must go through it.
- `lower_verified` lowers with `tigr_mir::try_lower(program, &Limits::DEFAULT)`; an exceeded limit is
  an `E0500` (exit 1), not an internal error. `limit_diagnostic` places it at `LimitExceeded::span`
  (a per-function limit: the function) or reports it without a position (the whole file or
  program). `lower_verified_within` takes the limits, for the unit tests of that report.
- `crates/tigr_cli/tests/security.rs` runs the frontend Security Revision cases of the conformance
  plan (§5a) against the built binary: `SEC-01`–`SEC-13` as far as the frontend and `dev eval` can
  show them (`SEC-14`/`SEC-15` need a compiled program). The maximal-depth generator shared by the
  sema, MIR, evaluator and CLI tests is `tests/support/sec03.rs` (included with `#[path]`). It builds
  three files: the one of `SEC-03` (`p` alone, 199 of 200 expression levels), the maximal-depth one
  (`p` and `q`, the 200th level, which grammar §4 assigns to the implementation's own test) and the
  deepest tree. Every new phase or `dev` dump must be added to all three tests (grammar §4 "Depth
  limits for every phase"), and "one level more" always means one single level (`q + 1`, one minus
  sign), each rejected with exactly one `E0109`.
- Exit codes: 0 success, 1 user error, 2 internal compiler error.

## Self-hosted Windows externs

`@extern("C", dll="...", name="...")` separates the module binding from the DLL export.
The compiler compares all loaded declarations of an export by their C signatures and
reports both decorator locations when they differ. The Windows PE writer shares one
import slot for matching declarations under both stack and SSA.

## Self-hosted binary32 conversions

- `f32_bits(x: float) -> int` rounds to IEEE binary32, ties to even, and returns the
  unsigned bit pattern. `f32_from_bits(n: int) -> float` widens the binary32 encoded
  by the low 32 bits and quiets signaling NaNs.
- Both built-ins load `runtime/float_f32.tg` and use the same runtime functions as
  `mem.write_f32` and `mem.read_f32`.
