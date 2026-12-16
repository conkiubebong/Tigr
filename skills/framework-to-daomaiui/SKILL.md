---
name: framework-to-daomaiui
description: Map a source UI framework (egui, web/DOM, Tauri, tkinter, Qt5/6, Dear ImGui…) onto Tigr's DaoMaiUI kit when porting a GUI app. Covers the reusable porting spine (asset triage, DaoMaiUI capability baseline + standing gaps, theme-token transfer, immediate-vs-retained model classification) plus per-source adapter notes. Use alongside tigr-ui-porting (which covers the per-component wiring/verify discipline); this skill covers the framework-level translation.
---

# Source UI framework → DaoMaiUI

Use this when porting a GUI app written against another UI framework to Tigr's
DaoMaiUI. `tigr-ui-porting` governs the per-component discipline (status gates,
wiring, screenshot verification). THIS skill governs the framework translation:
what the source framework's primitives are, what DaoMaiUI already provides, what
it genuinely lacks, and how to source the assets.

The skill is organized as a **reusable spine** (applies to every source) plus
**per-source sections** (egui is filled in; others are stubs to grow). Add a new
section the first time you port from a new framework.

For runtime evidence during a port, use `tigr-anything`: build the debug
profile, inspect the rendered tree, pick nodes, capture screenshots, compare
layout/style fields, replay events, and run bounded stress scenarios. This skill
translates framework concepts; a static source mapping is not proof of visual
parity.

---

## The reusable spine (applies to every source)

### 1. Classify the source model FIRST — it dictates the port shape

- **Immediate-mode** (egui, Dear ImGui, Nuklear): the UI is re-declared every
  frame; no persistent widget tree. DaoMaiUI is also immediate-mode, so the port
  is **near-structural / 1:1**: the source's `frame()`/`update()` → DaoMaiUI's
  `begin_frame`/`end_frame`; `ui.button()` → `Ui.button()`; `painter.*` →
  `Ui.paint_*`. *Lowest effort.* Biggest friction is add-on layout engines and
  icon fonts, not the core loop.
- **Retained / widget-tree** (Qt5/6, tkinter, GTK, web/DOM, Tauri): the source
  has a persistent tree + signals/callbacks + its own layout solver + event
  loop. Porting to DaoMaiUI's immediate mode means **inverting control**: rebuild
  the tree each frame, convert bound properties/signals into per-frame reads of
  `UiResponse`, re-express the source layout (Qt layouts / CSS flex-grid /
  tkinter pack-grid-place) onto DaoMaiUI containers + flex weights, and move
  state the widgets held into app state or `Ui.mem_*`. *Higher effort.* The spine
  below still applies unchanged.

### 2. Asset triage (do this before reusing anything)

Every GUI app needs: **UI fonts** (with the script coverage the app targets —
check for Vietnamese/CJK/Thai), an **icon set** (icon font or vector/raster),
**brand raster images** (logo/splash/app-icon/badges), and **locale strings**.
For each, establish license before reuse:

- Fonts: can we redistribute/embed it? SIL **OFL** fonts (Noto, Be Vietnam Pro,
  Inter) are embeddable — keep the OFL license file. Do **not** embed proprietary
  OS fonts (Segoe UI, SF Pro). Keep the OS-font load path as a first choice, but
  ship an OFL font as the guaranteed fallback rather than a diacritic-less bitmap.
- Icon sets: prefer permissive — **Lucide (ISC)**, Feather (MIT), Material Icons
  (Apache-2), Font Awesome Free (CC-BY 4.0 + SIL). Reuse the source app's own
  icon font if its license permits (Lucide does).
- Brand images (logo/splash/ico): these are **first-party proprietary** to the
  app owner — reusable in the app's own (often private) repo, but **never** copy
  them into a public shared module like DaoMaiUI. Only the decode *capability*
  goes in the shared kit; the brand files stay in the app repo.
- Locale strings: first-party, port as-is.

### 3. DaoMaiUI capability baseline (source-independent)

DaoMaiUI is a complete immediate-mode kit: own CPU software rasterizer, own
TrueType engine, glyph cache, CSS-like **DSS** stylesheet, a strong animation/
effects engine, and a wide widget set. Before declaring any "DaoMaiUI can't do
X", check the generated **`MODULE_MAP.md`** in the DaoMaiUI repo (full public-API
catalog) and the kit source. Most apparent "gaps" are **the port not using an
existing primitive**, not a real absence. Confirmed-present includes: rows/
columns/groups, scroll, windows/areas/overlays/layers, popups, menus, modals,
context menus, interaction/`UiResponse` (click/double/drag/hover/focus/changed),
clip + transform, animation (springs/timelines/CSS easing), per-corner rounded
rects, strokes, lines/paths, circles/arcs/ellipses, images (`UiImages` +
`paint_image`), first-class gradients + shadows, DSS theming, TTF text layout/
measure/wrap/ellipsis/IME, and `views/` (table/list/tree, virtualized, sticky

**Named example worth memorizing — the egui `Area::new(...).order(Order::Foreground).fixed_pos(...)`
equivalent already exists**: `Ui.begin_overlay()` (a convenience wrapper) and the
lower-level `Ui.begin_layer(key, owner)`/`end_layer()` with `DUI_LAYER_OVERLAY`
(the topmost level — core/context.tg's own doc comment calls it "application
painting on top of everything"). Confirmed in this project (2026-12-12): three
separate agents, not knowing this existed, each hand-rolled a local
"full-screen clip push/pop" hack to fake an overlay escaping its own
scroll/popover clip region — duplicated effort fixing the exact problem
`begin_overlay`/`begin_layer(DUI_LAYER_OVERLAY, ...)` already solves. Before
reinventing any clip/z-order workaround, grep `core/context.tg` for
`begin_layer`/`begin_overlay`/`DUI_LAYER_` first.
headers, sorting) + `containers/` (grid/splitter/dock/flow/form/frame/tabs/
status_bar/…) + `inputs/` (line_edit/text_area/spin/date/pin/tag w/ undo+clipboard).

### 4. DaoMaiUI standing gaps (the real ones — same regardless of source)

These are genuine absences worth fixing **in DaoMaiUI itself** (not hacking per
app — see tigr-ui-porting "fix framework gaps at the framework level"):

1. **External icon-font atlas slot** — load an arbitrary icon TTF (e.g. Lucide)
   and paint named glyphs by PUA codepoint. Without it, non-kit icons fall back
   to a single capital letter. (Highest impact: blocks nearly every screen.)
2. **Automatic multi-font fallback chain** — egui-style "first registered font
   that has the glyph wins" per logical family. Without it, a primary font
   missing a glyph can't fall back, and an icon font can't be mixed into text
   runs. Needed for robust Vietnamese/CJK/Thai coverage.
3. **Image-file decode path** (PNG at least) feeding `UiImages`. Reuse the
   existing **`tigr-image`** module (`decode_png`/`decode_png_file` → `PngImage`
   → register RGBA into `UiImages`); do not reimplement PNG.
4. **Fuller CSS Flexbox/Grid** (vs web/`egui_taffy`) — current `containers/grid`
   + flex weights cover track grids; complex flexbox must be re-expressed. The
   DSS stylesheet engine is the natural target for web/Tauri sources.
5. **Arbitrary multi-format galley / colored-vertex mesh** — minor; gradients and
   rounded images are already first-class, so most mesh uses are covered.

When you hit one, upgrade the DaoMaiUI repo (bump version, update MODULE_MAP,
add tests), get it verified, then release + reinstall and rebuild the app.

### 5. Theme-token transfer

Pull the source's palette + spacing/radius tokens into a `theme/viewphone`-style
token set + a DSS stylesheet. Works for any source that exposes a palette: egui
`Visuals`, CSS variables, Qt `QPalette`/QSS, tkinter ttk styles. Match exact hex
values from the source theme file, don't eyeball.

---

## Source: egui / eframe (filled in)

Immediate-mode → **near-structural port**. Pinned on the reference app: egui/
eframe/epaint/egui_extras **0.36.2** (wgpu renderer), plus add-ons `egui_taffy`
(CSS flex/grid layout), `egui_virtual_list` (virtualized grid), `image` (PNG).

### egui model quick-reference

- **Loop**: `eframe::App::update(ctx, frame)` re-declares the whole UI each frame.
  Layout is computed as widgets are added (a `Ui` has a `cursor`), not in a
  separate pass. Interaction is **one frame late**: a `Response` reflects input
  gathered since last frame against the rect the widget occupied. `ctx.request_repaint()`
  drives animation/video.
- **Context vs Ui**: `Context` = global retained state (memory/input/fonts/
  textures/layers/focus/popups); `Ui` = a region with cursor/`max_rect`/`Layout`/
  `Style`/clip/`Id`/`Painter`. DaoMaiUI folds both into one `Ui`.
- **Painter shapes**: `rect_filled/stroke`, `text`→galley, `line_segment/line`,
  `circle*`, `image(tex,rect,uv,tint)`, `Shape::mesh` (arbitrary triangles),
  path/bezier; `Rounding{nw,ne,sw,se}`, `Stroke`, `epaint::Shadow`.
- **Style/Spacing/Visuals**: `Visuals.widgets` = per-state (`inactive/hovered/
  active/open/noninteractive`) `WidgetVisuals`; `Spacing` = item_spacing/
  button_padding/etc.; `text_styles: TextStyle→FontId`.
- **Sense/Response**: `Sense{click,drag,focusable}`; `Response` has clicked/
  double_clicked/secondary_clicked/hovered/dragged/drag_delta/has_focus/changed/
  interact_pointer_pos/on_hover_text(tooltip)/context_menu.
- **Units**: logical points, y-down; `pixels_per_point` converts to pixels.
- **Id**: 64-bit hash scoped by parent; keys memory/focus/open-state/scroll.
- **Textures**: `ColorImage` → `ctx.load_texture` → `TextureHandle`/`TextureId`;
  external GPU textures via `register_native_texture` (video).
- **Fonts**: `FontDefinitions.families` = **fallback chains** (first font with the
  glyph wins — this is how egui mixes Latin + the lucide icon font); `FontId{size,
  family}`; text laid out into a `Galley` (or `LayoutJob` for rich runs).

### egui → DaoMaiUI correspondence (summary)

Near-1:1 for the core: `update`→`begin_frame/end_frame`; `Painter.rect/text/line/
circle/image`→`Ui.paint_rrect[4]/paint_text/paint_line/paint_circle/paint_image[_ex]`;
`Layout/Align`→`begin_row/column`+`containers/align`+`spring/stretch`; `Visuals`→
`UiStyle`+`theme/viewphone`+DSS (DaoMaiUI richer); `Sense/Response`→`interact`+
`UiResponse`; `Id`→`make_id/push_id_*`; `animate_*`→`animate_*`+effects engine
(DaoMaiUI richer); `ScrollArea`→`begin_scroll`; `Window/Area`→`begin_window/area/
begin_overlay`; `TableBuilder`→`views/table`; `egui_virtual_list`→`views/` virt;
TextEdit→`inputs/line_edit`+`text_area`; gradients/shadows→first-class in DaoMaiUI.
**GAPs** (the standing ones above): lucide **icon font** (load the app's own
`lucide.ttf`, ISC; map the ~120 names from the source's `icons.rs` → PUA
codepoints), **font fallback chain** (for icon-in-text + Vietnamese), **PNG
decode** (→ `tigr-image`), **`egui_taffy` flexbox** (→ track grid + flex weights,
partial), **`LayoutJob` rich text** (→ `widgets/rich_label`, simple markup only).

### egui gotchas

- The manual-`Rect` layout pattern: a sophisticated egui app may compute each
  region's `Rect` by hand and draw via `new_child(max_rect).set_clip_rect(...)`
  rather than using `SidePanel`/`CentralPanel`. Reproduce that with DaoMaiUI
  child-UI + clip; don't assume panel widgets.
- egui's one-frame-late `Response` is already how DaoMaiUI works — no adapter.
- Icon-in-text relies on the font fallback chain; if DaoMaiUI paints icons via a
  direct icon-font handle instead, you don't need the chain for icons (only for
  Latin/CJK coverage).

---

## Source: web / DOM / Tauri (stub — fill when first ported)

Retained + CSS. Richest layout source → target the **DSS stylesheet engine**
(closest conceptual match). The Flexbox/Grid gap bites hardest here. Invert
control: DOM tree → per-frame rebuild; CSS variables → DSS tokens; event
listeners → per-frame `UiResponse` reads.

## Source: Qt5/6 (stub)

Retained. `QPalette`/QSS → DSS tokens; Qt layouts (`QVBoxLayout`/`QGridLayout`/
stretch) → DaoMaiUI containers + flex weights; signals/slots → per-frame reads;
`QWidget` state → app state / `Ui.mem_*`; Qt resource system (.qrc) → asset
triage above.

## Source: tkinter (stub)

Retained. ttk styles → DSS; pack/grid/place → DaoMaiUI row/column/grid; `StringVar`/
command callbacks → per-frame reads; images via `PhotoImage` → `tigr-image` + `UiImages`.
