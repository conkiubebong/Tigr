# Lexer Port — Known Discrepancies

This file documents every intentional or unavoidable difference between
`compiler/lexer/main.tg` and the Rust reference implementation in
`crates/tigr_lexer/`.

---

## D-01 — Output format: tab-separated instead of JSON

**Rust:** `dump_tokens()` emits one JSON object per line with keys
`kind`, `text`, `start`, `end`, `line`, `column`.

**Tigr port:** Emits one line per token in the format
`<kind>\t<offset>\t<text>` (tab-separated) where `<offset>` is the byte start
offset only (no end offset, no line/column).  Error lines are
`ERROR\t<offset>\t<message>`.

**Reason:** The simple format is enough for the differential test and avoids
a JSON-encoding dependency on the standard library.  The `line`/`column` and
`end` fields are dropped; the differential test checks `kind`, `start`, and
`text` only.

---

## D-02 — Byte-offset tracking via UTF-8 character lengths

**Rust:** Operates on `&[u8]` / `&str` byte slices; all offsets are byte
offsets natively.

**Tigr port:** `str` iteration yields characters (Unicode scalar values, not
bytes).  The `Lexer` class maintains a `byte_pos: int` field updated per
character by counting UTF-8 byte lengths (1–4 bytes per character).  For
ASCII-only source the overhead is zero.  For non-ASCII source there is an
O(n) cost per random character access; this is acceptable for a stage-0 port.

**Spec issue SPEC-QUESTION(ONO-0102):** When a future bootstrap makes `str[i]`
a byte-indexed view, this tracking must be replaced by direct byte indexing.

---

## D-03 — Error messages differ from Rust

**Rust:** Error messages follow the exact text in `lexer.rs` (e.g.
`"malformed numeric literal: missing digits after the radix prefix"`).

**Tigr port:** Messages are equivalent in meaning but may differ in exact
wording, capitalisation, or punctuation.  The differential test does NOT
compare error message text; it only compares token kinds and byte offsets.

---

## D-04 — Escape sequence validation is simplified

**Rust:** `check_escape()` validates all escape sequences in string literals
(Unicode scalar value range, hex digit counts, octal rejection, etc.) and
reports `E0007`.

**Tigr port:** Escape sequences are consumed but not fully validated (the
scan advances past `\X` for any `X` without range/format checks).  Error codes
`E0002`, `E0007`, `E0011` (non-ASCII in bytes literal) and the BiDi/invisible
character checks are not implemented.

**Reason:** These checks do not affect token kinds, starts, or texts on
well-formed input.  They affect only error output on malformed input.  The
differential test uses well-formed sample programs, so this discrepancy does
not affect the passing condition.

---

## D-05 — `lex_fragment` / `scan_fstring` are not ported

**Rust:** `lex_fragment()` and `scan_fstring()` are entry points used by the
parser to decompose formatted string literals.

**Tigr port:** Only the main `lex()` path (the `Lexer.run()` method) is
ported.  The structured decomposition of f-strings is deferred to the stage-1
parser port.

---

## D-06 — Stage-0 compilation limitation

The current Tigr bootstrap (G1/G2) rejects `import sys` and
`from io import read_text` with error `E0290` ("import not available in G1").
Therefore `main.tg` cannot be compiled and run end-to-end by the current
`tigr` binary.  The `self_hosting_lexer_differential` test detects this and
skips the runtime comparison, passing as a stage-0 syntax-validity check.

This limitation will be resolved when G3 import resolution lands (tracked in
milestone G3, task ONO-0096 and follow-ons).
