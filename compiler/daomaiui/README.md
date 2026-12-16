# DaomaiUI

> **Merged into the control repo (ONO-DAOMAIUI-MERGE, 2026-12-06).** This directory is the in-tree
> home of DaomaiUI going forward; the previous working copy at `.scratch/new-repos/DaomaiUI/`
> stays there only as pre-merge history. Everything below was ported as-is: the `dui_*.tg` core
> modules, the `test_dui_*.tg` tests, `wire_boxes_scenes.tg` (a dependency of
> `test_dui_wire_boxes.tg`), and the docs (`DESIGN.md`, `WIDGET_PLAN.md`, `PAINT_NOTES.md`,
> `TEXT_NOTES.md`, `CHANGELOG.md`). All `.tg` files now live in the same directory, so the
> `$env:TIGR_PATH = "<this directory>"` step shown below is no longer necessary when running from
> here (same-directory module resolution finds everything without it) — harmless to still set.
> Left out of this merge (scope-limited, see the task's commit message for the full rationale):
> `example_*.tg`/`demo_*.tg`/`gallery_scenes.tg`/benchmark and `.ps1` driver scripts, `.ppm`/`out/`
> binary artifacts, `repros/` (compiler bug repro cases, not part of DaomaiUI itself), and
> `rust-module/` (the original `egui`/`eframe`/`wgpu` Rust crate this toolkit's design superseded —
> already vendored in-tree at `crates/tigr_daomaiui/` and wired up via
> `crates/tigr_eval/src/daomaiui_window.rs`/`crates/tigr_sema/src/daomaiui_mod.rs`; copying it here
> would just be a stale duplicate of code already tracked elsewhere in this repo).
>
> **Current design: [DESIGN.md](DESIGN.md)** (ADR-0019, task ONO-0384, 2026-12-02). DaomaiUI is one
> self-drawn, immediate-mode UI toolkit in pure Tigr with three layers: UI core -> draw-command list
> -> renderer -> thin platform back end. The working code is the `dui_*.tg` modules:
>
> **Frame inspection (`dui_inspect.tg`).** With the `ui-debug` feature, `dui_ui.tg` feeds the
> recorder automatically from its common `Ui.interact` hook while the application submits an
> immediate-mode frame: stable node id/type/text, pixel bounds, interaction state, style tokens,
> layer/owner and hit metadata. It records a flat snapshot, not widget objects, so the interaction
> model remains immediate-mode. CSS and kit buttons/toggles provide precise semantic type and label;
> custom controls can use the generic hook or explicit metadata.

> **Browser draw backend (`dui_web.tg`).** The shared draw list can be sent to
> the WebAssembly canvas host. The portable slice preserves filled rectangles,
> rounded rectangles, inside borders, line segments and absolute clip commands;
> text uses the same draw-list strings and ARGB color tokens. Build and verify
> it with `daomai build ... --web -o dist/` and
> `compiler/daomaiui/test_dui_web.tg`. Native-only painter commands remain
> explicit capability gaps until their browser ABI is defined.

> The shared-core browser parity fixture is `test_dui_web_scene.tg`; run
> `compiler/tests/check_daomaiui_web_scene.ps1` to build the same `Ui` button
> scene to WASM, execute it in Node, and optionally execute it in headless
> Chrome.

> **Portable style tokens.** `UiStyle.apply` is the shared CSS-like style entry
> point for native and web. For example:
>
> ```tg
> ui.style.apply(color="#fff", background="#123456", radius=8,
>                border="#0f0", border_width=2)
> ```
>
> Colors accept `#rgb`, `#rgba`, `#rrggbb` and `#rrggbbaa`; dimensions are
> points and omitted values remain unchanged. Existing `ui.style.<token>`
> fields remain available for compatibility.

> **DOM/CSS bridge.** The web ABI also exposes `web_dom_set_style` and
> `dui_web_apply_style`, which apply the same ARGB tokens as CSS declarations
> to a DOM element. This is the foundation for DOM-backed widgets; the current
> shared draw-list renderer remains canvas-backed and does not silently replace
> it with a parallel DOM tree.

> `dui_web_render_dom(frame)` is the opt-in semantic-tree bridge. It materializes
> the current `DuiInspectFrame` into stable `data-tigr-node` elements with
> parentage, bounds, text, ARIA labels and computed style. It is suitable for
> accessibility/automation experiments; canvas remains the default visual
> renderer until widget-by-widget DOM parity is verified.

> `dui_web_bind_dom_input(root_id)` binds pointer down/move/up and committed
> text from a DOM element to the shared `web_on_pointer` / `web_on_text`
> callbacks. An application can feed those callbacks into `UiInput` while the
> MCP bridge continues to use the same semantic node IDs.

> `DuiWebInputBridge(inp)` is the ready-to-use adapter: it subscribes to those
> callbacks and appends the normalized events to `UiInput`, including button
> transitions and committed text, before `Ui.begin_frame(inp)` consumes them.

> `DuiWebDebugBridge.set_input_handler(frame)` lets MCP input run the same app
> frame callback. The live contract test verifies `ui.click` followed by
> `ui.inspect_tree` reports `clicked:true`; a maximum `ui.stress` burst injects
> events without forcing one oversized UI frame and is consumed by the next
> normal frame.

> **Web inspector transport.** `dui_web_debug.tg` provides the same
> `ui.inspect_tree`, `ui.pick`, `ui.inspect_node`, input, highlight and bounded
> stress JSON-line contract over the existing WASM WebSocket ABI. It is still
> feature-gated by `ui-debug` and has no native socket dependency; the host-side
> MCP WebSocket adapter remains a separate process boundary.

> **Public facade.** Applications can import the core through `daomaiui` and get the debug
> surface automatically in a debug build:
>
> ```tg
> from daomaiui import Ui, UiInput
> #if feature("ui-debug")
> from daomaiui import DuiDebugBridge, DuiDebugOverlay
> #endif
> ```
>
> Without `--features ui-debug`, the conditional imports and all debug-only modules are
> removed before module resolution. The facade stays usable for production UI code.

> The companion `dui_debug_adapter.tg` defines the stable tool and capability
> schema for inspection, picking, input replay and stress scenarios. Its current
> app-side bridge is debug-only and transport-boundary compatible; see
> [`docs/MCP_UI_INSPECTOR_ACCEPTANCE.md`](docs/MCP_UI_INSPECTOR_ACCEPTANCE.md) and
> the [adapter design](../../docs/development/design/daomaiui-mcp-debug-adapter-2026-12-16.md)
> for the localhost/token boundary. `dui_debug_overlay.tg` can outline a picked
> node without changing the application's semantic tree.

> The live native host/app check is `python tools/daomaiui_mcp_transport/test_live_adapter.py
> <path-to-daomai>`, which authenticates the real localhost bridge and exercises
> `inspect_tree`, `click` and bounded stress. The WebSocket/Web build check is
> `node compiler/tests/web_debug_bridge_check.mjs compiler/wasm/host/run_node.mjs
> <web-output>/app.wasm`; it additionally verifies multi-node inspection and
> `type_text` followed by a refreshed semantic tree.

> A complete standalone project is in
> [`examples/web_mcp_project`](examples/web_mcp_project): `app.tg` builds the
> shared UI plus Web canvas/MCP bridge, `test.tg` checks the pure Tigr contract,
> and its README gives the build and live transport commands. The live harness
> accepts optional token and label arguments so the project can use its own
> identity without duplicating the WebSocket test implementation.

> Native screenshot capture is a backend callback rather than a Win32 import in
> the bridge: call `bridge.set_screenshot_handler(handler)` where `handler`
> returns the bounded JSON result for `ui.screenshot` (for example, a PPM
> artifact path plus width/height). The bridge returns a typed unsupported
> error until a renderer/window attaches that callback, so headless apps never
> pretend that a screenshot exists.

> The native Win32 adapter supplies that callback directly:
> `win.set_screenshot_path("out/ui.ppm")` followed by
> `bridge.set_screenshot_handler(win.screenshot_result)`. The window owns the
> `capture()`/PPM readback and returns the artifact path and dimensions to MCP.

> Separate Web MCP pointer commands are also covered by
> `node compiler/tests/web_pointer_split_check.mjs ...`: the bridge completes
> `pointer_down` and `pointer_up` on separate host turns so a WASM callback
> cannot re-enter the UI frame while the WebSocket handler is still active.

> Native stress coverage is `test_dui_native_debug_stress.tg`: it consumes
> eight bounded 10,000-event MCP bursts through the real UI frame and software
> rasterizer lifecycle, then verifies the tree and input queue remain healthy.

> The standalone [`examples/web_mcp_project`](examples/web_mcp_project) also
> includes a pure-Tigr WebSocket bridge. It owns the local `IP:port`, performs
> the browser upgrade/masking protocol and drives MCP commands, so Node is not
> required as the debug peer. Node is only an optional headless WASM runtime.
> Release packages include that bridge beside `daomai.exe`; start it with
> `daomai bridge-mcp-web` without compiling the example project first.

> ```powershell
> $env:TIGR_PATH = "<this directory>"
> daomai run test_dui_inspect.tg
> ```
>
> ```powershell
> $env:TIGR_PATH = "<this directory>"
> tigr run test_dui_core.tg      # 125 checks, ends with ALL CHECKS PASSED
> tigr run test_dui_raster.tg    # 70 checks, ends with ALL CHECKS PASSED
> tigr run example_headless.tg   # runs the example app headless, writes example_headless.ppm
> tigr run test_dui_fonts.tg     # TrueType wiring and text layout (ONO-0390)
> tigr run test_dui_layers.tg    # layers, popups, combo, menu, gestures (ONO-0390)
> tigr run example_ttf.tg        # needs C:\Windows\Fonts\arial.ttf; picture in docs/widgets_ttf.png
> tigr run test_dui_interact.tg  # 379 checks: the interaction layer (ONO-0401)
> tigr run test_dui_anim.tg      # 123 checks: animation helpers (ONO-0401)
> ```
>
> **Interaction layer (ONO-0401, `DESIGN.md` 3.10).** What custom-painted, draggable, selectable
> content needs, still one call per thing and no retained widget objects:
>
> ```python
> if ui.area("tile", w, h, DUI_SENSE_ONLY_CLICK): select()      # or ui.interact(id, x, y, w, h, sense)
> r = ui.last          # hovered, pressed, clicked, secondary_clicked, middle_clicked, double_clicked,
>                      # drag_started / dragged / drag_released, drag_dx/dy, drag_total_x/y,
>                      # rel_x/rel_y, contains_pointer, gained_focus / lost_focus, enabled
> if ui.mod_ctrl(): ...                                         # modifiers during the click
> ui.begin_disabled(locked); ...widgets...; ui.end_disabled()   # no reaction, drawn faded
> ui.set_cursor(DUI_CURSOR_GRAB)                                # 14 cursor kinds in UiOutput
> t = ui.animate_bool(ui.last.id, on, 150)                      # permille; repaint only while moving
> if ui.begin_context_menu("menu"): ...menu_item / menu_separator...; ui.end_context_menu()
> ui.tooltip_after("why", 300)
> if ui.begin_modal("confirm", 280): ...; ui.end_modal()        # nothing below reacts
> if ui.drag_select("band", gx, gy, gw, gh): ...ui.sel_x/y/w/h, dui_rects_overlap(...)
> ```
>
> **A real window (ONO-0396, Windows 10 1703 or later).** `dui_win32.tg` is the Win32 back end and
> `demo_win32.tg` an application on it. FFI exists only in native builds, so the demo is built,
> not run with `tigr run`:
>
> ```powershell
> $env:TIGR_PATH = "<this directory>"
> tigr build demo_win32.tg -o out\demo_win32.exe
> out\demo_win32.exe                  # the demo: type (Vietnamese works), click, drag the two windows, scroll;
>                                     # right column: tiles (click, Ctrl/Shift+click, double click, drag a band,
>                                     # right click), an animated switch, a group to lock, a pad to drag
> out\demo_win32.exe --selftest       # no clicking: posts its own window messages, 86 checks, prints PASS/FAIL, exit code 0/1
> tigr run test_dui_win32.tg          # 167 checks of the message translation and the cursor table, no window
> powershell -ExecutionPolicy Bypass -File run_win32_tests.ps1   # all of the above + docs\win32_demo.png
> ```
>
> The self-test opens the window without activating it and ignores the real pointer; it writes
> `win32_demo.ppm` (the framebuffer) and `win32_demo_window.ppm` (the client area read back from
> the window) into the directory named by `--out <dir>` or `DUI_OUT`, else the current one.
> `--clipboard` adds a clipboard round trip (it overwrites the clipboard's text and restores it).
> The window is drawn by the software rasterizer; measured frame times and what limits them are in
> `DESIGN.md` 7.2. Picture: `docs/win32_demo.png`.
>
> **The ViewPhone widget kit (ONO-0403, `DESIGN.md` 3.11).** `dui_kit.tg` is the real widget kit in
> the owner's ViewPhone look, built on the anti-aliased painter (`dui_paint.tg`, now wired into the
> live rasterizer) and the ViewPhone styles (`dui_viewphone_light()` / `dui_viewphone_dark()`).
> Still one call per widget, state keyed by id:
>
> ```python
> ui.style = dui_viewphone_light()
> if dk_button(ui, "Save", DK_BTN_PRIMARY): save()        # DEFAULT / PRIMARY / DANGER / PLAIN / GHOST
> on = dk_switch(ui, "Start with Windows", on)            # animated knob; idle asks for no frame
> mode = dk_segmented(ui, "quality", mode, names)
> if dk_tile(ui, "tile", w, h, DK_TILE_LIVE, "042", "Pixel 7 Pro", sel): ...
> if dk_begin_modal(ui, "rename", "Rename device", 420): ...; dk_end_modal(ui)
> ```
>
> ```powershell
> tigr run test_dui_kit.tg                                          # 67 checks, headless
> powershell -ExecutionPolicy Bypass -File run_kit_win32_tests.ps1  # builds demo_kit_win32.tg, 46-check self-test,
>                                                                   # docs\kit_live_light.png / kit_live_dark.png
> ```
>
> The mock-up sheet the kit follows is `docs/kit_preview_*.png` (`dui_kit_preview.tg`); the live
> pages are `docs/kit_live_*.png`.
>
> **Images, dirty rectangles, virtualized grids (ONO-0407, `DESIGN.md` 3.12, 6.5, 6.6).** The
> application owns a `UiImages` registry (pixels `0xAARRGGBB`, versioned); the draw list names
> image ids. Only what changed is rasterized and presented; a debug mode compares every partial
> frame with a full repaint.
>
> ```python
> img = images.register(w, h, pixels)                       # later: images.update_opaque(img, w, h, frame)
> ui.paint_image(img, x, y, w, h, radius, 0xFFFFFFFF, DUI_SAMPLE_BILINEAR)   # 24.8; or ui.image(img, w_pt, h_pt)
> ui.grid_begin("devices", tile_w, tile_h, gap, 1000)       # lays out only ui.grid_first .. ui.grid_last
> i = ui.grid_first
> while i < ui.grid_last:
>     ui.grid_item(i); dk_tile_image(ui, "tile", tile_w, tile_h, state, num, name, sel, img); i += 1
> ui.grid_end()
> win.render_images_and_present(fb, ui.draw, images, False)  # dirty rectangles; win.set_dirty_check(True) to verify; gpu=False, see that method's note
> ```
>
> ```powershell
> tigr run test_dui_image.tg; tigr run test_dui_damage.tg; tigr run test_dui_grid.tg
> powershell -ExecutionPolicy Bypass -File run_wall_win32_tests.ps1   # 1,000-tile wall, 24-check self-test,
>                                                                     # full-vs-dirty timings, docs\wall_demo.png
> ```
>
> **Style sheets, motion, transforms, effects (ONO-0444, `DESIGN.md` 3.13).** `dui_css.tg` parses a
> CSS / QSS subset once and caches a computed style per (type, class, id, state); `dui_fx.tg` has
> the easing curves, transitions, keyframes, springs, the transform stack and the effects. A widget
> joins in ten lines (`dss_begin`, `dss_box_begin`, `dss_box_end`); picture: `docs/css_motion.png`.
>
> ```python
> dss_load("""button { background: #4f6bff; color: white; padding: 7px 16px; border-radius: 7px;
>                   transition: transform 180ms out-back, box-shadow 180ms ease-out }
>          button:hover   { transform: translateY(-4px); box-shadow: 0 10px 18px rgba(0,0,0,0.3) }
>          button:pressed { transform: scale(0.96) }
>          button.danger  { background: #e5484d; ripple: rgba(255,255,255,0.4) 600ms }""")
> if dss_button(ui, "Delete", "danger"): ...                # also dss_toggle, dss_card_begin / _end, dss_label
> dfx_transform_begin(ui, ox, oy, 0, 0, s, s, rot, 0, 0)     # 24.8 px, 16.16 scale, 24.8 degrees; hit-testing follows
> ...
> dfx_transform_end(ui)
> ```
>
> ```powershell
> tigr run test_dui_fx.tg; tigr run test_dui_css.tg                  # 311 and 641 checks
> powershell -ExecutionPolicy Bypass -File run_css_example.ps1        # example_css.tg -> docs\css_motion.png
> ```
>
> **The gallery (ONO-0469).** One navigable application assembling all seven widget families
> (dui_controls, dui_containers, dui_dialogs, dui_inputs, dui_views, dui_css, dui_fx) on seven
> pages reached through a `dct_tab_bar`, with a dark/light theme toggle and a 100/125/150%
> UI-scale switch. `gallery_scenes.tg` is the headless scene/page layer (`GalleryApp`,
> `gallery_frame`); there is no `docs/gallery.png` or `docs/gallery_findings.md` -- an earlier
> version of this README claimed a richer gallery (per-page style-sheet loading, an 17-finding
> report, example/PNG scripts) that was never actually built; see `WIDGET_PLAN.md` for what is
> real and for the one genuine styling gap this gallery did surface.
>
> ```powershell
> $env:TIGR_PATH = "<this directory>"
> tigr run ..\tests\test_gallery.tg                                 # every page, both themes, all three scales; ALL CHECKS PASSED
> tigr build demo_gallery_win32.tg -o .scratch\demo_gallery_win32.exe   # native window
> .scratch\demo_gallery_win32.exe --selftest                        # cycles pages/theme/scale, golden-image compare; RESULT: PASS / FAIL
> ```
>
> Everything below this box predates ADR-0019. The tkinter-modelled API and the Rust rendering core
> it describes are superseded; `immediate_button.tg` is kept only because
> `../all_libs_smoke.tg` still imports it.
## Native and web backends

The UI core emits the same `UiDrawList` for every backend. The native painter
consumes it as before. `dui_web.tg` is the first browser backend slice: it
converts the core's 24.8 coordinates and ARGB colors to the WASM host canvas,
and exposes CSS token helpers for a future DOM renderer.

```powershell
daomai build app.tg --web -o dist/ `
  --path compiler/wasm/lib --path compiler/daomaiui
node compiler/wasm/host/run_node.mjs dist/app.wasm
```

The web module deliberately imports the `tigr_web` host ABI, so its tests run
under WASM/Node rather than as native executables. Native and web applications
should share view construction, semantic IDs, events, and style tokens; only
the renderer and host input adapter should differ. Exact DOM/CSS emission and
The package contains `app.wasm`, `tigr_web.js`, `index.html`, and a minimal
`daomaiui.css`. Exact DOM/CSS widget emission and the `--web` development
browser runner remain the next implementation stage.

## Importing and testing (import hygiene pass, 2026-12-02)

This section is current; older notes further down about same-directory helper
copies or "cannot be imported yet" are history. Rules every library here now
follows (see `../IMPORT_HYGIENE.md`): no private copies of shared helper
modules (they resolve through `TIGR_PATH`), no top-level name shared with
another library, nothing printed or run at import time, and stdlib modules
imported under a library-specific alias (`import random as uuid_random`),
because a plain `import random` in two modules of one program is itself an
E0907 name collision. `<new-repos>` below is the absolute path of
`.scratch/new-repos`; `TIGR_PATH` entries are `;`-separated.
- **Module:** `immediate_button.tg` (`from immediate_button import Button,
  Response`). Importing it no longer runs the frame-by-frame proof.
- **TIGR_PATH:** none needed.
- **Test:** the proof moved to `test_immediate_button.tg`:

  ```powershell
  tigr run test_immediate_button.tg   # same 23 lines, ends with ALL CHECKS PASSED
  ```


Native GUI toolkit (windows, widgets, event loop, GPU-accelerated rendering) for the
[Tigr](https://github.com/conkiubebong/Tigr) language.

## Why this exists

Surveying a real project this stdlib work is prioritized against (`DaoMaiViewPhone`, a
multi-device phone-farm controller) showed its entire UI is built on Rust's `egui`/`eframe`
(immediate-mode GUI) with `wgpu` GPU rendering underneath. Tigr has no GUI toolkit at all
(an earlier, pre-rebrand attempt at a `tigr_ui` crate was abandoned and left empty). This
fills that gap as its own repo, since a GUI toolkit (windowing, event loop, widget tree,
GPU-accelerated drawing) is a large, independently-versionable piece of work.

## Design principle

Tigr aims for "~99% Python feel, Rust performance." This library's **public API is modeled
on Python's `tkinter`** (the Python standard library's own GUI toolkit — chosen specifically
because it has clean, unambiguous licensing, unlike PyQt's GPL/commercial dual license) for a
Python-like feel: widgets, a main event loop, layout via simple geometry managers. Ergonomic
ideas may also draw from PyQt/egui's design, but nothing is copied — the *implementation*
underneath is free to use fast, correct Rust rendering primitives (egui/wgpu-equivalent GPU
drawing), it just isn't required to match tkinter's (Tk's) or egui's internal architecture.

## Implementation note

Reuse Tigr's existing async/await scheduler and threading primitives for the event loop
rather than building a second one. Keep each widget type's logic in its own file once it has
enough real behavior to earn that (a button, a text input, a canvas) but fold genuinely small,
closely-related pieces together rather than fragmenting for its own sake (see the
`tigr-compiler-dev` skill in the main `onomi-bootstrap` repo for the full granularity
guidance this project follows).

## Module layout

As of the zero-Rust porting initiative, this repo holds TWO implementations side by side:

- **`immediate_button.tg`** (repo root) — a pure-Tigr proof-of-concept. Implements egui's
  real immediate-mode interaction algorithm for a single `Button` (press must start on the
  widget; release while still hovering = click; drag-off cancels; drag-in doesn't count) -
  verified via 21 passing assertions under `tigr dev eval`.
- **`rust-module/`** — the original Rust crate (`egui`/`eframe`/`wgpu`-backed). Already
  wired into the main Tigr compiler's `daomaiui.*` stdlib module
  (`crates/tigr_eval/src/daomaiui_window.rs`) for window creation/events and widgets
  (`add_button`/`add_text_input`/`add_label`/`add_container`). This remains the ONLY
  working path to an actual on-screen window today - the Tigr port is algorithm-only,
  it draws nothing to a real screen.

### API shape: redesigned, not tkinter-mirrored

The original design principle above (mirror `tkinter`'s retained-mode widget-object API)
was corrected during porting: `egui` is immediate-mode (call `ui.button(...)` every frame,
get a response back), while `tkinter` is retained-mode (create a widget object once, attach
a persistent callback) - forcing the retained-mode shape onto an immediate-mode engine is a
semantic mismatch, not a style choice. Per `STANDARDS.md`'s own fallback rule ("if no clear
Python standard exists, design an original API"), the pure-Tigr port instead uses
`button.interact(mouse_x, mouse_y, mouse_down) -> Response{hovered, pressed, clicked}`,
called once per frame - this is the recommended real API shape for DaomaiUI going forward,
not an afterthought. The existing Rust-backed `daomaiui.*` stdlib module's
`add_button`/event-polling convention (event records pulled via `poll_event`) already
matches this immediate/poll-based spirit reasonably well and does not need to change.

### The permanent native/portable boundary (not a "missing Tigr feature" gap)

Roughly 60-70% of DaomaiUI's eventual total logic is a genuine long-term pure-Tigr target:
widget hit-testing/interaction state machines (proven by this POC), layout computation,
per-frame draw-list/mesh *description* (what to draw, as data), and retained widget state
(scroll offset, focus, animation). The remaining 30-40% is PERMANENTLY native regardless of
Tigr's maturity, because it's OS/GPU-API surface, not a language gap: window
creation/destruction and the OS message pump, font glyph rasterization, the actual
GPU/software rasterization of the draw list into pixels, and presenting a framebuffer to
the screen.

### Known gap for future, larger DaomaiUI porting work

Tigr's ownership model (`E0407`) currently forbids reading an owned class-instance field
back out of another record to call a method on it (e.g. `self.rect.contains(...)`) - this
POC worked around it by flattening `Rect`'s 4 ints directly into `Button`'s own fields, but
a `Container` holding a list of heterogeneous `Widget` objects (needed for anything beyond
one standalone button) will hit the same wall until nested-owned-field method dispatch is
supported.

## Status (historical, Rust-crate-era — see "Module layout" above for the current picture)

**0.1.0 — first cut implemented** as a native Rust crate (now under `rust-module/`),
wrapping `egui` + `eframe` (which brings its own `wgpu` GPU backend and native windowing —
this crate does not hand-roll windowing or GPU rendering). **Already integrated into the
main Tigr toolchain** as the `daomaiui.*` stdlib module (the line below is stale).

## Scope (first cut)

- [x] A native window with a title and initial size, running a real event loop
      (`eframe::run_native`) until the user closes it.
- [x] Three widget types: [`Label`](src/lib.rs), [`Button`](src/lib.rs) (with a click
      handler), [`TextInput`](src/lib.rs) (updates a string value as the user types).
- [x] A basic vertical/horizontal layout [`Container`](src/lib.rs) holding multiple
      widgets.
- [x] The public API wraps egui's immediate-mode calls behind a retained/listener-style
      surface (`widget.add_listener("click", handler)`), per `STANDARDS.md` §2.2, rather
      than exposing `if ui.button(...).clicked() { ... }` directly. This is deliberate:
      Tigr has no per-frame closure/rebuild model like egui's, so the eventual Tigr
      binding needs a listener-style surface to sit on, and this crate proves that shape
      works on top of an immediate-mode engine.
- [ ] GPU drawing primitives a widget can draw itself with (rectangles, images) beyond
      what the three widget types use internally — not yet implemented.
- [ ] Reusing Tigr's own async/await scheduler for the event loop — not yet implemented;
      `Window::run` currently blocks the calling thread on `eframe::run_native` directly,
      as `eframe` requires for native windowing backends.

## Usage

```rust
use daomaiui::{Button, Container, Direction, Label, TextInput, Widget, Window};

fn main() {
    let mut root = Container::new(Direction::Vertical);

    root.add_child(Widget::Label(Label::new("Hello, Tigr!")));

    let mut button = Button::new("Click me");
    button.add_listener("click", || println!("clicked"));
    root.add_child(Widget::Button(button));

    let mut input = TextInput::new("");
    input.add_listener("change", |value: &str| println!("typed: {value}"));
    root.add_child(Widget::TextInput(input));

    let window = Window::new("DaomaiUI first cut", 480.0, 320.0, root);
    window.run().expect("window backend failed"); // opens a real native window
}
```

Run the full runnable example (also in `examples/basic.rs`):

```sh
cargo run --example basic
```

`add_listener` returns a [`ListenerId`](src/lib.rs) you can pass to `remove_listener`
later; see the doc comments on `Button`, `TextInput` and `Container` in `src/lib.rs` for
the full API (supported event names, panics on an unsupported event name, and the
`"change"` event's "fires on every keystroke" semantics).

### What's proven vs. unverified

- **Proven** (checked in this environment): the crate compiles (`cargo build`), the
  example compiles (`cargo build --example basic`), and the widget-tree unit tests pass
  (`cargo test` — 5 unit tests + 3 doc-tests covering `Label`/`Button`/`TextInput`/
  `Container` construction, initial values, `add_listener`/`remove_listener`, and click/
  change listener firing, all built and asserted without opening a real window).
- **Partially observed, not pixel-verified**: running `examples/basic.rs` in this
  environment kept a process alive and responsive for several seconds with no backend
  error printed to stderr, consistent with a real window and `eframe` event loop having
  started successfully — but no one visually confirmed the on-screen rendering (label
  text, button, text field) looks correct, since this automated environment has no way
  to take a screenshot. Treat the actual visual appearance as unverified until a human
  runs `cargo run --example basic` and looks at the window.

## License

MIT — see `LICENSE`.
