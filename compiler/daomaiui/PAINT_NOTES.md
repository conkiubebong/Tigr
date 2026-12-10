# DaomaiUI painter notes (ONO-0397)

The painter foundation: anti-aliased shapes, gradients and CSS box shadows in pure Tigr, a theme
preset holding the tokens of the ViewPhone look, and a static preview of the widget kit painted with
them. Nothing here is wired into `Ui` yet; section 7 proposes how.

## 1. Files

| File | What it is |
|---|---|
| `dui_paint.tg` | The painter. Class `DuiPainter` (state and scratch memory) and free functions `dui_paint_*`, `dui_color_*`. Integers only, no imports, builds natively. |
| `dui_theme_viewphone.tg` | Tokens as constants (`VP_LIGHT_*`, `VP_DARK_*`, `VP_*`), class `ViewphonePalette` holding every token, `dui_viewphone_light()` and `dui_viewphone_dark()`. |
| `dui_kit_preview.tg` | Static mock-ups of the kit (`kit_btn`, `kit_field`, `kit_switch`, `kit_check3`, `kit_seg`, `kit_step_slider`, `kit_card`, `kit_modal`, `kit_tile`, `kit_toast`, `kit_chip`, ...) and `dui_kit_preview_render`, which paints the whole sheet. Uses only the painter and `dui_fonts`. |
| `example_kit.tg` | Renders the sheet in both palettes and writes `kit_preview_light.ppm` / `kit_preview_dark.ppm` (binary PPM). |
| `test_dui_paint.tg` | 225 checks: exact pixels, analytic areas, properties. No `fs` / `time`, so it also builds natively. |
| `docs/kit_preview_light.png`, `docs/kit_preview_dark.png` | The two sheets, 1320 x 1300, converted from the PPMs. |
| `repros/paint_os_getenv_untyped.tg` | The one new compiler gap met (section 9). |

Run (from this directory, `TIGR_PATH` = this directory):

```
tigr run test_dui_paint.tg
tigr build test_dui_paint.tg -o out\test_dui_paint.exe      # prints the same 239 lines
tigr run example_kit.tg                                     # about 14 s; writes the two PPMs
```

## 2. Model

- **Target.** `pix: list[int]`, one int per pixel, `0xAARRGGBB`, row-major: the layout of
  `UiFramebuffer.pix` and of the buffer `dui_fonts_draw_text` draws into. The painter does not own
  the pixels. Every drawing function is `f(pt, pix, ...)`; `pt` is a `DuiPainter` holding the target
  size, clip rectangle, paint source, scratch buffers and the shadow cache. One painter serves any
  number of pixel lists of the size given to `dui_paint_target`.
- **Units.** Every coordinate, size, radius, width, offset and blur is 24.8 fixed point (`DUI_PX` =
  256 = one pixel). A pixel covers `[x, x+1) x [y, y+1)`, so geometry on multiples of 256 gives hard
  edges. Angles are 24.8 degrees (`DUI_DEG`). Arc angles run clockwise on screen from +x (270 = up);
  gradient angles are CSS angles (0 = to top, 90 = to right).
- **Clip.** One rectangle in whole pixels (`dui_paint_clip`), as in the draw-list contract.
- **Paint source.** Solid colour by default. `dui_paint_gradient(...)` arms a linear gradient for the
  NEXT shape only; that shape's `color` argument then supplies only an opacity (its alpha). Any
  shape can be filled with a gradient this way: rectangle, rounded rectangle, circle, stroke,
  polygon.

## 3. API

Colours: `dui_rgb`, `dui_rgba`, `dui_color_with_alpha(color, a)`, `dui_color_tint(color, permille)`
(alpha = round(255 * permille / 1000): the "accent at 0.16" of the tint ladder),
`dui_color_fade(color, permille)` (alpha multiplied: disabled states), `dui_color_mix(c0, c1, t)`
(t in 0..256, for animation), `dui_color_over(dst, src)`.

Target: `dui_paint_pixels(w, h, color)`, `dui_paint_target(pt, w, h)`, `dui_paint_clip(pt, x, y, w, h)`,
`dui_paint_clip_reset(pt)`, `dui_paint_clear(pt, pix, color)`.

Paint source: `dui_paint_gradient(pt, bx, by, bw, bh, deg, pos, cols)` (`pos` in 0..65536, two or
more stops), `dui_paint_gradient2(pt, bx, by, bw, bh, deg, c0, c1)`, `dui_paint_solid(pt)`.

Shapes (all `(pt, pix, ...)`, all anti-aliased):

| Function | Notes |
|---|---|
| `dui_paint_rect(x, y, w, h, color)` | Fractional edges. |
| `dui_paint_rrect(x, y, w, h, r, color)`, `dui_paint_rrect4(x, y, w, h, tl, tr, br, bl, color)` | Per-corner radii; radii that do not fit are scaled down together, as CSS does (a pill when `r >= h/2`). |
| `dui_paint_rrect_stroke(x, y, w, h, r, width, align, color)`, `dui_paint_rrect4_stroke(...)` | `align` = `DUI_STROKE_INSIDE` (CSS border), `CENTER`, `OUTSIDE` (a ring). 1 px and 2 px strokes on aligned boxes are hard pixels. |
| `dui_paint_ellipse`, `dui_paint_circle`, `dui_paint_ellipse_stroke`, `dui_paint_circle_stroke` | |
| `dui_paint_arc(cx, cy, r, width, a0, a1, cap, color)` | Ring segment; `DUI_CAP_BUTT` or `DUI_CAP_ROUND`. 360 degrees = the circle stroke. |
| `dui_paint_line(x0, y0, x1, y1, width, cap, color)` | |
| `dui_paint_polyline(xs, ys, width, closed, color)` | Round joins and caps; a translucent polyline has no darker joints. |
| `dui_paint_polygon(xs, ys, color)`, `dui_paint_triangle(...)` | Convex or concave; either orientation. |
| `dui_paint_rrect_sweep(x, y, w, h, r, width, t0, t1, cap, color)` | Part of a rounded rectangle's outline, positions in 1/65536 of the perimeter, clockwise from the left end of the top edge: the moving highlight on a device tile's ring. |
| `dui_paint_shadow(x, y, w, h, r, dx, dy, blur, spread, color, occluded)`, `dui_paint_shadow4(...)` | CSS `box-shadow` of the box `(x, y, w, h, r)`. |
| `dui_paint_shadow_layers(x, y, w, h, r, layers, occluded)` | `layers` = five ints per layer (dx, dy, blur, spread, colour), painted in list order: the form the theme stores. |

`occluded = True` tells the shadow that an opaque box of the same geometry is painted next, so the
pixels under it (all but the four corner squares) are skipped. The pictures are identical; the test
checks it.

## 4. Algorithms and why

### 4.1 Anti-aliasing: exact area coverage, sparse cells

A shape is a set of closed outlines of straight segments. Each segment is cut at pixel boundaries
and adds a signed `cover` and `area` to the cells it crosses; a sweep along each row turns them into
coverage 0..255. This is the scheme `dui_glyph.tg` already uses for text (FreeType's "smooth"
rasterizer), so shapes and glyphs are anti-aliased the same way and edges at any sub-pixel position
have the exact covered area, not a sampled estimate.

Why not signed-distance formulas per shape (the usual way to draw a rounded rectangle)? They need a
square root per edge pixel, a separate formula per shape, and they are only approximately right at
corners and for thin strokes. Why not supersampling? 16 samples per pixel cost 16 times the inner
loop, in an interpreter that runs about three million simple iterations per second, and still give
only 17 levels.

Differences from the glyph rasterizer:

- **Sparse cells.** One sorted linked list of touched cells per row (with a last-cell hint) instead
  of a dense `w * h` accumulation buffer. Cost is proportional to the outline length; the inside of
  a shape is emitted as whole spans. A full-screen rectangle is two cells and one span per row.
- **Fill rule.** |accumulated winding area| clamped to one pixel. Outlines in the same direction
  union; an outline in the opposite direction cuts a hole. A stroke is the outer outline plus the
  inner outline reversed, so a ring is one shape and its two edges are both exact.
- **Curves.** Arcs are flattened so that the chord stays within 1/64 px of the true circle. The sine
  table is whole degrees times 65536 with linear interpolation, exact at multiples of 90 degrees, so
  the four corners of a rounded rectangle are mirror images to within one coverage level.

Strokes of a rounded rectangle use the CSS rule for the inner radius (`r - width`, not less than 0),
which is what makes a 1 px inside border on an aligned box exactly one hard pixel along the straight
parts. Lines are capsules (rectangle plus two half discs). A polyline draws one capsule per segment
into a coverage mask combined with `max`, then blends the mask once, so joints are round and a
translucent polyline is not darker where segments overlap.

Measured against analytic areas (`test_dui_paint.tg`): circle r = 20 within 0.12 %, r = 3.5 within
0.5 %, ellipse within 0.07 %, rounded rectangle within 0.03 %, triangle within 0.02 %. Pixel-aligned
rectangles and inside strokes are identical, pixel for pixel, to `UiFramebuffer.fill_rect` /
`round_rect` with radius 0.

### 4.2 Blending and the gamma decision

Straight-alpha source-over on the stored sRGB values, the formula of `UiFramebuffer.span`:
`c = (s*a + d*(255 - a) + 127) // 255`.

**Decision: no gamma correction, neither in blending nor in gradients.** The look to reproduce was
designed in CSS and in egui. Browsers composite and interpolate gradients on the encoded sRGB values
(unless a colour space is asked for), and egui's default pipeline does the same for its colours and
feathering. The application's tokens (a tint "at 0.16", a shadow "at 0.12") were chosen by eye under
that arithmetic; linear-light blending would render every tint and shadow lighter than designed and
make the gradient's midpoint differ from the browser's. It would also cost two table lookups per
channel per pixel. The known price is that thin dark-on-light anti-aliased edges look slightly
heavier than in a linear pipeline; that is equally true of the reference.

The destination is treated as opaque and written with alpha 255 by default (what `dui_raster` does).
`pt.dst_alpha = True` keeps a real destination alpha, for drawing on a transparent surface.

### 4.3 Linear gradient

CSS `linear-gradient` geometry: the gradient line passes through the centre of the box at the given
angle and has length `|W sin a| + |H cos a|`, so the corner colours are exactly the first and last
stop at any angle. Stops are interpolated on premultiplied values (a stop with alpha 0 does not
bleed its colour, as in CSS).

Implementation: the stops are baked into a table of 256 colours (1024 when the line is longer than
384 px, so adjacent pixels never skip a level); the table index is an affine function of the pixel
position in 12.20 fixed point, so the inner loop is one addition, one clamp and one lookup. A
90 degree gradient over 256 pixels gives exactly `value = x`; the 65 degree header gradient has the
exact start and end colours in its corners and `#c94d4f` in the centre.

### 4.4 Box shadow

CSS `box-shadow` semantics: the shadow shape is the box grown by `spread` (corner radius grows with
it; a square corner stays square; the CSS reduction applies when `r < spread`), moved by the offset,
and blurred with a Gaussian of standard deviation `blur / 2`.

Algorithm:

1. **Three box blurs plus a correction.** The Gaussian is approximated by three successive box
   blurs of odd widths, per axis. The widths are the widest of `(d, d, d)`, `(d, d, d+2)`,
   `(d, d+2, d+2)` whose total variance does not exceed `sigma^2`; the remaining variance is added
   by a 3-tap pass `(w, 1 - 2w, w)` (skipped when it is under about 3 %). So the variance is right
   for any blur, including small ones where integer box widths alone are far off (a blur of 3 px
   would otherwise be a blur of 2 or 4).
2. **Why box blurs.** Three boxes are the standard approximation (their convolution is a quadratic
   B-spline within about 3 % of the Gaussian), and a box blur is a sliding sum: cost per pixel
   independent of the radius, exact in integers. Sums are carried unnormalized through the three
   passes and divided once, so there is no accumulated rounding. A closed-form shadow (error
   function along the edges, a fitted formula in the corners) was rejected: it is exact only for
   square corners and visibly wrong for a radius comparable to the blur. A true Gaussian kernel
   costs `O(radius)` per pixel.
3. **Nine-slice reduction.** Along each axis the middle of a blurred box is constant over every
   column (row) further than the kernel reach from both ends. The mask is therefore built for a
   shortened box and the middle is repeated when it is painted. This is exact: the test compares it
   with the blur of the whole shape and finds zero differing pixels, with four different radii and
   at fractional positions. The cost of a shadow mask depends on blur and radius, not on the size of
   the box.
4. **Cache.** Masks are kept in the painter, keyed by radii, fractional offset, reduced size and
   kernel. Every button, card or tile with the same radius and shadow reuses one mask, at any size
   and position; a frame after the first builds none. (The whole preview sheet builds 18 masks.)
5. **Blend.** The mask is the alpha of a solid colour; rows that are equal are blended as runs.

Measured profile against the Gaussian (edge of a large box, percentage of full strength): blur
20 px gives 50 / 16.5 / 2.0 / 83.5 % at 0 / +1 sigma / +2 sigma / -1 sigma (ideal 50 / 15.9 / 2.3 /
84.1); blur 3 px gives 37.6 / 16.1 / 62.4 % at +0.5 px / +1.5 px / -0.5 px (ideal 37 / 15.9 / 63).
Total energy equals the area of the shape within 0.03 %. Left/right and top/bottom symmetry is
within one level.

Multi-layer shadows are repeated calls in the application's order (first layer underneath).
Blur is limited to 200 px (`DUI_PAINT_BLUR_MAX`).

## 5. Timings

Measured on the development machine with the compiler build this task was given, same scenes as
`bench_card` / `bench_gradient` in the test. They describe this painter only.

| Scene | `tigr run` | `tigr build` |
|---|---|---|
| 400 x 300 card (three-layer dialog shadow blur 1 / 12 / 40, fill, gradient header with rounded top corners, 2 px translucent border), first time (builds three shadow masks) | 870 - 920 ms | 14.4 ms |
| the same card again (masks from the cache) | 360 ms (shadow 262, body 99) | 4.2 ms |
| 1280 x 720 gradient, 65 degrees, opaque | 570 - 590 ms | 8.1 ms |
| for scale: 1280 x 720 opaque solid fill / translucent fill | 323 ms / 1785 ms | not measured |

Native figures are per repetition, from the wall time of 40 / 400 / 100 repetitions minus the same
program with none. Interpreter and native output are identical: the test prints the same 239 lines
in both modes (card checksum 543148684, gradient checksum 104873606), and the benchmark programs
print the same checksums.

Reading: under the interpreter a translucent pixel costs about 1.9 microseconds and an opaque
gradient pixel about 0.6, so the painter is usable for static pictures and tests there, not for
frames. Native speed is in the range a software-rendered desktop UI needs, provided frames repaint
only what changed.

## 6. Kit preview

`docs/kit_preview_light.png` and `docs/kit_preview_dark.png` show, in each palette: the header band
with the 65 / 115 degree gradient; five button kinds in four states, buttons with icons, icon
buttons; text fields (hint, hover border, focus border with halo and caret, search, numeric input);
switches (off, mid-animation, on, small); tri-state check box; segmented control; step slider,
progress bar, spinner; chips, badges, underline tabs; toasts; a settings card with the two-layer
shadow; dialog chrome (three-layer shadow, 2 px border, gradient header with rounded top corners,
footer buttons) and a context menu; five device tiles (live, hovered with the moving highlight,
selected with the glow, offline, task running); a status bar; and a strip of raw primitives
(gradient angles, line widths, arcs, polygon, strokes, the shadow ladder).

Regenerate: `tigr run example_kit.tg`, then convert the two PPMs to PNG (any tool; the PNGs here
were made with PowerShell and `System.Drawing`) and delete the PPMs.

Text is drawn by `dui_fonts_draw_text` with Segoe UI (Arial as fallback). If neither file can be
read, `kit_fonts_load` returns ids of 0 and every text call is skipped; the shapes still render.

What still looks wrong or is only a stand-in:

- **Icons are painted placeholders**, not the icon font: the gear reads as a sun, "copy" and "trash"
  are approximate. The real kit needs an icon font registered in `dui_fonts` or a path command.
- **Text has whole-pixel sizes and positions** only (a `dui_glyph` property): the application's
  13.5 px menu text and 12.5 px descriptions are drawn at 13 and 12. Small text is a little lighter
  and more widely spaced than DirectWrite's, having no hinting, kerning or sub-pixel positioning.
- **Light-palette shadows are faint** (`shadow_sm` is 6 - 8 % of a dark green on a pink canvas). That
  is the token, not the blur; the shadow ladder at the bottom right shows stronger ones.
- **Dark-palette shadows are nearly invisible** on the dark canvas, as in the application.
- **The moving highlight on a tile ring** is two flat strokes (edge colour, lighter core), not the
  application's fading comet. A fade along the path needs a gradient along a stroke, which the
  painter does not have.
- **Tile pictures** are a stand-in gradient with fake icons; real tiles need the image command.
- The focus halo is a flat 3 px ring (as the application paints it), not a blurred glow.

## 7. Proposed integration

### 7.1 No contract change needed for a first visible gain

`dui_raster.tg` can draw today's commands with the painter:

- `DUI_CMD_RECT` with `p1 > 0` (a rounded rectangle): `dui_paint_rrect` when `p2 == 0`,
  `dui_paint_rrect_stroke(..., p2 * 256, DUI_STROKE_INSIDE, ...)` otherwise. Corners become
  anti-aliased; aligned straight edges stay hard.
- `DUI_CMD_RECT` with `p1 == 0`: keep `fill_rect` (the painter gives the same pixels, the test
  proves it, and the plain loop is cheaper).
- `DUI_CMD_LINE`: `dui_paint_line` with butt caps for axis-aligned lines, round caps otherwise.

Dispatch: `UiFramebuffer` gains a field `paint: DuiPainter` (constructed in `__init__`);
`resize` calls `dui_paint_target(self.paint, w, h)`; `set_clip` also calls
`dui_paint_clip(self.paint, x, y, w, h)`; drawing is
`dui_paint_rrect(self.paint, self.pix, x * 256, y * 256, w * 256, h * 256, r * 256, color)`.
A painter held in a field and drawing into a field pixel list was checked in both `tigr run` and
`tigr build` (same checksum, and the same as drawing into `UiFramebuffer.pix` from outside).
Text stays with `dui_fonts_draw_text`; both write the same pixel format with the same blend.

### 7.2 New draw-command kinds

Additive, stride stays 8, unknown kinds are skipped and counted as today. Parameters that do not
fit in `p1` / `p2` go into a new side list, as TEXT uses `strs`:

```python
class UiDrawList:
    cmds: list[int]
    strs: list[str]
    ext: list[int]           # NEW: parameter blocks of the commands below; ext[0] is unused
```

Geometry of the NEW kinds is 24.8 fixed point (old kinds stay whole pixels): a 1.5 px border, a
switch knob in mid-animation and a ring grown by half its width need fractions.

| Kind | x, y, w, h | color | p1: offset into `ext` | p2 |
|---|---|---|---|---|
| `DUI_CMD_RRECT` | box | fill, or opacity when a gradient is given | `[tl, tr, br, bl]` | gradient block offset, 0 = solid |
| `DUI_CMD_RRECT_STROKE` | box | stroke | `[tl, tr, br, bl, width, align]` | gradient block offset, 0 = solid |
| `DUI_CMD_SHADOW` | the casting box | shadow colour | `[tl, tr, br, bl, dx, dy, blur, spread]` | flags; bit 0 = an opaque box of the same geometry follows |
| `DUI_CMD_ELLIPSE` | bounding box | fill or stroke | stroke width (a plain value, 0 = filled) | gradient block offset |
| `DUI_CMD_ARC` | `x, y` = centre, `w` = radius, `h` = stroke width | colour | `[a0, a1, cap]` | 0 |
| `DUI_CMD_SWEEP` | box of the rounded rectangle | colour | `[r, width, t0, t1, cap]` | 0 |
| `DUI_CMD_PATH` | bounding box (for culling) | colour | `[flags, width, n, x0, y0, ...]`; flags: bit 0 = filled polygon, bit 1 = closed polyline | 0 |

Gradient block: `[bx, by, bw, bh, deg, n, pos0, col0, ... pos(n-1), col(n-1)]`. It names its own box
because a gradient often spans a larger area than the shape it fills (the header gradient behind a
header that is clipped to rounded top corners).

This replaces three of the planned kinds in DESIGN.md 5.1 (`GRADIENT`, `SHADOW`, `PATH`) with
concrete records; `IMAGE_UV` and `TRIANGLES` are untouched. One `DUI_CMD_SHADOW` per layer keeps the
record flat; `Ui` emits a preset's layers in order.

`Ui` side (the kit will need these; names are suggestions): `ui.paint_rrect(rect, radii, color)`,
`ui.paint_stroke(rect, radii, width, align, color)`, `ui.paint_shadow(rect, radius, layers)`,
`ui.paint_gradient(rect, radii, deg, c0, c1)`, `ui.paint_arc(...)`, `ui.paint_path(...)`, each
appending one record. `dui_raster.dui_render` maps each kind to the function of the same name in
section 3; a GPU back end maps them to its own primitives.

### 7.3 Fields `UiStyle` should gain

`UiStyle` today has 14 colours, one radius, one border width and a few metrics. The kit reads about
a hundred tokens. `ViewphonePalette` in `dui_theme_viewphone.tg` is the exact list with the values
for both themes; the same fields should exist on `UiStyle` (or `UiStyle` should hold one such
object), so that a theme is data. Existing fields map as: `col_window` = canvas, `col_panel` =
panel, `col_text` = text, `col_text_dim` = muted, `col_widget` / `_hover` / `_active` = accent tint
0.16 / 0.24 / 0.32, `col_border` = line2, `col_accent` = accent, `col_field` = input, `col_select` =
accent tint 0.28, `col_tooltip` = modal, `radius_pt` = 4, `border_pt` = 1, `pad_x_pt` = 14,
`pad_y_pt` = 7, `spacing_pt` = 8, `slider_w_pt` = 160.

Fields to add (names as in `ViewphonePalette`, with the `col_` / `_pt` conventions of `UiStyle`):

- **Colours:** `col_accent_strong`, `col_accent_deep`, `col_accent_light`, `col_on_accent`,
  `col_surface`, `col_hover`, `col_tile`, `col_search`, `col_modal`, `col_line` (hairlines and card
  borders; `col_border` stays the control border), `col_menu_line`, `col_modal_border`, `col_text2`,
  `col_hint`, `col_label`, `col_icon`, `col_ok`, `col_warn`, `col_danger`, `col_danger2`,
  `col_control`.
- **State colours** (derived from the accent by the tint ladder; stored so a theme may override
  them): `col_ghost_hover` (0.08), `col_menu_hover` (0.10), `col_focus_halo` (0.14),
  `col_field_border_hover` (0.45), `col_danger_fill` (danger at 0.12), `col_danger_fill_hover`
  (0.20), `disabled_permille` (500), `disabled_menu_permille` (400). `col_focus` exists but is one
  colour; the look needs both the focus border (accent) and the halo.
- **Gradient:** `grad_head_a`, `grad_head_b`, `grad_head_deg`.
- **Tile ring:** `col_ring_running`, `col_sweep_control_edge`, `col_sweep_control_core`,
  `col_sweep_running_edge`, `col_sweep_running_core`, `col_control_glow`. (Application-specific;
  they may live in the application's own style object instead.)
- **Shadow presets** (`list[int]`, five ints per layer): `shadow_small`, `shadow_modal`,
  `shadow_popup`, `shadow_tile_hover`, `shadow_toast`, `shadow_knob`.
- **Radii:** `radius_check_pt` 3, `radius_tile_pt` 5, `radius_toast_pt` 6, `radius_modal_pt` 8,
  `radius_card_pt` 10, `radius_panel_pt` 12, `radius_pill_pt` 13.
- **Fractional widths** (24.8; `border_pt` is whole points and cannot say 1.5): `border_modal_fx`
  512, `border_select_fx` 384, `caret_fx` 384, `tab_underline_fx` 640; `focus_halo_pt` 3.
- **Control metrics:** `control_h_pt` 34, `icon_gap_pt` 6, `switch_w_pt` 40, `switch_h_pt` 22,
  `switch_small_w_pt` 30, `switch_small_h_pt` 17, `check_pt` 16, `seg_pad_pt` 28, `slider_h_pt` 20,
  `slider_track_pt` 4, `slider_knob_pt` 16, `slider_dot_pt` 5, `progress_h_pt` 6, `menu_row_h_pt`
  30, `menu_min_w_pt` 180, `menu_margin_pt` 6, `modal_header_h_pt` 50, `modal_pad_x_pt` 20,
  `modal_pad_top_pt` 8, `modal_pad_bottom_pt` 18, `footer_gap_pt` 10, `toast_max_w_pt` 460,
  `toast_bar_pt` 4, `status_h_pt` 34.
- **Text roles:** `font_bold_id`, `font_mono_id`, `font_icon_id`; `font_heading_pt` 20,
  `font_button_pt` 14, `font_small_pt` 12, `font_mono_pt` 13, `font_menu_fx` 13.5 px,
  `font_desc_fx` 12.5 px, `line_height_permille` 1450. (`font_id` / `font_pt` stay the body role.)
- **Animation:** `anim_fast_ms` 150, `anim_fade_ms` 180, `anim_ms` 200, `anim_slide_ms` 220,
  `anim_slow_ms` 400, `sweep_fast_ms` 1600, `sweep_slow_ms` 2400, `spinner_deg_per_s` 344,
  `toast_ms` 4000, `toast_error_ms` 8000.

## 8. Limits and what is not done

- No inset shadows, no radial or conic gradients, no gradient along a stroke, no dashed strokes, no
  Bezier curves (a path is straight segments and circular arcs), no image drawing.
- A shadow is one solid colour; blur at most 200 px.
- One clip rectangle; no rounded clip. A shape clipped to rounded corners is drawn as that shape
  filled with the content's paint (how the header gradient gets rounded top corners), which works
  for solid colours and gradients but not for clipping child content.
- Circle and ellipse strokes are centred on the outline. An elliptical stroke is the area between
  the ellipses with radii plus and minus half the width: exact for circles, slightly uneven in
  width around a very flat ellipse.
- The fill rule is the clamped winding area described in 4.1: self-intersecting outlines follow it,
  not even-odd.
- Mirror symmetry of curved shapes is within one coverage level, not exact.
- Gradient colours come from a table of 256 or 1024 entries: a gradient between distant colours
  over more than about 1000 px shows steps of one level.
- The shadow cache is bounded (4 million mask values) and is emptied when full; it has no finer
  eviction.
- Not measured: memory use; very large surfaces; behaviour at scale factors other than 100 % (the
  painter takes any 24.8 geometry, but the preview is drawn at 100 % only).

## 9. Compiler notes

- **New gap:** the result of `os.getenv(...)` cannot be used (`error[E0390]: the type of this code
  could not be determined by this SDK version` when it is compared with a string). Repro:
  `repros/paint_os_getenv_untyped.tg`. Effect: `example_kit.tg` writes into the current directory.
- Known gap #47 met again (a call in a later argument while a list field is borrowed): the theme
  binds every computed colour to a local before `_vp_layer(p.sh_small, ...)`.
- `fs.write_bytes` was rejected by the compiler build at the start of this task (E0390, "planned for
  G2") and is accepted by the build present at the end, in both modes; `example_kit.tg` uses it.
- `time.*` is not available natively, so native timings are taken from outside the process.
