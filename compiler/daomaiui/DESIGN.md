# DaomaiUI design

Task ONO-0384. Status: design draft plus a working headless slice (2026-12-02).
The decision this document implements is ADR-0019; nothing here reopens it.

What exists today and is tested: the contract types, the `Ui` context (frame lifecycle, identity,
hover/active/focus, layout, clip), the widgets `label`, `button`, `checkbox`, `separator`,
`collapsing`, a software rasterizer with a built-in bitmap font, and two headless test scripts.
Everything else in this document is a plan. Each section says which is which.

Update ONO-0387 (2026-12-02): the headless core now also has scroll areas, a single-line text
field (with its state machine in `dui_textedit.tg`), `slider`, `radio`, `progress`, `small_button`,
`text_button`, `spacing`, `indent`, a draggable `window` and `tooltip`. Paragraphs and table rows
changed by that task are marked **[ONO-0387]**; they record contract details the implementation
fixed, not a redesign.

Update ONO-0390 (2026-12-02): TrueType text is wired into the core and the rasterizer through a
font registry (`dui_fonts.tg`); text layout T2 exists (`dui_textlayout.tg`: wrapping, alignment,
ellipsis; `label_wrap`, `label_fit`, multi-line `label`); layers exist (5.3: windows in a stacking
order with click-to-front, popups, tooltips), with `combo`, `begin_menu`/`menu_item`, free popups,
`selectable` and a window close button built on them; double clicks and a drag threshold exist.
Paragraphs and table rows changed by that task are marked **[ONO-0390]**.

Update ONO-0396 (2026-12-02): the first real window exists. `dui_win32.tg` is the Windows back end
(a registered window class with a Tigr window procedure, message translation into `UiInput`, GDI
presentation, cursor, clipboard, IME position, DPI scale, blocking waits), `demo_win32.tg` is an
application on top of it with a self-test mode, and `tigr build` compiles the whole core natively.
What the implementation fixed or found is in 7.1, 7.2, 7.6 and 11, marked **[ONO-0396]**; measured
frame times are in 7.2.

Update ONO-0401 (2026-12-02): the interaction layer exists. The response of a widget is complete
(three buttons, double click, drag start / delta / total / release, pointer position, focus
changes), `interact` / `area` are the public primitive with defined arbitration between a
draggable area and its children, and on top of them there are disabled scopes, cursor requests,
integer animation helpers (`dui_anim.tg`) that request a repaint only while something moves,
context menus, tooltips with their own delay, modals, a rubber-band selection helper and an
overlay layer. The rules are in 3.2 and 3.4, the helpers in the new section 3.10, the layers in
5.3, the Windows side in 7.2; all marked **[ONO-0401]**.

Contents

1. Principles
2. Module map
3. Public API (core)
4. Input contract
5. Output contract
6. Renderer
7. Back-end interface and the four targets
8. Text input (IME) and accessibility
9. `tigr-android` outline
10. Roadmap
11. Compiler limits met and how the design absorbs them
12. Open questions and recommendations

---

## 1. Principles

1. **Three layers, one direction of data.** Back end → `UiInput` → core → `UiDrawList` → renderer
   → pixels → back end. The core also fills a `UiOutput` with requests for the back end. The core
   never calls a platform API and never sees a pixel.
2. **The contract is plain data.** Ints, bools, strs and flat lists of them. No object graph crosses
   the boundary, so the contract does not depend on any compiler feature that is still moving, it can
   be recorded and replayed, and tests can assert on it directly.
3. **Immediate mode.** The application describes its interface every frame and reads results from the
   calls it makes. The toolkit keeps only what must outlive a frame, keyed by widget identity.
4. **Everything is testable without a window.** A test builds a `UiInput` by hand, runs frames and
   asserts on responses, on the draw list, or on rasterized pixels. This is the main development loop
   until back ends exist, and stays the regression suite afterwards.
5. **Pure Tigr.** No Rust, no C shim. Only operating-system calls are foreign.

### What is taken from egui, and what is not

| egui | DaomaiUI | Note |
|---|---|---|
| `Context` + `Ui` | one class `Ui` | egui splits the shared context from a per-region `Ui` handed to closures. Tigr has no closures as values, so regions are `begin_x()`/`end_x()` pairs on one object. |
| `RawInput` | `UiInput` | same role: screen size, scale, time, modifiers, event list |
| `FullOutput` / `PlatformOutput` | `ui.draw` + `ui.out` (`UiOutput`) | cursor, clipboard, IME rectangle, repaint delay |
| `Response` | `ui.last` (`UiResponse`) + the widget's return value | see 3.2 |
| `Id` (hash of a source chained on the parent) | same; label syntax `##` / `###` from Dear ImGui | 3.3 |
| `Memory` (focus, per-id data) | fields of `Ui` + `mem_get`/`mem_set` | 3.5 |
| `Shape` list, then `tessellate` → `ClippedPrimitive` (triangle meshes) | `UiDrawList` of shapes; no tessellation in the contract | A software rasterizer and an HTML canvas consume shapes directly. A GPU renderer turns them into instance records shaded analytically, behind the same contract (6.4; **[ONO-0486]** no tessellation step). |
| `egui-winit` (platform) / `egui-wgpu`, `egui_glow` (renderers) / `eframe` (glue) | back-end files / renderer files / a ten-line main loop | same split as Dear ImGui's platform back ends vs renderer back ends |
| interaction resolved from the previous frame's widget rectangles | same | 3.4 |

Ideas only; no code was copied.

---

## 2. Module map

All files live in one directory. User modules can only be imported as `from X import a, b` and all
modules of a program share one top-level namespace (`../IMPORT_HYGIENE.md`), so every top-level name
carries a prefix: classes `Ui…`, functions `dui_…`, constants `DUI_…`, private helpers `_dui_…`.
Importing any module runs nothing.

### Core (pure Tigr, no platform dependence)

| File | Owns | State |
|---|---|---|
| `dui_types.tg` | The contract: `UiInput`, `UiDrawList`, `UiOutput`, `UiResponse`, all `DUI_EV_*`, `DUI_KEY_*`, `DUI_MOD_*`, `DUI_CMD_*`, `DUI_CURSOR_*` constants | exists |
| `dui_text.tg` | Identity hashing, label parsing (`##`, `###`), font handles, text metrics | exists; **[ONO-0390]** metrics dispatch on the handle's font id: 0 = built-in font, >= 1 = a TrueType face in the registry |
| `dui_fonts.tg` | **[ONO-0390]** Font registry: font id → loaded `DuiFace` (ids 1..4), handle construction, metrics and drawing by handle. Imported by the core (through `dui_text.tg`, to measure) and by the renderer (to draw); the core does not import the renderer | exists |
| `dui_textlayout.tg` | **[ONO-0390]** Text layout T2: `dui_text_wrap`, `dui_text_ellipsis`, `dui_text_align_x`, `dui_text_split_lines`, `DUI_ALIGN_*` | exists |
| `dui_style.tg` | `UiStyle`: metrics in points, colors; dark and light presets | exists |
| `dui_ui.tg` | `Ui`: frame lifecycle, event resolution, hover/active/focus, id stack, layout stack, clip stack, retained store, and the built-in widgets | exists (**[ONO-0387]** 11 widgets, scroll areas, windows, tooltips; **[ONO-0390]** layers, popups, `combo`, menus, `selectable`, wrapped labels, gestures) |
| `dui_inspect.tg` | **Frame inspection adapter**: flat semantic node snapshots for immediate-mode UIs (id, type, parent, bounds, state, style, layer and hit metadata), plus lookup and layered hit testing | exists |
| `dui_debug_adapter.tg` | Debug-only tool, capability, request/result and node/tree schema for a host MCP adapter; no transport or socket | schema exists; provider integration is debug-only |
| `dui_debug_bridge.tg` | Debug-only app-side command bridge: authenticated line commands, tree/pick responses and `UiInput` event injection | debug adapter prototype |
| `dui_debug_overlay.tg` | Debug-only picked-node outline with configurable color, radius, width and padding | exists |
| `dui_textedit.tg` | Text-edit state machine `UiTextEdit`: caret, selection, undo, clipboard requests; no drawing | **[ONO-0387]** exists (single line; no preedit yet) |
| `dui_scroll.tg` | Scroll-area arithmetic (offset clamping, bar geometry) | **[ONO-0387]** exists (no inertia yet) |
| `dui_anim.tg` | **[ONO-0401]** Animation arithmetic, pure functions over ints (permille): `dui_ease` (six curves), `dui_lerp`, `dui_progress`, `dui_lerp_color`, `dui_color_alpha`, `dui_clamp`. The state (which id is moving) is in `Ui` (3.10) | exists |
| `dui_theme_viewphone.tg` | **[ONO-0403]** The ViewPhone palettes (`dui_viewphone_palette_light/_dark`) and complete styles `dui_viewphone_light()` / `dui_viewphone_dark()` (3.7) | exists |
| `dui_kit.tg` | **[ONO-0403]** The ViewPhone widget kit: `dk_*` free functions over `ui: Ui` (3.11) | exists |
| `dui_fx.tg` | **[ONO-0444]** Motion and effects, `dfx_*` free functions (3.13): 48 easing curves + cubic-bezier + steps (16.16), transitions, keyframe timing, springs, timelines, the transform stack (`dfx_transform_begin / _end`), opacity / colourise groups, drop shadow, glow, press-scale, hover-lift, ripple, pulse, shake, bounce, shimmer, enter / leave | exists |
| `dui_css.tg` | **[ONO-0444]** Style sheets, `dss_*` free functions (3.13): CSS / QSS subset parser with positions in its errors, cascade, cached computed styles, transitions between them, `@keyframes`, the styled box (`dss_begin`, `dss_box_begin / _end`), and `dss_button`, `dss_toggle`, `dss_card_*`, `dss_label` drawn from a sheet alone | exists |
| `dui_a11y.tg` | Accessibility tree built during the frame | planned (phase 6) |

The built-in widgets are methods of `Ui`, in one file, because a subclass does not inherit its base
class's fields yet (`repros/e0351_inherited_fields.tg`), so the class cannot be extended across
files. To keep `dui_ui.tg` from growing without bound, the algorithmic part of each large widget
(text editing, scrolling) lives in its own module as functions over plain state, and the `Ui` method
is a thin wrapper. Third-party widgets are free functions that take `ui: Ui` and use the same public
primitives the built-ins use (`make_id`, `allocate`, `interact`, `ui.draw.*`).

### Renderer

| File | Owns | State |
|---|---|---|
| `dui_image.tg` | **[ONO-0407]** `UiImages` registry (register / update / free, versions) and the image sampler (nearest, bilinear, rounded corners through the painter's coverage) (6.5) | exists |
| `dui_damage.tg` | **[ONO-0407]** Damage between two draw lists, rectangle merging, `UiRepaint` (dirty-rectangle repaint with a debug full-repaint comparison) (6.6) | exists |
| `dui_raster.tg` | `UiFramebuffer`, `dui_render(fb, draw)`, PPM dump | exists (**[ONO-0407]** images via `dui_render_images`, region repaint `dui_render_region`, command bounds `dui_cmd_bounds`; **[ONO-0403]** rounded rectangles, diagonal lines and the painter kinds 6..12 anti-aliased through `dui_paint`); **[ONO-0390]** TEXT commands with font id >= 1 are drawn anti-aliased through `dui_fonts` |
| `dui_paint.tg` | **[ONO-0402]** Anti-aliased painter (`DuiPainter`, exact-area coverage, 24.8 fixed point): rounded rectangles with per-corner radii, strokes, shadows (cached masks), ellipses, arcs, sweeps, paths, gradients (`PAINT_NOTES.md`). **[ONO-0403]** Wired into `dui_render` (6.1) | exists |
| `dui_font5x7.tg` | Built-in 5x7 bitmap font, ASCII 32..126 | exists |
| `dui_ttf.tg` | **[ONO-0390]** (name corrected) TrueType parsing, glyph outlines, metrics, kerning | exists (ONO-0388; see `TEXT_NOTES.md`) |
| `dui_glyph.tg` | **[ONO-0390]** (name corrected) Outline → coverage bitmap, glyph cache, single-line drawing and measuring (`DuiFace`) | exists (ONO-0388) |
| `dui_ttf_testfont.tg` | A 468-byte TrueType font built in memory, for tests with exact metrics | exists (ONO-0388) |
| `dui_tess.tg` | ~~Shapes → triangle meshes for GPU renderers~~ | **[ONO-0486]** dropped: GPU renderers shade instance records analytically (6.4) |
| `dui_render_gpu.tg`, `dui_atlas.tg` | **[ONO-0486]** Draw list → 96-byte instance records and batches; atlas pages for glyphs, masks, images and gradient ramps. Pure Tigr (6.4, `docs/gpu_renderer_design.md`) | planned (phase 7) |
| `dui_gpu_d3d11.tg`, `dui_gpu_gles.tg` (names corrected from `dui_render_d3d11.tg`, `dui_render_gl.tg`) | **[ONO-0486]** The device interface `UiGpuDevice` and the UI shader per graphics API, over the binding libraries `tigr-d3d11` / `tigr-gles` | planned (phase 7) |

### Back ends (one thin file per platform; the only files with `@extern`)

| File | Target | State |
|---|---|---|
| `example_headless.tg` (pattern) | none: synthetic input, PPM out | exists |
| `dui_win32.tg` | Windows | **[ONO-0396]** exists (7.2); the name planned here was `dui_backend_win32.tg` |
| `dui_backend_x11.tg`, `dui_backend_wayland.tg` | Linux | planned (phase 5) |
| `dui_backend_android.tg` | Android | planned (phase 8) |
| `dui_backend_web.tg` + `dui_web.js` | Web | planned (phase 9) |

### Tests and legacy

| File | Purpose |
|---|---|
| `test_dui_core.tg` | 125 checks: identity, draw list, layout, hover/press/click, touch tap, checkbox, keyboard focus, retained state, id clashes, DPI scale, clip |
| `test_dui_raster.tg` | 70 checks: rect, clip, alpha blend, rounded rect, outline, line, font, full pipeline pixels |
| `test_dui_textedit.tg` | **[ONO-0387]** 133 checks: the text-edit state machine alone (typing, caret, Vietnamese code points, selection, clipboard requests, undo/redo, `max_len`) and the scroll arithmetic |
| `test_dui_widgets.tg` | **[ONO-0387]** 306 checks: multi-frame synthetic input through `Ui` for text field, slider, radio, progress, small/text button, indent, scroll area, window, tooltip; pixels of the new widgets |
| `test_dui_ttf.tg`, `test_dui_glyph.tg` | (ONO-0388) 123 and 120 checks: the TrueType parser and the glyph rasterizer; the Arial parts are skipped when the font file is absent |
| `test_dui_fonts.tg` | **[ONO-0390]** 183 checks (153 without Arial): text layout with the built-in font, the label variants, the font registry and TrueType metrics with the in-memory test font (exact numbers and pixels), a text field with TrueType metrics, then Vietnamese through Arial read from `C:\Windows\Fonts` (skipped with a message when absent) |
| `test_dui_layers.tg` | **[ONO-0390]** 204 checks: layer order of draw commands and hit rectangles, window stacking and click-to-front, close button, combo, menus, free popup, double click, drag threshold, word selection, drag-scrolling, wheel under a covering window; a few rasterized pixels |
| `example_widgets.tg` | **[ONO-0387]** Every widget on one surface, driven headless, writes `example_widgets.ppm` |
| `example_ttf.tg` | **[ONO-0390]** Vietnamese TrueType text in a text field, an open combo, wrapped/centred/cut labels and two overlapping windows; writes `example_ttf.ppm` (picture kept as `docs/widgets_ttf.png`) |
| `example_headless.tg` | The example app of 3.9, run headless, writes `example_headless.ppm` |
| `test_dui_interact.tg` | **[ONO-0401]** 379 checks: the interaction layer (3.10). Secondary / middle / double click, press on A released on B, modifiers, drag start / per-frame delta / total / release, focus gained and lost, arbitration between a draggable area and its children (and across layers), modals, Escape routing, disabled scopes, cursor requests, context menus, tooltips with their own delay, the rubber band, a pressed widget that disappears, the wheel passing through an area that cannot scroll, raw key / wheel access, the overlay layer. Also passes when built natively |
| `test_dui_anim.tg` | **[ONO-0401]** 123 checks: the functions of `dui_anim` (exact values, monotonic curves) and `Ui.animate_bool` / `animate_value` against the injected clock: exact values, repaint requested only while moving, state of unused ids reclaimed. Also passes when built natively |
| `test_dui_win32.tg` | **[ONO-0396]** 125 checks under `tigr run`: the pure part of the Win32 back end (window message → `UiInput` translation: mouse, wheel, keys, auto-repeat, `WM_CHAR` with surrogate pairs and Ctrl chords, focus and capture loss; key table; DPI and wheel arithmetic). **[ONO-0401]** 167 checks: also Shift / Ctrl taken from a mouse message's wParam and the `DUI_CURSOR_*` → stock cursor table |
| `demo_win32.tg` | **[ONO-0396]** The demo application in a real window (native build only). `demo_win32.exe --selftest` drives it with posted window messages and checks state, pixels read back from the window, and timing; exit status 0 / 1. **[ONO-0401]** It has a second column for the interaction layer (tile grid, animated switch, disabled group, drag pad, context menu, modal) and its self-test has 86 checks, 40 of them for that column |
| `test_dui_kit.tg` | **[ONO-0403]** 67 checks under `tigr run`: every kit widget driven by synthetic input under the ViewPhone styles (clicks, disabled, hover fade, typing, stepper keys, switch / segmented / progress animations settling, tile hover and running ring, card measuring, spinner only while shown, dialog close button, menu row, toast timing, idle = no repaint) and pixels per widget |
| `demo_kit_win32.tg`, `run_kit_win32_tests.ps1` | **[ONO-0403]** The kit live in a 1280 x 720 window, both palettes. `--selftest`: 46 checks through posted window messages, pictures `docs/kit_live_light.png` / `kit_live_dark.png`, frame times (3.11) |
| `test_dui_image.tg` | **[ONO-0407]** The image registry and sampler (6.5): exact 1:1 and 2x nearest, sub-rectangles, clipping, opacity, tint, translucent pixels, bilinear within tolerance, rounded image == rounded rectangle, version stamping, `Ui` emitters and culling |
| `test_dui_damage.tg` | **[ONO-0407]** Damage computation and rectangle merging, then scripted sequences (hover, typing, popup open / close, scrolling, window drag, animation, one image updating) with the full-repaint comparison on: 0 pixels differ |
| `test_dui_inspect.tg` | Frame metadata, parent scopes, stable-id lookup, state/style retention, and topmost layered hit testing |
| `test_dui_ui_inspect.tg` | Debug-feature integration: built-in widgets, CSS/kit semantic types, automatic frame recording and duplicate-id preservation |
| `mcp/` | Stdio framing boundary and JSON-RPC envelope helpers for the host-side MCP transport | prototype; app bridge contract tested |
| `test_dui_grid.tg` | **[ONO-0407]** Virtualized grid / list (3.12): range maths, scrollbar range, wheel, Page Up / Down, Up, Home, End, click on an item, stable ids, a rubber band across scrolling, the one-column list |
| `demo_wall_win32.tg`, `run_wall_win32_tests.ps1` | **[ONO-0407]** 1,000 device tiles with live images in a 1280 x 720 window (40 at 5 fps, a large view at 30 fps), dirty rectangles. `--selftest`: 24 checks through posted window messages, the full-vs-dirty measurements of 6.6, picture `docs/wall_demo.png` |
| `test_dui_fx.tg` | **[ONO-0444]** 311 checks: every easing curve (end points, midpoints, monotonic where it must be, closed forms), cubic-bezier and steps, keyframe timing with loops, directions and fill modes, transitions and their interruption, the spring (overshoot, exact settling, frame-rate independence), timelines, matrices, nested transforms, hit-testing through scale and rotation, rasterizing through a transform (a whole-pixel translation is pixel-identical), dirty rectangles under a transform (0 pixels differ), effects and every ready-made motion with its "idle asks for no frame" |
| `test_dui_css.tg` | **[ONO-0444]** 641 checks: the parser on valid and broken sheets (messages with line and column; 63 malformed sheets do not crash), selectors, specificity, order, `!important`, descendant scopes, variables, the cache (nothing computed or allocated on a repeat), every property and colour form, lengths through the `Ui` scale, transitions (interruption, delay, the new style decides, solid to gradient, shadow lists), `@keyframes` (loops, fill modes, direction, pause, implicit end points), `dss_button` / `dss_toggle` / `dss_card` by pixels and input, the ten-line contract of 3.13 as printed, idle = no frame. Also passes when built natively |
| `example_css.tg`, `run_css_example.ps1` | **[ONO-0444]** Eighteen differently styled and animated buttons, a card that lifts, a ripple, keyframe loaders and a spring switch from one sheet, played by a scripted pointer; six frames and the contact sheet `docs/css_motion.png` |
| `bench_css.tg`, `bench_css_win32.tg`, `bench_css_body.tg` | **[ONO-0444]** The measurements of 3.13 (200 styled buttons idle and animating; the blur probe), under the interpreter and natively |
| `run_win32_tests.ps1` | **[ONO-0396]** Runs `test_dui_win32.tg`, builds the demo, runs its self-test with a time limit, converts its pictures to PNG (`docs/win32_demo.png`) |
| `immediate_button.tg`, `test_immediate_button.tg` | The original single-widget proof. Unchanged; still imported by `../all_libs_smoke.tg`. Superseded by `Ui.button`; to be removed once the smoke test imports `dui_ui` instead (question Q8). |
| `repros/*.tg` | Minimal reproductions of compiler limits met (section 11) |
| `rust-module/` | Out of scope (zero-Rust rule); not used by anything here |

---

## 3. Public API (core)

### 3.1 Frame lifecycle

```python
ui = Ui()                     # once; holds all retained state
inp = UiInput()               # owned by the back end

# every frame:
ui.begin_frame(inp)           # consume the input batch, resolve pointer/keyboard, clear outputs
...widget calls...
ui.end_frame()                # finish: repaint request, wants_pointer/keyboard, balance checks
inp.frame_done()              # back end drops the consumed events
# now valid until the next begin_frame:
#   ui.draw   (UiDrawList)  -> renderer
#   ui.out    (UiOutput)    -> back end
```

`begin_frame` asserts it is not nested; `end_frame` asserts that every `begin_row`, `push_id` and
`push_clip` was closed. A frame with no input is legal and cheap; a back end runs one when
`ui.out.repaint_after_ms` says so, when input arrives, or when the application's own data changed.

The first frame has no previous layout to resolve the pointer against, so it always requests a
repaint (`repaint_after_ms == 0`). The same happens on any frame whose set of interactive rectangles
differs from the previous frame's. A static interface settles to `DUI_REPAINT_NEVER` on the second
frame, and the back end can then sleep until the next event.

### 3.2 Widgets and their response

Every widget call does four things: computes its id, asks the layout for a rectangle, computes its
interaction for this frame, and appends its draw commands.

```python
ui.label("Ready")                             # static text
if ui.button("Save"):                         # True on the frame it is clicked
    save()
dark = ui.checkbox("Dark theme", dark)        # pass the value in, store the value returned
if ui.last.changed:                           # full response of the most recent widget
    apply_theme(dark)
ui.separator()
if ui.collapsing("Advanced"):                 # open/closed state kept by the toolkit
    ui.label("...")
```

Rules, fixed for every present and future widget:

- **Return value = the thing an application almost always wants.** A button returns `clicked`. A
  widget that edits a value takes the current value and returns the new one
  (`v = ui.slider("Volume", v, 0, 100)`, `name = ui.text_edit("Name", name)`), because Tigr has no
  reference to a `bool`/`int`/`str` variable. A container returns whether its content should be
  submitted.
- **Everything else is in `ui.last`**, a `UiResponse` valid until the next widget call:

  ```python
  class UiResponse:
      id: int
      x: int; y: int; w: int; h: int      # the rectangle the widget occupied, pixels
      hovered: bool
      pressed: bool      # primary button held and the press began on this widget
      clicked: bool      # press and release on it, or Enter/Space while focused
      changed: bool      # the widget changed the value it edits, this frame
      focused: bool      # has keyboard focus
  ```

  **[ONO-0387]** Added: `submitted: bool` (a text field: Enter was pressed in it this frame).
  **[ONO-0390]** Added: `double_clicked: bool` (the press that began this frame was the second of a
  double click on this widget) and `dragged: bool` (it owns the press and the pointer has moved
  past the drag threshold). Planned additions as widgets need them: `secondary_clicked`,
  `drag_dx`, `drag_dy`, `lost_focus`.
  **[ONO-0401]** The response is complete now (all of these are plain fields of `ui.last`, valid
  until the next widget call; the fields of one frame are consistent with each other):

  | Field | True / set when |
  |---|---|
  | `enabled` | the widget is not inside a disabled scope |
  | `contains_pointer` | the pointer is over the widget's visible rectangle and nothing nearer the viewer covers it; unlike `hovered` it stays True while another widget owns a press and for a disabled widget (tooltips, drop targets) |
  | `rel_x`, `rel_y` | pointer position relative to the widget's top-left corner, pixels (any frame the pointer is present) |
  | `press_began` | the primary button went down on it in this frame's events |
  | `released` | the press it owned ended in this frame (clicked or not) |
  | `secondary_clicked`, `middle_clicked` | that button was pressed and released on it; they never set `clicked` or `pressed` |
  | `double_clicked` | as before; the distance limit is now `style.double_click_dist_pt` |
  | `drag_started` | its press became a drag in this frame |
  | `dragged` | it owns a press that is a drag (also True on the frame of `drag_started`) |
  | `drag_released` | the drag ended in this frame; `dragged` is False then |
  | `drag_dx`, `drag_dy` | pointer travel since the previous frame of the drag (the first frame: since the press), valid with `dragged` or `drag_released`; the deltas of a drag add up to its total |
  | `drag_total_x`, `drag_total_y` | pointer position minus press position |
  | `gained_focus`, `lost_focus` | the keyboard focus arrived at / left this widget since it was last submitted |

  Modifier state for click handling: `ui.mod_ctrl()`, `ui.mod_shift()`, `ui.mod_alt()` (the state
  at the end of the frame's event batch, that is, during the click being reported).

**[ONO-0387]** Widgets that exist beyond the five above, with the signatures the rules give them
(no parameter defaults, so every argument is explicit):

```python
name = ui.text_edit("Name", name)             # ui.last.changed / ui.last.submitted; "##id" = no label
vol  = ui.slider("Volume", vol, 0, 100)       # int, inclusive range; drag, or arrows/Page/Home/End when focused
mode = ui.radio("Small", mode, 0)             # returns 0 when clicked, else `mode`
mode = ui.radio("Large", mode, 1)
ui.progress(done, total)                      # not interactive; shows the percentage
if ui.small_button("x"): ...                  # tight padding
if ui.text_button("More..."): ...             # no frame, accent text, underlined on hover
ui.tooltip("Writes the file")                 # for the widget submitted just before; True while shown
ui.set_next_width(120)                        # points; next text_edit / slider / progress only
ui.set_next_width_fill()
```

`text_edit`, `slider` and `progress` take their width from `style.edit_w_pt` / `style.slider_w_pt`
unless `set_next_width` precedes them; the label of `text_edit` and `slider` is drawn to the right
of the control and `ui.last` is the control's rectangle, not the label's. A value-editing widget
that paints siblings from the same value (`radio`) requests one repaint when it changes it, because
the siblings submitted earlier in the frame were painted with the old value.

**[ONO-0390]** Widgets added by that task, same rules:

```python
ui.label("line one\nline two")                # "\n" starts a new line (never wrapped)
ui.label_wrap(text, DUI_ALIGN_LEFT)           # paragraph wrapped to the width left in the layout
ui.label_fit(text, DUI_ALIGN_RIGHT)           # one line, cut with "..." when too long
if ui.selectable("Item", is_selected): ...    # full-width clickable row; True when clicked
mode = ui.combo("Mode", mode, names)          # drop-down over a list[str]; returns the new index
if ui.begin_menu("File"):                     # a button with a popup under it; True while open
    if ui.menu_item("Open"): ...              # selectable that also closes the popup
    ui.end_menu()                             # only when begin_menu returned True
if ui.button("More"): ui.open_popup("more")   # free popup, anchored under ui.last
if ui.begin_popup("more"):                    # True while open
    ...any widgets...
    ui.end_popup()                            # only when begin_popup returned True
show = ui.begin_window_closable("Tools", show, 40, 40, 200, 0)   # close button; see 3.6
```

- `label_wrap` / `label_fit` take their width from `set_next_width` when it precedes them, else
  from `available_width()`. A left-aligned block reports its widest line as `ui.last.w`; a centred
  or right-aligned one reports the whole width. Each line is one TEXT command.
- `combo`: the box is `style.slider_w_pt` wide unless `set_next_width` precedes it, the label is
  drawn to its right and `ui.last` is the box. Click or Enter/Space opens and closes the list;
  with focus and the list closed, Up/Down step through the items; an index outside the list shows
  an empty box and is clamped by the first key. The item shown is cut with "..." to fit.
- Popups follow the Dear ImGui convention (`end_*` only after a True `begin_*`), unlike windows
  (`end_window` always). One popup is open at a time. It closes on a press outside it, on Escape,
  by `close_popup()`, by a `menu_item`, or when it is not submitted for a frame. A press that
  closes a popup is otherwise an ordinary press (it reaches what is under the pointer), except
  that the click that follows on the popup's own button does not reopen it. While a menu is open,
  hovering another `begin_menu` button switches to it (for one frame both are painted).
- `selectable` rows in a vertical layout touch: no spacing between consecutive rows. A row is as
  wide as the layout allows, so a popup sized to its content never shrinks below the widest row
  it has shown.

Why not return a `UiResponse` object as egui does (`ui.button("Save").clicked()`): a class instance
returned by a call cannot be used as a temporary today (`repros/e0406_method_result_temporary.tg`),
so that style would force two lines per widget. `if ui.button("Save"):` is the form ADR-0019 itself
shows, it works today, and it stays source-compatible if widgets later return an object with
`__bool__` (question Q1).

Planned widget set, in order: `text_edit`, `slider`, `radio`, `scroll area`, `combo`/popup,
`progress`, `image`, `tooltip`, `selectable`/list, `tabs`, `menu`, `window`/panel, `table`,
`drag value`, `color picker`, `tree`.

### 3.3 Widget identity

An id is a 32-bit FNV-1a hash, never 0. `0` means "no widget" and `-1` means "the press landed on no
widget".

```
id = fnv1a(seed = top of the id stack (0 at top level), bytes = id part of the label)
```

Label syntax (same convention as Dear ImGui, so it is already familiar):

| Label | Shown | Hashed |
|---|---|---|
| `"Save"` | `Save` | `Save` |
| `"Save##row3"` | `Save` | `Save##row3` (same text, different id) |
| `"Count 7###cnt"` | `Count 7` | `cnt` (text may change, id stays) |

The id stack scopes repeated content:

```python
i = 0
while i < len(rows):
    ui.push_id_int(i)             # or ui.push_id_str(rows_key[i])
    if ui.button("Delete"):       # a different id on every row
        ...
    ui.pop_id()
    i += 1
```

Containers that take a label (`collapsing`, later `window`, `scroll area`, `tabs`) will push their
own id for their content, so two panels can both contain a `"Save"` button.

Two interactive widgets with the same id in one frame are an application bug. The core counts them
in `ui.id_clashes`; a debug overlay that outlines them is planned. (egui does the same: it paints a
warning on id clashes.)

Ids are derived from labels, not from call sites or creation order, so they are stable when widgets
appear and disappear. That is what lets retained state (3.5), focus and accessibility nodes
(section 8) survive across frames.

### 3.4 Interaction model

Pointer and keyboard events are resolved **in `begin_frame`, against the rectangles the interactive
widgets registered during the previous frame** (`prev_hits`: id, clipped rectangle, sense flags; in
paint order, so the last match is the top-most). This is the approach egui uses, chosen over "decide
while the widget runs" for three reasons: overlapping widgets resolve to the top-most one; a press
is assigned to exactly one widget before any widget code runs; and a touch tap whose down and up
arrive in the same frame, at a position never hovered before, still clicks.

State kept across frames:

| Field | Meaning |
|---|---|
| `hot_id` | interactive widget under the pointer |
| `active_id` | widget that owns the press in progress; `-1` if the press began on no widget |
| `focus_id` | widget with keyboard focus |
| `clicked_id` | widget whose click completed in this frame's event batch |

Rules (all covered by `test_dui_core.tg`):

- **Press** (primary button down): `active_id` = the clickable widget under the pointer, else `-1`.
  Focus moves to it if it is focusable, otherwise focus is cleared.
- **Release**: if the pointer is still over the widget that owns the press, that widget is clicked.
  Dragging off before releasing cancels. Pressing elsewhere and dragging on does not click.
- **Hover**: a widget is hovered if it is `hot_id`, the pointer is inside its current visible
  rectangle, and no other widget owns a press.
- **Keyboard**: Tab / Shift+Tab move `focus_id` through the focusable widgets in submission order,
  wrapping. Enter or Space clicks the focused widget. Escape is exposed as `ui.key_cancel` for
  popups and text fields. A focused widget that is not submitted in a frame loses focus.
- A widget declares what it senses: `DUI_SENSE_HOVER | DUI_SENSE_CLICK | DUI_SENSE_FOCUS`.
  **[ONO-0387]** `DUI_SENSE_DRAG` exists: the widget owns a press that begins on it exactly as with
  CLICK (`ui.last.pressed` stays True while the button is held, wherever the pointer goes), but
  Enter/Space do not activate it and it shows no hand cursor. Sliders, scrollbars, text fields,
  scroll-area backgrounds and window title bars use it. A dragging widget reads `ui.pointer_x/y`,
  and `ui.press_started` / `ui.press_x/y` (True, with the position, only on the frame the primary
  button went down). `DUI_SENSE_SCROLL` and `DUI_SENSE_TEXT` turned out not to be needed: the
  wheel is taken by the scroll area the pointer is inside, and text goes to the focused widget.
- **[ONO-0387]** Key and text delivery. `begin_frame` keeps the batch's key-down and text events,
  in order, for the focused widget (`ui.key_count(key)` for simple widgets; `text_edit` replays them
  through `UiTextEdit`). The list is cleared whenever focus moves inside the batch (Tab, a press),
  so the events a widget sees are exactly those that arrived after it gained focus; events typed
  before the focus change are dropped rather than delivered to the wrong widget. Tab itself is
  never delivered.
- **[ONO-0390]** Gestures. A press becomes a **drag** when the pointer has moved more than
  `style.drag_threshold_pt` (4) in x or y from where it went down; it stays a drag until the
  release (`ui.dragging`, `ui.last.dragged`). `ui.press_x/y` keep the position of the last press.
  A click is still "press and release on the same widget", however far the pointer went in
  between. A **double click** is a second press on the same widget within
  `style.double_click_ms` (400, measured with `UiInput.time_ms`) and within the drag threshold of
  the first; `ui.last.double_clicked` is True for that one frame, and a third press starts over.
  Two presses in one event batch count (they carry the same time). Presses on no widget are never
  a double click. Uses: a double click in `text_edit` selects the word under the pointer and a
  drag that continues it extends the selection only once it is a real drag; dragging the
  background of a scroll area moves the content only once it is a drag, then by the whole
  distance. Windows and sliders follow the pointer from the first pixel.
- Hit-testing honours the clip rectangle: the clipped-away part of a widget does not receive the
  pointer. **[ONO-0390]** It also honours layers (5.3): `prev_hits` is sorted by layer, so the
  top-most-last rule picks the nearest layer; `ui.hot_key` is the layer under the pointer, and a
  scroll area takes the wheel (and an id-less widget its tooltip) only when that is its own layer.
- Touch: the first finger drives the pointer (`UiInput.touch_down` does this), so every widget works
  with touch unchanged; raw touch events are also delivered for gestures (planned: scroll by drag,
  pinch).

Custom widgets use the same primitive the built-ins use:

```python
def toggle(ui: Ui, label: str, on: bool) -> bool:
    wid = ui.make_id(label)
    ui.allocate(ui.px(36), ui.px(20))
    ui.interact(wid, ui.ax, ui.ay, ui.aw, ui.ah, DUI_SENSE_HOVER | DUI_SENSE_CLICK | DUI_SENSE_FOCUS)
    value = on
    if ui.last.clicked:
        value = not on
    ...ui.draw.rect(...) ...
    return value
```

**[ONO-0401]** Additions to the rules above (all covered by `test_dui_interact.tg`):

- **`interact(id, x, y, w, h, sense)` is the public primitive**: it registers a rectangle, fills
  `ui.last`, and draws nothing. `ui.area(label, w, h, sense)` is the one-call form (id from the
  label, rectangle from the layout, returns `clicked`). Named sense sets:
  `DUI_SENSE_ONLY_HOVER`, `DUI_SENSE_ONLY_CLICK`, `DUI_SENSE_ONLY_DRAG`, `DUI_SENSE_CLICK_DRAG`
  (each includes HOVER; or in `DUI_SENSE_FOCUS` for a Tab stop).
- **Three buttons.** The secondary and the middle button each get an owner on press (the widget
  under the pointer that senses CLICK or DRAG) and click it when released over it; pressed on A
  and released on B clicks neither, for every button. They do not move the keyboard focus, do not
  start drags and never set `pressed`. A press of any button outside the open popup closes it.
- **Click versus drag on one widget.** A widget that senses only CLICK is clicked by a release
  over it however far the pointer went (unchanged). A widget that senses CLICK and DRAG is *not*
  clicked by the release that ends a drag: the two gestures exclude each other.
- **A draggable area with clickable children** (a canvas with tiles, a list that can be
  rubber-banded). The child is submitted after the area, so it is nearer and owns its press; the
  area gets the presses on its bare parts. By default that is final: a press that began on a
  child never moves the area (this is what keeps a button in a scroll area from scrolling it).
  An area that also wants drags which *begin on a click-only child* adds
  `DUI_SENSE_DRAG_THROUGH`: when such a press passes the drag threshold, the press and the drag
  are handed to the nearest DRAG_THROUGH area under the press point *on the same layer*, the child
  lets go and is not clicked. A child that senses DRAG itself always keeps its own drag.
  `drag_select` uses this.
- **Layers.** The top-most layer under the pointer wins, as before; the hand-over above never
  crosses a layer, so a button of a floating window lying over a draggable area keeps its press.
- **Modals** (`open_modal` / `begin_modal` / `end_modal` / `close_modal`, 3.10): a scrim on the
  modal's layer covers the surface and takes the pointer, so nothing below is hovered, pressed,
  scrolled or shows a tooltip; Tab cycles only through the widgets of the top-most modal (and of a
  popup opened from it); a widget below that had the focus loses it.
- **Escape** is routed once, top-most first: it closes the open popup, else the top-most modal
  (and is then not delivered to the focused widget); else it is delivered, and the application
  may take it with `ui.take_cancel()` (True once per press); an Escape nobody took removes the
  keyboard focus at `end_frame`. `ui.key_cancel` still says "Escape went down this frame".
- **A pressed widget that is not submitted** (it disappeared, or its container did) loses the
  press at `end_frame`: `active_id` returns to 0, a repaint is requested, other widgets can be
  hovered again although the button is still down, and the eventual release clicks nothing.
  The same happens to a widget that becomes disabled while pressed or focused.
- **Wheel.** A scroll area uses the wheel only as far as its offset can move; what it cannot use
  stays in `ui.wheel_x/y` for the area around it, and what nobody used is still there at the end
  of the frame. A widget inside may take it first with `ui.take_wheel_y()` / `take_wheel_x()`
  (zoom on Ctrl+wheel, a spinner).
- **Raw access.** `ui.events` / `ui.event_texts` are the frame's whole event batch (the contract's
  records, 4 ints each); `ui.raw_key_downs(key)` / `raw_key_ups(key)` count key events whatever
  has the focus (application shortcuts, key forwarding). `ui.request_focus(id)` and
  `ui.clear_focus()` move the keyboard focus from code; `ui.focus_ring()` draws the standard
  outline for a custom widget; `ui.set_cursor(DUI_CURSOR_*)` asks for a pointer shape.

### 3.5 Retained internal state

Only state that must outlive a frame is kept, always keyed by widget id.

| State | Where | Status |
|---|---|---|
| hover / active / focus | `Ui` fields (3.4) | exists |
| previous frame's hit rectangles | `Ui.prev_hits` | exists |
| per-widget ints: `(id, key) → int` | `ui.mem_get(id, key, default)` / `ui.mem_set(id, key, value)` | exists; used by `collapsing` (`DUI_MEM_OPEN`) |
| scroll offsets, content sizes | same store (`DUI_MEM_SCROLL_X/Y`, `DUI_MEM_CONTENT_W/H`), pixels | **[ONO-0387]** exists |
| animation progress | **[ONO-0401]** its own table `Ui.anims`, 6 ints per animated id (id, from, to, start time, span, frame last asked about); an entry nobody asked about during a frame is dropped at `end_frame`, so the table holds exactly the ids animated in the last frame (3.10) | exists |
| press in progress | **[ONO-0401]** `Ui.active_sense`, `press_x/y`, `drag_last_x/y`, the DRAG_THROUGH candidate (`under_drag_id`), owners of the secondary and middle buttons (`sec_active_id`, `mid_active_id`) | exists |
| open modals | **[ONO-0401]** `Ui.modals`, a stack of ids (bottom first); panel height in the store (`DUI_MEM_CONTENT_H`) | exists |
| disabled scopes | **[ONO-0401]** `Ui.dis_depth` and a stack, per frame only | exists |
| rubber band | **[ONO-0401]** `Ui.sel_ax/ay`: where the band began, relative to its area (so it follows scrolled content) | exists |
| text-edit state (caret, selection, undo) | one `UiTextEdit` on `Ui` (`ui.edit`), for the focused field only, tagged with its id in `ui.edit.owner`; released in `end_frame` when that field is no longer focused | **[ONO-0387]** exists (class named `UiTextEdit`; preedit planned) |
| window position after a drag; auto-fit body height | same store (`DUI_MEM_WIN_X/Y`, `DUI_MEM_CONTENT_H`), pixels | **[ONO-0387]** exists |
| tooltip hover timer | `Ui.tip_id`, `Ui.tip_t0` | **[ONO-0387]** exists |
| window stacking order | same store (`DUI_MEM_WIN_Z`; `Ui.z_next` is the next free place) | **[ONO-0390]** exists |
| the open popup | `Ui.popup_id` plus its anchor rectangle (`popup_ax/ay/aw/ah`), least width and "is a menu" flag; its content size in the store (`DUI_MEM_CONTENT_W/H` under the popup id) | **[ONO-0390]** exists (one popup at a time) |
| last press, for double clicks | `Ui.last_press_t/x/y/id` | **[ONO-0390]** exists |
| tab selection | same store | planned |

The store is two parallel `list[int]` plus a values list, searched linearly. A `dict[int, int]`
would be the natural structure but dict keys must be `str` in this build
(`repros/unsupported_misc.tg`). Linear search is acceptable for tens of entries; it is replaced by a
dict or a sorted list when int keys or many entries arrive. Entries not touched for N frames will be
dropped (not implemented; today the store only grows by one entry per distinct widget that uses it).

Persisting the store across runs (window positions, collapsed sections) is a later feature: the
store is already plain ints, so it serializes directly.

### 3.6 Layout

The model is a cursor inside a stack of layouts, as in egui and Dear ImGui: each widget asks for a
rectangle of the size it wants (`allocate(w, h)`), gets it at the cursor, and the cursor advances
along the layout's direction by that size plus `spacing`. No second pass, no constraint solver.

```python
ui.label("Title")             # top level: vertical, from (margin, margin)
ui.begin_row()                # children left to right
ui.button("-")
ui.label("Count: 3")          # shorter than the row: centred vertically
ui.button("+")
ui.end_row()                  # the row occupies its children's bounding box in the parent
ui.begin_column()             # nested vertical group, e.g. inside a row
...
ui.end_column()
ui.add_space(12)              # extra gap along the current direction, in points
w = ui.available_width()      # pixels left in the current layout
```

Implemented: vertical and horizontal layouts, nesting, spacing, vertical centring in rows (row height
= one line of text plus button padding), `add_space`, `available_width`, `separator`.

Planned, in this order:

1. **Explicit sizes**: `ui.set_next_width(pt)`, `ui.set_next_height(pt)`, and `fill` variants
   (`ui.set_next_width_fill()` uses `available_width()`).
2. **Alignment and wrapping**: right-to-left rows (`begin_row_rtl`), centred rows, `begin_row_wrapped`
   (start a new line when `available_width()` is exhausted).
3. **Indent** for `collapsing` and tree content.
4. **Scroll areas**:

   ```python
   ui.begin_scroll("log", 0, 200)      # id, width (0 = fill), height in points
   ...any content...
   ui.end_scroll()
   ```

   `begin_scroll` pushes a clip rectangle and a layout whose origin is shifted by the retained scroll
   offset. `end_scroll` measures the content extent, stores it, clamps the offset, consumes the wheel
   when the area is hovered, handles touch drag with inertia, and draws the bars. Content that is
   fully outside the clip is still laid out (so sizes stay right) but emits no draw commands; an
   explicit `ui.is_visible(h)` lets long lists skip rows.
5. **Columns / grid**: `begin_grid("id", columns)`, `next_cell()`; column widths come from the
   previous frame's measured maxima (kept in the retained store), which is how an immediate-mode
   toolkit aligns columns without a second pass.
6. **Panels and windows**: `begin_panel_left("id", width)`, `begin_window("Title")`; these introduce
   layers (5.3).

**[ONO-0387]** What of that list exists now, and where the implementation fixed a detail:

- `set_next_width(pt)` / `set_next_width_fill()` (item 1, width only; honoured by `text_edit`,
  `slider`, `progress`). `indent()` / `unindent()` / `indent_by(pt)` (item 3; vertical layouts only)
  and `spacing()` (one more `style.spacing_pt`).
- Scroll areas (item 4) as specified, with these details: the label is an id only and scopes the
  content's ids; height 0 means "to the bottom of the surface"; a bar appears on an axis when *last
  frame's* content was larger than the view, and the view shrinks by `style.scrollbar_pt` to make
  room; the wheel and the bars are handled in `end_scroll`, so a wheel step shows on the next frame
  (a repaint is requested) and an inner area that cannot move further leaves the wheel for the area
  around it; dragging the *background* of the area (not a widget in it) moves the content;
  `ui.last` after `end_scroll` is the area. `ui.scroll_offset_y(label)` / `ui.set_scroll_y(label, px)`
  read and set the offset. Not done: inertia, drag that starts on a child widget (needs a drag
  threshold), `is_visible`, and suppressing draw commands of content outside the clip (the renderer
  clips them; they are still emitted).
- Windows (item 6): `if ui.begin_window("Title", x_pt, y_pt, w_pt, h_pt): ...` then **always**
  `ui.end_window()`. Body height 0 fits the content measured last frame. The title bar drags the
  window; the dragged position overrides `x_pt, y_pt` from then on. A window takes no layout space
  and registers a hover-only hit rectangle over its whole area, so the pointer does not reach what
  it covers. Layers (5.3) do not exist yet, so a window covers only what was submitted *before* it:
  submit windows after the main content. No close button, resize or collapse yet.
- Tooltips are painted from `end_frame` (after a full-surface CLIP), which is the first step toward
  the tooltip layer of 5.3. The delay is `style.tooltip_delay_ms`, measured from when the pointer
  entered the widget (a press restarts it); the core requests a repaint for the remaining time, so
  a back end that sleeps on `repaint_after_ms` shows the tooltip without further input.

**[ONO-0390]** Changes to the items above:

- Windows are on their own layer (5.3): a window covers the ordinary content whatever the
  submission order ("submit windows after the main content" no longer applies), and it is not
  clipped by the container it is submitted in. Among windows the stacking order is retained
  (`DUI_MEM_WIN_Z`): a new window starts in front, and a press anywhere on a window brings it to
  the front, already on the frame of the press. A window submitted inside another window is its
  own layer, not a child.
- `show = ui.begin_window_closable(title, show, x_pt, y_pt, w_pt, h_pt)` adds a close button at
  the right of the title bar. While `show` is False nothing is submitted (no draw commands, no
  hit rectangles) and False is returned; the click on the button returns False for that frame
  (the frame still shows the window, with an empty body). `end_window()` is still always called.
  A title too long for the bar is cut with "...". Still missing: resize, collapse.
- Scroll areas: the background drag starts after the drag threshold (3.4). Still not done:
  inertia and a drag that starts on a child widget.
- Text sizes: `allocate` and the row height use `dui_text_height(font)`, which for a TrueType face
  is ascent + descent, so every widget grows with the font without widget-specific code.

Sizes that depend on later content (a row that centres itself, a window that fits its content) use
the previous frame's measurement and request one repaint when it changes. The cost is at most one
frame of lag on a change, and is the standard immediate-mode trade.

### 3.7 Style and theme

`ui.style` is a `UiStyle`: metrics in points and colors as `0xAARRGGBB`. Applications change fields
directly or call `set_dark()` / `set_light()`; changes take effect from the next widget.

```python
ui.style.set_light()
ui.style.font_pt = 16
ui.style.col_accent = 0xFF1F6FEB
```

Fields today: `font_pt, margin_pt, spacing_pt, pad_x_pt, pad_y_pt, radius_pt, border_pt` and
`col_window, col_text, col_text_dim, col_widget, col_widget_hover, col_widget_active, col_border,
col_accent, col_focus`. **[ONO-0387]** Added: `indent_pt, scrollbar_pt, slider_w_pt, edit_w_pt,
tooltip_delay_ms, caret_blink_ms` and `col_field` (text field, slider and scrollbar tracks),
`col_select` (translucent), `col_panel`, `col_title`, `col_tooltip`. **[ONO-0390]** Added:
`font_id` (0 = built-in bitmap font, the default; >= 1 = a face registered with
`dui_fonts_load_file`), `drag_threshold_pt`, `double_click_ms`, and the setter
`style.set_font(font_id, font_pt)`. The font is selected once per frame, in `begin_frame`
(`ui.font`); a change takes effect from the next frame. With a TrueType face `font_pt` is in
typographic points: `size_px = font_pt * scale_permille * 96 / (72 * 1000)`, rounded (12 pt is
16 px at 100 %); with the built-in font it keeps its old meaning (pixels at 100 %, rounded to a
multiple of 8), so existing layouts do not move. A `font_id` that is not registered falls back to
the built-in font. **[ONO-0401]** Added: `double_click_dist_pt` (4), `disabled_alpha` (400
permille: the opacity of everything painted in a disabled scope), `anim_ms` (150), `anim_frame_ms`
(10: how soon the next frame is asked for while something moves), `anim_easing`
(`DUI_EASE_OUT_CUBIC`), `menu_min_w_pt` (120) and `col_scrim` (what a modal lays over the
surface). **[ONO-0403]** Added the ViewPhone tokens of `PAINT_NOTES.md` 7.3 (all with dark-ish
defaults, so `UiStyle()` is still the egui-like dark style and paints exactly as before):
`kit_look` (False; True switches the built-in widgets to the kit look below), fonts
(`font_px` - body size in points-as-pixels, used instead of `font_pt` for TrueType when > 0 -,
`font_bold_id`, `font_mono_id`, `font_icon_id`, `font_heading_pt`, `font_button_pt`,
`font_small_pt`, `font_mono_pt`, `line_height_permille`; setter `set_fonts_px(id, bold_id, pt)`),
palette (`col_accent_strong / _deep / _light`, `col_on_accent`, `col_surface`, `col_hover`,
`col_tile`, `col_search`, `col_modal`, `col_line`, `col_menu_line`, `col_modal_border`,
`col_text2`, `col_hint`, `col_label`, `col_icon`, `col_ok`, `col_warn`, `col_danger`,
`col_danger2`, `col_control`), state colors (`col_ghost_hover`, `col_menu_hover`,
`col_focus_halo`, `col_field_border_hover`, `col_danger_fill`, `col_danger_fill_hover`,
`disabled_permille`, `disabled_menu_permille`), the header gradient (`grad_head_a / _b / _deg`),
the tile ring and sweep colors, six shadow presets as lists (`shadow_small`, `_modal`, `_popup`,
`_tile_hover`, `_toast`, `_knob`; copy one with `shadow_copy(which)`), radii (`radius_check_pt`,
`_tile`, `_toast`, `_modal`, `_card`, `_panel`, `_pill`), fractional widths in 24.8
(`border_modal_fx`, `border_select_fx`, `caret_fx`, `tab_underline_fx`), control metrics
(`control_h_pt` 34, `switch_*`, `check_pt`, `seg_pad_pt`, `slider_*`, `progress_h_pt`,
`menu_row_h_pt`, `modal_*`, `toast_*`, `focus_halo_pt`) and animation times (`anim_fast_ms` 150,
`anim_slow_ms` 400, `sweep_fast_ms` / `_slow_ms`, `spinner_deg_per_s`, `toast_ms`,
`toast_error_ms`). `dui_viewphone_light()` / `dui_viewphone_dark()` (`dui_theme_viewphone.tg`)
return a complete style with `kit_look` on: every token, the classic fields mapped onto the
palette (`col_widget` = accent at 0.16, `col_widget_hover` 0.24, `col_widget_active` 0.32,
`col_border` = line2, `col_field` = input, `col_panel` = surface, `col_tooltip` = modal),
`col_scrim` (dark 0x99000000, light 0x592A1A1A), `disabled_alpha` 500, `anim_ms` 200. Under
`kit_look` the built-in `button`, `checkbox`, `radio`, `slider`, `progress`, `text_edit`,
`selectable`, `separator`, `combo`, popups, menus, modals, windows and tooltips take the kit's
shapes (anti-aliased radii, focus halo, shadows), so an application that only uses the stock
widgets also looks right. Planned: per-widget overrides through `push_style_color(which, color)` /
`pop_style_color()`, font family handles per role (body, heading, monospace), and
loading a theme from a `dict[str, str]` so themes can ship as data.

### 3.8 Units and DPI scaling

- **Everything in the contract is physical pixels.** Input positions, draw commands, the framebuffer.
  There is exactly one conversion point, so nothing is ever scaled twice.
- **Applications and styles speak points.** One point is one pixel at 100 % (96 dpi on Windows,
  `mdpi` on Android, CSS pixel on the web). `ui.px(pt)` converts with rounding:
  `(pt * scale_permille + 500) // 1000`.
- The back end reports `UiInput.scale_permille` every frame (1000, 1250, 1500, 2000, …). A change
  (window dragged to another monitor) simply produces a different layout on that frame and a repaint
  request; nothing is cached in pixels across frames except the hit rectangles, which are rebuilt.
- Coordinates are ints. Layout is done in whole pixels, which keeps rectangles crisp and makes tests
  exact. Sub-pixel text positioning, when TrueType arrives, uses 26.6 fixed-point inside the text
  layout only; widget rectangles stay integral (question Q5).

### 3.9 A complete small application

This is `example_headless.tg`'s application part, unchanged. The same two definitions run under any
back end.

```python
from dui_ui import Ui

class CounterApp:
    count: int
    dark: bool
    notify: bool

    def __init__(self):
        self.count = 0
        self.dark = True
        self.notify = False

def counter_app_frame(ui: Ui, app: CounterApp):
    ui.label("DaomaiUI demo")
    ui.begin_row()
    if ui.button("-"):
        app.count -= 1
    ui.label("Count: " + str(app.count))
    if ui.button("+"):
        app.count += 1
    ui.end_row()
    app.dark = ui.checkbox("Dark theme", app.dark)
    if ui.last.changed:
        if app.dark:
            ui.style.set_dark()
        else:
            ui.style.set_light()
    ui.separator()
    if ui.collapsing("More options"):
        app.notify = ui.checkbox("Notify me", app.notify)
        if ui.button("Reset"):
            app.count = 0
```

Headless driver (works today):

```python
ui = Ui(); app = CounterApp(); inp = UiInput()
inp.screen_w = 260; inp.screen_h = 190
inp.pointer_move(150, 40)
inp.pointer_button(DUI_BTN_PRIMARY, True)
ui.begin_frame(inp); counter_app_frame(ui, app); ui.end_frame(); inp.frame_done()
...
fb = UiFramebuffer(); fb.resize(260, 190); dui_render(fb, ui.draw)
```

Desktop driver (section 7.1; **[ONO-0396]** this is the loop of `demo_win32.tg`, with
`from dui_win32 import UiWindow`):

```python
win = UiWindow()
win.open("Counter", 260, 190)
ui = Ui(); app = CounterApp(); inp = UiInput(); fb = UiFramebuffer()
while win.poll(inp, ui.out.repaint_after_ms):     # blocks until input or the repaint deadline
    ui.begin_frame(inp); counter_app_frame(ui, app); ui.end_frame(); inp.frame_done()
    win.apply(ui.out)                             # cursor, clipboard, IME
    win.render_and_present(fb, ui.draw, False)    # gpu=False: see that method's note
win.close()
```

### 3.10 Interaction layer **[ONO-0401]**

What an application with custom-painted, draggable, selectable content needs on top of the stock
widgets. Everything keeps the immediate-mode shape: one call per thing, no retained objects, state
keyed by id. The response fields and the arbitration rules are in 3.2 and 3.4; this section is the
helpers built on them. Tests: `test_dui_interact.tg`, `test_dui_anim.tg`; the Win32 demo's right
column shows all of it in one window.

**Disabled scope.**

```python
ui.begin_disabled(not connected)        # False = an ordinary scope
if ui.button("Send"): ...
vol = ui.slider("Volume", vol, 0, 100)
ui.end_disabled()
ok = ui.is_enabled()                    # False inside a disabled scope
```

Inside, `interact` forces the sense to HOVER (so the widget still stops the pointer from reaching
what is under it), reports only `contains_pointer` / `rel_x` / `rel_y` and `enabled == False`, and
takes away a press or the focus the widget held. The widgets are not Tab stops and a text field
asks for no IME. Painting: `end_disabled` multiplies the alpha of every draw command emitted since
the outermost `begin_disabled` by `style.disabled_alpha` (`UiDrawList.fade_range`), so built-in and
custom widgets fade alike with no per-widget code and no extra style colors; nested scopes fade
once and cannot re-enable. A tooltip still works on a disabled widget (it uses
`contains_pointer`), which is where "why is this greyed out" goes.

**Cursor requests.** `ui.set_cursor(kind)`; the last request of a frame wins and it lands in
`UiOutput.cursor` (5.2). The core itself asks for the hand over a widget that senses CLICK and not
DRAG, and for the I-beam over a text field. Typical:

```python
ui.area("canvas", w, h, DUI_SENSE_ONLY_DRAG)
if ui.last.hovered: ui.set_cursor(DUI_CURSOR_GRAB)
if ui.last.pressed: ui.set_cursor(DUI_CURSOR_GRABBING)
```

**Animation** (`dui_anim.tg` for the arithmetic, `Ui` for the state). Integer only: a progress or a
blend factor is permille, 0 .. 1000, so results are the same on every target and tests assert
exact values. The clock is `UiInput.time_ms`, injected by the back end or the test.

```python
t = ui.animate_bool(ui.last.id, on, 150)          # 0 .. 1000 towards "on"; style easing
t = ui.animate_bool_eased(aid, on, 150, DUI_EASE_IN_OUT)
knob_x = dui_lerp(x0, x1, t)                      # rounded; exactly x0 at 0 and x1 at 1000
fill = dui_lerp_color(col_off, col_on, t)         # per channel, alpha included
shown = ui.animate_value(ui.make_id("bar"), percent * 10, 400)   # an int that follows its target
aid2 = ui.anim_id(ui.last.id, 1)                  # a second animation of the same widget
ui.anim_moving(aid); ui.anim_count()
```

- The first call for an id returns the target at once: nothing moves because a widget appeared.
- `animate_bool` keeps a linear position and applies the easing to it, so turning back half-way
  takes half the time and never jumps. `animate_value` goes from the value it has now to the new
  target over the whole duration, shaped by the easing; a new target on the way starts from the
  current value. Duration `DUI_ANIM_DEFAULT_MS` (-1) means `style.anim_ms`; 0 switches at once.
- Easing kinds: `DUI_EASE_LINEAR`, `_IN`, `_OUT`, `_IN_OUT` (quadratic), `_OUT_CUBIC` (the style
  default), `_IN_OUT_CUBIC`. Each maps 0 to 0, 1000 to 1000 and never goes backwards (checked
  for every permille value).
- **Repaint only while moving.** A call whose value has not arrived requests a repaint within
  `style.anim_frame_ms`; a call whose value is at rest requests nothing, on the very frame it
  arrives. An interface whose animations have finished therefore goes back to
  `DUI_REPAINT_NEVER`, and the back end blocks. The Win32 self-test measures this: the switch
  settles in about `anim_ms`, after which no repaint is requested and a 0.7 s wait uses about
  0 ms of CPU.
- **Memory.** The table holds one entry per id asked about in the last frame. An id that is not
  asked about for one frame is dropped at `end_frame`; when it comes back it starts at its target
  again. Nothing to free by hand, nothing grows.

**Context menu and popups at a point.**

```python
ui.button("File 1")
if ui.begin_context_menu("file_menu"):            # right click on the widget just submitted
    if ui.menu_item("Open"): ...
    ui.menu_separator()
    if ui.menu_item_enabled("Delete", can_delete): ...
    ui.end_context_menu()                         # only when begin_context_menu returned True
ui.open_popup_at("palette", x, y)                 # any popup, at a point, kept on the surface
```

It is the existing popup (one open at a time, popup layer, closes on a press outside it with
either button, on Escape, or when an item is chosen), opened by `ui.last.secondary_clicked` with
its corner at the click (`ui.sec_x`, `ui.sec_y`), at least `style.menu_min_w_pt` wide, and moved
left / up when it would leave the surface. A right click on another widget moves the menu there.
In a loop over many widgets, scope each call with `push_id_*` (one menu per widget, as the demo's
tiles do) or open one shared popup yourself from `ui.last.secondary_clicked`.

**Tooltip with its own delay.** `ui.tooltip_after(text, delay_ms)` for the widget just submitted
(`ui.tooltip(text)` is the same with `style.tooltip_delay_ms`); works after `interact` / `area`
and on disabled widgets; the core asks to be called back exactly when the delay is over.

**Modal.**

```python
if ui.button("Delete"): ui.open_modal("confirm")
if ui.begin_modal("confirm", 280):                # width in points; height follows the content
    ui.label("Delete 3 devices?")
    if ui.button("OK"): delete(); ui.close_modal()
    ui.end_modal()                                # only when begin_modal returned True
```

A panel centred on the surface on `DUI_LAYER_MODAL + n` with a scrim under it (5.3). Modals stack;
Escape or `close_modal()` closes the top-most; one that is not submitted for a frame is closed.
Modal names are global (not scoped by the id stack), so `open_modal` can be called from inside a
window, a popup or another modal while `begin_modal` sits at the top level of the frame.

**Rubber-band selection.**

```python
if ui.drag_select("band", gx, gy, gw, gh):        # before the items, over the grid's content rect
    ...for each item: dui_rects_overlap(ui.sel_x, ui.sel_y, ui.sel_w, ui.sel_h, ix, iy, iw, ih)
commit = ui.last.drag_released                    # True on the last frame the rectangle is reported
cleared = ui.last.clicked                         # a plain click on a bare part of the grid
...items (interact / area / buttons)...
```

The rectangle runs from the press point to the pointer, is limited to the area, is never empty
(a drag straight along a row is one pixel high) and is anchored to the area's origin, so it
follows content that scrolls under the pointer. The band is painted by the toolkit
(`style.col_select` with a `col_accent` outline) above the items of its layer. A drag that begins
on a click-only item becomes the band (`DUI_SENSE_DRAG_THROUGH`, 3.4). The application owns the
selection and decides what Ctrl / Shift mean (`ui.mod_ctrl()`); the demo's `demo_tiles` is about
forty lines for click, Ctrl+click, Shift+click range, double click, band, Ctrl+band and a
per-tile context menu.

**Overlay.** `ui.begin_overlay()` ... `ui.end_overlay()`: what is painted in between lies on
`DUI_LAYER_OVERLAY`, above windows, modals and popups (under the tooltip only), with the whole
surface as its clip. For a drag ghost, a count pill, touch dots.

Not in this layer yet: sub-menus (one popup at a time), arrow-key navigation inside a menu,
auto-scroll while a band or a drag is held at the edge of a scroll area, drag and drop between
widgets (the pieces exist: `drag_started` on the source, `contains_pointer` on the target,
the overlay for the ghost), and long-press / touch gestures.

### 3.11 The ViewPhone widget kit **[ONO-0403]**

`dui_kit.tg` is the widget kit of the owner's ViewPhone look (mock-ups: `docs/kit_preview_*.png`,
made by `dui_kit_preview.tg`; the live widgets: `docs/kit_live_*.png`). Every widget is one call, a
free function over `ui: Ui` built only from public primitives (`make_id`, `allocate`, `interact`,
`begin_group`, the `paint_*` emitters, `animate_bool` / `animate_value`), so it is also the worked
example of third-party widgets. Colors and metrics come from `ui.style` (3.7). Positions given to
`dk_icon` / `dk_button_at` are as noted; everything else is laid out by the current layout.

```python
dk_button(ui, label, kind) -> bool              # DK_BTN_DEFAULT / PRIMARY / DANGER / PLAIN / GHOST / ON_ACCENT
dk_button_icon(ui, label, kind, icon) -> bool   # DK_ICON_* (painted stand-ins for the icon font)
dk_button_at(ui, wid, x, y, w, h, text, kind, icon) -> bool   # at a pixel rectangle
dk_icon_button(ui, label, icon) -> bool
dk_icon(ui, icon, cx, cy, size, color)          # 24.8
dk_text_field(ui, label, text, hint) -> str     # = ui.text_edit_ex(label, text, hint, 0)
dk_search_field(ui, label, text, hint) -> str
dk_stepper(ui, label, value, lo, hi, step) -> int
dk_switch(ui, label, on) -> bool;  dk_switch_small(...)
dk_check3(ui, label, state) -> int              # 0 none, 1 some, 2 all
dk_segmented(ui, label, current, items) -> int; dk_segmented_width(ui, items) -> int
dk_step_slider(ui, label, index, steps) -> int
dk_progress(ui, label, permille);  dk_spinner(ui, label, size_pt)
dk_chip(ui, label, selected, dot_color) -> bool;  dk_badge(ui, text, color)
dk_tabs(ui, label, current, items) -> int
dk_card_begin(ui, label, w_pt) ... dk_card_end(ui)
dk_row_title(ui, title, desc);  dk_push_right(ui, w_px);  dk_caption(ui, text);  dk_label(ui, text, pt, bold, color)
dk_begin_modal(ui, name, title, w_pt) -> bool ... [dk_footer_begin(ui, n, w_pt) ... dk_footer_end(ui)] ... dk_end_modal(ui)
dk_menu_title(ui, text);  dk_menu_row(ui, label, icon, hint, danger) -> bool;  dk_menu_separator(ui)
dk_toast(ui, label, text, color, icon) -> bool
dk_toast_overlay(ui, label, text, color, icon, shown_at_ms, duration_ms) -> bool   # keep calling while True
dk_tile(ui, label, w, h, state, number, name, selected) -> bool                    # DK_TILE_LIVE / OFFLINE / RUNNING
```

Behaviour shared by all of them: hover and press fade over `style.anim_fast_ms`; a focused widget
gets the focus halo; inside `begin_disabled` they are inert and faded; they ask for frames only
while something moves (the spinner and the tile's moving highlight while they are visible, a
toast at its start, end and expiry), so an idle page costs nothing and the Win32 back end skips
its unchanged frames. Containers: `Ui.begin_group(label, w, pad)` / `end_group()` (new, public)
lay out content inside a rectangle whose height was measured last frame and expose it in
`ui.cont_x / cont_y / cont_w / cont_h` for painting the background first; `begin_modal`,
`begin_popup` and `begin_context_menu` set the same fields, which is how the dialog chrome paints
its header over the stock modal. New small public helpers on `Ui`: `take_width`,
`add_space_px`, `request_repaint`, `font_of(size_pt, bold)`, `text_edit_ex(label, text, hint,
lead_pt)`, `paint_check`, `paint_radio`.

Frame times of the kit page (`demo_kit_win32.exe --selftest`, 1280 x 720, Segoe UI, ~320 draw
commands of which ~17 shadows; one machine, so only indicative): UI build about 1.6 ms, raster
about 14-15 ms, present (StretchDIBits) about 4 ms. Shadows are not what dominates: the raster
of the same page without its shadow commands is about 2 ms less, the shadows alone (cached
masks) about 2 ms. With the dialog open the raster is about 28 ms: the full-surface scrim blend
and the dialog's large blurred shadow on top of the page. The remaining cost is spread over text
and anti-aliased edges; dirty rectangles (6.1, step 1) are the next lever.

### 3.12 Virtualized grid and list **[ONO-0407]**

```python
ui.begin_scroll("wall", w_pt, h_pt)
ui.grid_begin("devices", tile_w, tile_h, gap, len(devices))   # pixels; list_begin(label, row_h, gap, n)
band = ui.drag_select("band", ui.grid_x, ui.grid_y, ui.grid_w, ui.grid_h)   # optional rubber band
i = ui.grid_first
while i < ui.grid_last:
    ui.grid_item(i)             # cursor at item i, id scope i, vertical layout inside
    dk_tile_image(ui, "tile", tile_w, tile_h, state, num, name, selected, image_id)
    i += 1
ui.grid_end()
ui.end_scroll()
```

`grid_begin` computes the columns from the available width, allocates the **whole** content at
once (so the enclosing scroll area measures the right content height and scrollbar range) and
sets `grid_first / grid_last` to the items of the rows that intersect the current clip, plus
`grid_overscan` (1) rows above and below. Only those are submitted: 1,000 items cost what the
visible ~35 cost (`grid_laid` counts them; the wall demo checks it). Ids inside an item are
scoped by the item's index, so they are stable while scrolling and an item keeps its hover /
press / focus state when it moves. Wheel scrolling is the scroll area's own; while the pointer
is over the grid and nothing has the keyboard focus, Page Up / Page Down (a view less one row),
Up / Down (a row), Home / End scroll the enclosing area (applied at `end_scroll`, like the
wheel). Rubber-band selection: `drag_select` over the grid's content rectangle keeps its anchor
in content coordinates, so the band grows with the content when the area scrolls during the
drag; `grid_select_range(x, y, w, h)` then gives the index range of the rows the band covers,
including rows never laid out, and `grid_item_box(i)` the box of any item for an exact overlap
test. `list_begin` is the one-column case with rows as wide as the area.

The kit tile takes an image: `dk_tile_image(ui, label, w, h, state, number, name, selected,
image)` draws image `image` (bilinear, the tile's corner radius) as the screen instead of the
placeholder gradient; `dk_tile(...)` is `dk_tile_image(..., 0)` and draws what it drew before.

### 3.13 Style sheets, motion, transforms and effects **[ONO-0444]**

![eighteen buttons, a card, loaders and a switch from one style sheet, at six moments](docs/css_motion.png)

Two modules on top of the core. `dui_fx.tg` (`dfx_*`) is motion: easing curves, transitions,
keyframes, springs, timelines, the transform stack and the effects. `dui_css.tg` (`dss_*`) is the
look: a style sheet as text, the cascade, a computed style per widget, and the box that paints it.
Qt Style Sheets and CSS were read as references for what users expect to write; no code or text
is taken from either. `example_css.tg` is the picture above; `run_css_example.ps1` regenerates it.

#### The contract for a widget (ten lines)

A widget that takes a `cls: str` parameter is drawn, hit-tested and animated by the sheet with:

```python
def my_button(ui: Ui, label: str, cls: str) -> bool:
    wid = ui.make_id(label)
    dss_begin(ui, "button", cls, label, wid, dss_state(ui, wid, False))    # 1
    font = dss_font(ui)                                                    # 2
    s = dui_label_text(label)
    w = dss_outer_w(ui, dui_text_width(s, font))                           # 3
    h = dss_outer_h(ui, dui_text_height(font))
    ui.allocate(w, h)
    dss_box_begin(ui, ui.ax, ui.ay, w, h)                                  # 4
    ui.interact(wid, ui.ax, ui.ay, w, h, DUI_SENSE_ONLY_CLICK | DUI_SENSE_FOCUS)   # 5
    ui.paint_text(dss_content_x(), dss_content_y(), s, font, dss_color(ui))        # 6
    dss_box_end(ui)                                                        # 7
    return ui.last.clicked
```

(`test_dui_css.tg` runs exactly this function.)

1. `dss_begin(ui, type, cls, label, wid, state)` makes the widget's computed style current. The
   type is the widget's name in selectors (`button`, `slider`; a part of a widget is
   `type::part`, e.g. `toggle::knob`, with `ui.anim_id(wid, n)` as its id), `cls` the class names
   separated by spaces, the id for `#name` is what follows `##` in the label (else the label).
   `dss_state(ui, wid, checked)` gives the state bits the core knows before `interact`
   (`DSS_HOVER`, `DSS_PRESSED`, `DSS_FOCUS`, `DSS_DISABLED` inside a disabled scope,
   `DSS_CHECKED`); a widget may pass any bits of its own. When the style differs from last
   frame's, the transitions the **new** style declares start from the values on screen; a
   `@keyframes` animation named by the style runs from the moment the name appears. A repaint is
   requested only while something moves.
2. `dss_font(ui)` and `dss_color(ui)` are `font-size` / `font-weight` and `color`, falling back
   to `ui.font` and `ui.style.col_text`. Any field: `dss_get(DSS_*)` (raw), `dss_px(ui, f)`
   (pixels), `dss_len(ui, f, ref)` (24.8 pixels, percentages of `ref`), `dss_is_set(f)`.
3. `dss_outer_w / _h` add padding and border to a content size, or use `width` / `height`, kept
   inside `min-` / `max-`. Margins are the widget's choice (`dss_px(ui, DSS_MARGIN + side)`).
4. `dss_box_begin` enters the style's transform about `transform-origin` and its opacity, then
   paints box shadows, background (colour or gradient, rounded) and border. **Before
   `interact`**, so the widget is hit where it is drawn. `dss_box_fx` is the same in 24.8 pixels.
5. `interact` as always: inside the transform, rectangles and `ui.last.rel_x / rel_y` are in the
   widget's own untransformed pixels.
6. The content box (inside border and padding) is `dss_content_x / _y / _w / _h()`.
7. `dss_box_end` paints the outline (the focus ring: `button:focus { outline: ... }`), asks for
   the style's `cursor` while hovered, and leaves the opacity group and the transform.

A widget that already has a look from `ui.style` keeps it when the sheet says nothing:
`if not dss_styled(): <paint as before>` right after `dss_begin`. `dss_styled()` is True when
at least one rule with declarations matches. A container calls `dss_scope_begin(type, cls,
label, state)` / `dss_scope_end()` around its children so `card .title` and `card:hover button`
match (`dss_card_begin` does). `dss_radius_px(ui, w, h)` is the radius for a clip or a ripple.
Three widgets are drawn by nothing but the sheet: `dss_button(ui, label, cls)`,
`dss_toggle(ui, label, cls, on)` (track `toggle`, knob `toggle::knob` on a spring),
`dss_card_begin(ui, label, cls, w_pt)` / `dss_card_end(ui)`; plus `dss_label(ui, text, cls)`.

#### One palette: the sheet and `ui.style` **[ONO-0476]**

What no rule reaches (a widget or part not wired yet, the window background that
`Ui.begin_frame` paints with `ui.style.col_window`, an application's own `ui.paint_*`) is painted
from `ui.style`. So that an application has one palette, not the sheet's and the theme's side by
side, it loads the sheets and then derives the style's colours from them:

```python
ui.style = dui_viewphone_light()       # metrics, fonts, shadows; its colours are replaced below
dss_clear()
dss_load(dui_all_sheets(dark))         # every shipped sheet, in order (dui_sheet.tg)
dss_load(my_sheet)                     # optional, may use the palette's variables
dss_style_from_sheet(ui)               # again after loading the sheets of another theme
accent = dss_var("--accent")           # a variable from code: 0xAARRGGBB or DSS_UNSET
```

Every module has `<prefix>_sheet(dark: bool = False)` (`dui_sheet`, `dk_sheet`, `dcl_sheet`,
`din_sheet`, `dvw_sheet`, `dct_sheet`, `ddl_sheet`; the older `<prefix>_sheet_dark()` remain as
wrappers). `dui_all_sheets(dark)` is all of them in the order dk, dcl, dui, din, dvw, dct, ddl,
followed by the core palette (`dk_sheet_vars(dark)`) once more, because the later modules define
some variables of the same names (`--accent`, `--ink`, `--hover` ...) in their own `:root`; the
last definition is the one `dss_var` and a sheet loaded afterwards see.

`dss_var(name)` reads a custom property (`"--accent"` or `"accent"`, case-insensitive, the last
definition winning): its colour, or `DSS_UNSET` when no loaded sheet defines it or its value is
not one colour; `dss_var_or(name, fallback)`. **The palette contract** is these variables of the
core palette (`dk_sheet_vars`); a sheet that wants `ui.style` to follow it defines them in its
`:root`. `dss_style_from_sheet(ui)` maps them, and returns how many it found:

| Variable | `ui.style` fields |
|---|---|
| `--page` | `col_window` |
| `--surface` | `col_panel`, `col_field`, `col_modal`, `col_tooltip` |
| `--surface-2` | `col_surface`, `col_title`, `col_tile` |
| `--sunken` | `col_search` |
| `--border` | `col_line`, `col_menu_line`, `col_modal_border` |
| `--border-strong` | `col_border` |
| `--ink` | `col_text`, `col_text2`, `col_label` |
| `--muted` | `col_text_dim`, `col_hint`, `col_icon` |
| `--accent` | `col_accent`, `col_focus`, `col_accent_light`, `grad_head_b`, and the ViewPhone tint ladder of it: `col_widget` (0.16), `col_widget_hover` (0.24), `col_widget_active` (0.32), `col_select` (0.28), `col_ghost_hover` (0.08), `col_menu_hover` (0.10), `col_focus_halo` (0.14), `col_field_border_hover` (0.45) |
| `--accent-strong` | `col_accent_strong`, `col_accent_deep`, `grad_head_a` |
| `--on-accent` | `col_on_accent` |
| `--hover` | `col_hover` |
| `--ok`, `--warn` | `col_ok`, `col_warn` |
| `--danger` | `col_danger`, `col_danger2`, `col_danger_fill` (0.12), `col_danger_fill_hover` (0.20) |

Then the type **`app-window`** (the surface behind everything; `dui_sheet` gives it
`background: var(--page); color: var(--ink)`): its `background` becomes `col_window` and its
`color` `col_text`, over the variables. A field whose variable is missing keeps its value;
metrics, fonts, shadows, `col_scrim` and `kit_look` are not touched. With no sheet loaded the
call changes nothing, and an application that loads no sheet paints exactly as before
(`test_dui_sheets.tg` checks both, pixel for pixel).

#### The style sheet

`dss_load(text)` parses a sheet and adds its rules (later rules win at equal specificity);
`dss_clear()` forgets everything. It never fails: `dss_error(i)` is `"line:column: message"`
for what could not be understood (skipped to the next `;` or `}`), `dss_warning(i)` the same
for unknown properties and approximated features.

| | Accepted | Not accepted |
|---|---|---|
| Selectors | type, `*`, `.class` (several), `#id`, `:hover :pressed :active :checked :focus :disabled :enabled :unchecked :on :off`, `:!state`, combinations, `type::part`, descendant (`a b c`), comma lists, `:root` | `>` (warned, treated as descendant), `+`, `~`, attribute selectors, `:not()`, `:nth-child` |
| At-rules | `@keyframes name { from / to / N% [, ...] { ... } }` | every other (`@media`, `@import`: warned and skipped) |
| Cascade | specificity (ids, then classes + states, then types), then order; `!important` | `inherit`, `initial`; nothing inherits from a container (use `card .title`) |
| Variables | `--name: tokens;` anywhere, `var(--name)`, `var(--name, fallback)` | scope: one table for the sheet, and the definition must come before the use |
| Colours | `#rgb #rgba #rrggbb #rrggbbaa`, `rgb() rgba()` (commas or spaces, `/ alpha`, percentages), `hsl() hsla()`, 36 names, `transparent`, `currentcolor` | `color-mix`, `oklch`, system colours |
| Lengths | number or `px` (a point: goes through the `Ui` scale), `pt`, `em` (of the style's font size), `rem` (16 px), `%`; times `ms` `s`; angles `deg` `turn` `rad` | `calc()`, `vw` / `vh` |
| Box | `color`, `background` / `background-color` (colour, `linear-gradient(angle or "to side", 2..4 stops)`, `radial-gradient`: always centred, an ellipse through the corners; shape words are read and ignored), `background-image` (gradient), `border` and per side, `border-width / -color / -style` and per side, `border-radius` and per corner (`%` of the smaller side), `padding`, `margin` and per side, `width height min-* max-*`, `opacity`, `box-shadow` (1..4 layers, spread), `outline`, `outline-width / -color / -offset`, `cursor`, `font-size`, `font-weight` | images, `background-position / -size`, elliptical radii, dashed / dotted lines (painted solid, warned), inset shadows (parsed, not painted, warned), more than 4 gradient stops or shadow layers (error), font families |
| Motion | `transition` (1..4 items: property group, duration, easing, delay) and its four longhands (one item), `animation` (name, duration, easing, delay, count incl. fractions and `infinite`, direction, fill mode, `paused`) and its eight longhands, `transform` (`translate[X/Y]`, `scale[X/Y]`, `rotate`, `skew[X/Y]`, any list), `transform-origin`, `ripple: <colour> [<time>]` (DaomaiUI's own: a disc from the press point, used by `dss_button`) | a list of animations (the first is used, warned); `matrix()`; 3-D |
| Easing | `linear ease ease-in ease-out ease-in-out step-start step-end`, `cubic-bezier(a, b, c, d)`, `steps(n[, start])`, and `<in / out / in-out / out-in>-<quad cubic quart quint sine expo circ back elastic bounce>` | `linear(...)` with stops |

Differences from CSS worth knowing: the box model is border-box (`width` includes padding and
border). A `transform` list is reduced to one translate, scale, rotate and skew composed in that
fixed order about the origin (translations and rotations add up, scales multiply), which is what
interpolates; a list that depends on its order (`rotate(..) translate(..)`) does not mean what it
means in CSS. Borders whose sides differ are painted as straight strips (exact for square
corners). A `card` pads all four sides by its `padding-left`. Inside a disabled scope the core's fade (`style.disabled_alpha`) still lies over what
`:disabled` rules paint; set it to 1000 to let the sheet decide alone. A hover rule that moves
the widget out from under the pointer flickers, as it does in a browser.

**Computed styles.** The sheet is parsed once into flat integer tables (names are hashes). A
computed style is a record of `DSS_FIELDS` (108) ints, worked out once per (enclosing scopes,
type, class string, id, state bits) and cached in an open-addressing table;
`dss_computed(type, cls, id, state)` / `dss_value(cs, field)` read it without a `Ui`. Per
frame an idle widget costs a few string comparisons (a four-slot memo of name hashes), one
row look-up and one key comparison: no parsing, no matching, no allocation
(`dss_computed_count()` and `dss_pool_size()` stand still; tested). A widget in a transition
or animation owns a block of the same pool with `from`, `target` and `live` records; the block
returns to a free list when the motion ends. A gradient and a solid colour, or shadow lists of
different length, are made comparable first (a solid becomes a one-colour gradient, a missing
layer a transparent copy), so they animate too. Lengths animate when both ends have the same
unit; anything else switches half-way.

**Which types a screen uses** **[ONO-0479]**. `dss_record_types(True)` starts recording the type
names `dss_begin` and `dss_computed` are called with (every widget and part that asks the sheet
for its style), `dss_record_types(False)` stops; `dss_recorded_types()` is the list of distinct
names in the order first seen (a copy), `dss_record_clear()` empties it (at the start of a frame,
for that frame's types), `dss_recording()` says whether it is on. Off by default, and while off
it costs one test of a flag per call and allocates nothing (`test_dui_css.tg`: 100,000
`dss_computed` calls take the same time as before the flag existed, within the run-to-run noise
of a few per cent). It is for tests and tools: `test_gallery.tg` records what each gallery page
begins and checks that every one of them resolves to a rule, instead of a hand-kept list. A type
begun only on interaction (an open menu, a focused field, a dialog) is recorded only on a frame
that shows it.

#### Motion (`dui_fx`)

Precision: **16.16 fixed point** (`DFX_ONE` = 65536) for progress, eased values and scales;
angles in 24.8 degrees, geometry in 24.8 pixels, time in whole milliseconds of `ui.time_ms`.
`dui_anim`'s permille is too coarse here: 1/1000 of a 600 px slide is a visible 0.6 px step, an
overshooting curve needs head-room above 1, and cubic-bezier inversion, the spring integrator
and the matrices need the fraction bits. 16.16 is also what the painter's matrices use, every
product fits in 64 bits, and the result is the same on every target (no floats).

- **Easing**: `dfx_ease(kind, t)`. Kinds 0..5 are `dui_anim`'s; then ten families (quad, cubic,
  quart, quint, sine, expo, circ, back, elastic, bounce) in four modes (in, out, in-out, out-in):
  48 kinds, plus `dfx_bezier(x1, y1, x2, y2)` and `dfx_steps(n, jump_start)` handles. Every mode
  is derived from the family's `in` curve, so back and elastic use one constant set in all modes.
- **Transitions**: `dfx_transition(ui, id, target, dur_ms, easing, delay_ms)` returns the value
  this frame; a new target starts from the value now showing. `dfx_transition_color`,
  `dfx_transition_from`. **Springs**: `dfx_spring(ui, id, target, stiffness, damping)`,
  semi-implicit Euler in fixed 4 ms steps (frame-rate independent), snaps and stops when near
  and slow. **Keyframes**: `dfx_anim_progress(elapsed, dur, delay, iterations, direction, fill)`,
  `dfx_keyframes(offsets, values, easing, p)`, `dfx_animate(ui, id, ...)` on the frame clock.
  **Timelines**: `dfx_tl_begin / sequence / parallel / tween / wait / end`, `dfx_tl_value`,
  `dfx_tl_play`.
- Nothing at rest asks for a frame: each of these calls `ui.request_repaint` only while its
  value still changes (tested per feature, and for styled widgets in `test_dui_css.tg`).
- **Ready-made motions**: `dfx_press_begin/end` (press-scale), `dfx_lift_begin/end`
  (hover-lift), `dfx_ripple`, `dfx_pulse_begin/end`, `dfx_shake_begin`, `dfx_bounce_begin`,
  `dfx_shimmer` (skeleton sweep), `dfx_enter_begin/end` (fade / slide / scale in and out),
  `dfx_presence`.

#### Transforms

`dfx_transform_begin(ui, ox, oy, tx, ty, sx, sy, rot, skx, sky)` ... `dfx_transform_end(ui)`
(also `dfx_translate_begin`, `dfx_scale_begin`, `dfx_rotate_begin`, `dfx_matrix_begin`); they
nest. **Decision: a transform is a draw-list state command, not geometry rewritten by the
core.** `DUI_CMD_XFORM` (13) carries a 2 x 3 matrix and its inverse (5.1); it stays in force
like a CLIP. The rasterizer applies it, because only there can everything follow: the painter
maps every outline point, so rounded boxes, strokes, ellipses, arcs, paths and gradients (through
the inverse matrix) are **exact** and stay anti-aliased; the core could not have rewritten text or
images into anything its commands can express. An identity transform emits nothing.

| | Under translate / scale | Under rotate / skew |
|---|---|---|
| Shapes, gradients | exact | exact |
| Whole-pixel translation | the untransformed integer routines: pixels identical to painting moved by hand | |
| TrueType text | rendered at size x scale, placed with sub-pixel bilinear resampling | rendered upright at size x scale into a scratch surface and resampled bilinearly: smooth, slightly softer than upright text, no hinting |
| Built-in bitmap font | each run of lit pixels as a transformed rectangle | the same: hairline seams can show between runs |
| Shadows | exact (mask re-derived for the scaled box and blur) | the upright mask resampled |
| Images | follow | **drawn upright** at the transformed position, clipped to the transformed bounds (not rotated) |
| Clip set inside | exact | its bounding box (the clip in force outside stays exact) |
| Hit-testing | exact | exact: the pointer goes through the inverse matrix of the frame the hit rectangles are from |
| Dirty rectangles | bounds of the transformed command; partial repaint == full repaint (tested) | the same |

Known limits: the drag-through search (`_find_under_drag`) and drag deltas stay in device
space; a layer (popup, window) begun inside a transform is not transformed; radial gradients on
polylines are not supported.

#### Effects

Delivered: opacity group (`dfx_opacity_begin / _end`: every command of the group is faded, so
overlapping translucent parts show through each other, unlike a flattened group); drop shadow
and glow (`dfx_drop_shadow`, `dfx_glow`: the cached blurred masks of the painter, of the item's
box, not of its pixels); colourise (`dfx_colorize_begin / _end`: move every colour of a group
towards a tint); a disc clipped to a rounded box (`dfx_clipped_circle`, what the ripple uses);
radial gradients (`DUI_GRAD_RADIAL`).

**Left out: blur** (backdrop or of a group). Measured with `bench_css`: three box passes
(the cheap stand-in for a Gaussian) over one 240 x 80 region take 8.8 ms natively and 362 ms
under the interpreter, against 13.3 ms for rasterizing the whole 1280 x 720 frame of 200
styled buttons; the whole surface takes 500 ms. A blur has to be redone whenever anything under
it changes, so one small frosted panel would cost two thirds of a frame. It waits for a GPU
renderer (6.4). Soft looks that do not depend on what lies underneath (shadows, glows) are there.

#### Cost

`bench_css_win32.tg` (native) and `bench_css.tg` (interpreter): 200 `dss_button`s with a
shadow on 1280 x 720, built-in font, ms per frame (one run each on the development machine; the interpreter figures move by a quarter from run to run).

| 200 styled buttons | build, native | full raster, native | build, `tigr run` | full raster, `tigr run` |
|---|---|---|---|---|
| idle | 0.9 | 13.3 | 68 | 1 839 |
| all animating a colour (keyframes) | 1.1 | 13.2 | 72 | 1 709 |
| all animating a sub-pixel translation | 2.5 | 28.8 | 164 | 3 628 |
| all animating scale + rotation | 2.4 | 88.2 | 172 | 11 963 |
| ... without shadows | 2.0 | 32.0 | 188 | 4 255 |
| ... without shadows and text | 1.7 | 6.5 | 171 | 1 125 |

An idle styled widget costs 4.5 µs to build natively; with dirty rectangles an idle frame is
1.2 ms in all (build and compare, nothing painted), and a host that honours
`DUI_REPAINT_NEVER` does not build it at all. Stepping a keyframe animation adds about 1 µs
per widget; a transform adds four state commands (XFORM and CLIP, in and out: about 8 µs). **The rasterizer
dominates everywhere**, and under rotation two things do: shadows (56 of 88 ms: each is an
upright blurred mask resampled through the matrix) and built-in-font text (25 ms: one painter
rectangle per run of lit pixels). The boxes themselves are cheap (6.5 ms for all 200, rotated,
with the background fill). A translation by whole pixels costs what no transform costs; by a
fraction of a pixel about twice that, because text and shadows leave the integer paths.

---

## 4. Input contract (back end → core)

Defined in `dui_types.tg`. This is the stable boundary; changes are additive (new event kinds, new
fields with defaults).

```python
class UiInput:
    screen_w: int            # surface size, physical pixels
    screen_h: int
    scale_permille: int      # 1000 = 100 %
    time_ms: int             # monotonic clock
    focused: bool            # the surface has keyboard focus
    pointer_x: int           # state at the end of the batch
    pointer_y: int
    pointer_present: bool    # False: mouse outside the surface / no finger down
    buttons: int             # bit (1 << DUI_BTN_*) while that button is down
    modifiers: int           # DUI_MOD_SHIFT | DUI_MOD_CTRL | DUI_MOD_ALT | DUI_MOD_CMD
    events: list[int]        # ordered records of DUI_EV_STRIDE (4) ints: kind, a, b, c
    texts: list[str]         # strings referenced by text events
```

The scalars are a snapshot; `events` is the ordered batch since the last frame. Both exist because
they answer different questions: "where is the pointer now" (hover) and "what happened, in what
order" (a click that begins and ends within one frame, typed text, key repeats). Back ends call the
methods, which keep both views consistent, and never write the lists directly.

| Event | a | b | c | Back end calls |
|---|---|---|---|---|
| `DUI_EV_POINTER_MOVE` | x | y | | `pointer_move(x, y)` |
| `DUI_EV_POINTER_DOWN` | button | x | y | `pointer_button(button, True)` |
| `DUI_EV_POINTER_UP` | button | x | y | `pointer_button(button, False)` |
| `DUI_EV_POINTER_LEAVE` | | | | `pointer_leave()` |
| `DUI_EV_WHEEL` | dx | dy | | `wheel(dx, dy)` (pixels) |
| `DUI_EV_KEY_DOWN` | key | modifiers | repeat | `key(key, True)` |
| `DUI_EV_KEY_UP` | key | modifiers | | `key(key, False)` |
| `DUI_EV_TEXT` | text index | | | `text(s)` (committed text, any length) |
| `DUI_EV_IME_PREEDIT` | text index | sel start | sel end | `ime_preedit(s, start, end)` |
| `DUI_EV_IME_COMMIT` | text index | | | `ime_commit(s)` |
| `DUI_EV_TOUCH_DOWN/MOVE/UP` | touch id | x | y | `touch_down/move/up(id, x, y)` |
| `DUI_EV_FOCUS` | 1 gained / 0 lost | | | (planned helper) |

Keys: letters and digits are their upper-case ASCII code; named keys are `DUI_KEY_TAB`, `ENTER`,
`SPACE`, `ESCAPE`, `BACKSPACE`, `DELETE`, arrows, `HOME`, `END`, `PAGE_UP`, `PAGE_DOWN`,
`DUI_KEY_F1`… A key event says which physical key went down; the characters it produces arrive
separately as `DUI_EV_TEXT`. Widgets that take text never look at key events for characters.

Rules for back ends:

- Positions are relative to the surface's top-left, in physical pixels.
- `time_ms` must be monotonic. It drives animation and double-click timing; wall-clock time must not
  be used.
- Touch: call `touch_*`; the first finger (`touch id 0`) is mirrored to the pointer by `UiInput`
  itself, and `pointer_present` goes False when it lifts so nothing stays hovered.
- Clipboard paste: when `ui.out.paste_requested` is set, read the clipboard and deliver it as
  `text(s)` in the next frame. The core never reads the clipboard itself.
- **[ONO-0387]** Do not send `text(s)` for a key chord held with Ctrl or Cmd (Windows delivers
  `WM_CHAR` control codes for Ctrl+letter: drop them). The text field also discards control
  characters and turns line breaks and tabs in delivered text into spaces, so a careless back end
  or a multi-line paste cannot corrupt a single-line field.
- **[ONO-0387]** The `modifiers` snapshot (state at the end of the batch) is what the core reads
  for pointer presses: Shift held + click extends a text selection. Key events carry their own
  modifiers in the event record.
- After `begin_frame` returns, call `inp.frame_done()`.

Not yet in the contract, planned: dropped files, hovered files, pen pressure, gamepad navigation,
multiple windows (a `viewport id` per input and per output).

---

## 5. Output contract (core → renderer and back end)

### 5.1 Draw list

```python
class UiDrawList:
    cmds: list[int]          # records of DUI_CMD_STRIDE (8) ints
    strs: list[str]          # one str per TEXT command
```

Record: `[kind, x, y, w, h, color, p1, p2]`. Commands are painted in list order; later is on top.
Colors are `0xAARRGGBB`, straight alpha.

| Kind | x, y, w, h | color | p1 | p2 |
|---|---|---|---|---|
| `DUI_CMD_CLIP` | new clip rectangle, absolute, already intersected with its parents; in force until the next CLIP | | | |
| `DUI_CMD_RECT` | rectangle | fill or stroke color | corner radius | stroke width; 0 = filled, >0 = outline of that width drawn inside the rectangle |
| `DUI_CMD_LINE` | `x, y` = start; `w, h` = **end point** | color | thickness | |
| `DUI_CMD_TEXT` | top-left and measured size of the run | text color | index into `strs` | font handle: `(font_id << 16) \| size_px` |
| `DUI_CMD_IMAGE` | destination box, **24.8** (pixels * 256) **[ONO-0407]** | tint (`0xFFFFFFFF` = none; its alpha is the opacity) | offset of an 11-int block in `ext` (6.5) | image id (`UiImages`) |

Properties a renderer can rely on:

- The first command of every frame is a CLIP of the whole surface, the second is a RECT filling it
  with the window color. A renderer needs no state from the previous frame.
- CLIP commands carry absolute rectangles. Push/pop is resolved by the core, so a renderer keeps one
  current clip and nothing else.
- A rounded rectangle is a RECT with `p1 > 0`. A circle is a RECT with `p1 = w / 2`.
- A TEXT command is a single line in one font and one color; the core has already broken paragraphs
  into lines and positioned each run. The renderer does not lay out text. `w, h` are what the core
  measured with the same font, so a renderer may use them for culling.
- Every command is independent, so a renderer may cull commands outside the clip.

Planned commands (additive; a renderer that does not know a kind skips it and counts it, as
`UiFramebuffer.skipped` does today): `DUI_CMD_IMAGE_UV` (sub-rectangle of an image, for atlases and
nine-patch), `DUI_CMD_GRADIENT`, `DUI_CMD_TRIANGLES` (index into a per-frame vertex list, for charts
and custom painting), `DUI_CMD_PATH` (polyline/bezier with stroke or fill), `DUI_CMD_SHADOW`.

**[ONO-0403] Painter commands (exist).** Kinds 6..12 carry geometry in 24.8 fixed point (x, y, w, h
are pixels * 256) and put their extra parameters in a side list `UiDrawList.ext` (`p1` is an offset
into it; offset 0 means none, `ext[0]` is unused). Gradients are blocks in `ext`
(`[bx, by, bw, bh, deg, n, pos0, col0, ...]`, the box in 24.8, the angle in 24.8 degrees); a shape
with `p2 > 0` is filled with the gradient at that offset and its `color` is only the opacity (so
`fade_range` still fades it).

| Kind | Fields | `ext` at `p1` |
|---|---|---|
| `DUI_CMD_RRECT` 6 | x, y, w, h, color, p2 = gradient | `tl, tr, br, bl` radii |
| `DUI_CMD_RRECT_STROKE` 7 | x, y, w, h, color, p2 = gradient | `tl, tr, br, bl, width, align` (`DUI_STROKE_INSIDE / CENTER / OUTSIDE`) |
| `DUI_CMD_SHADOW` 8 | the casting box, color, p2 bit 0 = occluded (skip the inside) | `tl, tr, br, bl, dx, dy, blur, spread` |
| `DUI_CMD_ELLIPSE` 9 | the box, color, p1 = stroke width (0 = filled), p2 = gradient | none |
| `DUI_CMD_ARC` 10 | x, y = centre, w = radius, h = width, color | `a0, a1, cap` (24.8 degrees) |
| `DUI_CMD_SWEEP` 11 | the rounded box, color | `r, width, t0, t1, cap` (a stretch of the outline, 0..65536 per turn) |
| `DUI_CMD_PATH` 12 | the bounding box, color | `flags, width, n, x0, y0, ...` (flags: 1 fill, 2 closed, 4 butt caps) |
| `DUI_CMD_XFORM` 13 **[ONO-0444]** | integer pixels: the device clip in force where the outermost transform began (the limit of everything painted under it) | `a, b, c, d` (16.16), `e, f` (24.8), then the inverse matrix the same way: 12 ints. `p1 = 0`: back to the identity |

Emitters: `UiDrawList.rrect / rrect_stroke / shadow / ellipse / arc / sweep / path / gradient /
gradient_stops`, and on `Ui` the culled, layer- and clip-respecting `paint_rrect`, `paint_rrect4`,
`paint_gradient`, `paint_gradient_in`, `paint_stroke`, `paint_stroke4`, `paint_shadow1`,
`paint_shadow`, `paint_shadow_preset`, `paint_circle`, `paint_circle_stroke`, `paint_ellipse`,
`paint_arc`, `paint_sweep`, `paint_line`, `paint_polyline`, `paint_polygon`, `paint_text`.
`end_frame` reorders whole commands by layer and leaves `strs` and `ext` in place; the Win32 back
end's unchanged-frame check compares `ext` too.

**[ONO-0444] Transforms (exist).** XFORM is a state command like CLIP: it holds for the commands
after it, in every kind, until the next XFORM; `x' = (a x + c y) / 65536 + e`, `y' = (b x + d y) / 65536 + f`
in 24.8 pixels. CLIP rectangles that follow are in the transformed space (a renderer clips to
their bounding box under rotation) and never exceed the XFORM's base rectangle. Emitted by
`Ui.xform_push / xform_pop` (through `dfx_transform_begin / _end`, 3.13), which also keep the
pointer, the clip and the hit rectangles in the local space. A gradient block whose angle is
`DUI_GRAD_RADIAL` is radial: the first stop at the centre of its box, the last on the ellipse through its corners. A renderer
that does not know XFORM skips it and paints everything untransformed.

**[ONO-0407] Images (exist).** The pixels are not on `Ui` and not in the draw list: the
application (or back end) owns a `UiImages` registry (`dui_image.tg`, 6.5) and the draw list only
names an image id. The IMAGE ext block is `[id, version, sx, sy, sw, sh, tl, tr, br, bl,
sampling]`: source rectangle in 24.8 source pixels (`sw <= 0` = the whole image), corner radii in
24.8, `DUI_SAMPLE_NEAREST` / `DUI_SAMPLE_BILINEAR`. `version` is written as 0 by the core and
filled in by `UiImages.stamp(draw)` just before the list is compared or rendered, so two frames
that name the same image compare unequal once its pixels changed (unchanged-frame skip and
damage, 6.6). Emitters: `UiDrawList.image` (integer box, whole image) and `image_ex`;
`Ui.paint_image`, `Ui.paint_image_ex` (culled, layer- and clip-respecting) and the widget
`Ui.image(id, w_pt, h_pt)`. A GPU back end would upload a texture when the version it holds is
older than `UiImages.version(id)`.

### 5.2 Platform output

```python
class UiOutput:
    cursor: int              # DUI_CURSOR_ARROW | HAND | TEXT | RESIZE_H | RESIZE_V | NONE
    repaint_after_ms: int    # DUI_REPAINT_NEVER (-1) | 0 = next frame | n = within n ms
    copy_requested: bool     # put copy_text on the clipboard
    copy_text: str
    paste_requested: bool    # deliver the clipboard as text next frame
    ime_wanted: bool         # a text field has focus: enable IME / show the soft keyboard
    ime_x: int; ime_y: int; ime_w: int; ime_h: int     # caret rectangle
    open_url: str            # non-empty: open in the system browser
    wants_pointer: bool      # the UI is using the pointer (a host game/app should not)
    wants_keyboard: bool     # a widget has keyboard focus
```

`repaint_after_ms` is what makes the toolkit idle at zero CPU: the back end blocks in its event wait
with that timeout. Animations request `0` while running; a blinking caret requests ~500.

`ime_wanted` going from False to True means "show the soft keyboard / enable the IME"; True to False
means hide it. The caret rectangle positions the candidate window on desktop and lets a mobile back
end scroll or resize so the field is not covered by the keyboard.

**[ONO-0387]** Filled by the core now: `ime_wanted` and the caret rectangle (by the focused
`text_edit`, every frame it is focused; the rectangle is the caret itself, 1 pt wide, text height
plus 2 pt above and below), `copy_requested` + `copy_text` (Ctrl+C / Ctrl+X / Shift+Delete with a
selection; valid for that one frame), `paste_requested` (Ctrl+V; one frame), `cursor` =
`DUI_CURSOR_TEXT` over a text field, and `repaint_after_ms` for the caret blink
(`style.caret_blink_ms`) and a pending tooltip. Setters used by widgets: `out.set_ime(x, y, w, h)`,
`out.request_copy(text)`, `out.request_paste()`.

**[ONO-0401]** Cursor kinds added (a back end maps what it has and falls back to the arrow):
`DUI_CURSOR_RESIZE_NWSE` (6), `DUI_CURSOR_RESIZE_NESW` (7), `DUI_CURSOR_GRAB` (8),
`DUI_CURSOR_GRABBING` (9), `DUI_CURSOR_NOT_ALLOWED` (10), `DUI_CURSOR_MOVE` (11),
`DUI_CURSOR_COPY` (12), `DUI_CURSOR_HELP` (13); `DUI_CURSOR_COUNT` (14) sizes a back end's table.
Applications set one with `ui.set_cursor(kind)`. Animations request a repaint within
`style.anim_frame_ms` (10) while a value is moving, not `0`, and nothing once it has arrived.
`wants_pointer` is also True while a secondary or middle press is owned by a widget.

Planned: `window_title`, `window_close_requested`, `drag_window`, haptic feedback, and the
accessibility tree delta (section 8).

### 5.3 Layers

Popups, tooltips, menus and floating windows must paint above content submitted later. The core will
keep one draw list and one hit list per layer (`background`, `content`, `window[n]`, `popup`,
`tooltip`, `debug`) and concatenate them in `end_frame`, so the renderer still sees one ordered list
and hit-testing still sees one top-most-last list. Nothing in the contract changes.

**[ONO-0390]** Exists, with this mechanism (same result, one list instead of one per layer):

- Every draw command and every hit rectangle belongs to the layer that was current when it was
  emitted. A layer is an int key; higher keys are nearer the viewer:

  | Key | Layer |
  |---|---|
  | `DUI_LAYER_CONTENT` (0) | the background (the frame's first two commands) and ordinary content |
  | `DUI_LAYER_WINDOW + z` | one per window; `z` is its place in the stacking order (`DUI_MEM_WIN_Z`) |
  | `DUI_LAYER_POPUP + depth` | popups, combo lists, menus |
  | (no key) | the tooltip, appended after the sort, above everything |

  The `debug` layer does not exist yet.
- `begin_window` / `begin_popup` switch the current layer and `end_*` switch back. A switch starts
  a new **segment** of the draw list (`Ui.segs`: layer key, start offset) and sets the clip to the
  whole surface, so a layer is never clipped by the container it was submitted in.
- `end_frame` stable-sorts the segments by key (`UiDrawList.sort_segments`) and the hit rectangles
  by their key (`Ui.hit_keys`, `Ui.hit_owners`, parallel to `Ui.hits`). The renderer still gets one
  ordered list, hit-testing one top-most-last list. `strs` is not reordered.
- **Every segment begins with a CLIP command.** That is what makes the sort safe for a renderer
  that keeps only "the current clip": the content that resumes after a window starts with the clip
  that was in force before the window. Custom widgets need nothing special for this.
- A frame with no window and no popup has a single segment and is not touched at all: its draw
  list and hit list are exactly what the widgets emitted, in order.
- Keyboard focus order (Tab) follows the sorted hit list: content first, then windows from back
  to front, then the popup.
- A press on a rectangle owned by a window sets `Ui.front_id`; that window takes the next `z`
  when it is submitted, in the same frame.

Limits: one popup open at a time (no sub-menus); no modal layer; window `z` values only grow (they
are ints, one per click-to-front, so this is not a practical bound).

**[ONO-0401]** Two more layers, and one more thing painted after the sort:

| Key | Layer |
|---|---|
| `DUI_LAYER_CONTENT` (0) | as before |
| `DUI_LAYER_WINDOW + z` (2^30 + z) | as before |
| `DUI_LAYER_MODAL + n` (2^35 + n) | the n-th open modal: a scrim over the whole surface, then its panel. Above every window, below popups, so a combo or a menu opened from a modal works |
| `DUI_LAYER_POPUP + depth` (2^40) | as before |
| `DUI_LAYER_OVERLAY` (2^45) | application painting above everything (`begin_overlay`) |
| (no key) | the tooltip, last |

- The scrim is an ordinary hover-only hit rectangle on the modal's layer; "nothing below a modal
  reacts" is therefore the existing top-most-last hit rule, with no special case in hit-testing.
  Tab order is restricted to hit rectangles whose key is at least the top-most modal's.
- A click-to-front press only concerns window layers (`key < DUI_LAYER_MODAL`).
- The rubber band of `drag_select` is appended in `end_frame` as one more segment with the key of
  the layer its area was on, so the stable sort puts it after everything else on that layer.
- `fade_range` (disabled scopes) rewrites colors in place and moves nothing, so it does not
  interact with segments.

The modal layer exists now; sub-menus still do not.

---

## 6. Renderer

### 6.1 Software rasterizer (exists)

`UiFramebuffer` holds `w`, `h` and `pix: list[int]`, one int per pixel, `0xAARRGGBB`, row-major, top
row first. This is the task's "RGBA buffer" with the four channels packed into one int, chosen
because it is a quarter of the list operations per pixel and because it is exactly the memory layout
of a Win32 32-bit `BI_RGB` DIB and of an X11 depth-24 ZPixmap on little-endian machines: once the
buffer is a `list[u32]`, it can be handed to `SetDIBitsToDevice` or `XPutImage` as a pointer with no
conversion (`docs/ffi.md`: `list[T]` passes as `T*`).

`dui_render(fb, draw)` implements CLIP, RECT (filled, rounded, outlined), LINE and TEXT, with
straight-alpha source-over blending. Not implemented: anti-aliasing, IMAGE (counted in `fb.skipped`).
`dui_fb_to_ppm(fb)` returns a text PPM for looking at headless output.

**[ONO-0390]** `UiFramebuffer.text` dispatches on the font handle: font id 0 is the built-in
bitmap font as before; font id >= 1 is drawn by `dui_fonts_draw_text` (anti-aliased glyph coverage
blended with the same straight-alpha formula, clipped to the current clip). The TEXT command's
`y` is the top of the line box and the baseline is `ascent` below it. A TEXT command whose font
id is not registered draws nothing and is counted in `fb.skipped`. Shapes are still not
anti-aliased.

**[ONO-0403] Anti-aliased shapes.** `UiFramebuffer` holds a `DuiPainter` (`dui_paint.tg`) aimed at
its own pixels; `resize` re-targets it and `set_clip` is mirrored to it. Dispatch in `dui_render`:
a RECT with no radius and no outline stays the exact `fill_rect`; a square-cornered outline
(radius 0) stays the old integer `round_rect` (pixel-exact already); a RECT with a radius, filled
or outlined, is drawn by the painter (`aa_round_rect`: exact-area coverage of the rounded shape,
the outline inside the rectangle); a LINE that is horizontal or vertical is still one `fill_rect` (the same
pixels as before), any other LINE is an anti-aliased painter line with round caps; kinds 6..12
(5.1) go to `paint_cmd`. Two pixel expectations of the old tests moved with this (a button's top
edge next to its corner in `test_dui_raster.tg`, the radio outline's left-most pixel in
`test_dui_widgets.tg`, now checked within a tolerance). The translucent span blend blends red and
blue in one 64-bit int and computes `(v + 127) // 255` with shifts: the same pixels, about a third
of the time (a modal's scrim is a full-surface blend).

Next steps for the software path, in order:

1. **Dirty rectangles.** Keep the previous frame's draw list; if it is identical, skip rendering and
   presenting altogether (the common case when idle); otherwise repaint only the bounding box of the
   commands that differ. This is the single most useful optimization for a CPU renderer and needs no
   contract change. No timing claim is made here; it will be measured when a window exists.
2. **Anti-aliased edges** for rounded rectangles and lines (coverage from the distance to the edge,
   in fixed point).
3. **Images**: nearest and bilinear scaling, tint, alpha.
4. **`list[u32]` pixels** when the buffer has to be passed over FFI (needs fixed-width list elements
   to behave the same in `tigr run` and `tigr build`).

**[ONO-0396]** State after the first window. Step 1, first half (skip a frame whose draw list is
identical) exists, in the back end's `render_and_present` (7.1). Step 1, second half (repaint only
the bounding box of what changed) is now the most valuable next step: measured at 860 x 600, a
full repaint is 5.4 ms of rasterizing of which 2.0 ms is the background fill, plus 1.3 to 5 ms to
present (7.2), while a hover change touches a few thousand pixels. It needs a `dui_render` variant
that intersects every clip with a region, a diff of two draw lists (common prefix and suffix; the
middle is dirty, extended to the next CLIP), and a present call restricted to the region. Step 4 is
not done: the framebuffer is still `list[int]`, and the Win32 back end either copies it or uses the
DIRECT trick of 7.2.

**[ONO-0407]** Step 1 second half (6.6) and step 3 (6.5) exist. `dui_render(fb, draw)` still
skips IMAGE commands (counted in `fb.skipped`); `dui_render_images(fb, draw, images)` draws them,
and `dui_render_region(fb, draw, images, x, y, w, h)` repaints one rectangle.

### 6.2 Text

Text is the costly part of a self-drawn toolkit (ADR-0019, consequences). It is split so each phase
is useful by itself and nothing earlier blocks on anything later.

| Phase | Content | Depends on | Status |
|---|---|---|---|
| T0 | Built-in 5x7 bitmap font, ASCII, integer scaling, one cell per code point; unknown code points drawn as a box | nothing | exists |
| T1 | TrueType parser in pure Tigr (`cmap`, `head`, `hhea`, `hmtx`, `loca`, `glyf`, `kern`; composite glyphs), outline flattening, scanline coverage rasterizer with anti-aliasing, glyph cache keyed by (font, size, glyph); font bytes from `fs.read_bytes` | `fs.read_bytes` (exists) | exists (ONO-0388, `TEXT_NOTES.md`); **[ONO-0390]** wired into the core and the rasterizer through `dui_fonts.tg` |
| T2 | Line breaking (UAX #14 subset: spaces, hyphens, CJK between ideographs), multi-line labels, wrapping to `available_width`, text alignment, ellipsis | T1 | **[ONO-0390]** exists for breaks at spaces and newlines, long words broken between code points, alignment and "..." truncation (`dui_textlayout.tg`); it works with the built-in font too, so it does not depend on T1. Not done: breaks after hyphens, no-break space, CJK breaks |
| T3 | Font fallback chain (primary font → system fonts for missing glyphs), so Vietnamese, CJK and symbols render | T1; the back end supplies system font paths | planned |
| T4 | Shaping: `GSUB`/`GPOS` for ligatures, mark positioning and kerning pairs; needed for correct Vietnamese stacked diacritics in decomposed form, Arabic, Indic scripts | T1 | planned |
| T5 | Bidirectional text (UAX #9) | T2, T4 | planned |
| T6 | Colour emoji (`COLR`/`CBDT`), OpenType CFF outlines (`.otf`) | T1 | planned |

Notes:

- Precomposed Vietnamese (NFC, which is what keyboards and IMEs produce) needs only T1 + T3: each
  character is one glyph in fonts that cover Vietnamese. T4 is needed for decomposed input and for
  scripts that cannot be drawn without shaping. This ordering puts the project's own language on
  screen early.
- Metrics and rasterization share one font module, imported by both the core (`dui_text.tg`, to
  measure) and the renderer (to draw), the way egui's `epaint` fonts are shared. The core only needs
  advances and line metrics; it never touches glyph bitmaps.
- A font handle in a TEXT command is `(font_id << 16) | size_px`. Font 0 is the built-in font. The
  handle is opaque to the contract, so adding fonts changes no record layout.
- For the web target, a canvas back end may ignore all of the above and draw TEXT commands with
  `fillText`, as long as it reports metrics from `measureText` to the core through the same
  font-metrics interface (question Q6).

**[ONO-0390]** How the wiring is done, and what it fixes in the contract:

- **Registry.** `dui_fonts.tg` holds up to 4 faces in one module-level object (a field per slot:
  an element of a list of class instances cannot be passed to a function in this build).
  `fid = dui_fonts_load_file(path)` returns a font id >= 1, or 0 when the file is missing or not a
  usable TrueType font; the same path gives the same id. `dui_fonts_load_bytes(data)` registers a
  face from bytes. The registry is process-wide state; nothing is read until a load call, and no
  font file is stored in the repository (callers pass a path, for example a system font).
- **Selection.** `ui.style.set_font(fid, pt)`; `begin_frame` turns it into the frame's handle with
  `dui_font_select`. Default: font id 0, the built-in font, so applications and tests that never
  load a font see exactly the old metrics.
- **Metrics** (all in `dui_text.tg`, dispatching on the handle): `dui_text_width` and
  `dui_text_advance` are the run's advance (26.6 fixed point inside, rounded once per run);
  `dui_text_height` is ascent + descent; `dui_text_line_height` adds the line gap (built-in font:
  10 design pixels); `dui_text_index_at` returns the nearest caret stop, a caret stop being the
  rounded pen position after a code point, which is where the rasterizer puts the next glyph;
  `dui_text_fit` counts the leading code points that fit a width. Widget rectangles stay integral
  (Q5); fractional positions exist only inside a run.
- **TEXT command.** Unchanged layout. For font id >= 1: `x, y` is the top-left of the line box,
  `h` is ascent + descent, `w` the rounded advance, and the baseline is at `y + ascent`. A
  renderer needs the same registry (or its own font implementation with the same metrics).
- **Limits kept from T1**: one glyph per code point (NFC input), kerning from `kern` only, no
  hinting, no fallback chain: a code point missing from the selected face draws its `.notdef` box.

The built-in font's glyph table was entered by hand from the conventional 5x7 dot-matrix shapes. All
95 glyphs were rendered through the rasterizer and inspected by eye once; the letters used by the
tests are also checked pixel by pixel in `test_dui_raster.tg`.

### 6.3 Where the renderer runs

The software renderer is the reference: every other renderer must produce the same picture for the
same draw list, within anti-aliasing tolerance. Headless pixel tests are written against it.

### 6.4 GPU renderers (later) **[ONO-0486]**

The full study is in `docs/gpu_renderer_design.md`. The compiler items it needs are in
`docs/gpu_ffi_gaps.md`. Not written now (compiler first). The order is Direct3D 11 on Windows,
measured with the wall demo against 6.6, then OpenGL ES 3 on Android.

**Approach: instance records shaded analytically, as GPUI (Zed) does. No tessellation.**

- **Records.** A GPU renderer consumes the same `UiDrawList`. Each command becomes one or more
  fixed-size instance records of 96 bytes: quad, shape box, radii, kind parameters, paint
  (colour, tint, kind, texture page, transform and gradient index) and clip.
- **All fields are 32-bit integers in the draw list's own units:** 24.8 geometry and `0xAARRGGBB`
  colour. The shader converts them, so the CPU never writes a float.
- **One draw per batch.** A batch is a 4-vertex triangle strip per instance, with no vertex buffer
  and no index buffer.
- **Coverage in the pixel shader.** It is computed from a signed distance `d` in device pixels as
  `clamp(0.5 - d, 0, 1)`:
  - rounded boxes with per-corner radii, and inside strokes as the CSS inner box;
  - ellipses, capsules, arcs and outline sweeps;
  - shadows as an analytic Gaussian with σ = blur / 2.
- **Glyphs, bitmap-font glyphs and path masks** are the coverage bitmaps the CPU already makes. They
  are kept in R8 atlas pages and read with exact texel loads. Paths stay CPU-rasterized into the
  atlas.
- **Images** are sampled in the shader with this rasterizer's integer nearest and bilinear
  arithmetic, from a BGRA atlas page (sources up to 512 px) or the image's own texture.
- **Gradients** read this painter's own colour table, baked into a ramp texture.
- **State commands.** CLIP and XFORM become per-record fields, so they never break a batch.
- **Nothing to do for these.** Opacity groups, colourise and layers are already resolved in the
  draw list.

**Pipeline.** One shader pair (an "uber" shader with a kind branch) and premultiplied blending,
which equals this rasterizer's straight-alpha blend. Draws follow the list's painter order. A batch
ends only when a bound texture must change.

**Not expressible in one pass:** backdrop blur, which needs a render-to-texture pass. It comes in a
later phase.

**Structure.**

| Piece | Where | Knows UI? |
|---|---|---|
| Binding libraries `tigr-d3d11` (later `tigr-gles`) | outside DaomaiUI; reusable for video | no |
| `dui_render_gpu.tg` (draw list → records and batches) and `dui_atlas.tg` | DaomaiUI; pure Tigr, tested headless | yes |
| `dui_gpu_d3d11.tg` / `dui_gpu_gles.tg` (UI shader source plus a ten-method device interface `UiGpuDevice`) | DaomaiUI | the shader is UI-specific |

There is no general GPU abstraction layer.

**The software renderer stays the reference and the fallback.**
- **Reference.** Opaque whole-pixel content, bitmap-font text, TrueType text and 1:1 images must
  match it exactly. Blending, bilinear sampling and gradients must match within 1 level. Curved and
  diagonal edges and shadows have stated tolerances.
- **Fallback.** It is used under `tigr run`, where there are no C calls, when device creation fails,
  and after repeated device loss.
- **Dirty rectangles (6.6).** The identical-frame skip stays. A GPU frame is redrawn whole, and the
  damage becomes a present-region hint (`Present1`) later.

### 6.5 Images **[ONO-0407]**

**Registry.** `UiImages` (`dui_image.tg`) is owned by the application or back end, never by
`Ui`: the core only carries ids, and the pixels can be updated from a decoder without a UI frame.
`register(w, h, pixels) -> id` (ids start at 1; 0 means none), `update(id, w, h, pixels)` (same
size: a copy in place; another size: a new block, the old one counted as waste and compacted
when waste passes half the pool), `update_opaque` (the caller vouches every pixel has alpha 255:
no scan), `update_bgra(id, w, h, bytes, stride)` (a decoder's B, G, R, A byte rows, converted
once), `touch(id, opaque)` (pixels written in place), `free(id)`, `version(id)`, `width / height`.
Every change bumps the image's version.

**Pixel format: `0xAARRGGBB` ints, straight alpha, one list (`pool`) for every image.** It is the
framebuffer's own format, so the hot paths are a copy: `update` is one `copy_from`, and a 1:1
opaque nearest span is one `copy_from` per row into `fb.pix`. Straight (not premultiplied) alpha
keeps `update` a copy for opaque video frames (the common case) and matches the blend of every
other command; bilinear sampling of non-opaque images premultiplies on the fly so transparent
texels do not darken edges. An opaque flag per image (computed on `register` / `update`, trusted
on `update_opaque`) selects the fast paths. A byte format would need four list accesses per pixel
for no gain on this renderer.

**Rasterizer.** `dui_img_map_setup` maps destination pixel X to source `u = u0 + X * du` (16.16)
- a pure function of X, so a span clipped or drawn in pieces (dirty regions) gives exactly the
pixels it gives whole. Samples are clamped into the source rectangle (edge pixels repeat, no
bleeding from outside a sub-rectangle). Paths, fastest first: pixel-aligned square box, opaque,
untinted, 1:1 nearest -> row copies; opaque untinted nearest at any scale -> one indexed load per
pixel; opaque untinted bilinear -> an inlined two-lane (red+blue, green) interpolation; anything
else (tint, opacity < 255, translucent pixels, partial coverage) -> sample, tint, alpha-blend with
the framebuffer's formula. Rounded corners and fractional edges reuse the painter (`_dp_begin`,
`_dp_fit_radii`, `_dp_rrect_path`) and a copy of its sweep that fills each coverage span with
image samples instead of a colour, so an image with radius r has exactly the edge of `paint_rrect`
with radius r (`test_dui_image.tg` checks a white image against a white rounded rectangle). Tests:
exact 1:1, 2x nearest (each source pixel a 2 x 2 block), sub-rectangle, clipping, opacity, tint,
translucent pixels, bilinear within tolerance (ramps at 1:1, 2:1, 1.5x, premultiplied edges).

### 6.6 Dirty rectangles **[ONO-0407]**

`UiRepaint` (`dui_damage.tg`) keeps the previous frame as a `DuiDrawSeq`: per command a key
hash (kind, geometry, colour, params, the clip in force, ext block contents including gradients
and the image version, the string) and its pixel bounds (`dui_cmd_bounds`: generous for
anti-aliased edges, strokes outside, shadows' blur and offset, text overhang; clipped). Each frame:

1. `prepare` stamps image versions, builds the new sequence; if every key is equal, the frame is
   skipped (nothing rendered or presented).
2. `dui_damage` aligns the two sequences in order (equal keys match; on a mismatch a 48-command
   look-ahead resynchronises after insertions/removals) and adds the bounds of every unmatched
   command of either frame (old position and new position) to a `DuiRects`.
3. `DuiRects.reduce` merges overlapping rectangles and pairs whose union adds little area, until
   at most `max_rects` (8) remain.
4. Full repaint instead when: first frame, size changed, `invalidate()`, the damage exceeds
   `full_permille` (600 ‰) of the surface. A theme change is naturally a full repaint (the
   background command changes).
5. `dui_render_region` per rectangle: the framebuffer's region (`rx0..ry1`) is intersected into
   every clip, and commands whose bounds miss it are culled. The other pixels of `fb.pix` are left
   as they were (the previous frame), which is why the bounds must cover every pixel a command can
   touch.

**Debug comparison.** `set_check(True)` (`UiWindow.set_dirty_check`) also renders every partial
frame in full into a second framebuffer and counts differing pixels (`mismatch_px`,
`bad_frames`). `test_dui_damage.tg` runs scripted sequences with it (hover, typing, a popup opening
and closing, scrolling, a window dragged, an animation, one image updating): 0 pixels differ. The
wall self-test runs it over its whole interactive part (~60 frames) and reads the window back
after partial presents: 0 pixels differ.

**Measured** (`demo_wall_win32.exe --selftest`, 1280 x 720, 35 image tiles + a 300 x 534 rounded
large view on screen; one machine, so only indicative; ms per presented frame):

| scenario | full repaint: raster + present | dirty rectangles: raster + present | repainted px (dirty) |
|---|---|---|---|
| (a) hover over one button (fade, several frames) | 40.1 + 3.8 | 0.6 + 0.3 | ~35,000 (3.8 %) |
| (b) one tile's image updated | 37.9 + 3.6 | 1.3 + 0.3 | ~48,600 (the tile + the status line) |
| (c) 40 tiles at 5 fps + large view at 30 fps, 3 s, real loop | 39.7 + 3.8, 16.9 fps presented, large view 52 of 90 frames | 11.4 + 1.0, 34.9 fps presented, large view 89 of 90 frames | ~228,000 (25 %) |

Damage computation is 0.2-0.4 ms, UI build 1-1.7 ms. The full-frame raster of this page is
dominated by ~700,000 bilinear-scaled image pixels; dirty rectangles take an unchanged page from
that cost to the changed tiles' cost.

---

## 7. Back-end interface and the four targets

### 7.1 The interface

Tigr has no interfaces or traits to declare this against, so it is a convention: every back-end file
defines a class `UiWindow` with the methods below, and an application imports the one for its target
(`from dui_backend_win32 import UiWindow`). Selecting by target at build time is question Q3.

```python
class UiWindow:
    def open(self, title: str, width_pt: int, height_pt: int) -> bool    # create the surface
    def poll(self, inp: UiInput, wait_ms: int) -> bool
        # Wait up to wait_ms (-1 = until an event) for events, translate ALL pending events into
        # inp (size, scale, time, pointer, keys, text, IME). Returns False when the window closed.
    def apply(self, out: UiOutput)
        # Cursor shape, clipboard copy/paste, IME on/off + caret rectangle, open URL.
    def present(self, fb: UiFramebuffer)                                 # show the pixels
    def render_and_present(self, fb: UiFramebuffer, draw: UiDrawList)    # convenience: resize, render, present
    def close(self)
    # Services used through the above; also callable directly:
    def time_ms(self) -> int                    # monotonic
    def scale_permille(self) -> int             # DPI scale of the surface's monitor
    def clipboard_get(self) -> str
    def clipboard_set(self, s: str)
    def ime_set(self, enabled: bool, x: int, y: int, w: int, h: int)
```

That is the ADR's list (create surface, poll events, present frame, clipboard, IME, time, DPI scale)
and nothing more. Two loop shapes use it:

- **Application-owned loop** (Windows, Linux): the `while win.poll(...)` loop of 3.9. No callback
  from the toolkit into the application is needed.
- **Platform-owned loop** (web, Android): the platform calls an exported `frame()` function at its
  own pace (`requestAnimationFrame`, `Choreographer`/input callbacks). The back end exposes
  `dui_frame_begin()` / `dui_frame_end()` wrappers around the same `poll`/`apply`/`present` steps,
  and the application's entry point is a function the platform calls instead of a loop it runs.

Applications that keep their interface in one function `app_frame(ui, app)` and their state in one
class (as in 3.9) run under both shapes with a different ten-line `main` per shape.

**[ONO-0396]** What the first implementation (`dui_win32.tg`) fixed in this interface:

- The methods above exist with those signatures, except that `render_and_present` returns a
  `bool` (True when pixels were presented) and that `ime_set(False, ...)` only forgets the caret
  rectangle (the input method stays attached to the window).
- **`poll` decides when a frame runs, not just when messages exist.** It returns when at least one
  contract event was produced, when the surface changed (size, scale, focus, exposure), when a
  paste is due, when `wait_ms` has elapsed, or when the window is closing. A message that maps to
  no contract event (a timer, a pointer move over the title bar) does not end the wait: the back
  end goes back to sleep itself. So `while win.poll(inp, ui.out.repaint_after_ms)` runs exactly the
  frames the core needs and no back end has to be told what "nothing happened" means.
- **`poll` owns the snapshot fields.** It writes `screen_w`, `screen_h`, `scale_permille`,
  `time_ms` and `focused` on every call; applications never set them.
- **A paste is asynchronous by one frame**, as section 4 says: `apply` notes
  `out.paste_requested`, and the next `poll` reads the clipboard and delivers `inp.text(s)`.
- **One window per process** in this implementation: a window procedure is a top-level function
  (no closure), so the window's state is one module-level object. Several windows need a table
  keyed by window handle; the interface does not change.
- Additions that every desktop back end will want, so they are part of the convention from now
  on: `time_us()` (for measuring), `client_w()` / `client_h()`, `set_title`, `set_client_size`,
  `invalidate()` (repaint even if nothing changed), `set_skip_same(bool)`, and the public
  statistics `frames`, `skipped`, `waits`, `raster_us`, `convert_us`, `blit_us`.
- Test hooks, Win32-specific and named as such: `post`, `post_mouse`, `post_wheel`, `post_after`,
  `set_synthetic_only`, `set_track_leave`, `set_no_activate`, `capture`, `set_present_mode`.
- **Skipping unchanged frames belongs to the back end's `render_and_present`**, not to the core:
  it keeps the last draw list it rasterized and compares (6.1, step 1, first half). A frame whose
  draw list is identical costs the UI build and one list comparison, nothing else. Consequence for
  applications: something that changes on every frame (a frame counter, a time readout) defeats
  it; the demo refreshes its readout twice a second for that reason.

### 7.2 Windows (first target)

APIs (all user32 / gdi32 / kernel32 / imm32; reachable with `@extern("C", dll=...)`):

| Need | API |
|---|---|
| Surface | `CreateWindowExW`, `ShowWindow`, `DestroyWindow`, `IsWindow`, `GetClientRect` |
| Events | `PeekMessageW`, `TranslateMessage`, `DispatchMessageW`, `MsgWaitForMultipleObjects` (wait with timeout) |
| Pointer | `WM_MOUSEMOVE`, `WM_LBUTTONDOWN/UP`, `WM_RBUTTONDOWN/UP`, `WM_MOUSEWHEEL`, `TrackMouseEvent` + `WM_MOUSELEAVE`; touch through `WM_POINTERDOWN/UPDATE/UP` |
| Keys / text | `WM_KEYDOWN/UP` (virtual key → `DUI_KEY_*`), `WM_CHAR` (UTF-16 units → `text`), `GetKeyState` for modifiers |
| Present | `GetDC`, `SetDIBitsToDevice` with a 40-byte `BITMAPINFOHEADER` (top-down, 32 bpp, `BI_RGB`), `ReleaseDC` |
| Clipboard | `OpenClipboard`, `EmptyClipboard`, `GlobalAlloc`, `GlobalLock`, `RtlMoveMemory`, `GlobalUnlock`, `SetClipboardData(CF_UNICODETEXT)`, `GetClipboardData`, `CloseClipboard` |
| Cursor | `LoadCursorW(0, IDC_*)`, `SetCursor` |
| Time | `QueryPerformanceCounter` / `QueryPerformanceFrequency` |
| DPI | `SetProcessDpiAwarenessContext`, `GetDpiForWindow` (scale = dpi * 1000 / 96), `WM_DPICHANGED` |
| IME | `ImmGetContext`, `ImmSetCompositionWindow`, `ImmGetCompositionStringW`, `ImmReleaseContext`, `WM_IME_STARTCOMPOSITION/COMPOSITION/ENDCOMPOSITION` |

A first window is possible **without FFI callbacks and without struct marshaling**, which matters
because both are missing today:

- *No `WNDPROC`.* Create the top-level window from a predefined system class (`"STATIC"`), whose
  window procedure lives in user32. Input messages are *posted* to the thread queue, so the back end
  reads them from `PeekMessageW` before dispatching and never needs its own procedure. State that
  normally arrives through *sent* messages is polled once per frame instead: `IsWindow` (closed),
  `GetClientRect` (size), `GetDpiForWindow` (scale), `GetForegroundWindow` (focus).
- *No mixed-type structs.* `MSG` is 48 bytes and reads as a 6-element `list[int]` (hwnd, message in
  the low 32 bits, wParam, lParam, time/pt); `BITMAPINFOHEADER` is a 10-element `list[u32]`
  (`biPlanes` and `biBitCount` share one element); `RECT`, `POINT`, `COMPOSITIONFORM` are `list[i32]`.
- *No writes through raw addresses.* The clipboard's `GlobalLock` pointer is filled with
  `RtlMoveMemory(dest: int, src: list[u16], n)`, which the FFI can express.

Limits of that route, to be removed when callbacks land: no custom handling of `WM_PAINT` during a
modal resize (the window shows stale pixels while it is being dragged), no `WM_IME_*` composition
strings (they are sent, not posted, so only committed `WM_CHAR` text arrives: typing Vietnamese with
a system IME works, inline preedit display does not), no `WM_GETOBJECT` (accessibility), no
non-client customization. The proper back end registers its own class with a `WNDPROC`.

**What actually blocks the Windows back end today is not on that list:** `@extern` works only in
native builds (`tigr build`), and the native code generator does not yet compile the core
(`tigr build test_dui_core.tg` → `code generation failed: str method: not supported in native mode
yet (ONO-0142)`). `tigr run` compiles the core but rejects `@extern`. One of the two has to close
before any pixel reaches a real window (question Q2).

**[ONO-0396] Both closed; the back end exists (`dui_win32.tg`) and it is the callback-based one,
not the no-`WNDPROC` stopgap described above.** Native builds now compile the core and
`@callback("C")` exists, so the window has its own class and procedure. What was built, and what
the implementation settled:

- **Division of labour.** The window procedure (`dui_win32_wndproc`, a top-level `@callback("C")`
  function) answers what Windows *sends* (`WM_SIZE`, `WM_DPICHANGED`, `WM_PAINT`, `WM_SETCURSOR`,
  `WM_CLOSE`, focus, capture loss, `WM_IME_STARTCOMPOSITION`) and *records* input messages (mouse,
  wheel, keys, `WM_CHAR`) as raw 4-int records `(message, wParam, lParam, modifiers)` in a
  module-level list. It never sees a `UiInput`, because it cannot capture one. `UiWindow.poll`
  pumps the queue (`PeekMessageW` → `TranslateMessage` → `DispatchMessageW`) and then turns the
  records into contract events with `dui_win32_translate`, a pure function that is tested under
  `tigr run` (`test_dui_win32.tg`).
- **Modifiers are sampled when the message is received** (`GetKeyState` in the window procedure),
  not when the batch is translated, so a chord is right even if the frame runs late.
  **[ONO-0401]** For mouse messages Shift and Ctrl are also taken from the message's own wParam
  (`MK_SHIFT`, `MK_CONTROL`; `dui_win32_mouse_mods`, pure). For real input the two sources agree;
  it lets the self-test post a Ctrl+click without touching the keyboard.
- **[ONO-0401] Cursors.** `dui_win32_cursor_res(kind)` (pure, tested) maps every `DUI_CURSOR_*`
  to a stock `IDC_*` cursor: arrow, hand, I-beam, the four resize directions, `IDC_NO` for
  not-allowed, `IDC_SIZEALL` for move, `IDC_HELP`. Windows has no stock open or closed hand, so
  GRAB is the pointing hand and GRABBING is `IDC_SIZEALL`; COPY is the arrow. `UiWindow.set_cursor`
  loads the handle when the kind changes and `WM_SETCURSOR` keeps it; `cursor_handle()` and
  `stock_cursor(kind)` let the self-test check what the window shows. Custom cursor images
  (a real closed hand) need `CreateIconIndirect` and are not done.
- **Button messages carry their own position.** The translation moves the pointer to the
  message's coordinates before the press or release, so a click acts where it happened even when
  no move preceded it.
- **Text.** `WM_CHAR` units become `text(s)` one code point at a time; a high surrogate waits for
  its low surrogate. Control codes are dropped (they are keys), and so is anything typed with Ctrl
  held without Alt; Ctrl+Alt is AltGr and types. Vietnamese typed with an OS input method arrives
  this way as committed text. Inline preedit (I2) is not done: the core's text field has no
  preedit state yet, so the input method draws its own composition window, which the back end
  places at the caret (`ImmSetCompositionWindow`, `ImmSetCandidateWindow`).
- **Wheel.** One notch (120 units) is `DUI_W32_WHEEL_PT` = 48 points, scaled by the DPI scale; a
  notch towards the user is positive `dy` (further down a list). The system's "lines per notch"
  setting is not read yet.
- **Waiting.** `MsgWaitForMultipleObjectsEx(QS_ALLINPUT, MWMO_INPUTAVAILABLE)` with the core's
  `repaint_after_ms` as the timeout, `INFINITE` for `DUI_REPAINT_NEVER`. No `SetTimer` is needed.
  Measured in the self-test: 0.7 s of waiting used 0 ms of CPU time, and an idle demo window used
  0 ms over 3 s.
- **Painting.** Frames are drawn with `GetDC`, not by invalidating: `WM_PAINT` only happens when
  Windows exposes something. Its handler runs `BeginPaint`/`EndPaint` (the class brush fills newly
  exposed parts), shows the last frame again when the back end holds a copy (CONVERT mode), and
  marks the surface dirty so the application's next frame covers everything.
- **Presenting a `list[int]` framebuffer, two ways** (`UiWindow.present`):
  - *CONVERT*: copy the pixels into a `list[u32]` in a Tigr loop, then `SetDIBitsToDevice`.
  - *DIRECT*: hand `fb.pix` itself to `StretchDIBits`, described as a 32-bit image twice as wide
    (on a little-endian machine each 64-bit element is the pixel followed by four zero bytes),
    shrunk 2:1 horizontally in `COLORONCOLOR` mode from source x = -1, which makes GDI keep
    exactly the even columns. No per-pixel work in Tigr. Which column a 2:1 nearest-neighbour
    shrink keeps is not specified by GDI, so the back end proves it on a memory bitmap for every
    new width (`_dui_win32_probe_direct`) and falls back to CONVERT if the proof fails. The
    self-test also reads the real window back in both modes and compares every pixel with the
    framebuffer (0 of 516 000 differ in each). This is a workaround for `UiFramebuffer.pix` being
    `list[int]`; a `list[u32]` framebuffer (6.1, step 4) makes both paths unnecessary.
- **DPI.** The process is made per-monitor-v2 aware; the window is created for the system DPI and
  resized if its monitor differs; `WM_DPICHANGED` updates the scale and applies the rectangle
  Windows suggests (read through `memcpy` into a `list[i32]`). Only 100 % could be run on the
  development machine; other scales are exercised only by the arithmetic tests.
- **System requirement.** Windows 10 1703 or later: `SetProcessDpiAwarenessContext`,
  `GetDpiForWindow`, `GetDpiForSystem` and `AdjustWindowRectExForDpi` are imported by name, and a
  missing import stops the program at load time. Imports: user32, gdi32, kernel32, ntdll, imm32.

Measured frame times of `demo_win32.exe --selftest` (every frame fully built, rasterized and
presented; 169 draw commands, 70 of them text runs in Segoe UI at 11 pt; averages of 30 frames;
Xeon E5-2686 v4 at 2.3 GHz; the compiler is a debug-profile build of the Rust-hosted Tigr compiler
producing native code; 100 % scale; one run, and other runs on the same machine differed by up to
about 20 % per stage, so read the table as magnitudes):

| Client area | UI build | Rasterize | Pixel copy | GDI call | Total |
|---|---|---|---|---|---|
| 860 x 600, CONVERT | 2.1 ms | 5.7 ms | 4.2 ms | 0.8 ms | 12.8 ms |
| 860 x 600, DIRECT | 1.9 ms | 5.4 ms | none | 1.3 ms | 8.7 ms |
| 1280 x 720, CONVERT | 1.9 ms | 7.0 ms | 7.0 ms | 1.0 ms | 16.9 ms |
| 1280 x 720, DIRECT | 2.4 ms | 8.5 ms (best 6.8) | none | 5.6 ms (best 3.7) | 16.5 ms |

**[ONO-0401]** The demo has a second column now, so its final frame is larger: 208 draw commands,
86 of them text runs. One run of the self-test on the same machine, same conditions as the table
above: 860 x 600 CONVERT 2.4 + 6.8 + 4.5 + 0.8 = 14.5 ms, DIRECT 2.0 + 5.8 + 0 + 1.6 = 9.4 ms;
1280 x 720 CONVERT 20.1 ms, DIRECT 16.6 ms (UI build + rasterize + pixel copy + GDI call). The
table itself is the ONO-0396 measurement and was not redone.

Rasterizer breakdown at 860 x 600: filling the background 2.0 ms, the 70 text runs 2.1 ms, the 81
other shapes 1.1 ms; at 1280 x 720 the background alone is 3.5 ms. That is usable interactively at
these sizes (a full repaint in 9 to 17 ms) and it is not fast: the cost is per pixel touched, at
about 3 to 4 ns per list element read or written (`repros/win32_perf_list_index.tg`), so the
whole-surface work (background fill, pixel copy) dominates and grows with the window. A
maximized window on a 4K monitor would need roughly 30 ms for the background and as much again for
a pixel copy. In order of effect: repaint only what changed (dirty rectangles, 6.1 step 1, second
half); a `list[u32]` framebuffer, which removes the copy outright; cheaper list element access in
generated code, which speeds up everything above at once.

**[ONO-0407] Partial present.** `render_images_and_present(fb, draw, images)` (and
`render_and_present`, which calls it with no images) runs `UiRepaint` (6.6) and presents only the
damaged rectangles: DIRECT passes `StretchDIBits` a source sub-rectangle of the doubled-width
view (x and width doubled), CONVERT converts only those rows/columns into the `list[u32]` and
calls `SetDIBitsToDevice` per rectangle. GDI's source-y convention for top-down DIBs with a
sub-rectangle differs between functions and drivers, so the first partial present of each path
runs a probe (draw a marker into a sub-rectangle, read the window back) and picks the convention
that puts it in the right place; if neither does, that path presents the whole frame. A
`WM_PAINT` since the last frame (exposure) also forces a whole present. Dirty rectangles are on by
default (`set_dirty_rects(False)` turns them off); `last_area`, `last_rects` and `damage_us`
report each frame. The wall self-test checks the window read-back equals `fb.pix` after partial
presents.

Not done, and needed before this back end is more than a first window: frames during the
system's modal move/size loop (the application's loop is blocked inside `DispatchMessageW` while
the user drags the frame; the window shows the last frame and the class brush until the drag
ends), inline IME preedit, touch and pen (`WM_POINTER*`), `open_url`, more than one window, a
window icon and menu, minimum size, full-screen, drag and drop, high-contrast/theme change
notifications, accessibility (`WM_GETOBJECT`), and reading the wheel and double-click settings of
the system.

### 7.3 Linux

Two protocols; X11 first.

- **X11 through `libX11.so`**: `XOpenDisplay`, `XCreateSimpleWindow`, `XSelectInput`, `XMapWindow`,
  `XPending`/`XNextEvent`, `XPutImage` (or MIT-SHM later), `XLookupString`/`Xutf8LookupString`,
  selections for the clipboard (an event protocol, not a call), XIM or IBus for IME, `Xft.dpi` /
  XRandR for scale. `XEvent` is a 192-byte union read as a `list[int]`, the same trick as `MSG`.
  Needs no callbacks.
- **X11 without any library**: speak the X11 wire protocol over a Unix-domain socket in pure Tigr.
  Removes the libX11 dependency and all FFI, but needs a Unix-socket primitive in `net` (TCP to
  `localhost:6000+n` works only where the server listens on TCP, which is off by default).
- **Wayland**: either `libwayland-client.so` (callback-driven listeners: needs FFI callbacks and
  struct marshaling) or the wire protocol in pure Tigr over the Unix socket, which additionally needs
  file-descriptor passing (`SCM_RIGHTS`) and `shm_open`/`mmap` for shared buffers. Input method
  through `text-input-v3`, scale through `wp-fractional-scale`. Later than X11; XWayland covers
  Wayland desktops in the meantime.

Compiler needs: a Linux x86-64 target with ELF output (exists on the deferred `work` branch,
unmerged), `@extern` against `.so` (the FFI page lists the Linux shared-library path as missing).

### 7.4 Android

`NativeActivity` runs a native shared library with no Java code of ours:

- The system loads `libapp.so` and calls `ANativeActivity_onCreate(activity, savedState, size)`,
  where the library fills a table of **callbacks** (`onStart`, `onResume`, `onPause`, `onStop`,
  `onDestroy`, `onNativeWindowCreated/Destroyed`, `onInputQueueCreated/Destroyed`,
  `onConfigurationChanged`, `onLowMemory`). These run on the main thread; the application's loop
  runs on its own thread and receives them through a pipe (the `android_native_app_glue` pattern,
  to be rewritten in Tigr).
- Surface: `ANativeWindow_setBuffersGeometry`, `ANativeWindow_lock` → write the software framebuffer
  into the returned buffer → `ANativeWindow_unlockAndPost`. EGL + OpenGL ES later.
- Touch and keys: `AInputQueue_getEvent`, `AMotionEvent_getX/Y/PointerId/Action`,
  `AKeyEvent_getKeyCode`, driven by `ALooper_pollOnce`.
- Scale: `AConfiguration_getDensity` (160 = 100 %).
- Lifecycle: on pause, stop rendering and release the surface; on resume, request a full repaint.
  `Ui` holds no pixel resources, so it survives surface loss untouched.
- Soft keyboard and text: this is the part NDK C APIs do not cover. Showing the keyboard and
  receiving composed text (anything beyond raw key codes: Vietnamese Telex, CJK, swipe typing,
  autocorrect) goes through `InputMethodManager` and an `InputConnection`, which are Java. The
  back end therefore needs a few JNI calls (get the `InputMethodManager`, `showSoftInput`,
  `hideSoftInputFromWindow`) and, for real text input, a small Java-side `InputConnection` proxy or
  `GameTextInput`. Clipboard (`ClipboardManager`) and opening URLs (`Intent.ACTION_VIEW`) are JNI as
  well.

**Split with `tigr-android`:**

| In DaomaiUI's Android back end | In `tigr-android` |
|---|---|
| NativeActivity entry and lifecycle pump | The JNI bridge itself (call methods, convert strings, manage references) |
| Surface lock/post, later EGL | Generated bindings for the Android framework |
| Touch and key translation to `UiInput` | Permissions, intents, sensors, camera, Bluetooth, notifications, services, storage access, … |
| Soft keyboard show/hide, text input connection, clipboard, open URL, density | Everything an app calls that is not "draw and receive input" |

The back end uses the **bridge layer** of `tigr-android` (section 9, layer 1) for its handful of JNI
calls and none of the generated bindings, so an application that uses no Android API links none of
them. This keeps ADR-0019's rule (the back end does not depend on the rest of `tigr-android`) while
not duplicating a JNI implementation; if even the bridge must not be a dependency, the same five
calls can be written directly against the JNI function table inside the back end (question Q7).

Compiler needs, none of which exist: ARM64 (and x86-64 Android for emulators) code generation,
shared-library (`.so`) output with exported symbols, FFI callbacks, calling through a C function
table by index (JNI's `JNIEnv` is a pointer to a table of function pointers), reading/writing
memory at an address, threads usable from foreign entry points, and APK packaging/signing
(`tigr android build` exists as a command; its state was not examined here).

### 7.5 Web

- Tigr compiles to WebAssembly; a small hand-written `dui_web.js` is the back end's other half.
  JavaScript is the platform's API surface here, as Java is on Android; it is OS-call glue, not
  toolkit logic.
- The page has one `<canvas>`. JS listens for `pointer*`, `wheel`, `keydown/keyup`,
  `beforeinput`/`compositionstart/update/end` (on a hidden `<textarea>` that also brings up mobile
  keyboards and IMEs), `resize`, and `devicePixelRatio` changes, and calls exported WASM functions
  that append to the `UiInput` (the exports mirror its methods one to one).
- Each `requestAnimationFrame`, JS calls the exported `frame()`. Two presentation options:
  (a) the software framebuffer: JS wraps the WASM memory as `ImageData` and calls `putImageData`
  (identical pixels to every other target); (b) replay the draw list with Canvas 2D calls
  (`fillRect`, `roundRect`, `fillText`), which gets browser-quality text, shaping, bidi and emoji
  for free. Recommendation: (a) first for sameness and zero extra work, (b) as an option once text
  matters on the web (question Q6).
- Clipboard through the async Clipboard API; cursor through `canvas.style.cursor`; open URL through
  `window.open`.

Compiler needs, none of which exist: a WebAssembly back end, imports/exports, and a defined ABI for
strings and lists across the JS boundary (linear-memory offsets + lengths).

### 7.6 Compiler capabilities per target

"Today" = the build used for this task (`.scratch/bin-ast/tigr.exe`), checked by running it where
marked ✔/✘, otherwise taken from `docs/ffi.md` and `KNOWN_COMPILER_GAPS.md`.

| Capability | Headless | Win32 | Linux X11 | Android | Web | Today |
|---|---|---|---|---|---|---|
| Core runs under `tigr run` | ● | | | | | ✔ (195 checks pass) |
| Core compiles under `tigr build` (str methods, lists of str, classes in native code) | | ● | ● | ● | ● | **[ONO-0396]** ✔ with `.scratch/bin-win/tigr.exe`: the whole core, the rasterizer and the TrueType code build natively and the demo runs. Not native yet and avoided or replaced through FFI in the back end: `fs.exists`, `fs.write_text`, `time.*`, a usable `sys.argv`, `sys.exit` |
| `@extern` to any DLL, scalar + `list[T]` buffers | | ● | | | | ✔ native builds only (ffi.md) |
| `@extern` under `tigr run` | | ○ | ○ | | | ✘ (ffi.md); alternative to the row above for development |
| Fixed-width list elements (`list[u32]`, `list[u16]`) identical in run and build | | ● | ● | ● | ● | per ffi.md in native builds; not checked under `tigr run` |
| C strings (NUL-terminated, UTF-16) as parameters | | ○ | ○ | ● | | **[ONO-0396]** ✔ `s.encode_utf16z()` / `buf.decode_utf16()` (ffi.md); used for the class name, the title, the clipboard and the command line |
| FFI callbacks (Tigr function as C function pointer) | | ○ | | ● | | **[ONO-0396]** ✔ `@callback("C")` + `callback_address`; the Win32 window procedure and a `TIMERPROC` are Tigr functions |
| Struct marshaling (mixed field types) | | ○ | ○ | ● | | ✘; workaround: pack into `list[int]`/`list[u32]` |
| Read/write memory at an address | | ○ | ○ | ● | | ✘; workaround on Win32: `RtlMoveMemory` |
| Linux target + `.so` imports | | | ● | | | ✘ on `main` (ELF codegen exists on the unmerged `work` branch) |
| Unix-domain sockets in `net` | | | ○ | | | ✘ (only needed for the no-library X11/Wayland route) |
| ARM64 code generation | | | | ● | | ✘ |
| Shared-library output with exports | | | | ● | | ✘ |
| Call through a function-pointer table (JNI) | | | | ● | | ✘ |
| Threads callable from foreign entry points | | | | ● | | ✘ |
| APK packaging and signing | | | | ● | | not examined |
| WebAssembly back end + JS import/export ABI | | | | | ● | ✘ |
| Function values as arguments (for `run(app_frame)` helpers) | ○ | ○ | ○ | ● | ● | ✔ for named functions with an untyped parameter under `tigr run`; closures as values ✘ (E1026) |

● required, ○ needed only for the fuller version or an alternative route.

---

## 8. Text input (IME) and accessibility

Both are stated as phases, with what each phase does **not** do.

### 8.1 Text input

| Phase | What works | What does not |
|---|---|---|
| I0 (contract only; exists) | `DUI_EV_TEXT`, `DUI_EV_IME_PREEDIT`, `DUI_EV_IME_COMMIT` are defined; `Ui` accumulates committed text in `ui.text_in`; `UiOutput.ime_*` fields exist | no text field widget consumes them yet |
| I1 | `text_edit` single line: caret, selection with Shift+arrows and mouse, Home/End, word jump, Backspace/Delete, clipboard cut/copy/paste, undo/redo; consumes `DUI_EV_TEXT`. Headless-testable in full. Typing any language through a system IME works wherever the OS delivers *committed* text (Windows `WM_CHAR`, X11 `Xutf8LookupString`) | no inline preedit: the composition appears in the IME's own floating window |
| I2 | Inline preedit: the field draws the composing string underlined at the caret, reports the caret rectangle in `UiOutput.ime_*`, and replaces it on commit. Needs `WM_IME_COMPOSITION` (callbacks on Windows), XIM/IBus on Linux | |
| I3 | Mobile: soft keyboard show/hide tied to focus; surrounding-text queries and composing-region edits from the keyboard (`InputConnection` on Android, `beforeinput` on the web) mapped onto the text-edit state; keyboard type hints (number, email, password) | |
| I4 | Multi-line editing, wrapping, scrolling to the caret; grapheme-cluster-aware caret movement (UAX #29), which needs shaping T4 for scripts where clusters span code points | |
| I5 | Bidirectional caret movement and selection (with T5) | |

The text-edit state machine (`dui_textedit.tg`) has no platform dependence: its inputs are key
events, text events and preedit events; its outputs are the new string, caret and selection. All of
I1 and the logic of I2–I4 can be built and tested headless today by feeding synthetic events.

**[ONO-0387]** I1 exists except for these parts: mouse double-click word selection (needs
double-click timing in the core) and Insert-key clipboard chords (no `DUI_KEY_INSERT` yet). Present:
caret and selection with Shift+arrows, click, Shift+click and drag; Home/End; Ctrl+Left/Right word
jump and Ctrl+Backspace/Delete word delete; Ctrl+A/C/X/V; Ctrl+Z, Ctrl+Y and Ctrl+Shift+Z (a run of
typing is one undo step); Enter reports `submitted`; Escape leaves the field and keeps the text;
horizontal scrolling keeps the caret in view; `UiTextEdit.max_len`. Focus by Tab selects the whole
content, focus by click places the caret. The core measures only through `dui_text_advance` and
`dui_text_index_at` (in `dui_text.tg`), so a real font changes two functions and no widget code.

**[ONO-0390]** Double-click word selection exists (`UiTextEdit.select_word`; words as for
Ctrl+Left/Right, so accented Vietnamese letters never split a word). While the button of a double
click is held, the selection changes only once the pointer has moved past the drag threshold, then
it extends from the word's start by code point (not word by word). With a TrueType font the caret,
the selection and pointer placement use the face's advances; `text_edit` itself did not change for
that. Still missing: triple click, Insert-key chords, inline preedit.

Caret positions are measured in code points in I1–I3 (one code point = one caret stop). That is
correct for precomposed Vietnamese, Latin, Cyrillic, CJK; wrong for decomposed sequences, emoji with
modifiers and Indic scripts until I4.

### 8.2 Accessibility

A self-drawn toolkit is invisible to screen readers unless it publishes its own tree. Honest status:
nothing exists; the design keeps the door open and costs nothing until then.

| Phase | Content |
|---|---|
| A0 (exists) | Keyboard operability: Tab order, Enter/Space activation, visible focus ring. Stable widget ids. High-contrast-capable theme fields. Scale follows the OS setting. |
| A1 | Every widget reports role, label, state (checked, expanded, disabled), value and rectangle while it runs: `ui.a11y_node(id, role, label, state)`, called by the built-ins next to `interact`. Collected into a flat per-frame list (`dui_a11y.tg`), headless-testable: assert the tree for a given UI. Off by default, enabled when the back end says an assistive client is attached. |
| A2 | Tree diff between frames → `UiOutput` events (focus changed, value changed, node added/removed). Actions from assistive technology (activate, focus, set value, scroll into view) arrive as `UiInput` events addressed by widget id. |
| A3 | Platform adapters: Windows UI Automation (COM provider interfaces: needs callbacks and COM vtables), Linux AT-SPI2 (D-Bus: needs Unix sockets, can be pure Tigr), Android (`AccessibilityNodeProvider` through JNI), web (a hidden parallel DOM tree with ARIA roles kept in sync by `dui_web.js`). |

The A1 node list has the shape that AccessKit standardized for egui (a tree of nodes with roles and
properties keyed by stable ids, plus an action channel back), because that shape maps onto all four
platform APIs. A3 is a large piece of work per platform and waits on the same FFI items as the back
ends; A1 and A2 do not wait on anything.

Not planned before A3 exists: claiming accessibility compliance of any kind.

---

## 9. `tigr-android` outline

Outline only. A separate module (its own directory and release), as ADR-0019 decides.

**Layer 1: JNI bridge** (`android_jni.tg`, hand-written, small)

- Obtains `JavaVM*` and the activity object from the `ANativeActivity` the system passes in;
  attaches the calling thread to get a `JNIEnv*`.
- Wraps the JNI function table: `FindClass`, `GetMethodID`, `GetStaticMethodID`, `Call<Type>Method`,
  `CallStatic<Type>Method`, `NewObject`, `Get<Type>Field`, `NewStringUTF`/`GetStringUTFChars`
  (plus UTF-16 variants, since JNI's "modified UTF-8" is not UTF-8 for supplementary characters),
  array access, `ExceptionCheck`/`ExceptionClear`, `NewGlobalRef`/`DeleteLocalRef`.
- Java objects are `int` handles on the Tigr side, wrapped in small classes that own a global
  reference and release it when dropped (Tigr's deterministic drop fits JNI reference management
  well).
- A pending Java exception after any call becomes a Tigr exception carrying the Java class name and
  message.
- Class and method ids are looked up once and cached.

**Layer 2: generated bindings** (`android_<package>.tg`, produced by a tool, never edited)

- A generator written in Tigr reads `android.jar` from the SDK (a ZIP of `.class` files:
  `tigr-zip` and `tigr-deflate` already exist; a class-file parser for the constant pool, methods,
  descriptors and the `Signature`/`Deprecated` attributes is new and small).
- For each public class it emits a Tigr class with one method per public Java method: the body is a
  cached method-id lookup plus the right `Call…Method` with converted arguments. Overloads become
  suffixed names (`put_string`, `put_int`); constants become module constants.
- Output is split by Java package and API level so an application imports only what it uses.
  Because imports are by name (`from android_content import Intent`), unused bindings cost nothing.
- Callbacks from Java into Tigr (listeners, `BroadcastReceiver`, `Runnable`) need a Java-side
  proxy: one small generic `InvocationHandler`/proxy class shipped as precompiled `.dex` inside
  `tigr-android`, forwarding to a native method that dispatches to a Tigr function by handle. This
  is the only Java in the system and it is fixed, not per-application.

**Layer 3: hand-written conveniences** (`android_app.tg`)

- Permissions (`request_permission("CAMERA")` with the result delivered as an event), intents,
  toasts, notifications, file pickers, sensors: thin, Pythonic wrappers over layer 2 for the common
  cases, so most applications never touch raw bindings.

**Lifecycle**

- `tigr-android` owns nothing about the activity lifecycle when DaomaiUI is present: the UI back end
  owns the `NativeActivity` callbacks and exposes lifecycle events (`paused`, `resumed`,
  `low_memory`, `destroyed`) that applications poll. Headless Android programs (a service, a command
  run through `app_process`) use the bridge without DaomaiUI.

**What may use what**

| | Layer 1 bridge | Layer 2 bindings | Layer 3 conveniences |
|---|---|---|---|
| DaomaiUI Android back end | yes (keyboard, clipboard, URL) | no | no |
| Applications | rarely | yes, by import | yes, by import |
| Other libraries (`tigr-adb`, …) | if they need it | yes | yes |

**Depends on**: everything in the Android column of 7.6, plus the class-file parser.

---

## 10. Roadmap

For each phase: what can be built and tested **today under `tigr run` with no window**, and what
waits on a compiler capability. "Today" items have no dependency outside this directory.

| Phase | Content | Headless today | Waits on |
|---|---|---|---|
| **0. Contract + core slice** | This document; `dui_types`, `dui_ui`, `dui_text`, `dui_style`, `dui_raster`, `dui_font5x7`; 195 checks | **done** | nothing |
| **1. Core widgets** | `text_edit` (I1), `slider`, `radio`, `progress`, `selectable`, `tooltip`, `image`; explicit sizes, alignment, wrapping, indent; `UiResponse` drag fields; double click; disabled state; debug overlay for id clashes | all of it | nothing |
| **2. Containers and state** | scroll areas (wheel, drag, bars), layers (5.3), popups, `combo`, menus, panels, floating windows, grid/table; animation helpers; store garbage collection; multi-line labels with the bitmap font | all of it | nothing |
| **3. Real text** | TrueType parser and rasterizer (T1), line breaking (T2), fallback (T3); anti-aliased shapes; dirty rectangles; image scaling | all of it (fonts read with `fs.read_bytes`; pixels asserted or dumped to PPM/PNG via `tigr-image`) | nothing for correctness; a compiled build for acceptable speed at large sizes |
| **4. Windows back end** | no-`WNDPROC` window, GDI blit, mouse, keys, `WM_CHAR` text, clipboard, cursor, DPI, timed wait; then the callback-based window with IME preedit (I2) | message translation tables and the `MSG`/`BITMAPINFOHEADER` packing can be unit-tested as pure functions | **[ONO-0396]** first window done with the callback-based design (7.2): GDI blit, mouse, wheel, keys, `WM_CHAR` text, clipboard, cursor, DPI, blocking timed wait, IME window placement. Open: frames during the modal move/size loop, IME preedit (I2), touch, several windows, dirty rectangles |
| **5. Linux back end** | X11 (libX11 or wire protocol), clipboard selections, XIM/IBus | the X11 wire encoder/decoder as pure functions | Linux target on `main`; `.so` imports or Unix sockets |
| **6. Accessibility A1–A2, text I3–I4** | a11y node list and diff; grapheme-aware editing; shaping T4 | all of it | nothing |
| **7. GPU renderers** | **[ONO-0486]** instance records, atlas, D3D11 then GLES (6.4) | record and batch output, checked against `dui_render` through a CPU evaluation of the shader | **[ONO-0486]** for a first D3D11 window nothing: COM calls, out-parameters and memory structures exist in `tigrc`. For scale: `docs/gpu_ffi_gaps.md` G2–G5. GLES needs the Android items |
| **8. Android** | NativeActivity back end; `tigr-android` layers 1–3 | class-file parser and binding generator (run on `android.jar`, assert generated text) | ARM64, `.so` output, callbacks, function-table calls, threads, APK packaging |
| **9. Web** | WASM back end file + `dui_web.js` | the JS side can be developed against a recorded draw list | WebAssembly back end |
| **10. Platform accessibility (A3), bidi (T5/I5), emoji (T6)** | UIA, AT-SPI2, Android, ARIA adapters | AT-SPI2 message encoding | per-platform FFI as above |

Phases 1, 2, 3 and 6 are pure-Tigr work that can proceed in parallel with compiler self-hosting,
which is what ADR-0019 asks for. They are also where most of the toolkit's size is. Phase 4 is the
first that produces something a person can click; its blocker is small and specific.

Suggested task split for phases 1–3 (independent files, so parallel workers do not collide):
`dui_textedit.tg` + its test; `dui_scroll.tg` + its test; `dui_ttf.tg` + `dui_glyph.tg`
+ tests; widgets and layout additions in `dui_ui.tg` (one worker at a time on that file).

**[ONO-0390]** State of phases 1–3 after that task. Done: everything in the rows above except
`image`, `selectable` lists beyond the plain row, alignment/wrapping of *rows* (`begin_row_rtl`,
`begin_row_wrapped`), `set_next_height`, the disabled state, the id-clash overlay, panels,
grid/table, animation helpers, store garbage collection, font fallback (T3), anti-aliased shapes,
dirty rectangles and image scaling. Next in line, all headless: sub-menus and a modal layer;
window resize/collapse; drag-scroll that starts on a child widget plus inertia (touch); multi-line
`text_edit` on top of `dui_text_wrap`; a fallback chain so a missing glyph is taken from a second
face; a per-face code point → glyph cache (measuring is a `cmap` binary search per code point).

**[ONO-0401]** Done from the lists above: the `UiResponse` drag fields and the rest of the response
model, the disabled state, animation helpers (with reclaiming of their own state), the modal
layer, drag that starts on a child widget (`DUI_SENSE_DRAG_THROUGH`; scroll areas do not opt in),
context menus, the rubber band, cursor kinds, raw key and wheel access. Still open from those
lists: `image`, row alignment/wrapping, `set_next_height`, the id-clash overlay, panels,
grid/table, garbage collection of the `(id, key)` store, sub-menus, window resize/collapse,
inertia, multi-line `text_edit`, font fallback, anti-aliased shapes, dirty rectangles.

---

## 11. Compiler limits met and how the design absorbs them

All found with `.scratch/bin-ast/tigr.exe`. Repros are in `repros/`.

| Limit | Repro | Consequence in the design | When it is fixed |
|---|---|---|---|
| ICE (MIR verification, "borrowed element/field … used where it could be moved") when a call appears in the arguments of a method call on an object-typed field: `self.draw.rect(..., self.px(4))` | `ice_field_method_with_call_arg.tg` | bind the call's result to a local first | no API change; internal tidy-up |
| **[ONO-0387]** With `.scratch/bin-ui/tigr.exe` the case above is no longer an ICE but a clean `E0390 ... bind the operands first`; the workaround is unchanged. A new ICE of the same family remains: `%` or `//` by a **non-constant** divisor inside the arguments of a method call on an object-typed field, `self.out.request_repaint(blink - el % blink)` ("borrowed element/field … escapes its block") | `ice_field_method_with_mod_arg.tg` | bind the expression to a local first | no API change |
| **[ONO-0390]** Two more shapes of the same ICE: `//` (by a named constant) inside the index of a list field in a method that has a branch, `self.keys[hi // STRIDE]`; and a short-circuit `and` inside the arguments of a method call on an object-typed field, `self.last.set_gesture(a == b, pressed and self.dragging)` | `ice_field_index_with_floordiv.tg`, `ice_field_method_with_and_arg.tg` | bind the expression to a local first | no API change |
| **[ONO-0390]** An element of a list of class instances cannot be passed to a function (E0390, "a borrow of an owned list element can only be used right away"), and a parameter cannot be moved into a field of a module-level object (E0403) | (clean diagnostics; shown in the header of `dui_fonts.tg`) | the font registry has one field per face (4 slots) and stores a face from the local that owns it | a `list[DuiFace]` registry without a fixed size |
| Same ICE when a function that contains any branch assigns a field of a nested object: `if c: ...` then `self.last.x = 3` | `ice_nested_field_write_with_branch.tg` | nested objects are only mutated through their own methods (`UiResponse.reset/set_state/set_changed`, `UiOutput.set_cursor/set_wants`) | no API change |
| A class instance returned by a method cannot be used as a temporary (`if ui.button("x").clicked:`, `f(ui.button("x"))`) → E0406 | `e0406_method_result_temporary.tg` | widgets return `bool`/the edited value; full response in `ui.last` | question Q1 |
| A subclass does not see base-class fields → E0351 | `e0351_inherited_fields.tg` | `Ui` is one class in one file | split core/widgets across files if wanted |
| No `with` (E0290); closures cannot be passed as values (E1026) | `unsupported_misc.tg` | regions are `begin_x()`/`end_x()` pairs, checked for balance in `end_frame` | question Q4 |
| No method parameter defaults (E0390) | `unsupported_misc.tg` | every argument is explicit; variants get their own method name (`rect` / `rect_stroke`) | add defaults (`radius=0`) without breaking callers |
| No `list * n`, no `list.clear()` (E0390) | `unsupported_misc.tg` | append loops; clearing by assigning a fresh annotated empty list | internal tidy-up |
| Dict keys must be `str` (E0390); owned values in dicts are unsound (gap #45) | `unsupported_misc.tg` | retained store and hit list are flat `list[int]` with linear search; no objects in containers anywhere | switch the store to `dict[int, int]` |
| `__init__` accepts only simple assignments (gap #22) | (known) | constructors only set literals and `X()`; real setup happens in `begin_frame`/`resize` | internal tidy-up |
| `@extern` only in native builds; native build cannot compile the core (ONO-0142) | 7.2 | no real window yet | phase 4 starts. **[ONO-0396]** fixed: the core builds natively |
| **[ONO-0396]** ICE (MIR verification, "the borrowed element/field … is used where it could be moved") when a list-typed *field* is written directly as an argument of an `@extern` call: `lstrlenW(_H.buf)`, `StretchDIBits(..., fb.pix, ...)` | `win32_ice_field_list_in_extern_args.tg` | every FFI call that needs a field's list goes through a small Tigr function taking the list as a parameter (`_dui_win32_blit_list`, `_dui_win32_present_direct`, `_dui_win32_convert`); `UiWindow.open` is split into helpers for the same reason | internal tidy-up |
| **[ONO-0396]** A list element load or store costs about 3 to 4 ns in native code (540 000-element loops: fill 3 to 4 ns, copy 7 to 8 ns per element) | `win32_perf_list_index.tg` | frame time is per pixel touched (7.2); the DIRECT present path exists to avoid one such loop | the rasterizer and the pixel copy get faster with no source change |
| **[ONO-0396]** `sys.exit(code)` does nothing (both modes); `print` output is buffered with no flush, so `ExitProcess` through FFI loses it | `win32_sys_exit_ignored.tg`, `win32_stdout_lost_on_exitprocess.tg` | the demo's self-test reports failure by raising an uncaught exception (status 1, output flushed) | `sys.exit(failed)` |
| **[ONO-0396]** Native `sys.argv` is always `["tigr"]` | `win32_sys_argv_native.tg` | `dui_win32_command_line()` (`GetCommandLineW`); the demo also reads `DUI_SELFTEST` / `DUI_OUT` from the environment | plain `sys.argv` |
| **[ONO-0396]** `fs.write_text` and `fs.exists` are not native; `time.*` is not native | `win32_fs_write_native.tg` | `dui_win32_write_file`, `dui_win32_file_exists`, `dui_win32_load_font` (exists check, then the native `fs.read_bytes` and `dui_fonts_load_bytes`), `QueryPerformanceCounter` for time. The core was not changed | `dui_fonts_load_file` usable natively; PPM output without FFI |
| **[ONO-0396]** `str.find(sub, start)` is rejected (E0655, one argument only) | `win32_str_find_start.tg` | slice first, then `find` | internal tidy-up |
| **[ONO-0396]** One C symbol can have only one `@extern` signature per program, and all top-level names share one namespace (ffi.md) | (documented behaviour) | `RtlMoveMemory` (address ← list) and ntdll `memcpy` (list ← address) are two symbols for one job; an application that declares a Win32 function the back end also declares must use the same signature | per-declaration aliases (`@extern("C", dll=..., name=...)`) |
| **[ONO-0401]** A local list that is moved into a field on only one branch is rejected: `keep: list[int] = []` ... `if changed: self.items = keep` → E0405 ("owned on some execution paths but not others"). A clean diagnostic, not an ICE | `interact_e0405_conditional_move.tg` | assign unconditionally and branch on a flag computed before (`_modals_sweep`), or return before the list is created (`_anim_sweep`) | internal tidy-up |
| **[ONO-0407]** Native builds only: a module constant read in a `while` condition, where the loop variable is first assigned inside an `if` branch that is not taken, reads 0 afterwards **everywhere in the program** (`tigr run` is correct). Silent wrong values, found as a grid of 0 items | `repros/wall_global_in_branch_loop.tg` | read the constant into a local before the branch (`look = DUI_DAMAGE_LOOKAHEAD` in `dui_damage`), or move the loop into its own function with an unconditional loop (`wall_clear_sel` in the wall demo) | the original code shape |
| **[ONO-0444]** Item assignment into a dict that is a field (`self.seen[s] = v`) is rejected: E0290 "assignment to a target that is not a name is not supported yet". Clean diagnostic | `css_e0290_dict_item_assign_field.tg` | the memo of class-string hashes in `dui_css` is four explicit slots replaced in turn | a `dict[str, int]` memo |
| **[ONO-0444]** A method may use a function defined further down the file, unless an instance of its class is created at module level before that function: E0202 "function 'X' is used before function 'f' is defined", even when the method is never called there | `fx_e0202_method_uses_later_function.tg` | every free function a class's methods use is defined above the module-level instance (`_DFX`, `_DSS`) | free ordering |
| **[ONO-0444]** A local name for a module-level object (`st = _DSS`) is a move and is rejected inside a function: E0403. Clean diagnostic | `css_e0403_alias_of_module_object.tg` | the global is spelled out at each use (`dss_box_fx`) | internal tidy-up |

The contract (sections 4 and 5) is deliberately at the level these limits cannot touch: flat lists of
ints and strs. None of the fixes above changes it.

---

## 12. Open questions and recommendations

**Q1. Widget return type: `bool` now, `UiResponse` object later?**
Today `ui.button()` returns `bool` and details are in `ui.last`. When the compiler accepts method
results as temporaries and `__bool__`, widgets could return a `UiResponse` so egui's
`ui.button("Save").hovered` reads naturally.
*Recommendation:* keep `bool` + `ui.last` as the permanent API. It is the form ADR-0019 shows, it
allocates nothing per widget, and `if ui.button("Save"):` remains valid source if the return type is
ever widened to an object with `__bool__`. Revisit only if application code turns out to need two
widgets' responses at once often.

**Q2. What unblocks the first real window: native codegen parity or FFI in the evaluator?**
The Windows back end needs the core and `@extern` in the same execution mode.
*Recommendation:* prioritize native-build support for what the core uses (str methods `find`,
slicing, `join`, `startswith`; `ord`; lists of str; nested class fields). It is needed anyway for
`tigr build` to be useful and for run/build parity, and a software-rendered UI should not depend on
the interpreter. As a cheap accelerator, an evaluator-side `@extern` (dynamic `LoadLibrary` +
`GetProcAddress` + a call trampoline for scalar and buffer arguments) would let back-end development
start immediately under `tigr run`; worth doing only if native parity is more than a few weeks away.
A list of exactly which operations the core uses can be produced on request to scope ONO-0142.

**Q3. How does an application pick its back end?**
Without conditional imports, `from dui_backend_win32 import UiWindow` is hard-wired in the app.
*Recommendation:* a target-conditional import resolved by the build (`from dui_backend import
UiWindow` where the module search path or a `tigr.toml` target table maps `dui_backend` to the right
file per target). That is a module-loader feature, not a language feature, and keeps application
source identical on all targets, which is ADR-0019's promise. Until then: one ten-line `main_<target>.tg`
per target, each importing the shared `app_frame`.

**Q4. Regions: `begin/end` pairs forever, or `with`?**
*Recommendation:* when `with` lands, add `with ui.row():` as sugar over the same `begin_row`/`end_row`
(the context object's `__exit__` calls `end_row`). Keep the pairs as the primitive: they are what
generated code and other languages' bindings will use, and they need no allocation.

**Q5. Integer pixels for layout?**
Layout is integral; only text interiors would become fractional (26.6) with TrueType.
*Recommendation:* yes, keep it. Fractional layout (as egui does in f32 points) blurs edges at
non-integer scales unless everything is re-snapped, and it makes tests approximate. The cost is that
at 125 %/150 % a 1 pt gap is 1 px or 2 px rather than 1.25/1.5; that is the right trade for a
software renderer.

**Q6. Web presentation: own pixels or Canvas 2D text?**
*Recommendation:* own pixels first (one code path, identical output everywhere, which is the ADR's
"same interface on every target"). Offer Canvas 2D replay later as an opt-in for text-heavy web apps
before T4/T5 exist; it means browser-dependent text metrics, so it must be a deliberate choice per
app.

**Q7. May DaomaiUI's Android back end depend on the JNI bridge layer of `tigr-android`?**
ADR-0019 says the back end "does not depend on the rest of `tigr-android`". The soft keyboard,
clipboard and URL opening need about five JNI calls.
*Recommendation:* allow a dependency on layer 1 only (the bridge, a few hundred lines, no generated
bindings). Publish layer 1 as its own importable module so the dependency is visibly narrow. The
alternative, duplicating a private mini-bridge inside the back end, is two implementations of the
most error-prone code in the system.

**Q8. Retire `immediate_button.tg`?**
It is superseded by `Ui.button` and its `Response` class name is generic enough to collide with a
future library.
*Recommendation:* in the next import-hygiene pass, change `../all_libs_smoke.tg` (outside this
task's write scope) to import `Ui` and `UiInput` and run two frames, then delete
`immediate_button.tg` and its test. Until then both coexist (checked: the smoke test with the new
modules added to its imports still reports `all_libs_ok=True`).

**Q9. Module name and location.**
Files are `dui_*.tg` in `DaomaiUI/`. A package name (`daomaiui`) with submodules would read better
(`from daomaiui import Ui`) once user-module namespaces exist (`import X` is E0908 today).
*Recommendation:* keep the flat prefixed files until namespaces land, then add a single `daomaiui.tg`
façade that re-exports the public names; applications written today keep working.

**Q10. README.**
`README.md` still describes a tkinter-modelled API and a Rust rendering core, which ADR-0019
supersedes. A short pointer to this document was added at its top; the old body was left for the
lead to delete or archive, since it records history other notes link to.
*Recommendation:* replace the body with a short README derived from sections 1–3 at the next commit.
