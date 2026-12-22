# Compiler release reconciliation

The candidate begins at c69f6f4f and preserves the canonical split compiler. The
old release branch is historical evidence, not a replacement for current main.
No tag, public release or installed SDK change is part of this reconciliation.

Main already provides the CLI argument coordinator, arity-aware SysV callback
thunks, per-thread x64 depth context, process-wide fatal exits, exception TLS,
membership cleanup, provenance verification and the split runtime/type checker.
Those implementations are retained instead of restoring the old monoliths.

The missing Unicode cache coherence fix is ported into
`win_runtime_strings_utf8.tg`: snapshot and publication use a short per-entry
lock, UTF traversal remains outside the lock, and GC invalidation uses the same
lock and conditional key check. PE and ELF reserve eight 32-byte entries. The
facade re-exports the byte stride. The ASCII decoding optimization and explicit
retained cached piece are ported together; current main previously had neither.

Packaged runtime discovery uses the loaded executable image rather than CLI
argument zero. The pipeline frontend and MIR cache share that base; legacy
source builds retain their fallback. POSIX pointer conversion preserves the
original tagged bit pattern and frees the original allocation. Interpreter
worker and executable-artifact opcodes call the native host bridge.

Counted global replacement acquires incoming ownership, publishes the new
binding, then releases the displaced owner. Fresh owners receive no extra
retain. Writable-global, field and element counted borrows use the existing
argument temporary and unwind machinery; caller locals and parameters retain
their established lifetime proof. Direct, keyword, function-value, nested,
static/super and counted receiver paths retire their holds after the call's
owning result is available.

Unique global reclamation remains disabled. Pointer representation does not
authorize unconditional destruction. The existing checker assumes functions do
not replace globals, lacks global-binding effects/paths, and normally uses
ownership findings for shared classification. A separate checked-store proof
and non-promoting unique-borrow diagnostic extension must be reviewed before
that reclamation can be enabled.

Focused source regressions cover publication order, borrowed and fresh stores,
absence of unique destruction, earlier arguments versus later nested calls,
keyword evaluation, wrappers, returned owners, local aliases, function values,
derived field borrows, counted receivers, callee exceptions and later-argument
exceptions. Windows native diagnostic allocation results are respectively
173/173, 3201/3201 and 1000/1000 allocations/frees, all live zero. The extended
3201 case pins an earlier counted Box before a later owned argument replaces
its global; emitted MIR confirms source order and both balanced holds. Linux native
functional markers also pass. Artifacts are under
`E:/github/Tigr-release-gates-main-sync-c69/regressions/`.

The verified pre-M7 Windows seed (5d722ae787e6780886364d6a2127077ee70f9ab975f403c82000e1683a45f17b)
built clean merged 53df411f source into compiler
9be45ee5cda2573cfececb0abacb6db65ee20ae568fefa319e29c70cb7a4e6dc.
Neither executable has sibling RT files. With an immutable 49-file LF source RT
export from 53df411f (utf.tg SHA256
7e5d3f8df9f2e250416a1dd4c3129a54972bc7f20c01da8458b27cfe2ab25a31),
that compiler generates passing Windows and Linux Unicode parallel fixtures
(three runs each), ASCII boundary/lifetime cases at 30 and 1000 rounds, and the
static/dynamic Unicode probe (expected exit 42). Windows ASCII counters are
1676/1676 and 36596/36596, and the string probe is 26/26, all live zero. Linux
results establish functionality, not diagnostic allocator support. The ASCII
fixture binds its existing comprehension and two loop literal lists to owners
so the unchanged payload also passes strict checking. No strict gate is disabled.

Use per-command `git -c core.autocrlf=false archive` for local immutable exports:
the inherited true setting produces CRLF archive contents. No global setting
was changed. Raw evidence and the full RT SHA manifest are under
`E:/github/Tigr-release-gates-main-sync-53df411f/`.

Self-host qualification remains blocked: a pre-M7-derived counted seed reported
the 1 GiB image guard when compiling 53df411f, while the verified baseline seed
compiled it successfully. The baseline-produced compiler's self-build with MIR
serialization reached an operational 180-second timeout without diagnostics or
output. Those are separate observations, not an established cause or a runtime
performance result. Preserve both controls before changing the implementation.

Later unchanged 53df411f and fi-qualified 1b438224 standard self-build controls
both reproduce the image guard. A private counts-only diagnostic identifies the
cause of the expansion: 4323 lowered functions total 640925 instructions before
and 686249 after counted rewriting; the whole stream has 694256 instructions
before exception lowering, 7515 argument holds but only 6358 drops, leaving 1157
holds across 582 unbalanced functions. Exception lowering expands that stream to
18352455 instructions and 16326 cleanup sites. Native PE preparation sees
17773697 instructions and reserves 4550100416 bytes; BSS and rdata remain normal
(16432 and 258713 bytes). The image guard is retained.

The missing retirements are builtin dispatch paths that previously could not
receive holds. Leaf builtins now use their established operand handling; object
overloads and opaque calls keep balanced call holds. A str(str) identity keeps
the operand's owned/borrowed state, and outer user calls follow its borrowed
source. Class str/repr results follow the existing owned user-return contract.
The int(text, base) special path protects both a fresh operand and a mutable
source across later base evaluation and exceptional exits. Internal marker
underflow or a nonempty hold stack at a flat function boundary reports a compiler
error; it never resets or discards holds.

The new ordinary builtin regression is accepted and allocation-clean under the
verified baseline (1/10/100: 9/36/306 allocations equal frees), while the broken
1b438224 compiler rejects it with an undefined cross-function __tstr_2. New fix
qualification, closure/lambda coverage and a fresh fixed point remain pending.
Private diagnostic logs, exact source controls and phase-summary.json remain
under the 1b438224 artifact directory.

The pre-ownership-port local stage2/stage3 fixed point was
659431bf03af1dff547d8f698d958714ee3658b72e7f5e80bea799d599b58c79.
It does not qualify the final candidate. New main reconciliation, final fixed
point, all desktop package CI, all asset hashes and Android exact-package CLI
smokes remain required. Historical 167a7f07 results must not be reported as
current candidate qualification. Android QEMU/Bionic results establish the
documented CLI functionality only, without a hardware claim.

The independent module CI fix 804497f4 is included as 3c15ba72: supported callers
can require Linux gates, and prior release archives are excluded from module
payloads with a real inventory regression.
