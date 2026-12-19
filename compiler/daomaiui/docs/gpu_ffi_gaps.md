# FFI gaps for the GPU renderer (ONO-0486)

This file is a stand-alone list for the compiler lead. Each numbered item is small enough to be one
compiler task. The renderer design that needs them is in
[`gpu_renderer_design.md`](gpu_renderer_design.md). Read sections 2.1 and 4 there for why the list
is this short.

**The compiler reviewed.** `tigrc`, the self-hosted compiler, at the merge of round 12
(`ed3c4d9d`).

**Evidence used:**
- `repos/tigr/compiler/native/win_ffi.tg`
- `native/README_WIN.md`, section "ONO-0422"
- `compiler/MIR.md`, "Added by ONO-0422" and "ONO-0416"
- `pipeline/pipeline.tg` `ffi_abi_of` (`pipeline_v2.tg` is only the compatibility shim)
- `interp/mir_interp.tg`
- the tests `compiler/tests/win_test_ffi_*.tg`

The Rust-hosted `tigr build` that DaomaiUI's Windows demos use today has more (`i32`, packed
`list[u32]`, `mem.read_f32/write_f32`; `repos/tigr/docs/ffi.md`). It could host a prototype. The
GPU path's long-term home is `tigrc`.

## A. Inventory: what the Direct3D 11 renderer needs, and where `tigrc` stands

| Need | `tigrc` today | Evidence |
|---|---|---|
| Call through a COM vtable pointer, `this` first (indirect call through an address loaded from memory) | **works** | `win_test_ffi_indirect.tg`: a real `IStream` (Write, Seek, Read, AddRef, Release) through `@extern("C", indirect=True)` and `mem.read_i64(mem.read_i64(this) + 8 * slot)` |
| More than 4 arguments (`D3D11CreateDevice` 10, `D3DCompile` 11, `CreateSwapChainForHwnd` 7) | **works** | `win_test_ffi_args.tg` (0–9 arguments, odd and even frames); `win_test_ffi_wndproc.tg` (12 arguments of `CreateWindowExW`); `win_ffi_emit_call` places words 5 and up above the 32-byte shadow space and keeps `rsp` aligned |
| Out-parameters, pointer to pointer (`ID3D11Device**`) | **works** | `CreateStreamOnHGlobal(..., out)` then `mem.read_i64(out)` in `win_test_ffi_indirect.tg`; `QueryPerformanceCounter` in `win_test_ffi_kernel32.tg` |
| Structures by pointer (descriptors of 24–264 bytes) | **workaround**: `mem.alloc` block plus `mem.write_u32` / `u64` / `u8` at hand-computed offsets | `win_test_ffi_wndproc.tg` registers a window class from a `mem` block; `win_test_ffi_mem.tg` covers every width, unaligned too. No `@struct` (G7) |
| 32-bit vs 64-bit fields, alignment | **works** (by hand) | `mem.write_u32` / `write_u64`; the offsets are the programmer's |
| GUIDs (`REFIID`) | **workaround**, sufficient: a 16-byte `mem` block written with `write_u32/u16/u8` | same mechanism as structures |
| HRESULT results | **works** as `u32` (failure = `>= 0x80000000`) | `ffi_abi_of` accepts `u32`; `win_ffi_extend` zero-extends. `i32` is not accepted (G1) |
| Float arguments in registers (Win64: `xmm0`–`xmm3` by position) | **missing**, but **not needed** by the D3D11 design: no D3D11 or DXGI call in the list takes a float by value (floats appear only inside structures) | README_WIN "What is rejected": `float` parameters and results; `win_ffi_emit_call` loads only `rcx rdx r8 r9` |
| Float fields in structures (`D3D11_VIEWPORT`, two zero fields of the rasterizer descriptor) | **missing**: no `f32`, no `mem.write_f32`. **Workaround:** zeros are zero bits; the viewport's width and height are whole numbers, whose `f32` bits are a few lines of integer arithmetic | MIR.md ONO-0416: `float` is binary64 only; README_WIN: `mem.read_f32/f64` rejected (G5) |
| Wide and ANSI strings (semantic names `"TEXCOORD"`, entry points, the DLL name for `LoadLibraryW`) | **workaround**: write the bytes with `mem.write_u8` / `write_u16` and a NUL | `ansi()` / `wide()` helpers in `win_test_ffi_indirect.tg`; `encode_utf16z` not in `tigrc` (G6) |
| Callbacks | **works**, not needed by D3D11 (the window procedure already exists in the back end) | `win_test_ffi_callback.tg`, `win_test_ffi_wndproc.tg` |
| Optional DLL at run time (`d3dcompiler_47.dll`) | **works**: `LoadLibraryW` / `GetProcAddress` + indirect call | `GetProcAddress` part of `win_test_ffi_indirect.tg` |
| Memory kept alive or pinned while the GPU holds it | **not needed**: `UpdateSubresource`, `Map` / `Unmap` and the `Create*` calls copy during the call. `mem.alloc` blocks never move. A list address (`c_list_addr`) is valid only until the list grows, so the renderer passes `mem` blocks, never lists | MIR.md `c_list_addr` |
| Writing ~10^4–10^5 records per frame | **slow**: measured below (G3, G4) | |
| Running under the interpreter | **missing**: `tigrc run` stops at the first C call ("C calls are not interpreted"); the Rust-hosted `tigr run` has no `@extern` either | `mir_interp.tg` lines 563–571; DESIGN.md 7.6 (G9) |
| Two libraries declaring the same C function (`tigr-d3d11` and `dui_win32` both wanting `LoadLibraryW`, `GetLastError`, ...) | **limit**: one declaration per symbol per program, and top-level names are global ("defined in two files") | README_WIN "Differences ... and gaps", last item (G2) |

**Conclusion: the minimal Direct3D 11 renderer of the design needs no compiler change.** It is
written with `int` / `u32` signatures, `mem` blocks, integer-only instance records and hand
offsets. The items below remove workarounds, make it fast enough for large scenes, or are needed
for OpenGL ES on Android.

## B. Measurement: per-element cost of writing records

The benchmark program was kept outside the repository (it is not part of the deliverable). It:
- allocates `100000 × 64` bytes with `mem.alloc`;
- fills it three ways, each timed with `QueryPerformanceCounter`, three repetitions:
  1. 16 × `mem.write_u32` per record;
  2. 8 × `mem.write_u64` per record, packing two 32-bit fields;
  3. 16 stores into a preallocated `list[int]`.

It was built with
`F:\tigr-test\wt-sh-nested\win-native\fixedpoint\tigrc3.exe` (2026-12-03) using
`--backend=stack` and `--backend=ssa`, and run on the development machine. Native only: `tigrc run`
stops at `mem.alloc`.

| 1.6 M 32-bit fields | stack back end | SSA back end |
|---|---|---|
| `mem.write_u32` (1.6 M writes) | 8.2–9.1 ms (≈ 5.3 ns per write) | 7.9–8.0 ms after a first 19.7 ms run (≈ 5 ns) |
| `mem.write_u64` (0.8 M writes) | 6.4–6.7 ms (≈ 8 ns per write) | 6.9–8.0 ms |
| `list[int]` element store (1.6 M) | 9.5–10.2 ms (≈ 6 ns) | 2.1–2.6 ms (≈ 1.4 ns) |

Reading:
- `mem.write_*` costs the same in both back ends, about 5 ns. The SSA back end makes list stores
  four times faster than that but does not do the same for `mem` stores.
- One 96-byte record of the design (24 fields) costs about 120 ns to write today:
  - 1.2 ms per frame for 10^4 records, acceptable;
  - 12 ms for 10^5 records, not acceptable.

## C. The gaps, in dependency order

Each item names its dependency, the change, and a test that proves it. "Needed for" says which
phase of `gpu_renderer_design.md` 7.2 wants it.

### G1. Fixed-width types in `@extern` / `@callback` signatures

- **Needed for:** nice to have for D3D11 (`i32` HRESULT and `BOOL`); required to port
  `dui_win32.tg` to `tigrc` (99 `i32` annotations, README_WIN 751–758).
- **Change:** one line per type in `ffi_abi_of` (`pipeline.tg` ~18350) for `i32 u16 i16 u8 i8`.
  The back end already has these widths for results and callback parameters (`win_ffi_extend`).
  Arguments need nothing: the callee reads only the low bits.
- **Depends on:** nothing.
- **Test:** declare `MulDiv(a: i32, b: i32, c: i32) -> i32` from kernel32. `MulDiv(1, 1, 0)`
  prints `-1`, not `4294967295`. `GetKeyState(vk: i32) -> i16` prints a value in −32768..32767. A
  callback with an `i32` parameter receives −5 from a C caller (qsort comparator returning `i32`).

### G2. Per-declaration C name and identical redeclaration

- **Needed for:** composing libraries; `tigr-d3d11` next to `dui_win32.tg` and `tigr-winsock`.
- **Change:** two parts.
  1. Accept `@extern("C", dll="x.dll", name="Sym")` so the Tigr name and the C symbol can differ.
  2. Accept the same symbol declared in two modules when the signatures are identical, sharing one
     import slot. Two different signatures stay an error, with both locations.
- **Depends on:** nothing.
- **Test:** module A declares `GetLastError() -> u32`. Module B declares the same. Module C declares
  `last_error_b() -> u32` with `name="GetLastError"`. The program imports all three, calls each after
  `SetLastError(1234)`, and prints `1234` three times. A fourth module with `GetLastError() -> int`
  is a compile error naming both files.

### G3. `mem.read_W` / `mem.write_W` inline in the SSA back end

- **Needed for:** phase 3 at scale; uploads of large images.
- **Change:** lower `call mem.write_W 2` / `mem.read_W 1` in the SSA back end to a register load or
  store plus the null test, as `win_ffi_emit_read` / `_write` do for the stack back end. Today they
  cost as much as a call: about 5 ns against 1.4 ns for a list store.
- Optional: drop the null test when the address is `base + constant` and `base` was tested in the
  same block. The trap text must stay identical.
- **Depends on:** nothing.
- **Test:** `win_test_ffi_mem.tg` and the `ffi_trap_read` / `ffi_trap_write` programs unchanged. The
  benchmark of section B: `mem.write_u32` at most 1.5 ns per write with `--backend=ssa` (record the
  number in README_WIN).

### G4. Bulk copies between lists and memory with a width change

- **Needed for:**
  - records built in a `list[int]`, then copied;
  - `UiImages.pool` (8-byte slots) into a 4-byte-per-pixel texture upload;
  - glyph coverage into the R8 atlas.
- **Change:** runtime routines, one tight loop each:
  - `mem.write_u32s(addr, xs, start, n)`: store the low 32 bits of `xs[start .. start+n]` at 4-byte
    steps;
  - `mem.write_u8s`, `write_u16s`, `write_u64s`;
  - the reverse forms `mem.read_u32s(addr, xs, start, n)` into an existing list (values
    zero-extended).
  - Errors: null address, negative `n`, range outside the list (the list index error).
- **Depends on:** nothing (G3 makes it less urgent but does not replace it: one call against
  n calls).
- **Test:** 1,000,000 ints including negatives and values above 2^32 are written with `write_u32s`
  and read back with `mem.read_u32` (low 32 bits each) and with `read_u32s`; every value checked.
  Time printed: under 1 ms natively. Trap programs for a null address and an out-of-range `start`.

### G5. 32-bit float bit patterns and `mem.read_f32` / `write_f32`

- **Needed for:** `D3D11_VIEWPORT`, sampler or rasterizer fields if ever non-zero, GLES uniform
  data, and G7's float fields.
- **Change:** four pieces.
  1. `f32_bits(x: float) -> int`, a double rounded to single with round-to-nearest-even; infinities,
     NaN and subnormals as IEEE says.
  2. `f32_from_bits(n: int) -> float`.
  3. `mem.write_f32(addr, x)` and `mem.read_f32(addr)`, defined as those two plus a `u32` access.
  4. `mem.write_f64` / `read_f64`, which are the bits of `__float_bits`.
  - SSE2 has `cvtsd2ss` / `cvtss2sd`, so this is a few instructions in the back end. The
    interpreter does it in integer arithmetic.
- **Depends on:** nothing.
- **Test:** each of these prints the right `u32` bits:
  - `1.0` → `0x3F800000`; `-2.5` → `0xC0200000`;
  - `1/3` → `0x3EAAAAAB` (rounded);
  - `1e40` → `0x7F800000`; `1e-45` → `0x00000001`; `-0.0` → `0x80000000`;
  - a NaN → `0x7FC00000`.

  Then a `D3D11_VIEWPORT` block for 1280 × 720 is written and read back field by field.

### G6. C string helpers into memory

- **Needed for:** semantic names, shader entry points, DLL names; everything that today is a
  hand-written byte loop.
- **Change:** `mem.cstr(s: str) -> int` (UTF-8 bytes plus NUL in a new `mem` block) and
  `mem.wstr(s: str) -> int` (UTF-16 plus NUL, surrogate pairs above U+FFFF). The caller frees both
  with `mem.free`. Optionally `str.encode_utf16z()` / `encode_utf8z()` as in the Rust-hosted
  compiler, once G10 exists.
- **Depends on:** nothing.
- **Test:**
  - `lstrlenA(mem.cstr("TEXCOORD"))` = 8.
  - `lstrlenW(mem.wstr("Tiếng Việt 😀"))` = 13 (the emoji is two UTF-16 units).
  - `MultiByteToWideChar` round trip of the same text equals `mem.wstr`'s block, compared byte by
    byte.

### G7. `@struct("C")` views

- **Needed for:** removing hand-computed offsets from about twelve Direct3D descriptor types, the
  largest error risk of the binding (`gpu_renderer_design.md` 7.3, risk 1). Quality, not capability.
- **Change:** the design already written in `repos/tigr/docs/ffi.md`, "Design for `@struct`":
  - a class decorated `@struct("C")` is a view over an address;
  - fields are `int`, `float` (f64), `f32` (needs G5), fixed-width integers (G1), nested structs and
    `Array[T, N]`;
  - `T.size` and `T.offset_of("f")` are compile-time constants;
  - field access compiles to `mem.read_W` / `write_W` at constant offsets.
- **Depends on:** G1 (fixed-width field types), G5 (f32 fields).
- **Test:** a `DXGI_SWAP_CHAIN_DESC1` view has `size` 48 and `offset_of("SwapEffect")` 36.
  `D3D11_INPUT_ELEMENT_DESC` has size 32 with a pointer at offset 0 and `InstanceDataStepRate` at 28.
  `D3D11_BLEND_DESC`, with an embedded `Array[D3D11_RENDER_TARGET_BLEND_DESC, 8]`, has size 264 and
  the u8 write mask of element 0 at 36. A view written field by field gives the same bytes as the
  hand-written block it replaces.

### G8. Float arguments and results in C calls and callbacks

- **Needed for:** not the D3D11 design (section A). Needed for GLES only if the renderer used
  `glClearColor` / `glUniform*f`, which the design avoids. Needed for the C runtime's math functions
  and for many other C APIs, and on AArch64 for Android in general.
- **Change:**
  - `ffi_abi_of` accepts `float` (C `double`) and `f32` (C `float`, with G5).
  - `win_ffi_emit_call` passes argument *j* < 4 in `xmm j` when it is a float (Win64 assigns
    registers by position, so an int in position 1 still uses `rdx`); a float in position 5 or later
    goes on the stack like any word. The result comes from `xmm0`.
  - The callback thunk saves and restores `xmm6`–`xmm15` (README_WIN notes this as owed) and moves
    float parameters from `xmm j` to the Tigr form.
- **Depends on:** G5 (for `f32`).
- **Test:**
  - `ldexp(1.5, 4)` from ucrtbase = `24.0` (float then int).
  - `pow(2.0, 0.5)` = `1.4142135623730951`.
  - `sqrtf(f32 2.0)` bits = `0x3FB504F3`.
  - A five-argument call `fma`-style through a test DLL or a `@callback` with `(int, float, int,
    float, float)` called back from C via a hand-built function pointer prints the five values.
  - `qsort` with a comparator over doubles.

### G9. C calls under `tigrc run`

- **Needed for:** developing the GPU back end without a native build each time. Not needed for
  correctness: record generation is pure Tigr and tested headless.
- **Change:** as sketched in README_WIN (ONO-0422, "What the interpreter needs"):
  - `mem.*` as interpreter operations on real process memory;
  - `call_c` / `call_c_indirect` through `LoadLibraryW` + `GetProcAddress` and one pre-declared
    indirect trampoline per argument count, every word passed as `int` and the result cut to RET;
  - `str` and list arguments copied to `mem` blocks for the call and copied back;
  - `callback_addr` through a pool of pre-declared callbacks per arity that re-enter the
    interpreter.
- **Depends on:** G8 if float arguments are wanted there too.
- **Test:** `check_interp.ps1` runs `win_test_ffi_kernel32`, `_args`, `_mem`, `_indirect` and
  `_callback` under `tigrc run` with the same expected output files as the native build (today they
  print `SKIP`).

### G10. Packed narrow lists as C buffers

- **Needed for:** porting `dui_win32.tg` (`list[u32]` pixels to `SetDIBitsToDevice`, `list[u16]`
  strings) and `tigr-winsock` to `tigrc`. Not needed by the GPU path, which uses `mem` blocks
  (and G4).
- **Change:** `list[u8]`, `list[u16]`, `list[u32]`, `list[i32]` (and `bytearray`) stored packed at
  their element size, with `c_list_addr` giving the packed address. Today every list element is an
  8-byte slot (README_WIN ONO-0424, "Not done").
  - This touches every list instruction for those element types. It is the largest item here and
    may split into storage and FFI parts.
- **Depends on:** G1.
- **Test:** `ws_sock.tg` and `dui_win32.tg` build with `tigrc` without source changes (or with the
  ones listed). A `list[u32]` of 4 elements passed to `RtlMoveMemory` copies exactly 16 bytes; a
  `list[u16]` from `encode_utf16z` is accepted by `lstrlenW`.

### G11–G13. Android (already listed in DESIGN.md 7.6; repeated so the order is complete)

- **G11.** AArch64 code generation with the AAPCS64 C convention:
  - integer and pointer arguments in `x0`–`x7`, floats in `v0`–`v7` counted separately;
  - more arguments on the stack, 16-byte alignment;
  - results in `x0` / `v0`.
  - Test: the `win_test_ffi_args` programs ported to call `libc` functions.
- **G12.** Linking against `.so` libraries: `libEGL.so`, `libGLESv3.so`, `libandroid.so`, `liblog.so`
  through ELF dynamic imports, or `dlopen` / `dlsym` plus indirect calls.
  - Depends on G11.
  - Test: `eglGetDisplay(0)` returns non-zero on a device.
- **G13.** Shared-library output with exported `ANativeActivity_onCreate`, plus callbacks called on
  platform threads.
  - Depends on G11 and G12.
  - Test: an APK whose activity calls `__android_log_print` from `onCreate` and from a callback
    thread.

## D. Order for the compiler track

```
G1 ─┬─────────────► G7 (also needs G5)
    └─► G10
G2
G3 ─ G4            (independent of each other; G3 first)
G5 ─┬─► G7
    └─► G8 ─► G9
G11 ─► G12 ─► G13  (Android)
```

**Minimum before phase 2** (the first D3D11 window): **none**.

**Wanted before phase 3** (the wall demo measured at scale):
- **G3** and **G4**, for the per-frame upload;
- **G2**, as soon as `tigr-d3d11` and the Win32 back end are in one program and declare a common
  kernel32 function;
- **G5**, to stop computing f32 bits by hand.

**Before Android (phase 5):** G11–G13. G8 only if a GLES call with float arguments turns out to be
unavoidable.
