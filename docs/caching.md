# MIR cache

`daomai run` and `daomai build` recompile a program's whole front end
(lexing, parsing, type checking, MIR lowering) on every invocation, even
when nothing changed since the last one. For a short script that cost is
negligible; for a large one (the compiler's own front end,
`compiler/pipeline/pipeline.tg` and the packages it imports), about 25,500 lines, takes roughly
1.9-2.0 seconds every time) it is paid again and again for no reason.
`compiler/native/build/mir_cache.tg` adds a transparent on-disk cache of the result of that
front end - the lowered MIR text (`Mir.instrs` from `compiler/mir/model.tg`, the `compiler/MIR.md` on-disk form). A second `run`/`build`
of an unchanged program skips straight to interpretation or native code generation.

On Windows x64 `daomai run` compiles the program to an executable image in
memory and runs it in the compiler's process. It keeps that image, not the MIR,
so a second run of an unchanged program compiles nothing. Other hosts, and
`daomai run --interpret` (also `--timings` and `--mem-debug`), interpret the
MIR and cache that. `--native` asks for the native path explicitly.

## Storage

A `__tgcache__/` folder next to the entry source file (already in
`.gitignore`), one file per entry and mode with a fixed name:
`<source file>.interp.mir`, `<source file>.build.mir` or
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
`--path` folders, and the mode (interpreted `run`, `build` with target, library and strict,
or native `run` with its memory statistics options). The front end uses the invocation directory as its first runtime
search base when the host provides it.

The entry records what the front end depended on, as observed by the module
loader:

- a digest of every source file it read, run-time support files included;
- every path it looked for and did not find. A file that appears there later
  could shadow the module chosen before, so it invalidates the entry.

The entry is used only while all of these still hold. Editing a sibling module,
adding a module that takes precedence, or reordering `--path` recompiles.

## When the cache is not used

- `--no-cache`.
- A compiler built from `compiler/main.tg` was started by a bare name found
  through `PATH` (its own file cannot be identified). Release executables ask
  the system for their path and use the cache however they were started.
- `--own-notes`, `--explain-shared`, `--rt-report`, `--emit-drops`.
- UEFI builds, whose entry check needs the type information.
- `graph` and `--target wasm32`.

A back-end error after a cache hit runs the front end again to report the line.

## Safety and limits

- Each entry carries an HMAC-SHA256 tag under a per-user secret, verified on the
  bytes before they are decoded. A damaged, planted or copied entry is a miss and
  is rebuilt.
- A cached image is used only when its SHA-256 matches the entry's.
- The secret is `cache.key`, created beside the installed compiler on first use.
  When it can neither be read nor created (an installation folder the user
  cannot write to), nothing is cached. On Linux and macOS the file gets the
  default permissions: keep the installation folder private on a shared machine.
- Entries are published by an atomic rename, and the entry read is checked again
  in case another process replaced it meanwhile. An unwritable cache folder is
  skipped. A write that fails for another reason, such as a full disk, still
  stops the compiler, as any failed file write does.
- Every invocation reads and digests the compiler executable, which adds under
  0.1 s to a very small program.
