# Debugging silent reference-counting leaks

This is a methodology for finding and fixing *new, not-yet-discovered* variants of
Tigr's ownership-classifier leak class — not a list of patterns to avoid (see
`ownership-gotchas.md` for the catalog of shapes found so far). The classifier in
`compiler/pipeline/pipeline_v2.tg` recognizes specific AST shapes as "this value is
owned, needs a release" case by case; an unrecognized shape silently leaks instead of
erroring. New shapes will keep surfacing until the architectural fix (a post-MIR
dataflow pass, proposed on `feat/ownership-redesign-proposal`) lands. Until then, this
is how to hunt one down. All of this is extracted from a real multi-pass investigation
(`docs/porting/PERFORMANCE_REPORT.md` in DaoMaiViewPhone-Tigr, ~14 variants found) — the
tools and steps below are the ones that actually worked there, not a theoretical list.

## Measurement tools

- **`--mem-stats` / `--mem-stats-table`** (build flags). Prints `mem: alloc=N free=N
  live=N peak=B` at exit. **Trust only the summary line for `str`/`object`/`tuple`/
  `exception`.** The per-kind table's polymorphic destroy loop
  (`compiler/native/win_gc.tg:316,526,543`) tags every free through it as
  `WIN_MK_UNKNOWN` instead of the real kind, so those kinds show `free=0` in the table
  even when they are being released correctly. `list`/`list.slots`/`dict.rt`/`bytes`
  have dedicated typed free sites and are fine in the table. Confirm this yourself before
  trusting a per-kind number: run a program you already know is clean (`live=0` in the
  summary line) and check whether the table still shows nonzero `live` for `str`/
  `object`/`tuple` — if so, the table is lying for this build, not the program leaking.
- **Close the app correctly before reading the final `mem:` line.** Send `WM_CLOSE` to
  the window handle (e.g. via `PostMessageW`), not `taskkill` — killing the process skips
  the exit walk and the final line is meaningless.
- **`work/windows-memory/regions.py`** — walks `VirtualQueryEx` by `allocation` base and
  groups by size. Use this when you can't build with `--mem-stats` (e.g. measuring a
  release binary) or want the OS-heap-level picture instead of the Tigr-object-level one:
  a fixed-size block count that keeps growing over time, independent of any single
  Tigr-visible kind, is a real signal even without `--mem-stats`.
- **`--emit-mir`** — dumps the MIR for a small program. The fastest way to confirm
  whether a `retain`/`release`/`destroy` wrapper is actually emitted around a call site
  you suspect — faster than building and running a full measurement, and it directly
  answers "is this gate firing" instead of "is the net effect zero".
- **`--emit-drops`** — dumps the static drop plan for a function's locals at every exit
  path. Use this when you suspect a *named local variable* (not a sub-expression) isn't
  being released at function end or at an early `return`.
- **`--mem-debug`** — poisons freed blocks and traps on use-after-free. Run any patch
  through this before trusting it; several close calls in the investigation (a widened
  gate that passed its own probe but failed self-hosting with heap corruption) would have
  been caught earlier by routinely running `--mem-debug` against adversarial probes.

## Writing an isolation probe

This is the step that actually locates a bug, every time it was done carefully.

1. **Match the real code's shape exactly, not approximately.** The investigation hit
   several false negatives from probes that were "close enough" but not identical —
   e.g. a method called on a local variable behaves differently from the same method
   called on an object pulled out of `list[ClassName]` by index, and a constructor call
   whose result is only field-read behaves differently from one whose result also has a
   method called on it. When a probe comes back clean but the real app still leaks,
   suspect the probe's shape first, not the conclusion.
2. Call the suspect function/expression hundreds of thousands of times in a tight loop,
   using its result *directly* in whatever position you're suspicious of (as a call
   argument, as a field assignment, etc.) — don't bind it to an intermediate variable
   if that's the exact thing under suspicion.
3. Build with the compiler under test and `--mem-stats`. A `live` that grows roughly
   linearly with the loop count (not a fixed small number) is a real leak of that shape.
4. Once a shape is confirmed leaking, find the gate in `pipeline_v2.tg`/`ownership.tg`
   by reading the lowering path for that AST node kind, not by guessing — grep for the
   classifier helper functions (`m8_*`, `temp_str`/`temp_list`/`temp_obj`, `*_safe`) and
   trace which one the suspect call site goes through.

## When you don't have a specific suspect: toggle components

For a real application where the leak rate doesn't point at one obvious call site:

1. List every subsystem/timer/loop that runs in the hot path (e.g. a per-frame UI
   update function) — read the function top to bottom, don't rely on a prior audit's
   list being exhaustive.
2. Disable one at a time (comment it out / early-return around it), measure RAM over a
   long enough real workload (200-300s+ — short runs of a few tens of seconds produced
   misleading "improvements" more than once in this investigation), compare against a
   baseline measured *in the same session, on the same machine* right before the test
   (don't reuse a number from a different pass — machine/time differences are real).
3. Revert the diagnostic change immediately after each measurement, before trying the
   next component, so changes don't stack and confound each other.
4. A component whose removal changes the rate by more than measurement noise (roughly
   30%+) is worth reading closely; one with no measurable effect can be crossed off
   without writing a probe for it.

## Confirm which code path is actually running

A simulated/test entry point and the real production path can silently exercise
different code — in this investigation, a `--devices N` simulate flag and a real ADB
loopback both "worked" but leaked at a 6x different rate, because the simulate path
skipped an entire polling subsystem the real path runs. Before trusting any measurement,
confirm with `--emit-mir`, a temporary print, or reading the dispatch code which branch
is actually active for the scenario you're measuring — never assume a test harness is
representative of the real path without checking.

## Mandatory verification before committing any compiler patch

Do not skip or shorten any of these. Several near-misses in this investigation were
caught only because all of them were run:

1. **Self-hosting GEN1→GEN2→GEN3 — three generations, not two.** A patch that compiled
   itself cleanly gen1→gen2 produced a `STATUS_HEAP_CORRUPTION` crash at gen2→gen3; it
   was only caught because the verification step required three generations and
   comparing gen2's and gen3's output (e.g. by hash) instead of stopping once the
   compiler successfully reproduced itself once.
2. **Rebuild and rerun every probe accumulated from prior investigation passes**, with
   and without the new patch, and diff the results directly — don't rely on memory of
   what passed before.
3. **Write an adversarial probe for every gate you relax**, covering the specific case
   the gate exists to protect (e.g. a value that genuinely is shared/aliased and must
   not be released early) — a loosened check that passes its own positive probe but has
   no corresponding negative probe is the single riskiest pattern in this whole process.
4. Run the real application's self-test suite several times in a row, not once.
5. Measure production RAM over a long real workload (200-300s or more) — several
   "improvements" measured over tens of seconds did not hold up at longer durations.

## Working safely alongside other agents/people on the compiler

Always run `git status` / `git diff` before any `git checkout --`, `stash`, `clean`, or
`reset --hard` on a shared checkout — one such command, run without checking first, once
destroyed 14 uncommitted lines another agent was actively writing to the same file. Use
`git worktree add` for independent work on a shared repo instead of sharing one checkout.

## When in doubt, don't commit

If self-hosting's third generation doesn't match, or an adversarial probe gives a wrong
answer, or you're simply not fully confident: revert, and write down exactly what you
found (file:line, the measured numbers, the probe that reproduces it) so the next pass
doesn't have to re-investigate from zero. A documented open gap is worth more than a
committed guess.
