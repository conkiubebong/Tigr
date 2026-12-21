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
166/166, 2801/2801 and 1000/1000 allocations/frees, all live zero. Linux native
functional markers also pass. Artifacts are under
`E:/github/Tigr-release-gates-main-sync-c69/regressions/`.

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
