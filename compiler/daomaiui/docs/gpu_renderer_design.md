# GPU renderer for DaomaiUI: study and design (ONO-0486)

Status: **research and design only.** Nothing here is implemented. The owner's decision of
2026-12-03 stands: compiler first. The GPU renderer is not written now. When it is, Direct3D 11 on
Windows comes first and is measured with the 1,000-tile wall demo (`demo_wall_win32.tg`). OpenGL
ES 3 on Android follows.

The design follows the approach of GPUI, the UI framework of the Zed editor. Each primitive goes to
the GPU as one *instance record*, and the fragment shader computes its coverage analytically:
rounded rectangles, borders and shadows from distance functions, glyphs from an atlas. This
replaces the CPU tessellation that `DESIGN.md` 6.4 used to plan (`dui_tess.tg`, in the style of
egui and Dear ImGui).

The compiler-side list of what is missing is a separate, stand-alone file:
[`gpu_ffi_gaps.md`](gpu_ffi_gaps.md).

Contents:

1. GPUI's renderer, as read
2. Mapping DaomaiUI's draw list to records and shaders
3. Images and video for the device wall; dirty rectangles
4. The Direct3D 11 path in detail
5. The FFI review (summary; the full list is in `gpu_ffi_gaps.md`)
6. OpenGL ES 3 on Android, and the device interface shared by both APIs
7. Library structure, phases, measurements, risks
8. What could not be verified

---

## 1. GPUI's renderer, as read

**Source.** `github.com/zed-industries/zed` at `main`, commit
`4a587c2f844b5c17722844412e7441d64ca085f4` (2026-12-03, 07:12 UTC).

- **Licence of `crates/gpui`:** `license = "Apache-2.0"` in its `Cargo.toml`. The crate's
  `LICENSE-APACHE` is a pointer to the repository-root Apache-2.0 file.
- **Code under other licences:** the source credits its path-tile shader to Eric Lengyel's Slug
  reference shader (MIT; the algorithm has since been placed in the public domain), and its text
  gamma and contrast tables to Microsoft Terminal (MIT).
- **No GPUI code or shader text is copied into this repository.** What follows describes
  techniques in our own words, with formulas.

**Where the renderers live now.** At this revision the platform renderers are no longer inside
`crates/gpui`:

| Platform | Crate | API |
|---|---|---|
| Windows | `crates/gpui_windows` | Direct3D 11 |
| macOS / iOS | `crates/gpui_apple` | Metal |
| Linux / web | `crates/gpui_wgpu` | wgpu; the Blade renderer was removed in February 2026 |

**Recent rewrite.** Paths, batching, clipping, shadows and an opaque depth pass were all rewritten
on 2026-11-12, in Zed PRs #66806, #66809, #66810, #66811 and #66812. So the 2023 blog post
("Leveraging Rust and the GPU to render user interfaces at 120 FPS") is out of date on several
points. Both states are noted below where they differ.

### 1.1 Scene, primitives, ordering, batching

**What a frame is.** A frame is a `Scene`: one vector per primitive kind. The GPU-facing kinds are:

- `Quad`: about 160 B. Draw order, border style, bounds, content mask, background (solid, two-stop
  linear gradient, stripe pattern or checkerboard; sRGB or Oklab interpolation), border colour,
  four corner radii and four border widths.
- `Shadow`: about 128 B.
- `Underline`: about 64 B.
- `MonochromeSprite`: about 112 B, with an atlas tile and an optional 2×3 transform.
- `SubpixelSprite`: about 112 B.
- `PolychromeSprite`: about 96 B. Atlas tile, grayscale flag, opacity and corner radii.
- `PathTile`: about 56 B.

**Field types.** Colours are HSLA floats. Geometry is float device pixels. All structs are
`repr(C)` with explicit padding words, so the CPU struct is the GPU struct byte for byte.

**Draw order.** Every primitive gets a 32-bit draw order. An R-tree of the bounds painted so far
gives a new primitive "one more than the highest order it overlaps". It may also reuse an
overlapped order when its kind already sorts after that primitive's kind. Primitives that do not
overlap may therefore share an order.

Layers give all their primitives a single order, assigned when the outermost layer is popped.

**Batching.**
1. At the end of the frame, each kind's vector is sorted by `(order, texture)`.
2. A batch iterator repeatedly takes the kind whose next item has the smallest
   `(order, kind rank)`.
3. It emits as many of that kind as stay below the next-smallest head; sprites must also share a
   texture.

Kinds therefore interleave strictly by order. Overlap-free content collapses into a few large
batches; the PR reports 20 batches per frame cut to 4.

**The idea worth keeping.** GPUI does not draw in painter's order. It reconstructs the *minimum*
order that overlap requires, so that per-kind pipelines can batch.

### 1.2 Vertex stage, clipping, colour

**Quad expansion.** Every instance is drawn as a triangle strip of 4 vertices with no vertex
buffer. The unit corner comes from the vertex index: x = bit 0, y = bit 1. The pixel position is
`origin + unit · size`, and NDC is `(2x/W − 1, 1 − 2y/H)`.

**Clipping (content mask).** Each instance carries an axis-aligned device-space rectangle.
- For untransformed primitives, the vertex shader intersects the quad with that rectangle and
  recomputes the unit coordinate, so gradients and UVs stay right.
- Hardware clip distances are used only for transformed glyph sprites. The wgpu port discards in
  the fragment shader instead.
- This replaced per-batch scissor state, which is what lets batches cross clip changes.

**Colour.** Colours are converted from HSLA in the shader with the standard formula.
- Gradients interpolate in sRGB or in Oklab, with a 4×4 Bayer dither of about ±1/255.
- On Direct3D the output is straight alpha. The blend is `src·αs + dst·(1−αs)`, with alpha
  accumulated as `αs + αd(1−αs)`.
- The render target is `B8G8R8A8_UNORM` with no sRGB view: blending happens on the encoded values.

### 1.3 Rounded rectangles, borders, coverage

**Signed distance.** For a pixel centre `p`, box centre `c` and half size `h`:
1. Pick the radius `r` of the quadrant `p` lies in (y grows downwards).
2. Compute `q = |p − c| − h + r`.
3. The distance is `d = |max(q, 0)| + min(max(qx, qy), 0) − r`.

This is Inigo Quilez's rounded-box function. When r = 0 it reduces to `max(qx, qy)`.

**Coverage.** Coverage is `clamp(0.5 − d, 0, 1)`: a one-pixel linear ramp centred on the edge. It
uses no `fwidth`, which is valid because untransformed primitives are drawn in device pixels.

**Borders.**
1. Each pixel takes the horizontal and vertical width of its corner. A zero width is replaced by
   −0.5 so it leaves no fringe.
2. The inner edge depends on the widths. Near a straight side it is a straight edge. With equal
   widths it is `−(d_outer + w)`, a rounded box with radius `r − w`. With unequal widths it is a
   quarter-ellipse distance with per-axis radii `max(0, r − w_axis)`.
3. The border colour is composited over the background with the inner coverage
   (`α = αa + αb(1−αa)`, colour weighted accordingly).
4. The result is multiplied by the outer coverage.

**Dashed borders.** A dash is 2w and a gap is w. Along a perimeter parameter (straight lengths plus
quarter arcs of `r·π/2`), the period is stretched so whole periods fit.

**Fast paths.** Pixels deep inside return the background. Solid unrounded quads skip the distance
function.

### 1.4 Shadows

**Current method** (2026-11-12): Raph Levien's closed form for a blurred rounded rectangle.
- The blur value is σ, and `s = σ√2`.
- Each corner gets adjusted radii `r0 = min(√(r² + 1.15²s²), r_max)` and
  `r1 = min(√(r² + 4s²), r_max)`.
- A superellipse of exponent about `2·r1/r0` gives a distance `d`.
- The alpha is `scale · (erf(( min_edge + d)/s) − erf(d/s))`, with a fast rational approximation of
  erf.
- The corner-dependent values are computed per vertex.
- Reported: GPU time −30 %, within 5/255 of the method below.
- Not verified: the exact superellipse distance (see section 8).

**Previous method:** Evan Wallace's.
- The Gaussian blur of a rounded box is separable once each row of the box is reduced to an
  interval. A row at height y spans `±(hx − r + √(r² − δ²))`, with `δ = min(hy − r − |y|, 0)`.
- The horizontal integral of a Gaussian over an interval is closed form:
  `½(erf((x+a)/(σ√2)) − erf((x−a)/(σ√2)))`.
- The vertical integral is approximated with 4 samples over ±3σ, weighted by the Gaussian.

**Geometry.**
- The shadow quad is the shadow shape grown by 3σ.
- Inset shadows invert the mask inside the element's own rounded box.
- Spread grows the shape and its radii.

### 1.5 Glyphs, atlas, sprites

**Atlas.** There is one allocator per atlas texture: etagere's general allocator. Textures are
1024×1024 and are never resized; another page is added when one fills. Anything over 512 px gets a
dedicated texture.

| Atlas kind | D3D11 format | Holds |
|---|---|---|
| Monochrome | `R8` | glyph and icon coverage |
| Polychrome | `BGRA8` | emoji, images |
| Subpixel | `RGBA8` | ClearType coverage |

- **Keys.** A glyph is keyed by (font id, glyph id, size, sub-pixel variant, scale, emoji,
  sub-pixel flag, dilation). SVG icons and images have their own keys.
- **Eviction.** There is no LRU: owners remove keys explicitly, and a page with no live keys is
  freed.
- **Upload.** On Direct3D, `UpdateSubresource` with a box.

**Sub-pixel positioning.** There are 4 horizontal variants and 1 vertical. For a glyph origin `o`
in device pixels:
- `q = round(o·4)/4`
- `variant = frac(q)·4`
- integer origin = `trunc(q)`

So one glyph is rasterized at most 4 times per size.

**Text rasterization** is done by the platform: DirectWrite, CoreText, or swash with cosmic-text.

**Text gamma on Direct3D.** The shader uses the platform's text gamma and contrast, read from
`IDWriteRenderingParams1`:
1. Enhance contrast as a function of text brightness.
2. Apply a cubic gamma correction of coverage, from a 13-row table of ratios.

On Metal there is no shader gamma. Glyphs are instead rasterized dilated by 0–4 quarter steps,
chosen by the luminance of the text colour.

**Sprites.**
- Monochrome: `colour × coverage`.
- Polychrome: `texel × opacity`, optional grayscale, rounded-corner mask from the same
  distance function.

### 1.6 Paths

**Current method** (2026-11-12): analytic tiles in the manner of Slug, with no MSAA and no
intermediate texture.

On the CPU:
1. Outlines are converted to quadratic segments (cubics within 0.25 px) and split into x- and
   y-monotone pieces.
2. Strokes are turned into fill outlines first, with tiny-skia.
3. The outline is binned into a grid of power-of-two cells, starting at 16 px.
4. Each cell lists the curves crossing it plus a *backdrop*: the winding number contributed by
   curves left of the cell.
5. Equal neighbouring cells merge into rectangular tiles, one instance each.

In the fragment shader:
1. Cast a ray left and a ray up from the pixel centre.
2. Solve each listed curve's monotone quadratic for the crossing.
3. Weight the nearest crossing on each ray by its distance (`clamp(1 − 2|dist|)`).
4. Combine the two estimates into a coverage, under the non-zero or even-odd rule.

Reported: 9.26 → 1.93 ms on a painting example. Conflation seams can appear where MSAA used to
hide them.

**History.**
1. Loop–Blinn triangles rendered into a path atlas. Coverage was
   `clamp(0.5 − f/|∇f|)` with `f = u² − v`.
2. MSAA.
3. Global MSAA, reverted.
4. A 4× MSAA viewport-sized intermediate texture.
5. The current tiles.

### 1.7 Direct3D 11 specifics (`gpui_windows`)

**Device.**
- `D3D11CreateDevice` on the first DXGI adapter that works, with feature levels 11_1, 11_0, 10_1
  and the BGRA-support flag.
- It requires structured buffers. With feature level 10_x that is the "compute shaders plus raw and
  structured buffers" hardware option, checked with `CheckFeatureSupport`.
- **No WARP or software fallback.**

**Swap chain.**
- Default: a composition swap chain (`CreateSwapChainForComposition`, DirectComposition visual on
  the window).
- Opt-out: `CreateSwapChainForHwnd`.
- Settings: `FLIP_SEQUENTIAL`, 3 buffers, `B8G8R8A8_UNORM`, one sample, premultiplied alpha
  (composition) or ignore (HWND).

**Instance data and draws.**
- Instance data goes in `StructuredBuffer`s read by instance index (`SV_InstanceID` plus a
  per-batch start offset in a constant buffer), not in instanced vertex attributes.
- Buffers are `DYNAMIC` and filled with `Map(WRITE_DISCARD)`, memcpy, `Unmap`. They grow to the
  next power of two.
- Every draw is `DrawInstanced(4, n, 0, 0)` with a triangle strip.

**Pipelines and passes.** There are 8 shader pairs: shadow, quad, opaque quad, path tile,
underline, monochrome, subpixel and polychrome sprite. Opaque unrounded solid quads are drawn first,
front to back, writing a `D32_FLOAT` depth buffer. Everything else then depth-tests against it.
This is WebRender's technique; it cut pixel-shader invocations by 55 % on an Intel HD 4600.

**Shaders.**
- **Release builds:** `build.rs` runs `fxc.exe` (from the Windows SDK) with profile `vs_4_1` /
  `ps_4_1`, and the bytecode is embedded as byte constants. An environment variable can supply
  prebuilt bytes for cross-compiling.
- **Debug builds:** compiled at run time with `D3DCompileFromFile`.

**Device lost.**
- Release everything, recreate the device, swap chain and resources, and clear the atlas.
- Retry up to 5 times, sleeping 100–140 ms between tries.

**Resize and present.**
- Resize: release the render-target view, then `ResizeBuffers` and recreate the view.
- Present: `Present(0, 0)`, with no dirty rectangles. Frame pacing is elsewhere (not read).

**Surfaces (video).** A stub on Direct3D.

### 1.8 Video surfaces (Metal only)

- A `CVPixelBuffer` must be bi-planar 4:2:0 full range (NV12). Any other format is an error.
- Two Metal textures are made from it without a copy: `R8` for luma and `RG8` for chroma.
- The shader applies a BT.601 full-range YCbCr → RGB matrix with the −0.5 chroma offset folded in:
  - `R = Y + 1.402·Cr′`
  - `G = Y − 0.344·Cb′ − 0.714·Cr′`
  - `B = Y + 1.772·Cb′`
- The wgpu copy of that shader is dead code; Direct3D has none.

### 1.9 Other references used

- **Evan Wallace, "Fast rounded rectangle shadows"** (madebyevan.com/shaders/fast-rounded-rectangle-shadows):
  the row-interval reduction and the erf integral of 1.4.
- **Raph Levien, "Blurred rounded rectangles"** (raphlinus.github.io, 2020): the erf and
  superellipse model. His post gives `r_eff = √(r² + 1.25·σ_b²)`. GPUI's constants 1.15 and 4 are
  not in the post.
- **Inigo Quilez, 2D distance functions** (iquilezles.org/articles/distfunctions2d): the
  rounded-box, segment and arc distance functions.
- **Eric Lengyel, "GPU-Centered Font Rendering Directly from Glyph Outlines"**, JCGT 6(2), 2017:
  the ray-crossing coverage of 1.6.

### 1.10 What we take, and what we leave

| GPUI technique | Here | Reason |
|---|---|---|
| One instance record per primitive, a 4-vertex strip from the vertex index, no vertex buffer | **take** | |
| Coverage `clamp(0.5 − d)` from a distance in device pixels | **take** | For axis-aligned edges it equals the software rasterizer's exact area (2.4) |
| Inner rounded box for borders (radius `r − w`, the CSS rule) | **take** | `dui_paint` uses the same rule |
| Analytic shadows | **take**, Wallace's form first | Our software reference is a true Gaussian of σ = blur / 2 (`PAINT_NOTES.md` 4.4). Wallace's form integrates it per row and handles radius ≈ blur, the case `PAINT_NOTES.md` rejected simpler closed forms for. Levien's form is the faster alternative once both are measured (2.3) |
| Glyph atlas with keyed tiles, pages that never resize, dedicated textures above 512 px | **take** | |
| Per-instance clip rectangle applied in the vertex stage | **take** | Clip changes then do not break batches |
| Per-kind pipelines plus R-tree reordering | **leave for now** | Our draw list is strict painter's order. One "uber" shader with a kind field batches in that order with no reordering machinery (2.5). Revisit if the branch costs show up on a low-end GPU |
| Depth-buffer opaque pass | **later** | Overdraw is small in our scenes. It is an optimisation for phase 4 |
| Slug-style analytic paths | **later** | Our paths are straight segments. A CPU coverage mask in the atlas is exact and already exists (2.2) |
| Structured buffers | **leave** | Instanced integer vertex attributes do the same job and exist in OpenGL ES 3.0 and D3D feature level 10_0 |
| Float HSLA, Oklab gradients, gamma and contrast correction of text, ClearType | **leave** | The software reference blends straight-alpha sRGB integers with no gamma (`PAINT_NOTES.md` 4.2, `TEXT_NOTES.md`). The GPU must reproduce it, not improve on it |
| DirectComposition swap chain | **leave** | `CreateSwapChainForHwnd` needs fewer interfaces. We need no transparent windows |
| Build-time `fxc` and embedded bytecode | **owner's decision** (4.3) | |

---

## 2. Mapping DaomaiUI's draw list to records and shaders

### 2.1 Principles

1. **Integers on the CPU side.** The draw list is 24.8 fixed point plus `0xAARRGGBB` colours. The
   records keep that form: every field is a 32-bit integer. The shader converts to float with
   `float(v) / 256.0`. As a result:
   - the CPU never writes an `f32`;
   - the Tigr compiler needs neither a 32-bit float type nor float FFI arguments for the hot path
     (section 5);
   - integer quantities (pixel edges, clip rectangles, radii) are exact in the shader, because
     24.8 values below 2^24 / 256 = 65,536 px are exact in a 32-bit float.
2. **One record layout, one shader pair.** A `kind` field selects the branch. Every instance of a
   batch covers its own quad, so the branch is coherent across the pixels of a quad.
3. **Painter's order.** Records are appended in draw-list order. A batch ends only when the bound
   textures must change (2.5).
4. **The software rasterizer stays the reference and the fallback.** Every kind has a stated
   tolerance against it (2.6). Under `tigr run` (no FFI) the software renderer is the only one
   (section 5).
5. **Exact sampling in the shader.** Glyph masks, images and gradient tables are read with
   `Load` / `texelFetch` (no sampler state), and bilinear filtering is computed in the shader with
   the integer weights of `_dui_img_bilinear`. This makes images and text pixel-exact against the
   reference. It also removes sampler-state objects from the FFI surface: one struct with float
   fields fewer.

### 2.2 Command kinds → record kinds

Record kinds (one byte in the record):

| Record kind | Shader branch |
|---|---|
| `K_RECT` 0 | rounded or square box, solid or gradient, optional inside stroke |
| `K_ELLIPSE` 1 | ellipse fill or centred stroke |
| `K_CAPSULE` 2 | line segment with round or butt caps |
| `K_ARC` 3 | ring segment with butt or round caps |
| `K_SWEEP` 4 | stretch of a rounded box's outline |
| `K_SHADOW` 5 | blurred rounded box (Gaussian, σ = blur / 2) |
| `K_MASK` 6 | R8 atlas coverage × colour or gradient: glyphs, the built-in font, CPU-rasterized paths |
| `K_IMAGE` 7 | BGRA texture: nearest or bilinear, tint, opacity, rounded corners |

How every draw-list command and painter feature is drawn:

| Command / feature | Drawn as | Notes |
|---|---|---|
| `CLIP` 1 | **state, no record**: the current clip is copied into every following record | Under a rotation the clip is its device-space bounding box, as in `dui_raster` |
| `RECT` 2, filled, p1 = 0 | `K_RECT`, radii 0 | Integer edges: exact |
| `RECT` 2, filled, rounded | `K_RECT`, four equal radii | |
| `RECT` 2, outline | `K_RECT` with stroke width, align inside | Radius 0: hard 1 px lines, exact |
| `LINE` 3, horizontal or vertical | `K_RECT` (the software path is a `fill_rect`) | exact |
| `LINE` 3, other | `K_CAPSULE`, round caps | |
| `TEXT` 4, font 0 (5×7 bitmap) | one `K_MASK` per glyph; the atlas holds each glyph pre-scaled to the integer scale | Coverage is 0 or 255: exact |
| `TEXT` 4, TrueType | one `K_MASK` per glyph; atlas tiles are the coverage bitmaps `dui_glyph` already rasterizes, keyed (face, px size, glyph) | Origins are whole pixels in the reference: exact. Kerning and advances come from `dui_glyph` on the CPU |
| `IMAGE` 5 | `K_IMAGE`; texture = an atlas page (source ≤ 512 px) or the image's own texture | Nearest and bilinear in the shader with the reference's integer arithmetic; tint, opacity and radii in the record |
| `RRECT` 6, per-corner radii | `K_RECT` | Radii fitted on the CPU with `_dp_fit_radii` (the CSS reduction), so both renderers see the same radii |
| `RRECT_STROKE` 7, inside / centre / outside | `K_RECT` with stroke | The CPU turns align into an outer box and radii plus a width, reproducing `dui_paint`'s outline construction. The exact inner-radius rule for centre and outside must be read from `_dp_rrect_stroke` when this is built |
| `SHADOW` 8 | `K_SHADOW`; spread, offset and radius growth applied on the CPU; quad = shape + 3σ; the occluded bit skips the interior | Analytic; tolerance in 2.6. Fallback: draw the painter's cached nine-slice mask as `K_MASK` (exact) |
| `ELLIPSE` 9 | `K_ELLIPSE` | A circle is exact up to the AA ramp |
| `ARC` 10 | `K_ARC` | |
| `SWEEP` 11 | `K_SWEEP` | Perimeter parameter as in GPUI's dashed border (1.3) |
| `PATH` 12, polygon or polyline | **CPU-rasterized into the R8 atlas**, then `K_MASK` | The painter already makes exact coverage. A path needs a mask-output mode (cells to a buffer instead of blending). Keyed by a hash of its ext block, so an unchanged path is not rasterized again. GPU-analytic paths (1.6) only if profiles show many changing paths |
| Gradients (linear, radial; any number of stops) on RECT, stroke, ELLIPSE, MASK | gradient flag + index into the data table (2.4) | The ramp is the painter's own 256 / 1024-entry table, baked once per distinct gradient into a row of the ramp texture |
| `XFORM` 13 | **state, no record**: a transform-table index copied into following records (0 = identity) | The vertex shader maps the quad and passes local coordinates; distances are scaled to device pixels with `fwidth` |
| Opacity groups, colourise (`dui_fx`) | **nothing**: `fade_range` / `dfx_tint_range` already rewrote the colours | |
| Drop shadow, glow (`dui_fx`) | `SHADOW` commands | |
| Layers (5.3) | **nothing**: `end_frame` already ordered the segments; each begins with a CLIP | |
| Blur (3.13 "left out") | **not expressible in one pass; needs X** = render-to-texture of the backdrop plus a separable blur pass (two extra pixel shaders, an intermediate texture) | Phase 4; it is the reason the software renderer left blur out |
| Gradient along a stroke, dashed strokes, Bezier paths, rounded clips of child content | not in the software renderer either | out of scope until the reference has them |

**Shader count.**
- Phases 1–3: **one vertex shader and one pixel shader**, plus one input layout, one blend state
  and one rasterizer state, and no sampler state.
- Phase 4 (blur): two more pixel shaders, the horizontal and vertical passes.
- NV12 video (3.4) is one more record kind in the same shader, with a second texture slot. It is
  not a new pipeline.

### 2.3 Shader mathematics (per kind)

All positions are in device pixels at the pixel centre `p`. Coverage is clamped to 0..1.

**Notation.** `C(d) = clamp(0.5 − d, 0, 1)`. `sd_rbox(p, box, radii)` is the rounded-box distance
of 1.3.

**`K_RECT`**
- Fill: `C(sd_rbox(p, box, r))`.
- Stroke of width `w`: `max(d_out, −d_in)`, where `d_in` is the rounded box shrunk by `w` with radii
  `max(r − w, 0)`. Coverage is `C` of that value.
- With r = 0 and integer edges, every pixel is 0 or 1 coverage: exact.

**`K_ELLIPSE`**
- Fill: with half axes `(a, b)` and `f = x²/a² + y²/b² − 1`, the distance is approximately
  `f / |∇f|`, where `∇f = (2x/a², 2y/b²)`. This is exact on the boundary to first order; that is
  all the one-pixel ramp needs.
- Stroke: `|d| − w/2`.
- A circle uses `|p − c| − r`, which is exact.

**`K_CAPSULE`**
- `t = clamp(dot(p − a, b − a) / |b − a|², 0, 1)`
- `d = |p − a − t(b − a)| − w/2`
- Butt caps: `d = max(d, |dot(p − m, u)| − L/2)`, along the segment's unit direction `u`, where m
  is the segment's midpoint and L its length.

**`K_ARC`**
- With centre `c`, radius `R`, width `w` and `ρ = |p − c|`: ring distance `d_r = |ρ − R| − w/2`.
- Butt caps: intersect with the angular sector. Its edge distance is the signed distance to the two
  radial half-planes, combined with `max` for spans ≤ 180° and `min` above.
- Round caps: `min(d_sector_ring, |p − e0| − w/2, |p − e1| − w/2)`, where `e0` and `e1` are the
  end points on radius R.
- The angles a0 and a1 (24.8 degrees, clockwise from +x) become unit vectors on the CPU, sent as
  16.16 integers.

**`K_SWEEP`**
1. Ring distance of the rounded box's outline band (as the `K_RECT` stroke, centred on the outline).
2. Perimeter parameter `s(p)` of the nearest outline point. It runs clockwise from the left end of
   the top edge, matching `dui_paint_rrect_sweep`: straight runs, then quarter arcs measured as
   `r · angle`.
3. Mask: `C(max(t0·P − s, s − t1·P))` along the perimeter (P = perimeter length), with round caps
   as discs at the two ends.

**`K_SHADOW`** (Wallace)
- σ = blur / 2: DaomaiUI's definition, `PAINT_NOTES.md` 4.4. Shape half size `h`, radius `r`.
- For a sample row `y`: `δ = min(hy − r − |y|, 0)` and `a(y) = hx − r + √max(r² − δ², 0)`.
- Row coverage: `½(erf((x + a)/(σ√2)) − erf((x − a)/(σ√2)))`.
- Integrate over y in `[−3σ, 3σ] ∩ [−hy, hy]` with N Gaussian-weighted samples.
- Start with N = 4 as GPUI did, and raise N if the comparison in 2.6 needs it. erf uses a rational
  approximation.
- Per-corner radii: use the radius of the quadrant of `p`, as for the box.
- Occluded bit: `discard` where `sd_rbox(p, casting box) < −1`.

**`K_MASK`**
- `cov = R8 atlas[Load(texel)] / 255`. The destination rectangle is whole pixels mapped 1:1 to the
  tile, so no filtering.
- Under a non-identity transform (or a scale for which the CPU resamples text), compute bilinear
  with the 8-bit weights, as the software path does.

**`K_IMAGE`**
- Destination X maps to `u = u0 + X·du` in 16.16, the formula of `dui_img_map_setup`, with u0 and
  du computed on the CPU and passed in the record. So the shader samples exactly the texels the
  software path samples.
- Nearest: `Load(u >> 16, v >> 16)`.
- Bilinear: four `Load`s with `fx = ((u − 0.5) >> 8) & 255`, combined in integers as
  `_dui_img_bilinear` does.
- Samples are clamped into the source rectangle, as in the reference.
- Then tint, opacity, and the rounded mask `C(sd_rbox)`.

**Gradient paint**
- The CPU computes the painter's affine index function (`index = ax·x + ay·y + c`, 12.20 fixed
  point) and stores `ax, ay, c` in the gradient's data-table entry.
- The shader evaluates the index at the pixel centre and `Load`s the ramp row with point sampling.
- Radial: `index = N · |(p − centre) / (rx, ry)|`.

**Output**
- Premultiplied: `(rgb · α, α)` with `α = colour_alpha · coverage`.
- Blend: `ONE, INV_SRC_ALPHA` for colour and alpha.
- This is algebraically the reference's straight-alpha source-over
  `c = s·a + d·(1 − a)` (`PAINT_NOTES.md` 4.2). It also blends translucent images correctly, since
  they are sampled premultiplied.
- The swap chain ignores alpha. The first draw command is always a full-surface rectangle (5.1), so
  the frame never shows uninitialised pixels.

**Transforms**
- The transform-table entry holds `a, b, c, d` (16.16) and `e, f` (24.8), plus the inverse.
- The vertex shader maps the corners of the local quad, grown by 1 px divided by the smallest
  scale.
- The pixel shader receives the local position and computes distances there. It converts them to
  device pixels as `d_dev = d_local / length(fwidth(local))`, a per-pixel scale estimate.
- Clipping under a transform is a pixel-shader `discard` against the device-space clip rectangle.
  Untransformed records clip by shrinking the quad, which costs nothing.

### 2.4 Record and table layouts

**The instance record, `DuiGpuInst`: 96 bytes = 6 × `int4`** (6 vertex attributes, step rate 1 per
instance). All fields are 32-bit; geometry is in 24.8.

| Attr | Bytes | Fields |
|---|---|---|
| `a0` int4 | 0–15 | **quad**: x0, y0, x1, y1 — the pixels the instance may touch, whole pixels × 256, *before* clipping. Contains the AA margin, outside strokes and shadow reach |
| `a1` int4 | 16–31 | **shape**: x0, y0, x1, y1 — the box the distance function is about (sprites: the destination rectangle; capsule: the end points a, b) |
| `a2` int4 | 32–47 | **radii** tl, tr, br, bl (`K_RECT`, `K_SHADOW`, `K_IMAGE`, `K_SWEEP` uses tl); `K_ARC`: R, cos a0, sin a0, (cos a1, sin a1 in a3) |
| `a3` int4 | 48–63 | **params**, by kind: stroke width and flags; σ; `K_IMAGE`: u0, du, v0, dv (16.16 texels); `K_MASK`: tile x, y (texels); `K_SWEEP`: t0, t1, width |
| `a4` uint4 | 64–79 | **paint**: colour (0xAARRGGBB straight), tint / second colour, `kind \| flags << 8 \| page << 16`, `xform_index \| gradient_index << 16` |
| `a5` int4 | 80–95 | **clip**: x0, y0, x1, y1 in whole device pixels |

Possible compaction later: clip as 4 × i16 and radii as 4 × u16 in 12.4. That would bring the record
to 72 bytes. Not done first: 96 bytes keeps every field a full integer the shader reads without
unpacking, and the upload cost is dominated by the number of writes, not bytes (section 5).

**Data table:** one `R32G32B32A32_SINT` texture (D3D) or `RGBA32I` texture (GLES), 256 texels
wide, rows as needed, read with `Load` / `texelFetch`.
- A gradient entry is 2 texels: index coefficients `ax, ay, c`, ramp row, radial flag, and radial
  centre and radii.
- A transform entry is 3 texels: `a, b, c, d, e, f` and the inverse.
- Uploaded once per frame, only when it changed. It is typically empty.

**Ramp texture:** `R8G8B8A8_UNORM`, 1024 wide, one row per distinct gradient, keyed by the gradient
block's contents. Holds the painter's premultiplied table, written by the CPU.

**Constant buffer:** 16 bytes — viewport width and height (int), atlas page size (int), flags.
Updated on resize only.

**Atlas pages:**
- `R8_UNORM` 1024×1024 for glyphs, bitmap-font glyphs and CPU masks.
- `B8G8R8A8_UNORM` 1024×1024 for small images.
- A shelf allocator in pure Tigr (`dui_atlas.tg`), with keyed tiles.
- Eviction by "not drawn for N frames" when a page is full. A full eviction on device loss.

### 2.5 Batching

Walk the records in order. A batch is the longest run with the same bound textures:
- slot t0: the current R8 page;
- slot t1: the current BGRA page or image texture.

The ramp and data textures are always bound. Clip and transform changes do not break batches,
because they are per record.

Expected batch counts (to be counted in phase 1, not measured):
- one per atlas page in use for ordinary screens;
- for the wall demo (all tile pictures are 60×86 and the large view 180×320, so all fit one BGRA
  page): about 1 to 3 draws per frame.

A stream bigger than 512 px has its own texture, which adds a batch where it is drawn.

If an "uber" branch turns out costly on a low-end GPU, the alternative is GPUI's: per-kind shaders
with an overlap-aware order (1.1). The records do not change.

### 2.6 Expected differences and how tests compare

**Exact (0 levels of difference)** — these scenes must stay exact:
- opaque solid rectangles and 1 px outlines on whole pixels;
- clipping edges;
- the 5×7 bitmap font in opaque colours;
- TrueType text at whole-pixel origins (same coverage bitmaps, same blend; ±1 allowed only where a
  glyph's colour is translucent);
- opaque images at 1:1 and integer nearest scales;
- the frame background.

**Equal within 1 level** — integer `(x + 127) // 255` rounding against float blending with
round-to-nearest:
- translucent solid fills;
- tinted or translucent images;
- bilinear images (integer weights in both);
- gradients (same table);
- axis-aligned anti-aliased edges at fractional positions. `clamp(0.5 − d)` is exactly the
  covered area of a pixel cut by an axis-parallel edge.

**Edge tolerance** — only on pixels within 1 px of a curved or diagonal outline:
- The SDF ramp differs from exact area coverage.
- On a 45° edge the worst case is about 0.043 of coverage (≈ 11 levels at full contrast). It
  occurs where the line passes 0.5 px from the pixel centre: the true area is the corner triangle
  `(0.707 − 0.5)² ≈ 0.043`, the ramp gives 0.
- On circles the error is smaller.
- Budget: max 12 levels; at most 2 % of a shape's edge pixels above 4 levels.

**Shadows**
- Analytic Gaussian against three box blurs: the reference itself is within about 3 % of a Gaussian
  (`PAINT_NOTES.md` 4.4).
- Budget: max 4 levels at the tokens' alphas (≤ 0.3); to be confirmed in phase 1 by the CPU
  emulation below.
- If the budget fails, shadows use the exact atlas fallback of 2.2.

**Transforms**
- Rotation and skew: edge budget as above, plus bilinear differences for text.
- **Known divergence:** the software renderer draws images *upright* under rotation (`DESIGN.md`
  3.13). The GPU rotates them. Rotated images are excluded from comparison until the reference is
  fixed.

**How tests compare.**
1. **Phase 1, headless under `tigr run`:** a CPU emulation of the shader. The record evaluated per
   pixel in Tigr, a few hundred lines, run on small scenes. It is checked against `dui_render` with
   the budgets above. This validates records, conversions and tolerances before any GPU exists.
2. **Phase 2 onward, native:** read the back buffer back (staging texture, 4.1). Compare it with
   `dui_render` of the same draw list using a helper `dui_cmp(ref, got, exact_mask, tol)` that
   reports:
   - the maximum difference;
   - the count of pixels above 1 level;
   - whether every such pixel lies within 1 px of a partially covered reference pixel (the edge
     mask is derived from the reference).
3. The scene list is the existing pixel tests (`test_dui_raster`, `test_dui_paint`,
   `test_dui_image`, `test_dui_fx` transforms) plus the wall demo frames.

---

## 3. Images and video for the device wall; dirty rectangles

### 3.1 What the wall has today

Facts from `demo_wall_win32.tg` and `DESIGN.md` 6.6:
- 1,000 device tiles.
- About 35 image tiles on screen at 1280 × 720.
- 40 devices stream at 5 fps with 60 × 86 sources, scaled 1.73× bilinear.
- 12 still pictures are shared by the others.
- A 300 × 534 large view streams at 30 fps from a 180 × 320 source.

Images are `0xAARRGGBB` ints in `UiImages.pool`, one 8-byte list slot per pixel.

### 3.2 Format and upload

**Texture format.**
- `B8G8R8A8_UNORM`. A little-endian `0xAARRGGBB` is the byte sequence B, G, R, A, which is exactly
  this format.
- A decoder's B, G, R, A rows (`update_bgra`) can therefore be uploaded with no conversion.
- On GLES (no guaranteed BGRA format), store the same bytes as `RGBA8` and swizzle `.bgra` in the
  shader.

**Upload path.**
- `ID3D11DeviceContext::UpdateSubresource(texture, 0, box, address, row_pitch, 0)` from a `mem`
  block. The driver copies during the call, so nothing has to stay pinned.
- For a whole-texture replacement every frame (large streams), a `DYNAMIC` texture with
  `Map(WRITE_DISCARD)` and a row-by-row copy honouring `RowPitch` is the alternative. Measure both
  in phase 3.

**The copy out of `UiImages.pool`.**
- The pool is a list of 8-byte slots. Uploading it needs a narrowing copy to 4-byte pixels.
- Today in Tigr that is a per-pixel `mem.write_u32`, about 5 ns per pixel measured (5): 0.3 ms for
  a 180 × 320 frame.
- A bulk copy routine (`gpu_ffi_gaps.md` G4) makes it about 0.3 ns per pixel.
- Better still for streams: `UiImages` gains an *address* storage mode
  (`update_bgra_addr(id, w, h, addr, stride)`). The decoder writes into a `mem` block that the GPU
  back end uploads directly. The list copy is made only if the software renderer is active.

**Volume** (wall demo):
- tiles: 40 × 5 fps × 20.6 KB = 4.1 MB/s;
- large view: 30 fps × 230 KB = 6.9 MB/s.

That is negligible for any GPU, integrated ones included.

### 3.3 Atlas vs one texture per tile

| Case | Choice | Why |
|---|---|---|
| Tile pictures up to 512 px (the demo's 60 × 86, and thumbnails) | **BGRA atlas pages** (1024², about 176 tiles of 60 × 86 per page) | The whole grid in one or two draws. An update is an `UpdateSubresource` of the tile's box |
| Streams larger than 512 px (real phone screens, e.g. 720 × 1280) | **one texture per stream** | Avoids fragmenting the atlas. Sizes vary per device |
| 1,000 tiles | **only drawn tiles have GPU storage**; LRU eviction by last-drawn frame | Virtualized grid: about 35 visible. 1,000 × 720 × 1280 × 4 B would be 3.7 GB |

**Mipmaps and filtering.**
- None in phases 1–3. The reference has none (nearest and bilinear only), UI images are shown near
  1:1 to 2×, and a mip chain would make the GPU differ from the reference.
- A stream shown much smaller than its source (minification above 2×) aliases on both renderers.
  The remedy is to ask the decoder for a scaled output, or `GenerateMips` on that stream's texture
  (needs the render-target bind flag), with a trilinear branch. Decide when a real case appears.

### 3.4 Later: hardware-decode zero-copy

What it would need:
- Media Foundation's H.264 decoder sharing our D3D11 device:
  - `MFCreateDXGIDeviceManager`, `IMFDXGIDeviceManager::ResetDevice`;
  - the manager handed to the decoder (`MFT_MESSAGE_SET_D3D_MANAGER` or the source reader's
    `MF_SOURCE_READER_D3D_MANAGER`);
  - `ID3D10Multithread::SetMultithreadProtected(TRUE)` on the device.
- Output samples are NV12 textures, often slices of a texture array:
  `IMFDXGIBuffer::GetResource` and `GetSubresourceIndex`.
- Two shader-resource views on the same NV12 texture: `R8_UNORM` (luma plane) and `R8G8_UNORM`
  (chroma plane).
  - **Unverified:** the minimum feature level and driver support for planar views. Check with
    `CheckFormatSupport` for `DXGI_FORMAT_NV12` and `D3D11_FORMAT_SUPPORT_SHADER_LOAD`.
- A record kind `K_NV12` with two texture slots. A per-stream YCbCr → RGB matrix: BT.601 or
  BT.709, limited or full range. GPUI handles only BT.601 full range (1.8); phone encoders
  usually produce limited-range BT.601 or BT.709, so both are needed.
- A frame pool: each sample is kept alive until the frame that draws it has been presented.
- FFI: more COM interfaces, the same mechanism as Direct3D (section 5). No new compiler feature.

On Android the analogue is `AMediaCodec` → `AImageReader` → `AHardwareBuffer` → `EGLImageKHR` →
a `samplerExternalOES` texture.

### 3.5 Dirty rectangles (6.6) under a GPU renderer

| Part of `UiRepaint` | GPU renderer | Reason |
|---|---|---|
| Identical frame → skip build, render and present | **keep** | The biggest win when idle: no GPU work, no present, no wake-ups |
| Damage computation (0.2–0.4 ms) | **keep, as a hint** | It feeds the present region and the test comparison |
| Partial repaint into the previous frame's pixels | **drop in phases 1–3**: redraw the whole frame | A full UI frame of a few thousand instances is expected to be well under a millisecond of GPU time (to be measured). A flip-model back buffer is not the previous frame unless the buffer age is tracked |
| Present only the damaged region | **phase 4**: `IDXGISwapChain1::Present1` with `DXGI_PRESENT_PARAMETERS.pDirtyRects` (up to 8 rectangles from `DuiRects`) | Lets the compositor update only part of the screen (power). Requires that pixels outside the rectangles equal the previous frame, which a full redraw of the same draw list guarantees |
| Partial redraw with scissor | **only if measured GPU-bound** | Needs the damage of the last N frames (N = buffer count) unioned, with `FLIP_SEQUENTIAL` |

The debug comparison of 6.6 becomes the readback comparison of 2.6.

---

## 4. The Direct3D 11 path in detail

Vtable slot numbers below were read from the MinGW-w64 headers (`d3d11.h`, `dxgi.h`, `dxgi1_2.h`,
`d3dcommon.h` in `F:\Android_Build\mingw64\x86_64-w64-mingw32\include`), counting the methods of
each interface's C `Vtbl` struct from 0. The enum and flag values used below (formats, usages, bind and
CPU-access flags, map types, blend factors, fill and cull modes, topology, swap effect, scaling,
alpha mode, device flags, driver types) and the DXGI HRESULT codes (`winerror.h`) were checked
against the same headers. A tool should re-derive them when the binding is written,
and a test should check a few against the running system.

### 4.1 Exact list

**DLL functions** (static imports from DLLs present on every Windows 10 and later):

| Function | DLL | Args | Use |
|---|---|---|---|
| `D3D11CreateDevice(adapter=0, DRIVER_TYPE_HARDWARE=1, 0, flags=BGRA_SUPPORT 0x20 [+DEBUG 0x2], levels*, n, SDK_VERSION=7, ID3D11Device**, level*, ID3D11DeviceContext**)` | d3d11.dll | 10 | device and immediate context; retry with `DRIVER_TYPE_WARP=5` before falling back to the software renderer |
| `LoadLibraryW`, `GetProcAddress` | kernel32 | 1, 2 | `D3DCompile` from `d3dcompiler_47.dll`, loaded only under option A of 4.3, so a missing DLL cannot stop the process from starting |
| `D3DCompile(src, len, name, 0, 0, entry, target, flags1, 0, ID3DBlob** code, ID3DBlob** errors)` | d3dcompiler_47.dll (dynamic) | 11 | option A only; targets `vs_4_0` / `ps_4_0` |

**COM methods** (`this` is the first argument; slot = vtable index):

| Interface | Method (slot) | Use |
|---|---|---|
| `IUnknown` | QueryInterface (0), Release (2) | everywhere |
| `ID3D11Device` | QueryInterface → `IDXGIDevice` | find the factory |
| `IDXGIDevice` | GetAdapter (7) | |
| `IDXGIObject` (adapter) | GetParent (6) with `IID_IDXGIFactory2` | the factory that made the device's adapter |
| `IDXGIFactory2` | CreateSwapChainForHwnd (15): `(this, device, hwnd, DXGI_SWAP_CHAIN_DESC1*, 0, 0, IDXGISwapChain1**)` | swap chain |
| `IDXGIFactory` | MakeWindowAssociation (8): `(hwnd, DXGI_MWA_NO_ALT_ENTER=2)` | no Alt+Enter full screen |
| `IDXGISwapChain` | GetBuffer (9) with `IID_ID3D11Texture2D`, ResizeBuffers (13), Present (8) | |
| `IDXGISwapChain1` | Present1 (22) | phase 4, dirty rectangles |
| `ID3D11Device` | CreateBuffer (3), CreateTexture2D (5), CreateShaderResourceView (7), CreateRenderTargetView (9), CreateInputLayout (11), CreateVertexShader (12), CreatePixelShader (15), CreateBlendState (20), CreateRasterizerState (22), CheckFeatureSupport (33, optional), CreateQuery (24, timing), GetFeatureLevel (37), GetDeviceRemovedReason (39) | |
| `ID3D11DeviceContext` | VSSetConstantBuffers (7), PSSetShaderResources (8), PSSetShader (9), VSSetShader (11), Map (14), Unmap (15), PSSetConstantBuffers (16), IASetInputLayout (17), IASetVertexBuffers (18), DrawInstanced (21), IASetPrimitiveTopology (24), VSSetShaderResources (25), Begin (27) / End (28) / GetData (29) for timing, OMSetRenderTargets (33), OMSetBlendState (35), RSSetState (43), RSSetViewports (44), CopyResource (47) for readback, UpdateSubresource (48), ClearRenderTargetView (50), ClearState (110), Flush (111) | |
| `ID3DBlob` | GetBufferPointer (3), GetBufferSize (4) | option A |

**GUIDs** (16-byte blocks in memory; values checked against the headers):

| GUID | Value |
|---|---|
| `IID_IDXGIDevice` | 54ec77fa-1377-44e6-8c32-88fd5f44c84c |
| `IID_IDXGIFactory2` | 50c83a1c-e072-4c48-87b0-3630fa36a6d0 |
| `IID_ID3D11Texture2D` | 6f15aaf2-d208-4e89-9ab4-489535d34f9c |

**Structures** (all passed by pointer; offsets by the C rules; checked against the headers' field
lists):

| Struct | Size | Fields (offset) | Floats? |
|---|---|---|---|
| `DXGI_SWAP_CHAIN_DESC1` | 48 | Width 0, Height 4, Format 8 (87 = B8G8R8A8_UNORM), Stereo 12, SampleDesc.Count 16 (1), .Quality 20, BufferUsage 24 (0x20 = RENDER_TARGET_OUTPUT), BufferCount 28 (2), Scaling 32 (0 = STRETCH or 1 = NONE), SwapEffect 36 (3 = FLIP_SEQUENTIAL), AlphaMode 40 (3 = IGNORE), Flags 44 | no |
| `D3D11_BUFFER_DESC` | 24 | ByteWidth, Usage (2 = DYNAMIC), BindFlags (1 = VERTEX, 4 = CONSTANT), CPUAccessFlags (0x10000 = WRITE), MiscFlags, StructureByteStride | no |
| `D3D11_TEXTURE2D_DESC` | 44 | Width, Height, MipLevels 1, ArraySize 1, Format (61 = R8_UNORM, 87 = B8G8R8A8_UNORM, 28 = R8G8B8A8_UNORM, 4 = R32G32B32A32_SINT), Sample 1/0, Usage (0 = DEFAULT, 3 = STAGING), BindFlags (8 = SHADER_RESOURCE), CPUAccessFlags (0x20000 = READ for staging), MiscFlags | no |
| `D3D11_INPUT_ELEMENT_DESC` × 6 | 32 each | SemanticName (char* at 0), SemanticIndex 8, Format 12 (4 = R32G32B32A32_SINT, 3 = _UINT), InputSlot 16, AlignedByteOffset 20, InputSlotClass 24 (1 = PER_INSTANCE), InstanceDataStepRate 28 (1) | no |
| `D3D11_BLEND_DESC` | 264 | AlphaToCoverage 0, IndependentBlend 4, RenderTarget[0] at 8: BlendEnable 1, Src 2 (ONE), Dest 6 (INV_SRC_ALPHA), Op 1 (ADD), SrcAlpha 2, DestAlpha 6, OpAlpha 1, WriteMask 0x0F (u8 at +28) | no |
| `D3D11_RASTERIZER_DESC` | 40 | FillMode 3 (SOLID), CullMode 1 (NONE), FrontCCW, DepthBias, DepthBiasClamp (f32 0.0), SlopeScaledDepthBias (f32 0.0), DepthClipEnable 1, ScissorEnable 0, Multisample 0, AALine 0 | two float fields, both 0.0 = zero bits |
| `D3D11_VIEWPORT` | 24 | TopLeftX, TopLeftY, Width, Height, MinDepth, MaxDepth: six **f32** | yes: the integer width and height as f32 bits, 1.0 for MaxDepth (`0x3F800000`) |
| `D3D11_MAPPED_SUBRESOURCE` | 16 | pData 0 (pointer), RowPitch 8, DepthPitch 12 | out-parameter |
| `D3D11_BOX` | 24 | left, top, front 0, right, bottom, back 1 | no |
| `D3D11_SUBRESOURCE_DATA` | 16 | pSysMem 0, SysMemPitch 8, SysMemSlicePitch 12 | no (initial data, optional) |
| `DXGI_PRESENT_PARAMETERS` | 32 | DirtyRectsCount 0, pDirtyRects 8, pScrollRect 16, pScrollOffset 24 | no (phase 4) |
| `RECT` | 16 | four i32 | no |
| clear colour `FLOAT[4]` | 16 | four f32 | all-zero bits (0.0). The frame's first command covers the surface anyway |

**The frame, in calls:**
1. `Map(instance buffer, 0, WRITE_DISCARD=4, 0, &mapped)`; write the records; `Unmap`. Grow the
   buffer to the next power of two when it is too small: release it and create it again.
2. If changed: upload atlas boxes, ramp rows and the data table with `UpdateSubresource`.
3. Bind state:
   - `OMSetRenderTargets(1, &rtv, 0)`
   - `RSSetViewports(1, &vp)`
   - `IASetInputLayout`
   - `IASetPrimitiveTopology(5 = TRIANGLESTRIP)`
   - `IASetVertexBuffers(0, 1, &buf, &stride=96, &offset=0)`
   - `VSSetShader`, `PSSetShader`
   - `VSSetConstantBuffers` / `PSSetConstantBuffers`
   - `OMSetBlendState(blend, factor=null, 0xFFFFFFFF)`
   - `RSSetState`
4. Per batch:
   - `PSSetShaderResources(0, 4, srvs)` (and `VSSetShaderResources` for the data table)
   - `DrawInstanced(4, count, 0, first)`. `StartInstanceLocation` addresses the batch, so no
     per-batch constant buffer is needed.
5. `Present(1, 0)`: vsync, no tearing.

**Resize:**
1. Release the render-target view and the back-buffer reference.
2. `ResizeBuffers(0, w, h, 0 = keep format, 0)`.
3. `GetBuffer(0, IID_ID3D11Texture2D, &tex)`.
4. `CreateRenderTargetView(tex, 0, &rtv)`.
5. Update the viewport and the constant buffer.

Sizes are clamped to at least 1 (a minimized window has a client size of 0).

**Device lost.** Any `Present`, `ResizeBuffers` or `Create*` returning one of these means the device
is gone:
- `DXGI_ERROR_DEVICE_REMOVED` (`0x887A0005`)
- `DXGI_ERROR_DEVICE_RESET` (`0x887A0007`)
- `DXGI_ERROR_DEVICE_HUNG` (`0x887A0006`)

Recovery:
1. Read `GetDeviceRemovedReason` for the report.
2. Release every COM object.
3. Recreate the device, swap chain and pipeline.
4. Mark all atlas tiles and image textures stale. The CPU still has every glyph bitmap and every
   `UiImages` pixel, so recovery is a re-upload.
5. Redraw.

After 3 failed attempts, switch the window to the software renderer for the rest of the session.
GPUI has no such fallback; we have one for free.

`DXGI_STATUS_OCCLUDED` (`0x087A0001`) from `Present` means "minimized": stop presenting until the
next size or show event.

**Readback for tests:**
1. `CreateTexture2D` with STAGING usage and CPU READ access.
2. `CopyResource(staging, back_buffer)`.
3. `Map(staging, READ=1)`.
4. Copy `RowPitch`-strided rows into a `list[int]`.

### 4.2 Swap-chain model

`CreateSwapChainForHwnd` with these settings:
- `FLIP_SEQUENTIAL`, 2 buffers;
- `B8G8R8A8_UNORM`, no sRGB view (blending on encoded values, as the reference);
- alpha mode `IGNORE`;
- scaling `NONE` during live resize, or `STRETCH`; measure which looks better while dragging.

**Why flip model:** it is the efficient, compositor-friendly model on Windows 10.

**Why `FLIP_SEQUENTIAL` rather than `FLIP_DISCARD`:** it keeps buffer contents. That keeps the
later options of `Present1` dirty rectangles and scissored partial redraw open (3.5). Whether
`FLIP_DISCARD` accepts dirty rectangles was not verified (section 8). GPUI also uses
`FLIP_SEQUENTIAL`.

**Why no DirectComposition:** three more interfaces, for transparent windows we do not need.

### 4.3 Shader compilation: a decision for the owner

The project rule is that production must not depend on an external compiler (directive 15, as
applied in ADR-0016: "an external toolchain, system linker or C runtime is not [allowed]"). It also
allows system DLLs that ship with Windows; the networking plan allows `ws2_32.dll` on that ground.
The options:

| Option | What happens | Under the rule | Cost |
|---|---|---|---|
| **A. `D3DCompile` at run time** | The HLSL source is a string constant in `dui_gpu_d3d11.tg`. At start-up the renderer loads `d3dcompiler_47.dll` with `LoadLibraryW` and compiles. Errors (file, line, message from the error blob) go to the error report | Nothing is installed; the DLL is part of Windows 10 and later (System32). But it *is* Microsoft's HLSL compiler, invoked by our program. Comparable to Android, where the GLES driver compiles GLSL at run time and no alternative exists | Start-up compile time (unmeasured; expected tens of ms for one shader pair). No build step. No binary in the repository |
| **B. Bytecode embedded in Tigr source** | A developer runs `fxc` or `dxc` (Windows SDK) once; a script writes the DXBC bytes into a generated `.tg` file as a byte list; the renderer passes the bytes to `CreateVertexShader` / `CreatePixelShader` | Production needs no compiler. Development needs Microsoft's offline compiler, an external tool, though not shipped. The `.tg` file is a binary artefact in text form ("no binaries in git" applies in spirit) | One generated file; regeneration on every shader edit; review cannot read the bytes (source and bytes must be kept in step by a check) |
| **C. Our own shader compiler** | A small Tigr program translates one shader description (or an HLSL subset) into DXBC, and later into GLSL ES text and SPIR-V. DXBC containers carry a checksum the runtime verifies; its algorithm is publicly documented by third parties | Fully self-hosted, no external compiler at any time | A project of its own (weeks), in the spirit of the zero-Rust and "Tigr emits machine code" directives. Not needed to start |
| **D. A then B** | A during development; B for releases, with a test that the runtime-compiled bytes equal the embedded ones | as A and B | both |

**Recommendation** (for the owner to accept or reject): **A** for phases 1–3. It needs no tooling
and keeps the shader source readable next to the GLSL ES version Android needs anyway. Revisit
before a public release, choosing B or C then. GPUI does B for release and A for debug.

**Owner decision needed:** is `d3dcompiler_47.dll` acceptable as a system component (like
`d3d11.dll`), or does the rule require B or C?

---

## 5. The FFI review (summary)

Full list with test sketches: [`gpu_ffi_gaps.md`](gpu_ffi_gaps.md). The essentials:

**Works today in `tigrc` (with evidence):**
- Calls through a COM vtable with `this` first: `tests/win_test_ffi_indirect.tg` uses a real
  `IStream`.
- More than four arguments: 0–9 in `win_test_ffi_args.tg`; the 12 of `CreateWindowExW` in
  `win_test_ffi_wndproc.tg`.
- Out-parameters through a `mem.alloc(8)` block.
- Structures as `mem` blocks with `mem.write_u32/u64` at hand-computed offsets.
- `u32` results: an HRESULT is checked as `>= 0x80000000`.
- `GetProcAddress` plus an indirect call.

So **a minimal Direct3D 11 renderer needs no compiler change at all**, provided every record field
is an integer (2.1).

**Measured** on this machine with `tigrc` (2026-12-03 build), 10^5 records of 64 bytes:
- `mem.write_u32`: about 5 ns per write, in both back ends (8.0–9.1 ms for 1.6 M writes).
- `mem.write_u64`: about 8 ns per write (6.4–7.1 ms for 0.8 M).
- A `list[int]` element store: 1.4 ns with the SSA back end (2.1–2.6 ms), about 6 ns with the stack
  back end.

So 10^4 records of 96 bytes cost about 1.2 ms per frame today, and 10^5 records 12 ms. The second
is too slow, and is gap G3.

`tigrc run` stops at the first C call ("C calls are not interpreted"), and the Rust-hosted
`tigr run` has no `@extern` either. **The GPU renderer is native-only.** Under the interpreter the
software renderer is used. Record generation is pure Tigr and is tested headless (2.6).

**Gaps, in order** (details in the other file):

| Gap | What | Needed for |
|---|---|---|
| G1 | fixed-width FFI signature types | |
| G2 | per-declaration C name aliases | library composition |
| G3 | inline `mem` access in the SSA back end | performance |
| G4 | bulk list ↔ memory narrowing copies | performance |
| G5 | `f32` bit conversion and `mem.read_f32` / `write_f32` | viewport |
| G6 | C string helpers | |
| G7 | `@struct("C")` views | |
| G8 | float arguments in C calls | GLES, not D3D11 |
| G9 | C calls under `tigrc run` | |
| G10 | packed narrow lists | `dui_win32` on `tigrc` |
| G11–G13 | AArch64, ELF `.so` imports, `.so` output | Android, already in `DESIGN.md` 7.6 |

---

## 6. OpenGL ES 3 on Android, and one device interface

### 6.1 What differs from Direct3D 11

**Setup (EGL, libEGL.so):**
1. `eglGetDisplay(EGL_DEFAULT_DISPLAY)`, `eglInitialize`.
2. `eglChooseConfig` with an integer attribute list: `EGL_RENDERABLE_TYPE = EGL_OPENGL_ES3_BIT`, 8
   bits per channel.
3. `eglCreateWindowSurface(display, config, ANativeWindow*, attribs)`.
4. `eglCreateContext` with `EGL_CONTEXT_CLIENT_VERSION = 3`.
5. `eglMakeCurrent`.
6. Per frame: `eglSwapInterval(1)`, `eglSwapBuffers`.
7. Surface loss on `onNativeWindowDestroyed`: `eglDestroySurface`, and create it again on the next
   window. `EGL_CONTEXT_LOST` is the device-lost case.
8. Optional damage: `EGL_KHR_swap_buffers_with_damage` or `EGL_KHR_partial_update`, the analogue of
   `Present1`.

**GL calls (libGLESv3.so):**

| Need | Calls |
|---|---|
| Shaders | `glCreateShader`, `glShaderSource`, `glCompileShader`, `glGetShaderiv`, `glGetShaderInfoLog`, `glCreateProgram`, `glAttachShader`, `glLinkProgram` |
| Instance stream | `glGenVertexArrays`, `glBindVertexArray`, `glGenBuffers`, `glBindBuffer`, `glBufferData` (orphaning, `GL_STREAM_DRAW`) or `glMapBufferRange` with `GL_MAP_INVALIDATE_BUFFER_BIT` |
| Integer attributes | `glVertexAttribIPointer` (the integer form), `glVertexAttribDivisor(i, 1)`, `glEnableVertexAttribArray` |
| Draw | `glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 4, n)` |
| Textures | `glGenTextures`, `glTexStorage2D`, `glTexSubImage2D` with `glPixelStorei(GL_UNPACK_ROW_LENGTH)` for strides |
| State | `glEnable(GL_BLEND)`, `glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA)`, `glViewport`, `glUniform4iv` or a uniform buffer |
| Tests | `glReadPixels` |

**Differences, and how the design absorbs them:**
- **Instancing has no first-instance parameter in ES 3.0.** `glDrawArraysInstancedBaseInstance` is
  an extension. Each batch re-points the six attributes with `glVertexAttribIPointer` at
  `first × 96` bytes. Six cheap calls per batch.
- **Integer attributes need `glVertexAttribIPointer`**, not `glVertexAttribPointer`. Integer
  varyings must be `flat`. `gl_VertexID` and `texelFetch` exist in GLSL ES 3.00.
- **Shaders are compiled by the driver at run time.** That is the only standard route in ES 3.0
  (`glProgramBinary` only caches a driver's own output), so option A of 4.3 is the norm here. The
  GLSL ES text is a second copy of the shader. Keeping the two in step is a test (the same scenes
  rendered by both against the reference), or a reason for option C.
- **Precision:** declare `highp` for positions and distances in both stages. ES 3.0 requires
  `highp` in fragment shaders, and 24.8 coordinates above 2,048 px lose sub-pixel precision in
  `mediump`.
- **BGRA:** not a core texture format. Upload the same bytes as `RGBA8` and swizzle in the shader
  (3.2).
- **Data table:** no buffer textures in ES 3.0. Use an `RGBA32I` 2D texture read with `texelFetch`,
  as planned for both.
- **No float scalar arguments are needed:**
  - `glClearBufferfv` takes a pointer (instead of `glClearColor`);
  - uniforms are integer vectors via `glUniform4iv` (pointer);
  - `glViewport` takes ints;
  - blending needs no constant colour.

  So the AArch64 FFI does not need float arguments for this renderer either, although Android
  needs them elsewhere (G8).
- **Threads:** the EGL context is current on one thread, the render loop's. The NativeActivity
  structure of `DESIGN.md` 7.4 already puts the application loop on its own thread.

### 6.2 The device interface

DaomaiUI has no traits, so this is a convention, like `UiWindow` (7.1). Each API has one class
`UiGpuDevice` with these methods, in `dui_gpu_d3d11.tg` and later `dui_gpu_gles.tg`. The renderer
(`dui_render_gpu.tg`) calls only these:

| Method | Meaning |
|---|---|
| `open(native_window: int, w: int, h: int) -> bool` | create device, swap chain or EGL surface, shader, states, buffers; False = use the software renderer |
| `resize(w: int, h: int)` | |
| `texture_new(w: int, h: int, fmt: int) -> int` | `GPU_R8`, `GPU_BGRA8`, `GPU_RGBA8`, `GPU_RGBA32I`; returns a handle (index), 0 on failure |
| `texture_write(tex, x, y, w, h, addr, stride)` | upload a box from memory (copied during the call) |
| `texture_free(tex)` | |
| `instances(addr: int, bytes: int)` | upload this frame's records (copied during the call; the device grows its buffer) |
| `frame_begin() -> int` | `GPU_OK`, `GPU_SKIP` (occluded or minimized), `GPU_LOST` (recreated; the renderer re-uploads everything) |
| `bind(slot: int, tex: int)` | textures for the following draws: slot 0 = R8 page, 1 = colour page or image, 2 = ramp, 3 = data |
| `draw(first: int, count: int)` | one batch |
| `frame_end(rects: list[int]) -> int` | present; `rects` = damage hint (ignored before phase 4) |
| `read_pixels(out: list[int]) -> bool` | tests |
| `close()` | |

That is ten methods plus two for tests and teardown. Records are built into a `mem` block owned by
the renderer, so the interface sees addresses and byte counts only. It does not know what a record
means beyond its 96-byte stride (fixed in the input layout and attribute setup).

---

## 7. Library structure, phases, measurements, risks

### 7.1 Structure: the lead's proposal, confirmed with three corrections

| Piece | Name and place | Knows UI? | Content |
|---|---|---|---|
| Binding library | **`tigr-d3d11`** (`.scratch/new-repos/tigr-d3d11/`): `d3d_com.tg` (one indirect `@extern` per method signature, slot constants, `Release`, HRESULT helpers, GUID blocks), `d3d_desc.tg` (writers for the structures of 4.1), `d3d_compile.tg` (optional `D3DCompile` loader), `test_d3d_*.tg` | no | DXGI is part of it: a swap chain is meaningless without D3D, and a video player needs the same pieces |
| Binding library, later | **`tigr-gles`**: `gles_egl.tg`, `gles_gl.tg` | no | |
| Renderer, pure Tigr | **`dui_render_gpu.tg`** in DaomaiUI: draw list → records and batches; record writer into a `mem` block; atlas requests | yes | Runs headless; its record output is tested under `tigr run` with the CPU shader emulation of 2.6 (in a test file) |
| Atlas | **`dui_atlas.tg`** in DaomaiUI: shelf allocator, keyed tiles (glyph, bitmap-font glyph, path mask, image, gradient ramp row), eviction | no, but only DaomaiUI uses it | Pure Tigr, headless tests |
| Device implementation | **`dui_gpu_d3d11.tg`** (later `dui_gpu_gles.tg`) in DaomaiUI: the `UiGpuDevice` of 6.2 over `tigr-d3d11`, plus the shader source | the shader is UI-specific | The only DaomaiUI files with GPU FFI |
| Back end hook | `dui_win32.tg`: `render_and_present` chooses GPU or software; `set_renderer(DUI_RENDER_SOFT / GPU / AUTO)` | | Software is the fallback whenever `open` fails or the device is lost three times |

The three corrections:
1. **The device implementation belongs in DaomaiUI, not in the binding library.** It contains the
   UI shader and the record layout. The binding stays UI-agnostic and reusable for video textures,
   as the lead intended.
2. **The renderer is split** into the pure part (`dui_render_gpu.tg`, `dui_atlas.tg`) and the device
   part, so that most of the work is testable without a GPU and under the interpreter.
3. **No tessellator** (`dui_tess.tg` is dropped), and no general GPU abstraction. Agreed:
   `UiGpuDevice` is ten methods specific to this renderer.

### 7.2 Phases

The baseline to beat is `DESIGN.md` 6.6 (`demo_wall_win32.exe --selftest`, 1280 × 720, one machine,
ms per presented frame):

| Scenario | Full repaint | Dirty rectangles |
|---|---|---|
| (a) hover | 40.1 + 3.8 | 0.6 + 0.3 |
| (b) one tile updated | 37.9 + 3.6 | 1.3 + 0.3 |
| (c) live: 40 tiles at 5 fps + large view at 30 fps | 39.7 + 3.8; 16.9 fps; 52 of 90 large-view frames | 11.4 + 1.0; 34.9 fps; 89 of 90 |

Also from 3.13: 200 styled buttons under scale + rotation take 88.2 ms of native raster.

| Phase | Deliverable | Measured by |
|---|---|---|
| 0 | Compiler items G1–G4 (`gpu_ffi_gaps.md`), in the compiler track's own order; the owner's answer on 4.3 | each gap's test |
| 1 | `dui_render_gpu.tg`, `dui_atlas.tg`, CPU shader emulation, headless | Every kind's records checked against `dui_render` with the budgets of 2.6 on the existing test scenes. Record and batch counts for the wall demo (expected about 1–3 batches) |
| 2 | `tigr-d3d11` + `dui_gpu_d3d11.tg`: device, swap chain, one pipeline, all kinds, readback test, device-lost and resize handling, software fallback | Readback equals the reference within 2.6 on the same scenes. Resize while dragging and a simulated device removal (`DXGI` debug or a forced recreate) recover |
| 3 | The wall demo on D3D11: atlas images, stream uploads, `UiImages` address mode | The same self-test, (a) (b) (c). Per presented frame: CPU ms (build + records + upload + submit), GPU ms (timestamp queries), presented fps, large-view frames delivered. **Gate:** (c) presents at the display rate with every large-view frame shown, and CPU per frame below the software path's 11.4 + 1.0 ms. The stretch target is below 3 ms; it is a target, not a claim. Also the 200 rotated buttons |
| 4 | `Present1` dirty rectangles, backdrop blur, the opaque depth pre-pass if overdraw shows, NV12 zero-copy decode | power and CPU with Present1 on and off; blur cost against the 8.8 ms software probe of 3.13 |
| 5 | GLES 3 on Android (after AArch64, `.so` imports and output, and the NativeActivity back end) | the same scenes and readback comparison on a device |

### 7.3 Risks

1. **Hand-written offsets and slot numbers.** A wrong offset is a crash with no report: there is no
   unwind data and no exception boundary in callbacks.
   - Mitigation: `tigr-d3d11` tests that check sizes and offsets against values derived from the
     headers.
   - Run development builds with `D3D11_CREATE_DEVICE_DEBUG` when the SDK layers are installed.
     They are not on users' machines, so the flag is opt-in.
   - Later, `@struct("C")` (G7).
2. **Analytic coverage against exact area.** The edge budget of 2.6 may be too tight on some
   driver. Mitigation: the CPU emulation fixes the expected numbers first. Exact scenes use only
   integer-edge content.
3. **Shadow look.** The analytic Gaussian differs from three box blurs by a few levels.
   Mitigation: the exact atlas fallback exists (2.2).
4. **The uber shader's branch cost** on low-end integrated GPUs. Mitigation: per-kind pipelines
   with GPUI's ordering. Same records.
5. **Instance upload cost** with today's `mem.write` (about 1.2 ms per 10^4 records). Mitigation:
   G3 and G4. Few scenes reach 10^5 records.
6. **Shader compilation rule** (4.3): a policy risk, not a technical one.
7. **Old or remote GPUs.** Feature level 10_0 or above is required for integer attributes and
   `Load`. WARP (`D3D_DRIVER_TYPE_WARP`) covers machines without one, at software speed. Our own
   software renderer remains the last fallback.
8. **GLES driver variance:** integer attributes, `flat` varyings, `highp`, extension availability.
   Mitigation: the same readback comparison on the target devices.
9. **Interpreter.** Applications under `tigr run` never see the GPU path, so GPU bugs only show
   natively. Mitigation: phase 1's headless record tests, and G9 if needed.
10. **Divergence of shader copies:** HLSL and GLSL ES. Mitigation: shared scene tests, or option C.

---

## 8. What could not be verified

| Item | State | Consequence |
|---|---|---|
| GPUI's `quad_depth` formula | not read | Our design does not use it |
| GPUI's Windows `vsync.rs` frame pacing | not read | Our design does not use it |
| GPUI's `BoundsTree::insert` internals | taken from PR text | Our design does not use it |
| Exact superellipse distance of GPUI's current shadow | not available | We plan Wallace's form, so we do not depend on it |
| Root licence file text | not fetched; the crate's `Cargo.toml` states Apache-2.0 | |
| Whether `FLIP_DISCARD` accepts `Present1` dirty rectangles | not verified | `FLIP_SEQUENTIAL` chosen to avoid depending on it |
| Feature-level and driver requirements for NV12 shader views | not verified | Checked at run time with `CheckFormatSupport` |
| Start-up time of `D3DCompile` for our shader | not measured | |
| GPU time of any frame | not measured: no GPU code exists | Every figure in this document that is not marked "measured" is an expectation, not a claim (ADR-0003) |
| Inner-radius rule of `dui_paint` for centre and outside strokes | not read | To be matched when `K_RECT` strokes are built |
| Vtable slots | read from the MinGW-w64 headers, not from Microsoft's SDK | They are ABI and must agree; a runtime check is planned in `tigr-d3d11` |
