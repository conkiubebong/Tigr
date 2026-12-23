# Tigr Resource Inspector — design

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: lowering is in `compiler/mir/lowering/`.

## Why the current `--mem-stats-table` cannot answer "which line leaked"

`compiler/native/win/memstats.tg` already counts allocations by **kind**
(str/list/dict/object/...) and by **class** (one bucket per user class, see
`WIN_MEM_CLASSES`). The *alloc* side of that table is trustworthy: the kind/class
code is stashed into a fixed `.bss` word right before the call to `alloc`
(`win_mem_kind`), and `alloc` reads it.

The *free* side is not. `win_mem_emit_free_note` (the free-time counter) learns
the code the SAME way — a static code stashed at the **call site of `free`**,
not read back from the block being freed. Every generic destroy path (the one
cascade walk that tears down any object, list, dict, ...) frees blocks of many
different real types through the *same* call site, so it always stashes one
fixed code (today `WIN_MK_UNKNOWN`, `win_gc.tg:526,543`). Consequence, already
confirmed earlier in this project's porting log: the per-kind and per-class
*free* counters are not real data, only the alloc side and the single `live=`
total line are. The same limitation is why a per-call-site ("where in my
program did this allocation happen") table has never existed: you cannot route
a free back to "whoever allocated this" from the *call site* of free, because
by the time something is destroyed, the generic path has forgotten who it was.

## The fix: a header word, not a call-site code

Standard practice for this problem (every production allocator with per-site
accounting does the same thing, e.g. heaptrack, DHAT, CPython's
`tracemalloc`) is to **stop trying to guess at free time** and instead record
the site **inside the block itself**, at the one place that always knows it:
the moment of allocation.

- Grow every tracked allocation by 8 bytes (debug/profile build only, exactly
  like `--mem-stats` already changes code generation only when `ms.on`).
- Those 8 bytes hold a `site_id: u32` + `tick_lo: u32` (or just `site_id` to
  start; `tick_lo` lets a future diff distinguish "old, legitimately long-lived"
  allocations from "new since last snapshot" without needing the external tool
  to keep its own address→time map).
- `alloc` writes `site_id` into that header the same way it already reads the
  stashed kind code; the caller stashes `site_id` exactly like it stashes
  `code` today (`win_mem_kind`-style single `mov qword [rip+d], imm32` before
  the call).
- `free`, wherever it is called from — including the generic destroy
  cascade, which is precisely the path that defeated per-kind/per-class
  free-counting — reads the header word back out of the block and decrements
  the matching site's live counter. **No caller of `free` needs to know the
  site any more**; the block tells it. This is the one change that makes the
  free side trustworthy, which nothing in the current design attempts.
- A fixed table of `N` site slots (`N` = 1024 is plenty; one call site in the
  whole compiler/runtime source is one slot) lives in `.bss` next to
  `WIN_MEM_CLASSES`, each slot `{allocs, frees, bytes, bytes_freed}` — same
  shape as the existing per-class rows, so `win_mem_emit_table`'s printing
  code can be copied almost unchanged.

Cost: +8 bytes per tracked allocation and one extra load+store in `alloc`/
`free`, **only in a build compiled with the new flag** (`--profile-alloc`,
parallel to `--mem-stats`); a release build emits none of this, exactly as
`--mem-stats` already does for its own counters (`ms.on` gates every hook to a
no-op; `win_pe.tg` adds no `.bss`/`.rdata` for it when off).

## Assigning `site_id`

Every one of the ~15 call sites of `win_mem_kind`/`win_mem_note_fixed`/
`win_mem_free_fixed` in the compiler today is a hand-written Tigr source line
calling a hand-written helper with a literal `int` constant (`WIN_MK_STR`,
`WIN_MK_OBJECT`, ...). `site_id` can start the same way: hand-assigned literal
constants at each call site, exactly like kind codes are today — no new
compiler front-end feature (`__LINE__`-equivalent) is required for a first
version. A later version can make the **front end** assign one `site_id` per
AST allocation-shape automatically (every `list(...)`, `{...}`, `ClassName(...)`
the lowering passes through `temp_list`/`temp_dict`/`temp_obj` already knows the
source line of), the same way class ids are already assigned; that is a
larger change and explicitly deferred (see "Not done" below).

## External read path — keep `ReadProcessMemory`, make the layout stable

`6095d77` (this repo, `main`) already proved the external-read half of this
works today: `--mem-stats` prints `mem.base` (the RVA of the whole counter
block) once at start-up when a new diagnostic flag is set, and an outside
process `ReadProcessMemory`s the live `.bss` region of a *running* process —
no pause, no debugger, nothing Windows-privileged needed (unlike UMDH, which
needs Administrator to flip `gflags +ust`). The site table is just more of the
same `.bss` region at a fixed offset (`WIN_MEM_SITES`, same idea as
`WIN_MEM_CLASSES`): no new read mechanism needed, `stream_probe_memtrace.py`
(DaoMaiViewPhone-Tigr repo, `.scratch/memprobe/`) already knows how to poll a
fixed offset this way and can be extended to also print the per-site table
instead of only the one `WIN_MEM_LIVE` word it reads today.

## `daomai profile --alloc` (CLI, deferred)

Once the table exists, a thin CLI is: build with `--profile-alloc`, run the
target program, in a loop every N seconds `ReadProcessMemory` the site table,
print the top-K sites by `(bytes - bytes_freed)`, i.e. the UMDH-diff workflow
but resolved to a **Tigr source call site** instead of a native return address
— no PDB, no symbol resolution, no Administrator privilege. This is a thin
wrapper over the mechanism above and is not built in this pass; the mechanism
is the part worth getting right first.

## Not done in this pass, and why

- **Front-end automatic site assignment.** Deferred: it touches the lowering
  passes (`temp_list`/`temp_dict`/`temp_obj`/`m8_owned_expr` in
  `pipeline_v2.tg`) that this same porting session already found fragile
  (variants 1–16). A resource-inspector feature should not be the first thing
  to touch that code again; hand-assigned `site_id` constants are enough to
  validate the header-word mechanism first.
- **Wiring into `win_gc.tg`/`win_runtime.tg`'s real `alloc`/`free`.** Not
  attempted in this pass. This is the one part of the design that is genuinely
  risky (it changes the block layout of every live allocation when the flag is
  on, parallel to how `--mem-stats`'s own +8-byte-rounding model already
  reasons about heap bytes) and needs the project's established discipline for
  any change to this file: 3-generation self-hosting fixed point, the full
  `win_mem9_*` regression suite, and `--mem-debug` on dangerous shapes, before
  it goes anywhere near `main`. That is a dedicated pass's worth of work, not
  part of this one.
- **A standalone `tigr-*` ecosystem module.** Evaluated and rejected for this
  feature specifically: the mechanism has to live inside the compiler's own
  native code generator (it emits machine code at every tracked `alloc`/`free`
  call site), so it cannot be an importable library module the way
  `tigr-sha256` or `tigr-h264` are. The *CLI/reader* half (`daomai profile
  --alloc`, the Python-equivalent-in-Tigr poller) could be a separate module
  once the compiler side exists, the same way `daomai update` is separate from
  the compiler itself — worth revisiting once there is a table to read.

## Suggested order for the next pass

1. Add `WIN_MEM_SITES` (fixed N=1024 slots, 32 bytes/slot: allocs, frees,
   bytes, bytes_freed) to `win_memstats.tg`, gated by a new `ms.profile_alloc`
   flag parallel to `ms.on`/`ms.table`.
2. Change `alloc`'s header write to also store `site_id` (read from the same
   kind of stashed-constant mechanism as `win_mem_kind`, one new helper
   `win_mem_site(a, ms, id)`), **only when `ms.profile_alloc`** — zero cost
   otherwise.
3. Change `free` to read that header word back and decrement the matching
   slot — this is the step that makes it strictly better than the existing
   per-class/per-kind free counters, so verify that improvement directly: run
   a probe that frees through the generic destroy path (not a hand-written
   free call site) and confirm the site counter decrements correctly, which
   `win_mem_emit_free_note`'s class/kind counters today cannot do.
4. Hand-assign `site_id` constants at 10-20 of the highest-suspicion call
   sites in `app_frame()`/`app_ui_step()` from the current open RAM
   investigation (DaoMaiViewPhone-Tigr `docs/porting/OPEN_ITEMS_SUMMARY.md`)
   as the first real test of the mechanism — this doubles as finishing that
   investigation.
5. Self-hosting 3 generations + full `win_mem9_*` regression + `--mem-debug`
   before any merge to `main`.
6. Only after 1-5 are solid: `daomai profile --alloc` CLI, then consider
   splitting the reader into its own module.
