# `tests/conformance/`

`g1-conformance-plan.md` in this directory is a verbatim copy of `specs/g1-conformance-plan.md` of the
`tigr-control` repository at **revision 3** (173 cases and one target-oracle case). Data-driven
tests read it: `crates/tigr_sema/tests/conformance.rs` and
`crates/tigr_cli/tests/eval_conformance.rs` (both assert the count of 174), and
`crates/tigr_mir/tests/mir.rs` and `crates/tigr_sema/tests/robustness.rs` (which take its accepted
programs). It is kept byte-identical to that revision and is not edited here.

## Superseded for the Security Revision

The copy predates the Security Revision (ONO-0044, ADR-0008). It does **not** contain section 5a (the
cases `SEC-01` to `SEC-15`) nor the rules C-12 to C-16, and it must not be read as the definition of
any of them. For those the only source is `specs/g1-conformance-plan.md` in the control repository.

The `SEC-*` cases that the frontend and `tigr dev eval` can show are implemented as tests, not as
plan text:

| Cases | Tests |
|---|---|
| `SEC-01`, `SEC-02` | `crates/tigr_lexer/tests/security.rs`, `crates/tigr_cli/tests/security.rs` |
| `SEC-03` and the implementation's own maximal-depth programs (`specs/grammar.md` §4) | generator `tests/support/sec03.rs`; `limits.rs` of `tigr_sema`, `tigr_mir`, `tigr_eval`; `crates/tigr_cli/tests/security.rs` |
| `SEC-04` to `SEC-13` (frontend and `dev eval` side) | `crates/tigr_cli/tests/security.rs` |

`SEC-03` in particular is defined by a generator whose parameter `p` is measured on the complete
64-function file; the tests search `p` on every run and never read it from a document.

Bringing the copy to the current revision adds cases that the data-driven tests were not written for
(generated cases, cases without a source block) and changes their counts; that is a task of its own.
