# Compiler caches

## Checking code while editing

`daomai check app.tg --strict` runs the same loader, type checker and
ownership analysis as a single-source build. It accepts `--path`, features,
target selection and build diagnostics. Use `--strict` to reject the same
ownership findings as a strict build. Without it the usual permissive rules
apply. The check skips MIR generation and leaves no executable or dump.
It ignores a configured output directory and rejects explicit output paths.
By default it performs a full analysis without reading or writing a cache.

Target selection controls runtime imports and frontend checks, including
the UEFI entry point and ARMv7 integer widths. A successful check cannot
guarantee lowering, backend support, linking or execution. Use a build for
those checks. The command handles one entry source and its imports. Use
`build` for a workspace.

## Repeating a check

```sh
daomai check app.tg --strict --incremental --timings-detail --message-format=json
daomai check app.tg --strict --incremental --timings-detail --message-format=json
```

The first successful check can store a signed record in
`__tgcache__/app.tg.check.mir`. It contains the inputs to a successful
analysis and no instructions. A build cannot use it. On an unchanged repeat,
look for `check-cache` with status `hit`. The compiler verifies the record,
its own identity, the target, features, strictness, ordered search paths and
all dependencies, including missing candidates. A hit skips type checking
and ownership analysis for the entire program.

The front end checks imports together. Any mismatch requires a full check,
even if only one module changed. A failed analysis never replaces a success.
A cache entry keeps the warnings of its compile, and a hit prints them again, for
`check`, `build` and `run`.
If the key or compiler identity is unavailable, checking still works.
`check-store` reports publication after a successful miss, including
`unwritable` if storage fails. Use `--no-cache` to force a fresh check even
with `--incremental`. Text reports that need analysis, UEFI, android-armv7
and wasm32 checks always take the full path. For small inputs, verifying
the compiler and dependencies can cost more than repeating the analysis.

To compare clean and incremental checks across reproducible edits, run
`python compiler/tests/check_analysis_histories.py boot/stage3 --count 1000`
from the repository root. Replay one history with `--seed N --count 1`.

## Measuring a build

```sh
daomai build app.tg --incremental --timings-detail --message-format=json -o app
daomai build app.tg --incremental --timings-detail --message-format=json -o app
daomai build app.tg --no-cache --timings --message-format=json -o clean
```

The first two commands can reuse both levels. The last command forces a
fresh compile. `--no-cache` disables MIR reuse independently of the final
image lookup requested with `--incremental`. An existing executable may
survive a compile error. Always check the exit status before running it.

`--timings` retains its original events. `--timings-detail` adds native
`build-started` and `build-detail` events. Each detail has a phase, status,
elapsed whole milliseconds (null when unavailable), count and byte count.
These are nested measurements. Do not add them to the enclosing
`build-timing` phases. The codegen phase includes SSA and emission together.

| Detail | What to look for |
| --- | --- |
| `compiler-read`, `compiler-hash` | At most one pair per invocation. Both report the size of the same image. Parallel builds resolve it before starting workers. |
| `mir-cache` | `hit` skips type checking, ownership and lowering. Count is dependency records examined, including absent paths. Bytes is the size of the encoded entry read. |
| `mir-decode` | On a MIR hit, `skipped` means the verified artifact needed no instruction decoding. `ran` means the full instruction stream was restored. Its time is included in `mir-cache`. |
| `typecheck`, `ownership`, `lower` | Frontend loading and checking rounds including runtime imports, ownership pass and MIR instruction count, respectively. Absent phases did no work. |
| `mir-store` | `stored`, `unwritable` or `skipped` after a miss. |
| `image-cache` | `hit` skips codegen and writing. `contents` means the output failed verification. `diagnostics` requires the backend to run. |

A disabled level reports `disabled`. Other misses include `absent`, `key`
(configuration or identity changed), `no-identity`, `no-secret`,
`authentication`, `changed` (inconsistent reads) and `dependency`.
The detail records omit secrets and source contents. A verified hit still
reads and fingerprints the compiler. For small inputs, compare the third
command with the second before choosing a workflow.

## MIR cache

The loader, parser, type checker, ownership analysis and MIR lowering can be
expensive for a project with many imports. `compiler/native/build/mir_cache.tg`
stores the lowered MIR text (`Mir.instrs` from `compiler/mir/model.tg`) on disk.
A verified hit lets a subsequent `run` or `build` proceed directly to
interpretation or native code generation.

On Windows x64 `daomai run` compiles the program to an executable image in
memory and runs it in the compiler's process. It keeps that image, not the MIR,
so a second run of an unchanged program compiles nothing. Other hosts, and
`daomai run --interpret` (also `--timings` and `--mem-debug`), interpret the
MIR and cache that. `--native` asks for the native path explicitly.

## Storage

A `__tgcache__/` folder next to the entry source file (already in
`.gitignore`), one file per entry and mode with a fixed name:
`<source file>.check.mir`, `<source file>.interp.mir`, `<source file>.build.mir` or
`<source file>.memrun.mir`. A native `run` adds `<source file>.memrun.img`, and
its `.mir` holds the image's digest in place of MIR. A later compile replaces the
same file. The target, options and `--path` folders are only in the key inside
it, so switching between two of them recompiles each time.

Publishing also removes the files that earlier versions made for the same source,
`<source file>.<mode>-<16 hex digits>` and names of 32 hex digits, and staging
files a stopped process left behind. Only those exact patterns are removed.
Compilers for macOS and Android have no directory listing and leave them.

## Key and validation

The key stored in the file includes a digest of the compiler executable, the directory
from its invocation path, the working directory, the source path, the ordered
`--path` folders, and the mode (incremental `check`, interpreted `run`, `build` with target, library and strict,
or native `run` with its memory statistics options). The front end uses the invocation directory as its first runtime
search base when the host provides it.

The entry records what the front end depended on, as observed by the module
loader:

- a digest of every source file it read, run-time support files included;
- every path it looked for and did not find. A file that appears there later
  could shadow the module chosen before, so it invalidates the entry.

The entry is used only while all of these still hold. Editing a sibling module,
adding a module that takes precedence, or reordering `--path` recompiles.

## When the MIR cache is not used

- `--no-cache`.
- A macOS or Windows compiler built from `compiler/main.tg` lacks an absolute
  executable path. Release builds obtain the image path from the system.
- `--own-notes`, `--own-diff`, `--explain-shared`, `--rt-report`, `--emit-drops`.
- UEFI builds, whose entry check needs the type information.
- `graph`, host compiler bootstraps and builds for wasm32 or android-armv7.
- `check` never consumes lowered MIR. Its optional analysis record is separate.

A back-end error after a cache hit runs the front end again to report the line.

## Safety and limits

- The loader tracks the runtime contract marker in each candidate directory,
  including missing and incompatible markers. Changing the first usable runtime
  invalidates the earlier selection. Publication checks the exact input bytes
  against the loader's snapshot.
- An unpackaged Linux compiler reads its own image through `/proc/self/exe`
  and resolves the link to locate the key beside the executable. An unavailable
  location disables MIR reuse.

- Each entry carries an HMAC-SHA256 tag under a per-user secret, verified on the
  bytes before they are decoded. A damaged, planted or copied entry is a miss and
  is rebuilt.
- A cached native `run` image is used only when its SHA-256 matches the entry's.
- The secret is `cache.key`, created beside the installed compiler on first use.
  When it can neither be read nor created (an installation folder the user
  cannot write to), the MIR cache is unavailable. On Linux and macOS the file gets the
  default permissions: keep the installation folder private on a shared machine.
- Entries are published by an atomic rename, and the entry read is checked again
  in case another process replaced it meanwhile. An unwritable cache folder is
  skipped. A write that fails for another reason, such as a full disk, still
  stops the compiler, as any failed file write does.

## Decision record — native artifact reuse

**Decision.** Keep the authenticated MIR entry and the opt-in native
`<output>.daomai-cache` sidecar separate. Share only the running compiler's
content fingerprint within one invocation. An unavailable identity disables
reuse. Each new process started by the user checks its own image again.

The sidecar binds the exact MIR, compiler identity, target, profile,
instrumentation and other code generation inputs to a fingerprint of the
existing executable. The v2 key distinguishes allocation profiling from
memory counters. A v1 record therefore misses once. These local fingerprints
detect changes. They do not authenticate untrusted binaries. Keep the build
directory private and rebuild from trusted sources before executing outputs.

**Reason.** MIR validation tracks imports and unsuccessful searches. Image
validation also needs backend options and output bytes. Combining the two
would allow a frontend hit to hide a changed profile. Reusing timestamps
instead of reading contents would miss same-size edits. A third, optional line in the sidecar
links the two cache levels. It is an HMAC-SHA256 over a versioned domain,
the verified MIR tag, the two original fields and the ordered backend options.
Only writing a new executable can issue a receipt. An intact receipt lets
`--incremental` skip instruction decoding after authenticating the complete
MIR bytes, checking each dependency and unsuccessful search from that same
snapshot, and fingerprinting the current output. The MIR format is unchanged.

A missing or mismatched receipt takes the existing full-key path. A two-line
record can still match after decoding. A request for `--emit-mir` always
needs instructions. Options requiring backend diagnostics still force emission.
The receipt authenticates metadata. The executable fingerprint remains a
local change detector, so treat build outputs as private, trusted files.

On a macOS host built with the native bootstrap, the compiler identity is
a tagged SHA-256 of the full executable. The bootstrap selects the Apple
system API only for macOS. Other builds retain the portable fingerprint.
A failed system read disables reuse. The original artifact fingerprints
and the MIR on-disk format remain unchanged.

Changing a comment can leave the full MIR key unchanged
but change the snapshot tag. Such a build can still reuse the image after
decoding. It will follow that slower path until the image is written again.
On a failed receipt check its cost is included in the frontend measurement.

**Verification.** Run `compiler/tests/check_incremental.py` with a compiler
path to compare fresh and incremental builds, explicit interpreted runs,
program exit codes and diagnostics. Use `--report history.json` to keep the
histories. Use `check_build_details.py` with a packaged compiler to verify
cache decisions and a single compiler read across products. On Windows,
`check_win_alloc_profile.ps1` also checks the executable's memory report.
