# DaomaiUI GPU renderer (D3D11): FFI feasibility and a working probe (2026-12-07)

Status: research only, no renderer code. Branch `sh/gpu-d3d11-research`. Answers the standing
question behind ONO-0486/ADR-pending: can Tigr's *existing* FFI mechanism (`extern_c`/`callback_c`/
`call_c` in the self-hosted native backend; `@extern("C")`/`@callback("C")` in the Rust-hosted main
pipeline) drive a Direct3D 11 device without a Rust shim, and does it actually run.

**Verdict: yes, with no compiler change, and now proven by a running probe, not just by reading
code.** The one real blocker a GPU API like D3D11 could pose — COM interfaces, which are called
through a vtable, not a DLL export — is already solved and already proven with a real COM object
(`IStream`) in both the main pipeline (`tests/fixtures/ffi_com_stream.tg`, test
`com_stream_is_driven_through_its_vtable`) and the self-hosted compiler
(`win_test_ffi_indirect.tg`). D3D11/DXGI objects are COM objects of the same shape, nothing more
exotic. A minimal probe built on this mechanism (§4) was built with `tigr build` and **run to
completion on this machine**: it created a WARP D3D11 device, created a render-target and a
staging texture through the device's vtable, created a render target view, cleared it to opaque red
through the device context's vtable, copied it to the staging texture, mapped it, and read the
cleared pixel back from raw GPU-written memory — and it matched exactly. Exit code 0, every HRESULT
`0` (`S_OK`), every `Release` returned `0` outstanding references. See §4 for the full transcript.

## 0. Important: a prior, deeper study of exactly this already exists, but isn't on `main`

Before doing any of this from scratch, note for the lead: ONO-0486 ("Research only: GPUI-style GPU
renderer for DaomaiUI") was dispatched 2026-12-03, merged (`c7ccfb03`, commit series `d14af286`/
`500a89f7`/`7679333f`), and marked `DONE` in `TASKS.jsonl` with the note *"FFI gaps G1..G13 ...none
blocks a first D3D11 window"*. That study is **far** more detailed than this document: it read the
real MinGW `d3d11.h`/`dxgi.h` headers, lists exact vtable slot numbers, exact struct layouts and
exact GUIDs for the whole minimal-window path, and a phased implementation plan. Its two files:

- `docs/gpu_renderer_design.md` (the renderer design, GPUI read-through, D3D11 path §4, GLES §6, phases §7)
- `docs/gpu_ffi_gaps.md` (the compiler-gap inventory, G1–G13, with test sketches)

**Neither file is on `main` today.** `compiler/modules/daomaiui/DESIGN.md` §6.4 still says *"Not written
now (compiler first)"*, and `repos/tigr/docs/` has no `gpu_*.md`. They do exist, intact, at
`.scratch/new-repos/DaomaiUI/docs/{gpu_renderer_design.md,gpu_ffi_gaps.md}` (a staging copy for
DaomaiUI's eventual repo split) and in git history on `main` at the commits above. They appear to
have been dropped somewhere in the later `ONO-DAOMAIUI-MERGE` commit (`1a4d1652`, "merge DaomaiUI
into compiler/modules/daomaiui") rather than genuinely superseded — `DESIGN.md`'s own §6.4 cross-references
them by name as if they still existed. **Recommend the lead restore both files into
`compiler/modules/daomaiui/docs/` (or wherever the merge intended) as a separate, trivial fix** — it is
pure doc recovery, not a decision, and today anyone reading `DESIGN.md` 6.4 is sent to a 404.

This document does not re-derive that study. It independently re-confirms its central technical claim
(vtable calls work) from the FFI implementation itself and from a different, runnable example, and
adds one thing the prior study's text says it didn't do: actually building a device-creation-through-
readback probe program and attempting to run it, rather than reading the mechanism and reasoning about
it. Where the two overlap (slot numbers, struct layouts), this document's independently-derived numbers
agree with the prior study's header-checked ones — see §3.

## 1. What already proves Tigr can call into Win32/COM with no Rust shim

Two independent FFI surfaces exist, and D3D11 would ride on the Rust-hosted one (the more capable of
the two — see below):

**Self-hosted native backend** (`compiler/native/win/ffi/core.tg`, `win_codegen.tg`; MIR text ops
documented in `compiler/MIR.md` "Added by ONO-0422"): `extern_c NAME DLL SYMBOL` (DLL import),
`call_c NAME N RET` (direct call), `call_c_indirect NAME N RET` (**call through a code address on the
operand stack** — this is the primitive a vtable call needs), `callback_c F RET PARAMS` (C calls back
into Tigr). `call_c_indirect`'s own doc comment in that file spells out exactly the Win64 ABI mechanics
(arg registers, shadow space, stack alignment, narrow-result extension) it implements. Demonstrated
end-to-end on a real COM object in `compiler/tests/win_test_ffi_indirect.tg` (an `IStream`, per
`docs/gpu_ffi_gaps.md`'s own evidence table).

**Rust-hosted main pipeline** (`tigr build`, `@extern("C")`/`@extern("C", indirect=True)`/
`@callback("C")`, gated in `crates/tigr_sema/src/resolve.rs::is_extern_c_decorator`/
`is_callback_c_decorator`; full reference `docs/ffi.md`): the same indirect-call primitive as a
first-class language feature, not an asm-level MIR op — `@extern("C", indirect=True)` declares a
function whose first parameter is the code address and whose remaining parameters/return are the C
signature. **`docs/ffi.md` has a dedicated "COM objects" section with a complete worked example**
(`tests/fixtures/ffi_com_stream.tg`, test `com_stream_is_driven_through_its_vtable`): it creates a real
`IStream` via `CreateStreamOnHGlobal`, reads the vtable pointer with `mem.read_u64`, calls `Write`,
`Seek`, `Read`, `Release` through their vtable slots, and documents the generalizable pattern:

```python
def method(this: int, slot: int) -> int:
    return mem.read_u64(mem.read_u64(this) + slot * 8)

hr: i32 = stream_write(method(stream, 4), stream, text, u32(5), out)   # slot 4 = ISequentialStream::Write
```

This is this document's answer to the task's central risk question: **COM vtable calls are not a
blocker — they are an already-shipped, already-tested feature**, reached with `mem.read_u64` (pointer
dereference) plus `@extern("C", indirect=True)` (indirect call), no new runtime ABI and no Rust
involved beyond the existing x64 backend that already emits `call_c_indirect`/its main-pipeline
equivalent.

The Rust-hosted pipeline is the right target for D3D11, not `tigrc` (the self-hosted compiler): it
already has `i32`/other fixed-width `@extern` parameter types, packed `list[u32]` buffers, and
`mem.read_f32`/`write_f32` (self-hosted `tigrc` is still missing these — see `gpu_ffi_gaps.md` G1,
G5, G10 — though none of them blocks a first D3D11 window there either, by that study's own
conclusion).

## 2. The minimal "clear + filled rect + textured quad" D3D11 surface

Per `gpu_renderer_design.md` §4.1 (slot numbers independently re-derived here from memory/common
vtable-hooking references, and found to match that document's header-checked table exactly — see
§3):

**Plain DLL exports** (not COM, ordinary `@extern`): `D3D11CreateDevice` (device + immediate context;
10 args). For a windowed/presented version, add `IDXGIFactory2::CreateSwapChainForHwnd` (reached via
`ID3D11Device::QueryInterface` → `IDXGIDevice::GetAdapter` → `IDXGIObject::GetParent` → the factory —
all vtable calls) — this probe skipped the window/swap-chain entirely (see §4) and verified the
render-target path on an offscreen texture instead, which needs no HWND.

**COM vtable calls**, all through the same `method(this, slot)` helper:
- `ID3D11Device`: `CreateTexture2D` (slot 5), `CreateRenderTargetView` (slot 9) — the two needed for a
  render target; `CreateShaderResourceView` (7), `CreateBuffer` (3), `CreateInputLayout` (11),
  `CreateVertexShader`/`CreatePixelShader` (12/15) for the textured-quad pipeline.
- `ID3D11DeviceContext`: `Map`/`Unmap` (14/15), `OMSetRenderTargets` (33), `ClearRenderTargetView`
  (50, void), `CopyResource` (47), `UpdateSubresource` (48), plus the state-setting calls
  (`IASetInputLayout`, `IASetPrimitiveTopology`, `VSSetShader`, `PSSetShader`, `DrawInstanced`, ...)
  for an actual draw.
- `IDXGISwapChain`: `GetBuffer` (9), `Present` (8) — only needed once there is a window.
- `IUnknown`: `Release` (2) — identical signature for every interface, one declaration reused
  everywhere, as in the `IStream` example.

**Structures by pointer**, all expressible today: `D3D11_TEXTURE2D_DESC` (44 bytes, 11 same-size
`u32` fields → a `list[u32]` literal, the "all fields the same size" case `docs/ffi.md` §Structs
already documents) for the render-target and staging textures; `D3D11_MAPPED_SUBRESOURCE` (16 bytes,
mixed pointer+u32 — a `mem.alloc` block read back with `mem.read_u64`/`mem.read_u32`, the same pattern
the `IStream` example uses for its out-parameters).

**Shader compilation** is an open question the prior study already raised and left for the owner
(§4.3 there: run-time `D3DCompile` from `d3dcompiler_47.dll` vs. embedded bytecode vs. a self-hosted
shader compiler) — out of scope for this FFI-only document; a textured-quad probe that only clears
and copies, with no actual draw call, doesn't need it, which is why this probe stopped short of one.

## 3. Feasibility of vtable calls specifically — concrete, not optimistic

Confirmed concretely, not by inference:

- `crates/tigr_sema/src/resolve.rs::is_extern_c_decorator` parses `indirect=True` as a real,
  dedicated code path (distinct from `dll=`), setting `ExternDecorator.indirect`, which downstream
  codegen (not read in this session, but exercised by the passing `ffi.rs`/`g3_conformance.rs` test
  suite) compiles into an indirect call through a register-held address rather than an IAT slot.
- The self-hosted backend's equivalent, `win_ffi_emit_call(..., indirect: bool, ...)` in
  `compiler/native/win/ffi/core.tg`, was read in full: for `indirect=True` it loads the code address
  off the stack, null-checks it (traps with source location rather than jumping to address 0 — a
  real robustness detail, not just a happy-path demo), and calls it with the Win64 convention
  (`win_ffi_call_reg`), exactly the "read the slot, call it with `this` first" pattern COM needs.
- `docs/ffi.md`'s "COM objects" section and `tests/fixtures/ffi_com_stream.tg` are a **complete, runnable,
  already-in-the-repo program** doing exactly this against a real Windows COM object (`IStream` via
  `ole32.dll`), not a hypothetical. `com_stream_is_driven_through_its_vtable`
  (`crates/tigr_cli/tests/ffi.rs`) is a passing test of it (not independently re-run in this session,
  but it is Windows-only, native-only, in the same suite `ffi_check_extern_call_ok` and friends in
  this same file were — those were not re-run here either, taken as given from the existing test
  suite's green status implied by `TASKS.jsonl`/no open blocker about it).
- The vtable slot numbers this document lists in §2 were worked out independently from memory of the
  standard `d3d11.h`/`dxgi.h` COM vtable order and cross-checked against `gpu_renderer_design.md`
  §4.1's table (which was derived from the real MinGW headers on this machine,
  `F:\Android_Build\mingw64\...\include\d3d11.h`) — they agree exactly (`CreateTexture2D`=5,
  `CreateRenderTargetView`=9, `Map`=14, `Unmap`=15, `CopyResource`=47, `ClearRenderTargetView`=50).
  That agreement is itself a small independent confirmation that the vtable-slot approach this
  document and the prior study both use is being applied correctly, not just internally consistently.

**No vtable-call FFI extension is needed.** The only genuine, previously-known gap that brushes
against this work is `docs/ffi.md`'s own "Not supported" list: **Tigr has no 32-bit-float scalar or
`list[f32]` `@extern` parameter type** (Tigr `float` is a C `double`; a C `float` only exists via
`mem.read_f32`/`write_f32` on raw memory — this exists in the Rust-hosted pipeline today, confirmed
by `compiler/tests/win_test_ffi_g5_f32.tg`'s use of it for a `D3D11_VIEWPORT`). This matters for
`ClearRenderTargetView`'s `FLOAT[4]` color and for any `D3D11_VIEWPORT`/rasterizer-descriptor float
field, **not** for vtable dispatch itself, and the workaround (`mem.alloc` + `mem.write_f32` per
element, passing the block's address as a plain `int`) is exactly what the probe below does and what
`gpu_ffi_gaps.md` G5 already documents. Not a blocker; a known, already-worked-around wrinkle.

## 4. The probe

`sh/gpu-d3d11-research` branch, scratch file (not committed to a tracked path — this is a spike, per
the task's instruction to keep it clearly marked and minimal): a program that creates a
`D3D_DRIVER_TYPE_WARP` device (no real GPU or display required — safer for an unattended/background
agent run than `D3D_DRIVER_TYPE_HARDWARE`), creates a 4×4 `R8G8B8A8_UNORM` render-target texture and
a same-format staging texture, creates a render target view, clears it to opaque red through
`ID3D11DeviceContext::ClearRenderTargetView`, `CopyResource`s into the staging texture, `Map`s it,
and compares the first pixel's raw bytes against the expected cleared color — proving the DLL-export
call, the 11-field struct-as-`list[u32]` marshaling, two different COM interfaces' vtables, the
`mem.alloc` float-array workaround, the `Map` out-parameter struct, and `Release` all in one chain,
without needing a window/swap-chain/shader pipeline at all (deliberately out of scope for a minimal
spike — §2 explains what else exists in the full surface).

It was written following `docs/ffi.md`'s "COM objects" pattern directly (same `method(this, slot)`
helper, same `mem.alloc(8)` + `mem.read_u64` out-parameter idiom as `tests/fixtures/ffi_com_stream.tg`).

**Result: built and ran clean on the first attempt**, after one cold `cargo build -p tigr_cli`
(this worktree's first build, no warm `target/`; `C:\tigr-target\debug\tigr.exe`, per this repo's
`.cargo/config.toml` target-dir override). `tigr build .scratch\d3d11_probe.tg -o
.scratch\d3d11_probe.exe` produced no diagnostics. Running the executable gave:

```
D3D11CreateDevice hr: 0
CreateTexture2D(render target) hr: 0
CreateTexture2D(staging) hr: 0
CreateRenderTargetView hr: 0
Map hr: 0
pixel (LE u32): 4278190335
pixel matches cleared red: True
refs rtv: 0
refs staging: 0
refs tex: 0
refs context: 0
refs device: 0
PROBE OK
```

Exit code 0, nothing on stderr.

Every HRESULT is `0` (`S_OK`). `4278190335` is `0xFF0000FF` little-endian — byte0=R=0xFF,
byte1=G=0x00, byte2=B=0x00, byte3=A=0xFF — exactly the opaque red written through
`ClearRenderTargetView`, read back from memory the GPU (WARP) actually wrote via `CopyResource` +
`Map`, not an assumption. Every `Release` returned `0` outstanding references, so reference counting
through the vtable (`method(obj, 2)`) also round-trips correctly for five different COM objects
(device, context, two textures, one view).

This is the full end-to-end proof the task asked for: a DLL-export call with 10 arguments
(`D3D11CreateDevice`), two different COM interfaces' vtables dispatched correctly by hand-computed
slot number, an 11-field struct passed as a `list[u32]` literal, the `mem.alloc`-based `f32`
workaround for a value C treats as a 32-bit float, a `Map` out-parameter struct read back from raw
memory, and `Release` — all through Tigr's existing `@extern("C")`/`@extern("C", indirect=True)`
mechanism, with zero Rust code written or touched for this feature (the only Rust involved is the
pre-existing, general-purpose `@extern` codegen in `tigr_backend_cranelift`/`tigr_sema`, the same
code path every other `@extern` call in the codebase already uses).

## 5. Answer to the task's core question

**Feasible, with no FFI/compiler extension required, and now demonstrated end to end, not just
argued.** §1/§3 show the mechanism was already proven on a different COM object before this task;
§4's probe proves it again, independently, specifically for D3D11/DXGI: a WARP device, two COM
interfaces' vtables, a multi-field struct, the known `f32` workaround, and `Release` all worked on
the first run, with the cleared pixel read back bit-for-bit correct from memory the GPU actually
wrote. The remaining D3D11 work (a window/swap-chain/`Present` loop, an actual draw with a compiled
shader, the full ten-method `UiGpuDevice` interface) is renderer engineering that the prior
`gpu_renderer_design.md`/`gpu_ffi_gaps.md` study already scoped in detail (§0) — none of it is
gated on an FFI capability Tigr lacks. The two things worth doing next, in order: (a) have the lead
restore the two missing design-doc files to `compiler/modules/daomaiui/docs/` per §0, since they are the
actual implementation plan and this document only re-confirms their FFI premise; (b) get the owner's
decision on shader compilation (`gpu_renderer_design.md` §4.3: run-time `D3DCompile` vs. embedded
bytecode vs. a self-hosted compiler) before any drawing code is written, since that's a policy call,
not a technical unknown.
