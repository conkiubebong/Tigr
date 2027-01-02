# Native build profiles

The self-hosted driver accepts `daomai build ENTRY -o OUTPUT`.
The default named build profile is debug. It selects the SSA backend
with the optional optimization passes disabled. `--release` selects
the existing optimized SSA pipeline. Both retain checked arithmetic
and the same runtime safety semantics. The profiles expose the
current pass sets and do not imply new CPU dispatch, tier-specific
SIMD, or debugger symbol generation.

Use `--profile debug` (or `dev`) and `--profile release` as named
forms of the existing profiles. Different profiles on the same
command conflict. Use `--target-dir DIR` instead of `-o` when an
existing output directory should receive the source stem, target
name and image suffix. On Linux the file still needs executable
permission before direct execution. `--verbose` emits the target
and profile, and `--quiet` suppresses SSA backend progress.

`--message-format human|short|json` chooses the build diagnostic
format. `short` omits the frontend error-count footer. JSON emits
one object per line for diagnostics, optional verbose/backend
records, artifacts and completion. Text-only ownership and SSA
debug dumps cannot share the JSON stream. `--color auto|always|never`
controls text diagnostics. The default `auto` colors terminal output on Linux
and virtual-terminal-enabled console output on Windows. JSON stays plain and
rejects `always`.

`--timings` reports frontend (`frontend`), native image generation (`codegen`)
and the artifact write call (`write`) in whole elapsed milliseconds. In JSON
each completed phase emits a `build-timing` record with `phase` and
`elapsed_ms`. The clock follows the host even when the artifact targets a
different OS. A zero value is possible at the host clock's resolution.
Unavailable readings are `null` in JSON. Timings explicitly requested with
`--quiet` are still emitted.

Use `daomai build ENTRY --incremental -o OUTPUT` to reuse an unchanged native
artifact. DaoMai still resolves imports, checks types and ownership, and lowers
the program to MIR. It uses the MIR, compiler executable, target, profile, and
code generation options to validate `OUTPUT.daomai-cache`. It also checks the
artifact contents. Deleting either file forces a rebuild. A cache hit preserves
the output file's modification time and reports `build-cache-hit` in JSON.
`--timings` includes a `cache` phase. Options that request backend diagnostics
run code generation so they can report its results.

Keep the flag for builds that spend substantial time in code generation.
Validating the cache can take longer than generating a small image. If DaoMai
cannot identify its running executable, it builds the artifact normally.

For a project, use `daomai build --manifest-path FILE --bin NAME` or
`daomai run --manifest-path FILE --bin NAME -- APP_ARGS`. Omit
`--manifest-path` to use the nearest `tigr.toml` in the current directory or
its parents. Omit `--bin` to use the first complete `[[bin]]` entry. Project builds default to the
manifest directory and use the binary's declared name as the artifact stem.
Source file mode continues to use the source file stem with `--target-dir`.
For a named executable from another manifest table, use `--example NAME`,
`--test NAME` or `--bench NAME`. `run` supports examples through the VM.
Use `--all-targets` to build all declared products. `--lib` or `--lib=NAME`
emits a Windows x64 DLL or Linux x64 shared object. The C exports are root
`@callback("C")` functions with integer signatures. The platform loader
initializes their module state before clients call them.
`--package NAME` selects by the declared package name. A workspace root uses
`[workspace]` with `members = ["member-directory", ...]`. Use
`--workspace --exclude NAME` to build the other members. With a shared
`--target-dir`, workspace outputs use a `PACKAGE--` prefix. Declare local
dependencies under `[dependencies]` with the member name and an exact version
or `"*"`. Build orders selected dependencies before consumers, and build and
run search transitive dependency source directories. `--keep-going` completes
independent builds, skips dependent products and preserves the first failure
status.

Use `--jobs N` or `-j N` to build up to N dependency-ready products at a
time. The default is one. A batch collects any workers already started
before applying the failure policy. JSON emits worker start and completion
events, then one completion record for the command.

Optional modules use manifest declarations such as:

```toml
[optional-dependencies]
fast = "1.0.0"

[features]
default = ["accelerated"]
accelerated = ["dep:fast"]
```

Use `--no-default-features --features accelerated` to select that feature
explicitly, or `--all-features` to enable all features in the selected
packages. Build and VM run apply the same dependency selection.

Project commands publish `tigr.lock` beside the root manifest. Use
`--locked` to require that the saved manifest identities and hashes match
the current resolution. `--offline` resolves only workspace and installed
modules under `modules/NAME/`. `--frozen` is equivalent to
`--locked --offline`. The lock tracks manifests, so reproducible builds
still depend on the same source tree and compiler.

Use repeated `--config FILE` or `--config KEY=VALUE` to provide defaults.
Later layers win, and explicit CLI flags take precedence. The supported keys
are `build.target`, `build.profile`, `build.target-dir`, `build.path`,
`build.timings`, `build.keep-going`, `build.jobs`, `build.locked`, `build.offline`,
`term.message-format`, `term.color`, `term.verbose`, `term.quiet`,
`run.path`, `run.strict`, `run.locked` and `run.offline`. Paths in configuration
files resolve relative to the file. A custom profile can use:

```toml
[build]
profile = "diagnostic"

[profile.diagnostic]
inherits = "release"
optimize = false
```

The named build defaults to the host format, PE on Windows and ELF
on Linux. Use `--target windows-x64` or `--target linux-x64` for an
explicit target. Both `--target=...` and the old OS aliases remain
available. `daomai target list` reports the x64 registry. Unknown
targets and conflicting target values fail before code generation.
Use `--backend-stats` to verify backend coverage. The positional
driver keeps its existing default target.

The Linux runtime omits the executable name from `sys.argv` (the
`android-x86_64` image keeps it, as the other Android targets do). The
driver normalizes named `build`, `run`, `graph`, and `target` commands at its
own entry point. The application ABI and the interpreter pipeline
keep their existing argument layout. A `--` immediately after the
`run` entry path is reserved for the driver. The driver strips that
separator and forwards all remaining arguments. A second `--` is
available to the program. VM argv starts with the source, Windows
PE argv starts with the executable, and native ELF currently starts
with the first supplied argument. Keep input through stdin separate
from argv. The current self-hosted frontend rejects `input()` and
`sys.stdin.read()`.

For an unpackaged native Linux x64 compiler, runtime support is resolved
from explicit roots first, including repeated `--path DIR` and the
configured `build.path` or `run.path`. The runtime beside the compiler
image is preferred over inferred project and module roots. A source
checkout remains a fallback when the adjacent runtime is absent. The
runtime beside a configured release image keeps its existing priority.

Parallel builds give each worker a temporary request and log. The driver
removes both after collecting the worker. The current request carries the
explicit-root count. The worker also accepts v3 requests with their
original search order. The incremental cache records the runtime search
mode so different modes cannot reuse each other's MIR.

The internal macOS writer emits position-independent Mach-O images with
embedded ad-hoc signatures. `macos_macho_probe.tg` uses the Intel entry bridge
and a minimal ARM64 instruction fixture. Build it with `--path` for the
native compiler modules, `tigr-bytesutil` and `tigr-sha256`. Run the compiled
probe with output paths for the Intel and ARM64 images, in that order.
`check_macos_macho.py INTEL ARM64` checks image structure and recomputes each
SHA-256 page hash. Public target registration still requires execution and
the compiler fixed point on each macOS architecture.

The shared x64 runtime routes core file I/O, allocation and exit through
`posix_x64_call`. Linux emits direct syscalls. The internal macOS adapters
call `libSystem` via the import slots and normalize results to the shared
runtime's negative-errno contract. Build `macos_posix_probe.tg` with the same
module paths and run it with one Mach-O output path. On Linux x64,
`check_macos_posix.py IMAGE` executes the emitted adapters with test functions
in those slots. Native macOS testing still needs dyld and libSystem.

For end-to-end experimental Intel generation, build `macos_x64_driver.tg`
using the compiler module paths, then run the driver with source and output
paths. Pass source import search directories before those paths as
`--path=DIR`. The driver uses the standard ownership-aware frontend and
generates signed Mach-O through the shared x64 SSA backend. Direct C imports
from `libSystem.B.dylib` use the SysV calling convention. The private driver
reports unsupported OS intrinsics, callbacks and indirect foreign calls
instead of emitting an image containing Linux or Windows runtime calls.
`check_macos_x64_source.py` runs the generated Intel application code on
Linux x64 through test mappings and host libc. Its results are ABI and
application-code checks. Deployment and self-host still require macOS.

`macos_x64_host_probe.tg` exercises the private host services for the current
directory, stdout terminal, monotonic clock, process identity and lockfile
publication. Use `--path=DIR` for the native modules when building the probe
with the private driver. The internal `--host-compiler` option permits an
explicit failure stub for unsupported functions in the compiler's Windows
in-memory loader. Source builds without this option reject those calls.

The Intel worker starts the current compiler with `posix_spawn` and an
exclusive combined log. It inherits the current environment and waits for
the exact child. Build `macos_x64_worker_probe.tg` through the private driver,
then pass its image and a scratch directory to `check_macos_x64_worker.py`
on Linux x64. The test uses real Linux child processes through libc shims
for the Darwin ABI calls. It covers Unicode arguments, the no-clobber log,
an interrupted wait, a normal exit and signal termination.

The private driver can cross-build `tigrc.tg` with `--host-compiler` and the
compiler module paths. The Mach-O writer packs the file segments around the
actual emitted code length while retaining the virtual address reservation
needed by the encoder. Both code signing and disk size use the packed image.

Use `__bootstrap-macos-x64 --host-compiler --path=DIR ... SOURCE OUTPUT`
on the compiler itself for Intel stage builds. This internal command is
outside the public target registry. `check_macos_x64_native.sh SEED SCRATCH`
runs the Intel Mac gate with a seed and source checkout at the same revision.
It requires native Intel macOS and checks code signing when `codesign` is
available. It then verifies byte-identical stages 2 and 3 and runs basic
application, FFI and VM cases on the Mac.

`arm64_asm_probe.tg` builds an A64 routine into signed Mach-O and static ELF
test images with the same module paths as the internal Mach-O probes. On a
host with `qemu-aarch64`, the ELF adapter executes the routine and exits 42.
This tests encoding for arithmetic, memory access, calls and local branches.
The probe precedes the SSA lowering and register allocation required for a
public ARM64 target.

`arm64_ssa_driver.tg` exposes the internal scalar AArch64 pipeline. Build the
driver on a supported x64 host with the compiler module paths. Run it with
`SOURCE OUTPUT linux` for a static ELF or `SOURCE OUTPUT macos` for a signed
Mach-O. Use `SOURCE OUTPUT android` for a Bionic-linked ARM64 PIE or
`SOURCE OUTPUT android-static` for the syscall-only variant. Both use 16 KiB
LOAD alignment. The current lowering covers scalar integer and Boolean operations,
globals, control flow, direct calls, and virtual
methods. Arguments beyond the register bank are passed in aligned stack slots.
Each SSA value has a stack slot. Jump arguments are staged before assigning
block parameters. `check_arm64_ssa.py DRIVER SCRATCH` verifies ELF execution
in QEMU, Mach-O signatures and rejection of an unsupported operation. The
internal runtime prints single integer, Boolean or UTF-8 string values.
Multi-argument print, which uses concatenation, still requires the string runtime.

`arm64_bionic_probe.tg` exercises typed direct imports from `libc.so` through
`/system/bin/linker64`. `armv7_bionic_probe.tg` generates a separate A32 probe
with `/system/bin/linker` and four-byte slots. Both place relocated pointers
in RELRO. Execution on Android API 36 verified the 64-bit and signed 32-bit
ARM64 return values and ARMv7's linked exit status.

`arm64_argv_probe.tg` uses the shared AArch64 argument and owned-object
runtime. ARM64 includes the executable at index 0, matching the
`stdlib-g3.md` contract. A checked index can take a negative offset.
Arguments are copied into owned strings and can outlive the list when
retained. The heap uses Bionic or libSystem allocation for dynamic images
and Linux `mmap`/`munmap` for the static test images. The Android checks
executed on API 36. The matching Mach-O was checked structurally.

`arm64_files_probe.tg` and `arm64_bytes_probe.tg` use the ARM64
`fs.exists`, `fs.read_text`, `fs.write_text`, `fs.read_bytes` and
`fs.write_bytes` runtime. Android links Bionic. The Apple Silicon image
imports libSystem and passes the variadic `open` mode in the outgoing
stack area. Linux test images use direct AArch64 system calls. Reads use
the seekable-file contract of the x64 bootstrap. The runtime handles
short transfers and interrupted operations, validates byte ranges before
opening the output, and closes descriptors on I/O errors. Native Apple
Silicon execution of these calls remains pending.

`arm64_list_probe.tg` exercises scalar and reference-owning lists through
shared SSA. ARM64 implements creation, append, checked get/set, swap and
pop. Growth copies live elements to a larger backing store while leaving
the object address stable. Destruction releases owned elements and frees
the current backing store when it is separate from the list header. The
QEMU test checks balanced mappings by address and invalid indices.

The internal ARM64 source driver accepts repeatable `--path=DIR`
arguments before `SOURCE OUTPUT TARGET` for compiler bootstrap attempts.
Checked floor division and modulo now use AArch64 SDIV and MSUB and
handle mixed signs, zero divisors and INT64_MIN. ARM64 now uses the shared
class layout, inheritance ranges and field-reference masks. It supports
constructors, instance checks, counted field replacement, Unicode
code-point length, string ordering and string concatenation.
`arm64_class_probe.tg` exercised these paths under QEMU and on physical
Android. Class finalizers are rejected until their runtime protocol is
implemented.

ARM64 also supports code-point indexing, slicing, `ord`, `chr` and
substring search. The scanner bounds all byte reads and uses the shared
ASCII character table. Signed shifts check negative counts and overflow.
Wrapping shifts use the selected width. Large SSA frames probe the stack
and address slots beyond the 32 KiB immediate range. Internal scalar calls
pass eight arguments in registers and the rest in aligned eight-byte stack
slots. The limit is 256 arguments and 1 MiB per frame. Foreign calls still
have their separate eight-argument limit.

ARM64 supports scalar and string list membership, clamped list slices and
string concatenation from a list of parts. List slices follow the shared
ownership lowering for counted elements. Decimal formatting uses one
bounded digit writer for console output and owned strings. Fixed-width
rotates and wrapping arithmetic preserve the low bits and canonical signed
or unsigned representation. Checked `u64` multiplication traps if the
high half of the unsigned product is nonzero. These operations pass the
SHA-256 vectors on Linux ARM64 under QEMU and on physical Android ARM64.

The internal ARM64 driver accepts `--host-compiler` for bootstrap attempts.
In this mode the Windows-only in-memory loader emits a diagnostic and
exits 2 if called. Ordinary Android application builds still reject
Windows imports. The native host clock, working-directory query,
terminal probe, process ID, lockfile rename and unlink use Linux
syscalls, Bionic or libSystem as appropriate to the target. Compiler
workers use Darwin `posix_spawn` or Linux-family syscalls, preserve
literal arguments and the environment, open private logs exclusively,
and wait for their exact child.

The private CLI commands `__bootstrap-macos-arm64` and
`__bootstrap-android-arm64` accept `[--host-compiler] [--path=DIR] SOURCE OUTPUT`.
Both build the complete compiler from `tigrc.tg`. The Android executable
has run its VM and built and executed a separate native test on the
physical target. The Mac executable has passed Mach-O signature inspection.
The public target list still includes Windows x64 and Linux x64.

`armv7_ssa_driver.tg` exposes the internal A32 scalar backend. Build it with
the same compiler module paths. Use `SOURCE OUTPUT android` for a Bionic
PIE or `SOURCE OUTPUT linux` for the static QEMU test image. The lowering
represents each Tigr integer as two words, passes the first two arguments
in core register pairs and places additional arguments in aligned stack
slots. Stack frames can exceed the 4 KiB immediate displacement range.
The backend probes each page for large allocations and computes distant
slot addresses through r12. It verifies SSA before emission and checks signed addition,
subtraction, negation and multiplication. The floor-division and modulo
helper uses paired-word arithmetic and handles zero divisors and signed
overflow. Console output uses length-prefixed UTF-8 literals and full-width
signed decimal formatting on CPUs without IDIV. The ELF writer moves the
text start when immutable literal data extends past the first page.
`sys.argv` reads the 32-bit ELF argument vector and copies it into an
owned list of UTF-8 strings. The list runtime preserves full-width
elements, checks signed indices and grows through separate backing
buffers. A32 allocates through Bionic `calloc` and `free` or Linux
`mmap2` and `munmap` for the static test image. Shared ownership lowering
recognizes fresh argument vectors, releases a vector used only by
`len(sys.argv)`, and transfers string ownership from an argumentless
`pop()` when the source list owned the string.
`extern_c` declarations carry the result and parameter types independently
of the existing `call_c` word count. The A32 Bionic backend uses them to
place 32-bit words and aligned 64-bit pairs in core registers or on the
stack. The backend handles integer, Boolean and pointer-width values,
and the existing borrowed string and word-buffer arguments. Pointer-size
conversions trap before the C call when their values do not fit.
`armv7_ssa.tg` uses the existing SSA verifier before assigning frame
locations to tuples whose only live uses are in-bounds constant field
loads and stores. Tuple references passed to a call, returned or merged
through live block parameters retain the heap representation.
`armv7_string.tg` handles byte-exact concatenation, comparison and search.
It uses one UTF-8 offset routine for indexing and slicing, and shares the
static ASCII table and byte-span allocator between indexing, slicing and
`chr`. MIR string indexing and built-in `chr` produce an owned character
or return an immortal cached character. The VM marks its index character
cache immortal as well. List membership compares both scalar words or
delegates to string equality by value.
The A32 file runtime uses the same descriptor loops for Linux syscall
and Android Bionic paths. `lseek64` uses AAPCS32 with the third argument
on the stack. The signed A32 allocation cap is checked before buffering.
Text buffers detect the ASCII fast path. Binary file operations convert
between byte buffers and Tigr's full-width list slots. Contiguous list
slicing shares signed bound clamping with text slicing, and tagged list
replacement releases a displaced reference after publishing the new one.
Console output and integer `str()` use the same decimal formatter.
`wrapping_shl` and `wrapping_shr` use the low five or six count bits
after rejecting negative counts.
The fixed-width selector also supports narrow and 64-bit rotation,
wrapping add/subtract/multiply and checked integer conversion. The
unsigned checked multiply verifies the high half of the full product.
String indexing and direct code-point reads share span lookup; direct
reads decode without allocating a temporary string. Joining a list of
strings sizes the result before allocating and copies each part once.
The A32 host runtime uses Bionic for the clock and basic host calls on
Android. Its compiler worker uses fixed Linux process syscalls, passes
arguments directly to `execve`, and waits for the specific child PID.
The private `__bootstrap-android-armv7` command is usable for seed and
stage builds before public target registration.
File-backed A32 text appends an aligned table of 32-bit byte positions
at every 128th character. The offset routine uses the cached count to
clamp the index before reading the table. Short text stores the count
without a table. Binary reads use the raw buffer path. On Android API
36 with 4 KiB pages, the indexed compiler reached a byte-identical
native stage 2/3 fixed point and passed the stage-3 application probes.
`check_armv7_ssa.py DRIVER SCRATCH` checks the ABI, arithmetic
cases in QEMU, signed shifts, ownership, UTF-8 operations and rejection of
unsupported floating-point arithmetic. Both ABIs have a native compiler
fixed point on Android API 36 with 4 KiB pages. Both ABIs also reached a
fixed point with API 21 Bionic. ARM64 reached a fixed point on the stock
API 35 kernel and Bionic with 16 KiB pages in a QEMU CLI guest. See the
Android task packet for the test environments and exact revisions.

Use `build --target android-arm64` for `arm64-v8a`,
`build --target android-armv7` for `armeabi-v7a`, and
`build --target android-x86_64` for `x86_64`. These targets emit Android
executables and `.so` shared libraries when `--lib` is selected. The bare
`android` alias is ambiguous and is rejected. With no explicit or configured
target, the modern native build driver uses the host ID embedded in
the compiler image. `--release` enables optional SSA constant
folding on the Android backends and `--debug` skips it. Both keep the
same arithmetic and memory safety rules. Backend diagnostics that
are limited to x64 are rejected explicitly on Android.

`android_double_ffi_probe.tg` exercises native C double parameters and
results through Bionic on both ABIs. ARMv7 uses the AAPCS32 softfp
register pairs and uses VFP for IEEE comparison. AArch64 keeps separate
integer and double argument banks, then spills to aligned stack slots.
The frontend preserves the typed signature on direct calls. The current
x64 backends reject signatures containing a double. Indirect calls and
callbacks still accept their previous scalar types.

On Apple Silicon, direct fixed-signature calls can bind libSystem
symbols and use the integer and double register banks. Stack arguments
and variadic C calls are outside this path. `check_macos_native.sh SEED SCRATCH`
automatically selects the native architecture and validates self-hosting
and application behavior. `check_macos_x64_native.sh` remains the Intel-only
entry. The ARM64 cross-build and signature checks run on Linux. The native
gates require Intel macOS and Apple Silicon macOS respectively. Both use
the same UTF-8 file, owned list slice and list bounds fixtures. The bounds
fixture requires exit 70 and verifies that the statement after the invalid
access never runs.

For the Intel image, `check_macos_x64_source.py --self-host SEED SCRATCH`
runs both compiler stages on Linux x64 with C shims. It checks the Intel
entry and machine code without exercising dyld, libSystem or macOS
signature enforcement. Keep the separate native gate for release.

For Apple Silicon images, the Linux AArch64 loader in
`check_macos_arm64_shim.c` supports the equivalent early compiler check
via `check_macos_arm64_shim.sh`. It translates the Darwin `open` mode and
flags for Linux and rejects Darwin process-spawn calls. It can run under
QEMU on Linux x64. The test compiler for the C loader does not
participate in building the Mach-O images.

The Linux shims also implement the three CommonCrypto SHA-256 calls made
by macOS compiler builds. The Intel harness uses Python's hashlib. The
AArch64 harness uses a kernel AF_ALG hash descriptor in the opaque context.
On kernels without this provider initialization fails and the compiler
declines reuse. Run `check_macos_compiler_image.py` on a Mac to verify the
actual system provider.

The macOS ARM64 build route uses the same option check as the Android
ARM backends. It accepts the SSA backend and profile switches and
reports unsupported x64 SSA diagnostics instead of silently accepting
them. Intel macOS supports the x64 SSA dump.

The native macOS gate uses the same worker and host-lock fixtures on
Intel and Apple Silicon. It checks the spawned worker's exit status,
literal arguments, merged output, exclusive log creation and mode 0600.
The host fixture checks the monotonic clock and atomic lock replacement.

After comparing the native compiler stages, the macOS gate uses stage 3
for the ordinary CLI check. It compares implicit and explicit target
output, runs a two-product parallel build, launches both outputs and
checks locked VM execution.

The RISC-V encoder and static Linux ELF writer are internal. Build
`riscv_elf_probe.tg` with `compiler/native` on the module path, then
pass an ELF32 output and an ELF64 output to the probe. It exercises JAL,
forward and backward branches, the integer stack convention, XLEN-width
loads and stores, and Linux process exit. Run the outputs with QEMU
`-cpu rv32i` and `-cpu rv64i` respectively. The emitter is not yet wired
to application SSA or the public target registry.

Native executable outputs for Linux, macOS and Android use the compiler's
private binary writer. On POSIX the writer sets mode 0700 on the same open
descriptor after writing the bytes. Failures close that descriptor and
prevent a success report. Libraries and general file writes retain their
existing permissions. The Windows host writes the same bytes using its
ordinary binary writer. For a seed transferred to a POSIX machine by a
method that drops permissions, the first-stage installer sets the mode.
Subsequent stages must be runnable straight from the compiler.
