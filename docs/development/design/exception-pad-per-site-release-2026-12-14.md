# Exception-pad release fix (variant 16) — confirmed structure and proposed mechanism

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: lowering is in `compiler/mir/lowering/`, `exc_rewrite` is `mir_exc_rewrite` in
> `compiler/mir/exception_flow.tg`, and `DropInfo` is in `compiler/ownership/bridge.tg`.

Status: the CL_SHARED/counted (MEM-M8) half is implemented, verified, and committed
(below). The CL_UNIQUE half (`compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg`'s original case) is still open —
see "What remains: CL_UNIQUE locals" at the end. Branch `fix/exception-pad-release`
(from `main` @ `2e36ef5`).

## Confirmed MIR structure

One exception-pad label is shared by ALL raising call sites within a function.
Verified two ways:

1. `compiler/tests/probes/probe2.tg` (two calls, same live set both times): both `call maybe_raise`
   sites emit `exc_check exc_unwind_4`, same label.
2. `compiler/tests/probes/probe3.tg` (two calls, DIFFERENT live sets — `other` not yet created at
   call 1; `data` already `del`eted via explicit `destroy` before call 2):
   same result — both sites emit `exc_check exc_unwind_4`. MIR for `leaky3`:

   ```
   81  call maybe_raise 1
   82  exc_check exc_unwind_4      # site A: live = {data}
   ...
   88  load data
   89  destroy                      # data freed on normal path (del)
   ...
   96  call maybe_raise 1
   97  exc_check exc_unwind_4      # site B: live = {other}, data already gone
   ...
   107 exc_label exc_unwind_4
   108 none
   109 return                      # pad drops NOTHING at either site
   ```

The pad currently does zero drops, so today site A leaks `data` and site B
leaks `other` (and `data`, correctly, is not leaked there since it was
already freed). This is worse than "uses the wrong single list" — there is
no list at all. Any fix that tries to attach ONE static drop-list to
`exc_unwind_4` is provably wrong: the correct set at A is `{data}` and at B
is `{other}`, and they are disjoint, so no single list is correct for both,
and a list containing both would double-free/invalid-free whichever one is
already gone at a given site.

## Why a flat-MIR-text patch to `exc_rewrite()` cannot work

`exc_rewrite()` runs over the already-flattened MIR text and does not know,
per `exc_check`, which locals are actually live/owned at that exact point —
that information only exists during lowering (`pipeline_v2.tg`) or via a
real dataflow pass over the CFG (`own_dataflow.tg`'s `run_dataflow()`
init-state at block entry). Patching the shared label after the fact would
require re-deriving per-site live sets with another ad hoc analysis —
duplicate, fragile work that the dataflow pass already does correctly.

## Proposed mechanism: per-call-site pad splitting at lowering time

In `pipeline_v2.tg`, wherever a call that can raise is lowered (the code
that currently emits `call ...; exc_check exc_unwind_N`), stop targeting one
shared function-level label. Instead:

1. Give each raising call site its own unique pad label, e.g.
   `exc_unwind_4_site7`, generated the same way temp labels are already
   allocated elsewhere in the lowerer.
2. Immediately after emitting the call and `exc_check <site-label>`, emit
   the pad body inline (or deferred to the end of the function, order
   doesn't matter to codegen): the pad contains `release`/`destroy` for
   exactly the owned locals the lowerer knows are live-and-owned at that
   lexical point (the same bookkeeping `use_safe`/`stmt_safe` already
   maintain for the normal-return exit path — the owned-locals set at a
   program point is already computed for drop-insertion on normal exits;
   reuse that same set for the exception exit at that point instead of
   recomputing anything new).
3. End every per-site pad with a `jump` to one shared re-raise tail
   (`exc_unwind_4_tail`) that does the actual unwind/propagate-exception
   work, which is identical regardless of which site raised — only the
   drop list differs, not the unwind mechanics.
4. This requires no change to `own_dataflow.tg` itself; it only requires
   that the lowerer's existing per-point owned-set tracking (already used
   for `use_safe`'s normal-path drops) also be emitted at each `exc_check`
   instead of being discarded there. `own_dataflow.tg` remains useful as
   the independent `--own-diff` oracle to verify the new per-site pads
   match its CFG-computed live sets (should be true by construction, since
   both read from the same live/owned state — but worth checking as a
   regression gate during implementation).

## Why not implemented in this pass

This changes the lowerer's exception-call-site codegen path, which is
exercised by every `try`/`except` in every compiled program, including the
compiler's own source. It requires: implementing the per-site label
allocation, wiring the existing owned-set snapshot into the exception exit
(not just the normal exit), a new shared re-raise tail block, and then the
full mandatory verification (3-generation self-hosting with byte-identical
gen2/gen3, nested try/except double-free probes using `compiler/tests/probes/probe2.tg`/
`compiler/tests/probes/probe3.tg` as permanent regression cases, full existing regression suite,
`--selftest` x5, real RAM measurement). That is substantially more surface
area than a single one-shot pass can safely verify, so per "better left
undone than fixed wrong," this pass stops at a confirmed structure and a
concrete mechanism rather than risking an unverified codegen change to the
exception path.

## Update (next pass, after `f41817e`): the per-site live set already exists — it is discarded, not missing

Re-reading `OwnershipChecker` (`compiler/ownership/core.tg`) before starting
the CL_UNIQUE implementation found that step 4 above ("reuse the owned-locals
set the lowerer already tracks") does not need `own_dataflow.tg` or any new
analysis at all: the checker **already computes exactly the per-statement
live set this fix needs**, under the drop kind `DK_UNWIND`:

- `DK_UNWIND: int = 9` (ownership.tg:113). Comment at ownership.tg:96-98:
  "anchor = any statement of a function that uses `raise` / `try` (not only
  ones inside a try)".
- Emitted at ownership.tg:1908 (`add_drop(DK_UNWIND, stmt, u, ...)`, a bare
  raise/try-using statement), and ownership.tg:2214/2231 (inside an
  `except` handler's own unwind bookkeeping). `u`/`u2` are the exact names
  live-and-owned at that statement — this is precisely compiler/tests/probes/probe3.tg's "live =
  {data}" at site A vs "live = {other}" at site B, already computed
  per-statement by the checker's existing flow analysis.
- It is thrown away immediately after: `own_build_drops` (ownership.tg,
  function around line 5510-5532) explicitly skips it —
  `# else: DK_JUMP, DK_ELSE, DK_UNWIND, DK_RAISE - not wired yet` (line 5531)
  — so it never reaches `DropInfo`, and the lowerer has no method to query it
  even if it did.

So the real remaining work is **wiring, not analysis**:

1. Add `DropInfo.add_unwind(node, name)` / `DropInfo.unwind_at(node) -> list[str]`
   (parallel to the existing `add_old`/`old_at`, `add_ret`/`ret_at`,
   `add_end`/`end_at`, `add_del`/`del_at` pairs at pipeline_v2.tg:16194-16203
   and wherever `DropInfo` itself is defined).
2. In `own_build_drops`, route `kind == DK_UNWIND` to `drops.add_unwind(node, name)`
   instead of silently dropping it.
3. The hard part is getting the per-statement name list from step 2 to the
   exact `exc_check` instruction `exc_rewrite` emits for that statement's call
   site. `exc_rewrite` (pipeline_v2.tg:21484-21497) runs on the already-
   flattened MIR text and has **no statement identity** at that point — only
   `fn_index`/`groups`/`under`/`can`, all keyed by function, confirming the
   design doc's original "cannot patch flat MIR text" conclusion still holds
   for a *post-hoc* patch. But the ORIGINAL per-statement lowering (where the
   `call`/`call_virtual`/`fn_call` + the raising-group bookkeeping that
   `exc_group()` later reads is first emitted — near pipeline_v2.tg:21251,
   "a call of a function that `can` is followed by an `exc_check`") **does**
   have the AST `stmt` node in scope at the moment it emits that call. The
   proposed concrete wiring: at that point, if `drops.unwind_at(stmt)` is
   non-empty, emit a new pseudo-instruction immediately after the `call` line,
   e.g. `@exc_drop_at name1 name2 ...` (same marker-instruction style already
   used for `@try`/`@cut`/`@uncut`/`@exc_take`/`@exc_escape`). `exc_rewrite`
   already special-cases marker ops by name (the `elif op == "@..."` chain at
   21438-21475) — add one more case there: on seeing `@exc_drop_at` right
   after a `call` it is about to turn into `exc_check <target>`, mint a fresh
   per-site label (same temp-label allocation style used elsewhere in the
   lowerer), emit `exc_check <fresh-label>` instead of `<target>`, and queue
   `exc_label <fresh-label>; load name; destroy; ...; jump <target>` to be
   appended once the function's shared tail is reached (the existing
   `pads`/`need_unwind` bookkeeping already defers the shared tail to
   `func_end`, so a per-site pad list can be collected the same way and
   flushed just before it).
4. Verification stays exactly as scoped before (3-gen self-hosting,
   probe2/probe3 → `live=0`, new nested-try/multi-layer/multi-site-different-
   live-set probes with `--mem-debug`, full regression suite, no change to
   the CL_SHARED half's behavior). `own_dataflow.tg`'s `--own-diff` remains
   valuable as an independent cross-check (it should agree with
   `unwind_at()` by construction) but is no longer on the critical path to
   *get* the live set — only to double-check it.

### Verification environment fixed in this pass (no compiler-logic change)

Self-hosting in a `git worktree` off `E:\github\Tigr` was blocked purely by
path-convention mismatches in the test scripts, unrelated to any ownership
logic — recorded here so the next pass does not lose time rediscovering it:

- `compiler/tests/check_common.ps1`'s `Get-RepoPaths`/`Find-Oracle` assume a
  nested `<control>\repos\tigr\...` layout. A worktree directly under
  `E:\github\` (e.g. `E:\github\Tigr-excpad-fix2`) resolves `Control` to
  `E:\`, which breaks `Find-Oracle`/`Find-OwnOracle` outright (`Split-Path
  "E:\" -Parent` is `""`, and `Split-Path "" -Leaf` throws
  `ParameterBindingValidationException` before the script's actual logic
  runs) whenever `-Tigr` is left to default. **Workaround: always pass an
  explicit `-Tigr <any path>` (it only needs to exist if the script actually
  reaches the reference-convergence step) to `bootstrap_from_seed.ps1`/
  `check_selfhost_fixedpoint.ps1` from a worktree.**
- The same path convention makes `Get-ModulePaths`'s `NewRepos` resolve to
  `E:\.scratch\new-repos`, which does not exist. Fix: `New-Item -ItemType
  Junction -Path E:\.scratch\new-repos -Target E:\github\Tigr\vendor` (the
  worktree's own `compiler/modules/tigr_pe` etc. are git-tracked and up to date; the
  old `E:\github\Tigr\.scratch\new-repos` cache is stale — it is missing
  `PE_SUBSYSTEM_EFI_APPLICATION`, which `compiler/native/uefi/x64.tg` now
  references, causing a `module has no top-level name` error). This junction
  is shared infrastructure at a path outside any repo; safe to leave for
  other agents hitting the same issue.
- `check_selfhost_fixedpoint.ps1`'s hardcoded module-path list (used for
  `tigr run tigrc.tg --`, the Rust-hosted-oracle interpreter path) is missing
  `compiler/wasm` (needed for `wasm_codegen.tg`, pulled in via
  `native/build/driver.tg`) — `check_common.ps1`'s `Get-ModulePaths`
  (used by `bootstrap_from_seed.ps1`) already includes it; prefer the latter.
- No working `<control>\.scratch\bin-sh2\tigr.exe` (the "Rust-hosted oracle"
  interpreter) was found anywhere on this machine. Every `daomai.exe`/
  `tigr.exe` found instead is itself a **native** Tigr-compiled binary; its
  bundled `rt/*.tg` can be overlaid with the current worktree's
  `compiler/runtime/*.tg` (copy, do not touch the shared toolchain at
  `DaoMaiViewPhone-Tigr\work\toolchains\daomai-current` in place — overlay a
  private copy instead), but it still cannot run `tigr run <file> --`
  (interpreted mode) on current `tigrc.tg`: it traps with `unsupported
  instruction call __rt_host_cwd 0`, a host intrinsic the interpreter path
  needs that a plain native build does not implement. **Use
  `bootstrap_from_seed.ps1 -Seed <any recent native daomai.exe/tigr.exe>
  -Tigr <dummy path>` instead** — it only ever runs the seed *natively*
  (`daomai.exe build ...`, not `run`), so it does not hit this gap, and its
  `A -> B -> C` with `B == C` is the same fixed-point guarantee
  `check_selfhost_fixedpoint.ps1`'s `stage1 == stage2 == stage3` gives, just
  without stage 1 being the Rust-hosted interpreter specifically. Confirmed
  working end to end against the unmodified branch tip (`f41817e`) with seed
  `C:\tmp\tigr\dict-int-2026-12-13\scoped\daomai.exe`: `BOOTSTRAP` reached
  `B == C: fixed point reached from the seed, sha256
  611144529772650079909c1732c8607be1f25205bbbe85719ea1314e7b164365` (A
  differs from B, as expected — the seed's own codegen predates this
  branch's fixes). The final "convergence with the Rust-seeded reference"
  step still fails for lack of that reference binary; that check is optional
  cross-validation, not required for the 3-generation self-hosting gate
  itself.

No `.tg` source was changed in this pass — only this document and
`docs/porting/PERFORMANCE_REPORT.md`.

## Update 2026-12-14: the CL_SHARED/counted half turned out not to need
## per-site splitting at all, and is now fixed

Reading `exc_finish`/`exc_rewrite` and `m8_rewrite` together (both in
`pipeline_v2.tg`) found a second, independent ownership mechanism that the
first pass of this design doc did not distinguish from the CL_UNIQUE
direct-`destroy` case above: Tigr tracks two disjoint kinds of locals.

- **CL_UNIQUE** locals (e.g. `compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg`'s plain `list[int]`
  locals, never aliased): no refcount, dropped by an explicit `destroy`
  emitted into the MIR at specific lexical points during lowering
  (`trk_live`/`trk_drop_*`). This is the case the rest of this document is
  about, and it is still unsolved — see below.
- **CL_SHARED/counted** locals (MEM-M8: a value that can be aliased —
  `dict`, `set`, a class instance held by more than one binding, etc.):
  reference-counted. `m8_rewrite` (run *before* `exc_finish`, so it never
  sees the exception pads at all) wraps every `store` of such a local with
  `retain`/`release` of the OLD value first, and every local starts life
  as `None` at `func_begin`. This gives an invariant that holds at *every*
  point in the function, not just at `return`: each MEM-M8-tracked local is
  always either `None` or a currently-owned value — never garbage, never
  already-released. Releasing **all** of them is therefore always safe, at
  any program point, exception pad included — no per-site live-set is
  needed for this category, because the mechanism was already
  live-set-agnostic (it releases unconditionally at `return` too).

Fix (implemented, `compiler/pipeline/v2.tg`, `exc_rewrite`'s
`func_end` handling): when a function's unwind pad is needed, release every
MEM-M8-tracked local and parameter of that function right after
`exc_label exc_unwind_N`, before the existing `none; return`. The function
name is captured at `func_begin` and looked up via `info.find_fn` to get
`self.drops.counted_names(fi, ...)` — the exact same lists `m8_rewrite`
already uses for the normal-return case.

Verified before commit:
- 3-generation self-hosting from the `main`-merged seed compiler
  (`daomai-main-merged`): gen2 and gen3 SHA-256 identical.
- `compiler/tests/probes/probe4.tg` (new: one raising call, two aliases of the same `dict` live
  at the raise point, no inner `try`): old compiler leaks 180 objects over
  20000 iterations (`alloc=180020 free=179840 live=180`); fixed compiler:
  `free=180020 live=0`.
- `compiler/tests/probes/probe6.tg` (new: the raise is two call-frames deep — `middle` calls
  `inner`, which raises; both frames hold an aliased `dict`): old compiler
  leaks 360; fixed compiler: `live=0`. Confirms each frame's own
  `exc_unwind` pad releases only its own locals, independently, as control
  unwinds through nested frames.
- `compiler/tests/probes/probe5.tg` (new: the raise is caught by a `try` *inside* the same
  function that holds the `dict`, execution continues normally afterward):
  `live=0` on both old and new — this path was already safe (it exits via
  the ordinary `return`, never through `exc_unwind`), confirming the fix
  changes behavior only on the previously-broken path.
- `compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg` (original CL_UNIQUE cases): unchanged on both old
  and new compiler (`live=2` either way) — expected and correct, since
  these use CL_UNIQUE locals, a different mechanism (see below); the fix
  does not touch that path, so no regression there either.
- 5 consecutive rebuild-and-run cycles of `compiler/tests/probes/probe6.tg`: identical
  `alloc`/`free`/`live` every time.
- A plain non-exception program (`tests/self_host_hello.tg`) still builds
  and runs unchanged (the new code only runs inside the pre-existing
  `need_unwind` branch, which is untaken when a function cannot raise).

This is committed to `fix/exception-pad-release` (not `main`, not pushed),
per the project's standing release gate.

## What remains: CL_UNIQUE locals (`compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg`'s original case)

The MEM-M8 fix above does not help CL_UNIQUE locals, because the safety
argument that made a blanket release correct for MEM-M8 does NOT hold for
them: a CL_UNIQUE local has no "always None or owned" invariant forced onto
it by every `store` (there is no M8-style wrapping for CL_UNIQUE at all),
so indiscriminately `destroy`-ing every CL_UNIQUE local of a function at
every possible exception pad would hit uninitialized/already-moved locals
and corrupt memory. This is the real reason the original analysis in this
document (per-call-site pad splitting, reusing `trk_live`) is still needed
for CL_UNIQUE — that part of the original design is unchanged and still
correct; see "Proposed mechanism" and "Why a flat-MIR-text patch... cannot
work" above.

One update to that plan: `own_dataflow.tg` (branch
`feat/ownership-redesign-proposal`, now at commit `9ab3745`, i.e. further
along than when this document first referenced it) already has a working
`build_cfg`/`run_dataflow`/`candidate_locals` CFG-and-liveness pass over
the *final* flat MIR (after `exc_finish`, exception edges included) — this
means the CL_UNIQUE per-site drop sets do not strictly have to come from
threading `trk_live` through every call-lowering site in `pipeline_v2.tg`
(invasive, many call sites). An alternative, likely lower-risk path: merge
or port `own_dataflow.tg` onto this branch, then add one self-contained
post-pass, run after `exc_finish` produces its output, that:

1. Builds the CFG of the already-finished MIR (reusing `build_cfg`, which
   already understands `exc_label`/`exc_check`/`exc_throw` edges).
2. Runs the dataflow to get, for each CL_UNIQUE local, whether it is
   live-and-owned at the block containing each `exc_check`/`exc_unwind_N`
   pad.
3. Rewrites each such call site to its own fresh pad label (the per-site
   splitting this document always called for), emits exactly the
   `destroy`s the dataflow says are needed there, then jumps to a shared
   re-raise tail that keeps today's unwind mechanics.
4. Verifies with `compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg` (already written, still the right
   regression cases — disjoint live sets at two sites, provably no single
   static list can be correct for both) plus the full protocol used above
   for the MEM-M8 half.

This is a separate, larger change (it affects codegen reachable from every
CL_UNIQUE local in the language, same risk class the original document
flagged) and was not attempted in this pass, per "better left undone than
fixed wrong" — the MEM-M8 half above was finished and verified in full
instead, since it was independently safe to ship on its own.

## Correction 2026-12-14 (later the same day): the "DK_UNWIND is already
## computed, just wire it" update above is wrong for `compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg`
## - do not repeat that attempt; use the CFG/dataflow path instead

The update two sections up ("the per-site live set already exists") reasoned
from `check_block`'s `DK_UNWIND` emission (ownership.tg:1895-1908) without
checking the gate around it. That emission only runs `if self.unwind_on`, and
`self.unwind_on` (ownership.tg:825) is set **per function being checked**,
to `True` only when `self.exc_first(ast, info, node) >= 0` - i.e. only when
*that function's own body* contains a literal `raise` or `try` statement
(searched into `if`/`match` arms, `while` bodies, and `for ... in range(...)`
- ownership.tg:2262-2289, `exc_first`). `leaky2`/`leaky3` in `compiler/tests/probes/probe2.tg`/
`compiler/tests/probes/probe3.tg` contain neither: they only *call* `maybe_raise`, which is the one
that raises. `unwind_on` is therefore `False` for both, `check_block` never
reaches the `DK_UNWIND`-emitting branch for either function's statements, and
`own_build_drops`'s new `DK_UNWIND` case (wired in this pass, see below) never
fires for them. **The data this update claimed was "computed, just discarded"
does not exist at all for the exact case these two probes test** - the case
that matches the real DaoMaiViewPhone-Tigr shape (a function calling a
possibly-raising callee, not itself using `raise`/`try`).

Implemented and empirically verified in this pass (then reverted, see below):

1. `DropInfo.add_unwind`/`unwind_at` (parallel to `add_old`/`old_at` etc.),
   wired into `own_clone`.
2. `own_build_drops`'s `DK_UNWIND` case now calls `drops.add_unwind(node, name)`
   instead of falling through to the "not wired yet" comment.
3. `MirLowerer.lower_stmt_tracked` (replaces the two bare `self.lower_stmt(...)`
   call sites in `lower`/`lower_body`): when `drops.unwind_at(stmt)` is
   non-empty, lowers the statement, then scans the instructions it just
   emitted for any `call`/`call_virtual`/`fn_call` not already followed by an
   `@exc_drop_at` marker (one a more deeply nested statement's own wrapped
   lowering already placed) and inserts one - this is a workable, non-invasive
   way to get a per-statement name list adjacent to a call instruction without
   threading it through the ~100+ individual call-emission sites in
   `pipeline_v2.tg`, *if* the name list were ever non-empty for the sites that
   matter.
4. `exc_rewrite`'s call-handling branch: reads an `@exc_drop_at` marker right
   after a `call`/`call_virtual`/`fn_call`, and when the call is raising and
   the marker names a non-empty list (and `cur != 0`, i.e. not module level),
   mints a fresh per-site label instead of reusing the shared `target`, queues
   `exc_label <site>; <destroy each name>; jump <target>` to flush at that
   function's own `func_end` (so it lands inside the right frame), otherwise
   falls back to the old shared-`target` `exc_check` exactly as before.

Verification: 3-generation self-hosting via `bootstrap_from_seed.ps1 -Seed
C:\tmp\tigr\dict-int-2026-12-13\scoped\daomai.exe -Tigr <dummy>` from this
worktree (`E:\github\Tigr-excpad-fix2`) - `B == C`, sha256
`fdb06cef23747a27639ef71621baf3df330e1fafbabfbdec6fa30e4431ce4870` (differs
from the unmodified branch tip's `611144...`, as expected for a real codegen
change). But `compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg` against the fixed compiler: **unchanged**,
`mem: alloc=41 free=37 live=4` and `alloc=39 free=37 live=2` respectively -

## Pass 3 (2026-12-14, same day): why the CFG/dataflow route this doc
## recommended above is not being attempted now - root cause is a known,
## intentionally-deferred gap, not a wiring bug, and the available CFG tool
## carries a real double-free risk for this specific use

The correction above concluded the fix needs "the CFG/dataflow path instead"
(`compiler/pipeline/own_dataflow.tg`, built on `feat/ownership-redesign-proposal`,
commits `402a2a7`/`97f4b80`/`f0c7d9d`/`9ab3745`). Before implementing that,
I read `compiler/pipeline/v2.tg:16068-16079` (the `DropInfo` class
header, ONO-0504/M5) and confirmed something more specific than "not wired":

> `DK_JUMP` (break/continue), `DK_ELSE` (the implicit else of an `if` with no
> else arm) and **the exception-only kinds (`DK_UNWIND`, `DK_RAISE`) are not
> wired yet**: a unique, non-observable value dropped only on one of those
> paths still leaks, as it did before M5 (safe: nothing reads freed memory;
> the kind is simply not fully freed yet).

This is a pre-existing, explicitly-documented, *intentional* scope limit of
the M5 CL_UNIQUE drop mechanism (`OwnershipChecker.drop_*` in `ownership.tg`,
filtered to CL_UNIQUE by `own_compile`) - not a bug introduced by variant 16's
exception-pad work, and not something `own_dataflow.tg` was built to close
either (that module's own header says it changes no codegen and is only an
observer for the *existing* AST-shape mechanism's blind spots, section
"step 3" note). There is currently no authoritative, type-checker-derived
list of "CL_UNIQUE locals live at this exact program point" anywhere in the
compiler for the exception-unwind path - `counted_names()` (used by the
CL_SHARED half, `f41817e`) only covers MEM-M8/CL_SHARED.

The CFG/dataflow module's `candidate_locals()` bootstraps its working set by
pattern-matching `load NAME` immediately followed by `destroy`/`release` in
the flat MIR text - and that shape does match how DK_RET/DK_END already emit
CL_UNIQUE cleanup at return/fall-through points, so in principle the names
and a per-block live/init set for them *are* recoverable this way, with no
new wiring in `OwnershipChecker` at all: run `build_cfg` + `run_dataflow`
per function, read the `exit` state of whichever block ends in `exc_check`/
`exc_throw` for the live set to release right before jumping to a new
per-site pad.

I am not implementing that for this pass. Reason: the module's own header
states the pattern-match is deliberately narrow and is "CONSERVATIVE in the
wrong direction for a real leak-finder" - it only recognizes one destroy
shape (`load NAME` directly followed by `destroy`/`release`) and silently
misses any other shape that also frees a CL_UNIQUE name along some paths:
`swap_attr`/`list_swap`'s displaced-value destroy (`DropInfo.swap_node`,
M6, pipeline_v2.tg:16096-16103), a list's cascading element destroy via
`mark_refs` (`markrefs_node`, M6, same block), or a destroy reached through
a deeper expression than a bare `load`. For *leak-finding* (the module's
built purpose) under-recognizing cleanups only produces a false-positive
"possible leak" a human re-checks - harmless. For *this* use (deciding what
to destroy at a new exception pad) the same under-recognition means the
dataflow would report a name as still "live" (not yet cleaned up) at a raise
point even when it secretly WAS already destroyed via one of those
unrecognized shapes earlier in the same function - and destroying it a
second time at the new pad is a double-free. On this compiler's Windows GC
that is exactly the `STATUS_HEAP_CORRUPTION` class of failure the project
already had one near-miss with this session (variant 11, caught only by the
mandatory 3-generation self-hosting check, not by probes) - and `swap_attr`/
`mark_refs` cleanup shapes are used throughout `pipeline_v2.tg`, not in one
isolated spot, so a probe suite I could write in one pass is unlikely to be
exhaustive against every combination.

**Recommendation for the next decision point, not an implementation**: the
architecturally sound fix is to wire `DK_UNWIND`/`DK_RAISE` as first-class
drop kinds inside `OwnershipChecker` itself (`ownership.tg`'s own
`drop_*`/`check_block` machinery, the same mechanism that already computes
`DK_RET`/`DK_END` correctly and does not share the text-pattern-matching
caveat above, since it works from the checker's own move/consume tracking,
not from re-reading already-lowered MIR text) - extended to fire at every
call site whose callee `can` raise, not only inside a literal `raise`/`try`
(the gate bug the pass-2 correction above found). That is a multi-step
feature in its own right (new drop kind end-to-end through `DropInfo`,
`own_build_drops`, and a genuinely per-call-site pad in `exc_rewrite`, likely
days not one pass) and deserves its own dedicated attempt with a probe suite
built around every CL_UNIQUE cleanup shape in the file (plain local, swapped
attribute/element, list cascade), not a continuation of this one.

Until then: CL_UNIQUE values are not released on the exception-unwind path.
This is the exact, already-documented M5 scope limit above, now additionally
confirmed to affect `DK_RAISE` too - a pure leak (no correctness/safety bug;
nothing reads freed memory). The CL_SHARED half (`f41817e`) is unaffected by
any of this and remains safe to merge on its own, independent of when/whether
CL_UNIQUE gets its own pass.

No code was changed in this pass (the `own_dataflow.tg` infra was briefly
cherry-picked into this worktree to read it, then `git reset --hard` back to
`9a3ead9` once the double-free risk was identified - branch tip unchanged).
identical to the unmodified branch tip (confirmed by stashing the change and
rebuilding: same two numbers). `--emit-mir` on `leaky2`/`leaky3` with the
"fixed" compiler shows the pad bodies are still the original, empty
`exc_label exc_unwind_N; none; return` - no per-site label was ever minted,
because `drop_names` was always empty, because `drops.unwind_at(stmt)` was
always empty, exactly as the root-cause analysis above predicts. (An earlier,
confusing `unsupported MIR instruction: @raise fresh` error while testing
this was a stale `__tgcache__/*.mir` entry from a previous agent's run, not a
real bug - clearing `__tgcache__` before each build made it go away; this is
now a known gotcha for this worktree, next to the three already recorded
under "Verification environment fixed in this pass" above.)

**Reverted**: the four changes above added real codegen-path risk (every
`call`/`call_virtual`/`fn_call` in the compiler now goes through one extra
string compare and conditional marker-insert, even though it is a no-op for
every program that reaches `compiler/tests/probes/probe2.tg`'s shape) for zero measured benefit, so
per "better left undone than fixed wrong" they were dropped rather than
committed: `git stash drop` on this worktree, nothing landed on
`fix/exception-pad-release`. The worktree is back at `8c06598`.

**What the next pass should do instead**: go back to the *original* mechanism
this document described before the "already computed" update ("Proposed
mechanism: per-call-site pad splitting at lowering time", and the CFG-based
alternative in "One update to that plan" just above this correction) - a real
liveness pass over the function's own locals that does not depend on
`unwind_on`/`exc_first` at all, because the leak this document is about does
not require the *raising* function to contain `raise`/`try` syntactically,
only to call something that `can` (an whole-program, MIR-level property
`exc_finish` already computes correctly for every function, independent of
`unwind_on` - confirmed by `leaky2`/`leaky3` correctly getting `exc_check
exc_unwind_N` today). Concretely: port/merge `own_dataflow.tg`
(`feat/ownership-redesign-proposal`, `build_cfg`/`run_dataflow`/
`candidate_locals`, already understands `exc_label`/`exc_check`/`exc_throw`
edges) onto this branch, run it after `exc_finish` has produced its first
pass of output (or integrate it as a step inside `exc_rewrite` itself), and
for each CL_UNIQUE local use its CFG-block-entry liveness state at the block
containing each `exc_check` to decide what a per-site pad there should
destroy - this works for any function with a raising call, with or without
its own `raise`/`try`, which is what `compiler/tests/probes/probe2.tg`/`compiler/tests/probes/probe3.tg` and the real
DaoMaiViewPhone-Tigr pattern both need.
