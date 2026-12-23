# Tigr Resource Inspector — full callstack extension

> **File names:** this dated note cites the front end as one file, `pipeline_v2.tg` /
> `compiler/pipeline/v2.tg`; its line numbers refer to that file, which no longer exists.
> Today: the lowering objects are in `compiler/mir/lowering/`.

Builds on `resource-inspector-2026-12-15.md` (`831cd6e`, this branch). That doc
designs a single, hand-assigned `site_id: u32` stashed in a header word in
front of every tracked allocation, so `free` (including the generic destroy
cascade) can attribute a release back to its allocation site. This doc designs
the stronger mechanism asked for separately: not one fixed ID per call site,
but the **actual chain of enclosing Tigr function calls** live at the moment
of each `alloc`, resolved to Tigr source names — the UMDH workflow, but using
information UMDH only gets from a PDB, while this compiler has it for free at
compile time. Nothing here is implemented yet; this is the design to hand to
whoever wires it, after the base `site_id` mechanism lands and self-hosts
clean (see "Not done" in the base doc — this is explicitly a *later* pass).

## 1. What the runtime already tracks that this reuses

`compiler/native/win/rtlib/core.tg` already maintains a **global call-depth
counter**, `e.rf.g_depth`, a single `.bss` word incremented by
`win_rt_depth_enter` in every framed (program) function's prologue and
decremented by `win_rt_depth_leave` before its `leave; ret`
(`win_rt_depth_update`, around line 2417). This exists today only to trap
recursion past `WIN_MAX_DEPTH = 100000` (line 2403), matching the reference
interpreter's own recursion limit. It is *not* a stack walker and there is no
frame-pointer-chain unwinder in this codebase (`win_rbp`-chain walking, as a
DWARF/PDB unwinder would do, does not exist and is not needed — see below).

This counter is the exact hook point for a real call stack, at zero extra
unwind cost: every program function call already pays for one
`g_depth++`/`g_depth--` pair. Recording *which* function occupies each depth
slot, at the same two call sites, is one more store on enter and nothing extra
on leave (the slot is simply overwritten by the next call at that depth; nothing
needs to be cleared).

This is deliberately **not** frame-pointer unwinding (walking saved `rbp`
chains the way the variant-16 exception unwinder or a native debugger would).
A chain walk would need to decode each frame to find its "what function is
this" tag (return address -> symbol, which is exactly the PDB-dependent step
UMDH needs); Tigr instead *writes the function identity down on the way in*,
because the compiler already knows it at the call site. Simpler, cheaper, and
no return-address-to-name resolution is needed at crawl time, only at offline
analysis time.

## 2. `WIN_CALL_SHADOW`: a parallel shadow stack of function IDs

Add, gated by a new flag `ms.profile_callstack` (parallel to
`ms.profile_alloc` from the base doc — both default off, zero code emitted
when off, exactly like `ms.on`/`ms.table` today):

- `WIN_CALL_SHADOW`: a fixed `.bss` array of `WIN_MAX_DEPTH` (100000) `u16`
  slots = 200 KiB, next to `WIN_MEM_SITES`. `u16` caps the compiler+runtime at
  65535 distinct frame IDs, far more than any real program's function count;
  assert this at the id-assignment pass (step 3) and fail the build loudly if
  exceeded, the same way other fixed-table limits in this codebase (e.g.
  `WIN_MEM_CLASSES`' own cap) are already asserted.
- `win_rt_depth_enter` gains one argument, `frame_id: u32` (a literal
  immediate at every call site, exactly like `win_mem_kind`'s stashed code in
  the base doc — the lowering pass already generates one call site per program
  function call, so it already has a natural place to embed the literal).
  When `ms.profile_callstack`, after incrementing `g_depth` it additionally
  stores `frame_id` into `WIN_CALL_SHADOW[g_depth - 1]`
  (`WIN_CALL_SHADOW` base + `(g_depth-1)*2` bytes). This needs a scaled
  indexed store (`mov [base + reg*2], imm16`); if `X64Asm` does not yet expose
  SIB scaled-index addressing, the fallback is `lea tmp, [rip+WIN_CALL_SHADOW]`
  then `lea tmp, [tmp + idx*2]` then a plain indirect store — two extra
  instructions, still O(1), still off entirely when the flag is off.
- `win_rt_depth_leave` is unchanged: decrementing `g_depth` is enough: the
  slot the depth pointer no longer covers is simply stale data that the next
  call at that depth overwrites. No need to zero it.
- Leaf runtime routines (str/list/dict helpers, `alloc` itself) are NOT
  separately pushed: they do not recurse arbitrarily and are not "framed"
  routines in this ABI (see the module header's ABI note). The shadow stack
  only tracks **program functions** (the Tigr `def`s the user/compiler wrote),
  which is exactly what a Tigr-source-level callstack should show — a
  release-build-style native frame for `str.upper()` would show up in UMDH as
  noise; here it is simply absent by construction, which is strictly more
  readable, not a gap.

Cost when `ms.profile_callstack` is on: one extra store (or two, pending the
SIB check above) per program function call, one extra fixed-size `.bss`
region of 200 KiB. Zero cost when off, same discipline as `--mem-stats`.

## 3. Frame IDs: assignment and the side-channel symbol file

`frame_id` is assigned once per Tigr function **definition** (not per call
site — contrast with `site_id` in the base doc, which is per call
*expression*), at the same lowering pass that already assigns class ids for
objects (`pipeline_v2.tg`). This is the one piece of this design that touches
the lowering pass's *numbering*, not its *allocation shape* — it only needs to
walk every top-level/class-method `def` once and hand out a sequential `u16`,
which is a much smaller, much safer change than the deferred automatic
`site_id` assignment the base doc explicitly avoided (that one would touch
every allocation *expression*, i.e. `m8_owned_expr`/`temp_list`/`temp_dict`/
`temp_obj` — this only touches `def` headers, which lowering already visits
exactly once per function and already assigns ids to for other tables).

At build time (only when `--profile-alloc`/`--profile-callstack` is passed to
the compiler driver — this file is never written for a normal build), emit a
side-channel text file next to the output binary:

```
<program>.tigrsym
# function_id,file,line,name
1,app/main.tg,12,main
2,app/ui.tg,40,app_frame
3,app/ui.tg,88,app_ui_step
4,app/net.tg,15,fetch_json
...
```

One line per `frame_id`, comma-separated, `file` relative to the project
root, `line` the `def` line (already known to the lowering pass from the AST
node's source span, same span used for existing diagnostics), `name` the
Tigr function name (qualified as `Class.method` for methods, to disambiguate).
This is deliberately plain CSV-like text, not a binary format: it is small
(thousands of functions at most, a few hundred KB of text worst case), it is
produced once per build (not per run), and a human can `grep` it directly
without a special reader — the entire point of "Tigr's own PDB, but simpler"
from the task brief. No compression, no versioned binary schema: if the format
ever needs to change, it is a one-line header comment bump, not a breaking
change to a binary reader.

## 4. Per-allocation record: dedup stacks, do not inline 8 frames per header

The base doc's header word for `site_id` is 1 (or 2) `u32`s per tracked
allocation — cheap because it is one value, written once, read once. A naive
extension that inlines 8 `u16` frame IDs directly into every allocation's
header would cost 16 bytes/allocation on top of that, which is real overhead
on a 100+-device fleet of small, short-lived allocations (lists of UI nodes,
JSON parse temporaries, etc. — exactly the kind of churn this tool exists to
diagnose). Avoid that cost with the standard trick every per-callstack
profiler (heaptrack, DHAT, tracemalloc with call stacks) actually uses:
**deduplicate identical stacks into one shared table entry**, and store only a
small index into that table per allocation.

- `WIN_CALL_TABLE`: a fixed `.bss` hash table, `M = 4096` slots (tune once
  real programs are measured), each slot:
  `{stack_hash: u32, frame_ids: [8]u16, depth: u8, outstanding_count: u32,
  outstanding_bytes: u64, total_allocs: u64, total_frees: u64}` — 24 + 16 = 40
  bytes/slot (pad to 48 for alignment) = ~196 KiB fixed, same shape/spirit as
  `WIN_MEM_CLASSES`' existing per-class rows, same linear-probe-on-collision
  lookup already used there (`win_mem_emit_table` precedent noted in the base
  doc — copy, do not reinvent).
- At `alloc` time (only when `ms.profile_callstack`): read the top
  `K = min(8, g_depth)` entries of `WIN_CALL_SHADOW` (indices `g_depth-1` down
  to `g_depth-K`), compute a cheap rolling hash over them (FNV-1a over the
  `u16` sequence — 8 multiply-xor steps, fixed cost, no branches on length
  beyond the one `min(8, g_depth)` clamp), linear-probe `WIN_CALL_TABLE` for
  that hash: on a hit, bump `outstanding_count`/`outstanding_bytes`/
  `total_allocs`; on a miss, claim the next free slot, copy the `K` frame ids
  in, same bump. Record the resulting **slot index** (`u16`, not the hash —
  smaller, and avoids re-probing at free time) into the allocation's header
  word, in the same 4-8 bytes the base doc already grows every tracked
  allocation by (`stack_slot: u16` replaces or sits alongside `site_id: u32` —
  both can coexist in the same 8-byte-growth budget the base doc already
  pays: `site_id: u32` + `stack_slot: u16` + 2 bytes spare, still 8 bytes
  total, no new per-allocation cost beyond what the base doc already
  committed to).
- At `free` time: read `stack_slot` back out of the header (exactly like
  `site_id` in the base doc), decrement that slot's `outstanding_count`/
  `outstanding_bytes`, bump `total_frees`. Same "free finally becomes
  trustworthy" property the base doc establishes for `site_id`, now also true
  per-callstack.

Net per-allocation runtime cost: one `min(8,·)` clamp, 8 hash-mix steps, one
linear probe (amortized O(1) at 4096 slots for realistic distinct-stack
counts), one extra header write — all **only when `ms.profile_callstack`**,
stacked on top of (not instead of) the base doc's own `site_id` mechanism.
This is deliberately heavier than plain `site_id` but still O(1) and
allocation-count-bounded, not allocation-size-bounded: it is fine for a
debug/profile build used during an investigation, never for release.

### Timestamping (for before/after diffing, the `umdh -d` workflow)

Add a single global monotonic `alloc_seq: u64` counter (one more `.bss` word),
incremented on every tracked `alloc` when `ms.profile_callstack`. Store
`alloc_seq` at the time a `WIN_CALL_TABLE` slot is first created
(`first_seen_seq`) and update `last_seen_seq` on every hit. This is cheaper
and more useful than a wall-clock timestamp per allocation (no `QueryPerformanceCounter`
syscall on the hot path) and gives the offline tool everything `umdh -d`
needs: "this stack's outstanding bytes grew between snapshot N and M" is just
`outstanding_bytes` at two poll times for the same `stack_hash`/slot index,
exactly the base doc's existing `tick_lo` idea, generalized from per-site to
per-stack.

## 5. External read path: unchanged mechanism, more to read

No new read mechanism: `6095d77`'s proof (print `mem.base` once, poll `.bss`
via `ReadProcessMemory`, no Administrator, no debugger) already covers this —
`WIN_CALL_SHADOW` and `WIN_CALL_TABLE` are simply more fixed-offset `.bss`
regions at the same base, same polling technique
(`stream_probe_memtrace.py`-style reader, DaoMaiViewPhone-Tigr repo).
`--mem-stats`/`--profile-alloc`'s existing "print `mem.base` RVA once at
start-up" extends to also print `WIN_CALL_TABLE`'s RVA and slot count, so the
external reader never needs to recompute offsets by hand.

## 6. `daomai profile --alloc <program>` — CLI and offline analysis

Two pieces, matching the task's UMDH-equivalent request
(`umdh -d -v before.txt after.txt`):

### a. The sampler (drives the target, polls periodically)

```
daomai profile --alloc <program> [--interval 5] [--out <dir>] [-- <program args>]
```

- Builds (or requires already built) `<program>` with
  `--profile-alloc --profile-callstack`; refuses to run against a binary
  without the flag (detect via a fixed magic/version word already planned at
  `mem.base`, same spot the base doc's `mem.base`-RVA print uses — add one
  more field there, "capabilities bitmask", so the sampler can fail fast with
  a clear message instead of reading garbage).
- Launches `<program>` as a child process (`CreateProcess`, inherit console),
  reads back the printed `mem.base`/`WIN_CALL_TABLE` RVA/count/capabilities
  line from its stdout at start-up (same handshake `6095d77` already
  established for `mem.base`).
- Every `--interval` seconds (default 5 — matches the task brief's "every N
  seconds"), `ReadProcessMemory`s the whole `WIN_CALL_TABLE` region (one
  contiguous read, ~196 KiB at the tuned slot count — cheap, no pausing the
  target, same as the existing single-word poll) and appends one timestamped
  snapshot file: `<out>/snap-<alloc_seq>.bin` — a flat dump of the raw table
  plus the handshake header, so the offline tool below does not need a live
  process, only two snapshot files (mirroring UMDH's own `before.txt`/
  `after.txt` files).
- Does **not** itself resolve frame IDs to names (that needs the
  `.tigrsym` file, which belongs to the build, not the sampler) and does
  **not** itself rank anything — it only captures. Keeping capture and
  analysis separate means a snapshot taken on a device in the field can be
  copied off and analyzed later on a dev machine that has the matching
  `.tigrsym`, exactly like a real UMDH workflow where symbols are resolved
  offline too.

### b. The analyzer (offline, reads snapshot + `.tigrsym`, prints a UMDH-style diff)

```
daomai profile --diff <before.snap> <after.snap> --sym <program>.tigrsym [--top 20]
```

(Can be a thin Python script first — `tools/profile_diff.py`, no Tigr
toolchain dependency for a quick first cut — or ported to Tigr itself later
as a `tigr-*`-ecosystem-style standalone tool once stable; either is fine,
this is explicitly the low-risk, non-compiler-core piece the task brief
flags as safe to prototype immediately.)

- Load `.tigrsym` into a `{frame_id: (file, line, name)}` map.
- Parse both snapshot files into `{stack_hash/slot: (frame_ids[], outstanding_count,
  outstanding_bytes, total_allocs, total_frees, first_seen_seq, last_seen_seq)}`.
- Compute, per stack key present in `after` (matched to `before` by
  `stack_hash`, not raw slot index, since table compaction/reuse between runs
  could shift slots): `delta_bytes = after.outstanding_bytes -
  before.outstanding_bytes(or 0)`, `delta_count` likewise.
- Sort by `delta_bytes` descending (UMDH's own primary sort key), print top N
  (`--top`, default 20):

```
+184320 bytes, +120 allocs   stack:
    app/ui.tg:88  app_ui_step
    app/ui.tg:40  app_frame
    app/net.tg:15 fetch_json
    app/main.tg:12 main
```

one block per stack, frames innermost-first (matching UMDH's own top-down
convention), each resolved through `.tigrsym` — this is the line the whole
feature exists to produce: a real, named, multi-frame Tigr call chain for a
growing allocation site, with no PDB and no Administrator privilege anywhere
in the path.

- `--full` flag: skip the diff, print one single snapshot's top N by raw
  `outstanding_bytes` (useful for a one-shot "what's using memory right now"
  without needing two snapshots — the `umdh -d` single-file equivalent).

## 7. Relationship to the base doc, and what to build first

This doc's `WIN_CALL_SHADOW`/`WIN_CALL_TABLE`/`frame_id`/`.tigrsym` mechanism
is strictly additive on top of the base doc's `site_id` header-word mechanism:
both share the same 8-byte per-allocation header growth, both are gated by
flags that default off, and both reuse the exact `win_mem_emit_table`-style
`.bss` table/linear-probe pattern already proven in this codebase. Build
order, once the base doc's steps 1-5 are done and self-hosting-clean on
`main` (do not start this before that lands — it adds a second, independent
header field to the exact block layout the base doc's step 5 regression suite
is meant to freeze first):

1. `frame_id` assignment pass + `.tigrsym` emission (no runtime change yet,
   pure compile-time bookkeeping — safe to build and test in isolation,
   verify against a known program's function list before touching codegen).
2. `WIN_CALL_SHADOW` + the two-line `win_rt_depth_enter`/`_leave` change,
   gated by `ms.profile_callstack`, verified by printing the shadow stack at
   a trap/assert point in a test program and comparing to the expected call
   chain by hand.
3. `WIN_CALL_TABLE` + the hash/probe/dedup logic in `alloc`/`free`, verified
   the same way the base doc verifies `site_id`'s free-side fix: force frees
   through the generic destroy cascade and confirm `outstanding_bytes`
   decrements correctly for a *multi-frame* stack, not just a single site.
4. The offline analyzer (`tools/profile_diff.py` or equivalent) — buildable
   and testable against hand-written fixture snapshot files *before* step 2
   or 3 land, since its input format is fully specified here independent of
   the runtime implementation; this is the piece explicitly safe to start in
   parallel with anyone wiring the runtime side.
5. The sampler (`daomai profile --alloc`) CLI wrapper, last, once there is a
   real running target to point it at.
6. Self-hosting 3 generations + full `win_mem9_*` regression + `--mem-debug`
   on dangerous shapes, same discipline as the base doc, before any merge to
   `main` — this doc's changes touch the same `alloc`/`free` block layout the
   base doc already flags as the risky part.
