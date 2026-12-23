# Owned-subexpression static check: progress and a scope correction (2026-12-14)

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: the lowering code is in `compiler/mir/lowering/`.

Follow-up to `owned-subexpr-release-gap-2026-12-14.md` (branch `feat/leak-gate-infra`).
That design proposed: "a simple forward dataflow over the already-built MIR... reuse
whatever under/can reachability machinery `MIR.md:726-737` describes for exception
padding." Having now read the actual lowering code (`compiler/pipeline/v2.tg`,
`MirLowerer`, `m8_rewrite`, `m8_owned_expr`, `temp_str`, `temp_list`), that reuse does
not work, for a structural reason worth recording so the next person does not retry it:

## Why a post-hoc MIR pass can't recover this information

The exception `under`/`can` analysis answers a question about the *call graph*
(which functions might run with a pending exception) from information that is present
in the finished MIR (every `call`/`call_virtual`/`fn_call` names its callee). It is a
fixed point over calls that are all explicit in the output.

The owned-subexpression bug is different in kind: `m8_owned_expr`/`temp_str`/
`temp_list` are *consulted while lowering a specific AST node*, and when one of them
wrongly answers `False` for a value that is actually fresh, **the emitted MIR contains
no marker that anything was skipped.** The retain/release bracketing
(`temp_save`/`temp_free`, or the `store`/`load`/`release` triad `m8_rewrite` inserts
for named locals) simply does not appear — there is no `m8_owned` tag, no leftover
`store __tstr_N` missing its `release`, nothing. A pass walking the finished
instruction stream sees a function that merely computes a value and passes it to a
call, which is exactly what a *correct* borrowed-value call site also looks like. The
information needed to tell the two apart (was `m8_owned_expr` true for this value at
lowering time?) exists only in the lowerer's own control flow, not in its output.
Confirmed by inspection, not assumption: all three fixed/open variants
(`2dd9abe`, `d28e813`, `69a7ad2`, and the still-open free-function-argument shape) are
exactly this — a classifier function returning `False` and the lowering code
dutifully emitting nothing extra, correctly to the letter of what it was told.

## What is checkable instead

The real defect surface is **the lowerer's own source code**: every call site of
`self.lower_expr(ast, info, <child>, out, imports)` that passes the result on to
something that keeps it (a call argument, a binop operand that survives into a new
value, an attribute receiver) needs the child's ownership handled one way or another.
Whether it is handled is a property of the 100+ call sites of `lower_expr` in
`pipeline_v2.tg`, not of any one compiled program.

A first-pass heuristic audit is at `.scratch/mem9check/audit_owned_subexpr_sites.py`:
for every `self.lower_expr(ast, info, X, out, imports)` call, it checks whether any of
`save_temp_str` / `save_temp_list` / `temp_free` / `temp_save` / `m8_keep` /
`m8_owned_expr` / `m8_user_call` / `save_dict_key` / `release_dict_key` appears within
6 lines either side. Run: `python audit_owned_subexpr_sites.py
compiler/pipeline/v2.tg` (use the real Python at
`C:\Users\Admin\AppData\Local\Programs\Python\Python312\python.exe`, not the Store
alias). Current result: **104 call sites found, 78 flagged** (no bracketing marker
nearby). This is *not* a pass/fail gate — most flagged sites are very likely correct
(their child is a plain name/attribute already known borrowed, or the bracketing
happens in a caller further away than the 6-line window, or the destination type is
never counted). It is a triage list, the same kind of list that would have had to be
built by hand to find the three bugs already fixed. Treat a flagged site the way each
of those three was found: read the function, determine the child's possible types,
and check by hand (or with a throwaway probe under `--mem-stats`, same method used all
session) whether an owned value can reach that site unbracketed.

## What this is not

Not a build-time gate, not wired into `check_mem.ps1` or `check_all.ps1` — it would
produce 78 "failures" today, nearly all probably not bugs, so gating on it as-is would
immediately train everyone to ignore it. It needs either (a) a per-site allowlist built
by triaging all 78 once (expensive, one afternoon of careful reading, not a one-sitting
fork task), or (b) a sharper heuristic that actually reasons about the child's static
type and the consuming node's semantics closely enough to drop the false positives —
which is most of the way to re-implementing `m8_owned_expr` itself as a *checker*
instead of as the thing being checked, a real engineering project on the scale the
original design doc estimated ("roughly the size of one of the ADR-0023 M-steps"), not
completed here.

## Status

- `.scratch/mem9check/audit_owned_subexpr_sites.py`: working, run once, output above.
  Not wired into any gate.
- No build flag added (the originally proposed `--check-owned-release` MIR pass was
  not implemented — per the analysis above, it cannot be implemented as a pass *over
  already-lowered MIR*; it would have to be a lint pass over the lowerer's own
  source, i.e. a meta-check, which is what the audit script is a first draft of).
- Triage of the 78 candidates: not done. That is the next concrete, boundable task —
  smaller than inventing the static check from scratch, since the tool to generate
  candidates now exists.
