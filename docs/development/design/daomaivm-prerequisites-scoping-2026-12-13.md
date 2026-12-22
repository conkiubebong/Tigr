# DaoMaiVM prerequisites: scoping, not implementation

Status: research/scoping only, no compiler code changed. Written because the owner proposed
"DaoMaiVM" — a VMM/CPU-emulator written in 100% Tigr, eventually with hardware virtualization
(KVM/WHP/HVF), a JIT dynamic-binary-translation engine reusing the compiler's own x86-64
codegen, multi-core guest scheduling, and GPU/audio/net/disk passthrough. Two Explore agents
(2026-12-13) checked what of that is actually buildable in Tigr today; this document turns
that into a ranked backlog of compiler work, so the gap is tracked as compiler work
(`compiler/`) rather than silently blocking a future `tigr-*` module. The buildable slice —
a pure-interpreter RV32I core with no JIT, no native threads/atomics, no real mmap — shipped
separately as `tigr-daomaidbt` and does **not** need anything in this document.

## What was actually checked (2026-12-13 Explore findings)

- No raw pointer type; addresses are plain `int` through the `mem` module
  (`docs/ffi.md:323-412`), native builds only.
- Fixed-width integers trap on overflow unconditionally, in every build profile
  (`docs/reference/arithmetic-and-ownership.md` item 1; `docs/reference/type-system.md`
  G2-T9) — no block/function-level toggle exists or is planned.
- `@extern("C")` FFI is real but "only Windows x64 is exercised" (`docs/ffi.md:16`); variadic
  C calls are not supported as a feature; `@struct("C", pack=1)` is a design sketch only
  (`docs/ffi.md:565-598`), not implemented.
- `mem.alloc`/`bytearray` give heap-backed memory (`HeapAlloc` on Windows), never raw
  `mmap`/`VirtualAlloc` with page permissions or executable pages (`docs/ffi.md:388-397`).
- Atomics (`AtomicInt`/`AtomicBool`, `docs/development/bootstrap/specifications/concurrency-
  conformance.md` §5) and native OS threads/mutex/condvar (same doc §2-4) exist **only** in
  the Rust-hosted interpreter (`crates/tigr_rt`, `crates/tigr_eval`). The self-hosted native
  x64 backend (`compiler/native/*.tg`) has zero equivalent; `r15` is reserved for a future
  per-thread context but unused (`compiler/native/x64/regalloc.tg:45`, ADR-0020).
- No SIMD language feature; only internal SSE2 scalar ops exist in the backend
  (`x64_mir.tg:48-104`, `x64_emit.tg:831,889,898,1047,1067`). General vectorization is itself
  scoped-only (`docs/development/design/simd-pgo-scoping-2026-12-07.md`), not a DaoMaiVM-
  specific gap, so it is **not** reprioritized by this document.
- ARM64 and ARMv7 native backends already exist and ship (`compiler/native/arm64/codegen.tg`,
  `arm64_asm.tg`, `arm64_ssa.tg`, `arm64_heap.tg`, `arm64_output.tg`, `armv7_*.tg`) — real
  cross-architecture codegen precedent, just not packaged as a reusable library; it is
  compiler-internal `.tg` source under `compiler/`, not an importable module.
- `compiler/runtime/exc.tg:87-112`: a trap ends an **executable** process unconditionally; only a
  `daomai build --lib` build pre-checks operands and raises a catchable `Exception` instead.
  Relevant to any emulator code that wants to turn a guest fault into a catchable host-side
  event rather than crashing the emulator process.

## Ranked backlog (earliest blocker first)

1. **Real `mmap`/`VirtualAlloc` with page permissions.** Blocks everything downstream: no JIT
   can allocate executable pages, no hypervisor backend can map guest RAM shared with
   KVM/WHP. Smallest standalone deliverable: a `mem.map(size, exec: bool) -> int` /
   `mem.protect(addr, size, flags)` pair in the native runtime, Windows first
   (`VirtualAlloc`/`VirtualProtect`), Linux second (`mmap`/`mprotect`). No dependency on any
   other item here.
2. **Native-backend atomics.** The single biggest gap for *any* multi-VM or multi-threaded
   workload — not just DaoMaiVM. Scope: port the existing interpreter semantics
   (`crates/tigr_rt/src/conc/*.rs`) to `compiler/native/*.tg` lowering, reusing the already-
   reserved `r15` slot (ADR-0020) for per-thread state. Smaller and more self-contained than
   full native threading; do this before (3).
3. **Native-backend OS threads.** `spawn`/`JoinHandle`/mutex/condvar lowered to real
   `CreateThread`/`pthread_create`, not just the interpreter. Depends on (2) existing first
   (a thread scheduler without atomics is not safe).
4. **`@struct("C", pack=1)` implementation.** Needed for virtio/PCI/UEFI device-register
   layouts and any guest-visible ABI struct; currently hand-rolled via `bytearray` offsets
   (workable but error-prone at VMM scale). Independent of (1)-(3); can proceed in parallel.
5. **FFI hardening beyond Windows x64: Linux syscalls/ioctl, variadic calls.** Needed only
   once a real hypervisor backend (KVM) is attempted; not needed for continued
   software-interpreter work. Lowest priority because it is the most speculative to scope
   without a concrete KVM ioctl call list in hand.

## What this does *not* cover

SIMD/AVX2/NEON and loop vectorization already have their own scoping document
(`docs/development/design/simd-pgo-scoping-2026-12-07.md`) and are not DaoMaiVM-specific;
follow that document's own backlog instead of duplicating it here.

## How to use this

Each numbered item above is sized to be its own compiler change (own entry in
`docs/development/compiler-changes.jsonl` when actually implemented, own tests under the
relevant `compiler/` test suite). None of them should be scoped as a `tigr-*` ecosystem
module — they are changes to the Tigr language/runtime itself.
