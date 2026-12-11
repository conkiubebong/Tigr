# MIR cache

`daomai run` and `daomai build` recompile a program's whole front end
(lexing, parsing, type checking, MIR lowering) on every invocation, even
when nothing changed since the last one. For a short script that cost is
negligible; for a large one (the compiler's own front end,
`compiler/pipeline/pipeline_v2.tg`, about 25,500 lines, takes roughly
1.9-2.0 seconds every time) it is paid again and again for no reason.
`cli/mir_cache.tg` adds a transparent on-disk cache of the result of that
front end - the lowered MIR text (`compiler/pipeline/pipeline_v2.tg`'s
`Mir.instrs`, the `compiler/MIR.md` on-disk form) - so a second `run`/`build`
of an unchanged program skips straight to interpretation or native code
generation.

## Storage

A `__tgcache__/` folder next to the entry source file, one file per cache
entry named `<key>.mir`. That name was already reserved and gitignored
across the module ecosystem (`skills/tigr-repository-layout/SKILL.md`,
`.git/info/exclude` in this repository) with no feature behind it; this is
that feature. A per-project cache next to the file being compiled was
chosen over a global, user-wide cache directory because it needs no new
host primitive (there is no existing way to ask the toolchain for a home
directory, `XDG_CACHE_HOME`, or `%LOCALAPPDATA%`) beyond what `cli/mir_cache.tg`
already uses (`fs`, `__rt_host_environment`, `__rt_host_lock`), and it
cannot leak one project's cached MIR into an unrelated one.

## Cache key

A SHA-256 over a manifest built from:

- **The compiler's own identity.** Never `DAOMAI_VERSION` alone - the
  owner rebuilds the compiler many times while iterating, all under the
  same version number, and a stage1 compiler building stage2's source must
  never reuse an entry a different build wrote. Identity is the running
  executable's exact byte length plus a SHA-256 of its first and last
  256 KiB (the whole file when it is smaller than that): hashing literally
  every byte of a multi-megabyte `daomai.exe` on every invocation, even a
  hit, measured at several hundred milliseconds on this pure-Tigr SHA-256 -
  overhead the cache exists to remove, not add. See "remaining risks"
  below for what this narrower identity trades away. When the running
  executable cannot be located (found via `PATH`, so `argv[0]` has no path
  separator to resolve), the cache is bypassed entirely for that
  invocation - never a guess.
- **The compile mode and flags that can change the lowered MIR**: `run` vs.
  `build` (a build's ownership/drop analysis can change what gets lowered;
  a plain run has none), `--target`, `--strict`, `--lib`/library.
- **A content hash of every file that could participate**: the entry file,
  every `.tg` file under each `--path` directory, the nearest project
  `modules/` folder, and the compiler's own `rt/` search directories
  (mirroring `ModuleLoader.rt_support_path`'s search order at the directory
  level). This is deliberately an over-approximation - whole directories,
  not the precise import graph - because computing the precise graph
  needs the same lexing and parsing the cache exists to skip. It can only
  ever cost an unnecessary miss, never a wrong hit. Non-`.tg` files are
  skipped (the loader never reads one as a module); directories already
  covered by an earlier one are skipped too (the self-hosting build lists
  `compiler`, `compiler/native`, `compiler/pipeline`, ... as separate
  `--path` entries, each inside the one before it).

## Safety

- **Corruption**: every entry carries its own SHA-256 of its payload,
  independent of the key. A hand-edited or truncated entry fails that
  check and is treated as a miss, never used, never a crash.
- **Concurrency**: entries publish with a temp-file-then-atomic-rename
  (`__rt_host_lock.host_lock_stage` / `host_lock_replace`, the same
  primitive `cli/project_lock.tg` already uses for the module lockfile), so
  a concurrent reader never observes a partially written entry and two
  concurrent writers of the same file cannot corrupt it.
- **Observable behavior**: a hit and a miss produce byte-identical stdout,
  stderr, exit code and (for `build`) output executable. Bypassed entirely
  (never read or written) for `--own-notes`, `--explain-shared` and
  `--rt-report`, whose text is not fully determined by the lowered MIR
  alone, and for `--emit-drops` (`OwnOptions.drops`), which changes what the
  ownership analysis itself does. `--emit-mir`'s own output *is* safe to
  cache: it is nothing but the cached MIR text itself.

## Disabling it

`--no-cache` on either command, for one invocation: `daomai run --no-cache
file.tg`, `daomai build --no-cache file.tg -o out`.

## Remaining risks / follow-ups

- The sampled compiler identity (exact length plus the first/last 256 KiB)
  cannot tell a rebuild that happens to keep the exact same length and the
  same bytes at both sampled ends from no rebuild at all. Hashing the
  whole executable is strictly safer and was the first implementation;
  it was replaced for speed. If the self-hosted SHA-256 is made faster, or
  the identity is read from something else, switch back to the whole file.
- The whole-directory over-approximation means a `--path` (or the nearest
  `modules/`) with many or large files costs real time to hash on *every*
  invocation, hit or miss. For the single large file this cache was built
  to speed up (`pipeline_v2.tg` alone, no `--path`) this is a clear win.
  For the compiler's own multi-directory self-hosting build, after
  de-duplicating overlapping `--path` entries and skipping non-`.tg`
  files, a cache hit is close to a `--no-cache` build (measured within
  about 5%) rather than clearly faster - the dependency scan costs
  roughly what the skipped front end saves. A real import-graph-based
  dependency set (rather than whole directories) would fix this, at the
  cost of needing something cheaper than full parsing to discover it.
- No eviction policy: entries are never deleted by this feature. A
  long-lived project's `__tgcache__/` only grows (one file per distinct
  key it was ever built or run with). Left for a follow-up.
