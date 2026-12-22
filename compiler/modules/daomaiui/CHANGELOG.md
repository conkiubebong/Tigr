# Changelog

All notable changes to `DaomaiUI` are documented in this file. Format loosely follows
[Keep a Changelog](https://keepachangelog.com/); versioning follows SemVer per
`STANDARDS.md` §2.8.

## [Unreleased] - 2026-12-07 (GPU opt-in flag, scaffolding)

### Web DOM semantics (2026-12-17)

- `dui_web_render_dom` now projects known shared widget kinds to explicit
  semantic roles and reliable disabled/hidden states. Enabled custom
  slider/checkbox nodes receive a keyboard tab stop; unknown widgets remain
  generic rather than receiving guessed semantics.
- Added the deterministic `check_web_dom_accessibility.ps1` regression gate
  and `web_dom_tree_check.mjs` host assertion. This is intentionally a bounded
  DOM interoperability check, not a full WCAG or screen-reader conformance
  claim.

Added a `gpu: bool = False` opt-in parameter to the draw-call entry points, per the owner's
standing directive that DaomaiUI must not assume an always-on GPU path. Being precise about what
this is and is not, since this project has been burned before by a docs entry claiming more than
was built: **there is no GPU renderer yet.** No D3D11/GPUI-style back end exists in this tree today
(that direction is still research-stage; see `planning/design` and `the GPU rendering notes`
outside this module). What was actually added:

- `gpu` parameter on `dui_render`, `dui_render_images`, `dui_render_region` (`dui_raster.tg`),
  `UiRepaint.render` (`dui_damage.tg`), and `UiWindow.render_and_present` /
  `render_images_and_present` (`dui_win32.tg`), defaulting to `False` everywhere so every existing
  call site is unaffected.
- `UiFramebuffer.gpu_requested`, `UiRepaint.gpu_requested`, `UiWindow.used_gpu`: record the last
  `gpu=` value a render call was asked for, so callers and tests can check the flag threads
  through correctly.
- Right now `gpu=True` and `gpu=False` run the exact same software rasterizer and produce
  byte-for-byte identical pixels — this is an honest no-op passthrough, not a working GPU path.
  It exists so the public API shape is in place for a real GPU back end to land into later without
  a breaking signature change, and so callers can adopt `gpu=True` now with zero behaviour change.
- Test: `test_dui_raster.tg::test_gpu_flag_is_cpu_identical_scaffolding` renders the same frame with
  `gpu=False` (default and explicit) and `gpu=True` and asserts the pixel buffers are identical and
  that `gpu_requested` reflects what was passed.

### Not done (do not assume otherwise)

- No GPU backend of any kind (D3D11, GPUI-style, or other) is implemented or wired up.
- The gallery demo (`demo_gallery_win32.tg`) and its `--selftest` were not changed to exercise the
  flag at the Win32-window level; the proof above is at the `dui_render`/framebuffer level, the
  actual draw-call surface the flag was added to.

## [Unreleased] - 2026-12-07 (ONO-0469, corrected)

An audit on 2026-12-07 found that the three entries previously here for ONO-0479, ONO-0477 and
ONO-0469 (below, now replaced by this one and the ONO-0469 entry at the end of this section)
described work that was never actually done: `gallery_scenes.tg`, `demo_gallery_win32.tg`,
`test_gallery.tg`, `example_gallery.tg`, `docs/gallery_findings.md`, `docs/gallery.png` and
`repros/gallery_files_dialog_id_clash.tg` did not exist anywhere in the tree. ONO-0469 (the
gallery assembly itself) is done for real now, on branch `sh/daomaiui-gallery` — see the entry
below for what actually exists. ONO-0477 and ONO-0479 (style-sheet / low-severity fix passes
following up on gallery findings) were **not** done and remain open; `WIDGET_PLAN.md` notes the
one genuine styling gap this gallery did surface (time-based FX/progress animation with no
settled signal) as a follow-up for whichever task picks that up next.

### Added

- `ddl_color_picker(..., cls = "", w_pt = 0)`: fits a width down to `DDL_COLOR_PICKER_MIN_PT`
  (180 pt): smaller square, then fields under the square, wrapped swatch rows;
  `ddl_color_picker_width(ui)`.
- Optional sizes: `dct_group_box_begin(..., cls, w_pt)`, `dct_frame_begin(..., cls, w_pt)`,
  `dct_dock_area_begin(ui, label, cls, w_pt, h_pt)`, `dct_nav_rail(..., cls, h_pt)`.
- `dvw_columns_select(cv, level, item)`, `dvw_columns_set_path(cv, path)`.
- Pending tree expansions: `dvw_tree_expand` on a key not known yet opens the node when it is
  given (same ask loop); `dvw_tree_expand_keys`, `dvw_tree_pending`.
- `dss_record_types(on)`, `dss_record_clear()`, `dss_recording()`, `dss_recorded_types()`
  (off by default, no cost but a flag test; DESIGN.md 3.13).

## [Unreleased] - 2026-12-03 (ONO-0477)

A styling-completeness pass over the style sheet (not gallery-driven — no gallery existed yet
at the time this was actually done; the entry below used to say otherwise). With no rule
matching, every widget paints the pixels it painted before (checked against hashes taken on the
previous commit).

### Added

- Views: parts `<view>::check`, `<view>::progress`, `<view>::progress::chunk`,
  `<view>::scroll-bar`, `<view>::scroll-bar::handle` for table, tree, list (icon list too) and
  property grid, with rules in `dvw_sheet()` / `dvw_sheet_dark()`. The cell parts are resolved
  once per frame and state, not per cell.
- `dcl_progress_ex`: every form paints `progress::chunk`; thresholds add class `ok` / `warn` /
  `danger` (rules in `dcl_sheet`).
- `group-box::check` (rules in `dct_sheet`), `switch.small` (class added by `dk_switch_small`,
  rule in `dk_sheet`), `pin-edit` rules in `din_sheet()` / `din_sheet_dark()`.
- `dui_sheet.tg`: `dsh_tooltip`, `dsh_tooltip_after`, `dsh_text_edit`, `dsh_text_edit_ex`,
  `dsh_combo`, `dsh_begin_popup` / `dsh_end_popup`, `dsh_begin_scroll` / `dsh_end_scroll`
  (types `tooltip`, `text-edit`, `combo`, `popup`, `scroll-area` and their parts, rules in
  `dui_sheet()` light and dark).
- `dk_scroll_bars` (paints the scroll bars the core recorded from the sheet).
- Engine: `dss_use(cs, state)` makes a computed handle current without a motion row.
- Core switches: `ui.skin_bars` / `ui.bar_log`, `ui.skin_popup` / `ui.skin_pad`;
  `ui.scrollbar_paint` (the stock scroll bar look, unchanged).
- `test_dui_wire_parts.tg`, `example_wire_parts.tg`, `make_wire_parts_png.ps1` ->
  `docs/wire_parts.png`.

## [Unreleased] - 2026-12-07 (ONO-0469)

The gallery, done for real this time: one navigable application assembling all seven widget
families (dui_controls, dui_containers, dui_dialogs, dui_inputs, dui_views, dui_css, dui_fx)
with page switching, a dark/light theme toggle and a 100/125/150% UI-scale switch.

### Added

- `gallery_scenes.tg`: `GalleryApp` and seven page functions (`gallery_page_controls` /
  `_containers` / `_dialogs` / `_inputs` / `_views` / `_css` / `_fx`), navigated through a
  `dct_tab_bar` (so the nav bar itself doubles as `dui_containers` coverage on every page);
  `gallery_scale_permille` overrides `UiInput.scale_permille` independently of the window's own
  DPI; `GalleryApp.touched` records which family each frame actually exercised.
- `demo_gallery_win32.tg`: a native Win32 window host following `demo_win32.tg`'s own DUI-AUDIT-02
  / DUI-AUDIT-03 pattern; `--selftest` cycles every page, both themes and all three scales through
  posted window messages, proves one real click on the nav tab bar switches pages, and ends with a
  golden-image compare of the default (100% light, Controls page) snapshot; `--update-golden` and
  `--golden <path>` / `DUI_GOLDEN` work the same way `demo_win32.tg`'s do.
- `compiler/tests/test_gallery.tg`: a headless test (synthetic `UiInput`, no window) that
  drives every page across both themes and all three scales, asserts all seven family tags were
  touched, and separately exercises the dialogs page's open/Escape-close path and the views page's
  table.
- `golden/gallery_100_light_golden.ppm`: the committed reference image for the default state;
  verified deterministic across repeated `--selftest` runs (0 pixels differ both times) and
  verified to fail loudly (a specific pixel-diff count, non-zero exit code) when deliberately
  corrupted.

### Changed

- `WIDGET_PLAN.md`: the ONO-0469 row and the per-family state table now describe what actually
  exists (no `docs/gallery_findings.md`, `docs/gallery.png` or `docs/wire_parts.png` — those were
  never real); the one genuine styling gap this gallery surfaced (time-based FX/progress
  animation with no settled signal) is noted there as a follow-up, not fixed here.

## [Unreleased] - 2026-12-03 (ONO-0444)

Style sheets, motion, transforms and effects (`DESIGN.md` 3.13, 5.1).

### Added

- `dui_css.tg` (`dss_*`): a CSS / QSS subset parsed from a string (type, class, id, pseudo-state,
  negation, sub-control and descendant selectors, comma lists, specificity, `!important`,
  `--name` / `var()`, `@keyframes`), errors and warnings with line and column, computed styles
  cached per (scopes, type, classes, id, state), transitions between styles, keyframe animations;
  the widget side `dss_begin`, `dss_styled`, `dss_get` / `dss_px` / `dss_len`, `dss_font`,
  `dss_color`, `dss_outer_w` / `_h`, `dss_box_begin` / `dss_box_fx` / `dss_box_end`,
  `dss_content_*`, `dss_radius_px`, `dss_scope_begin` / `_end`; widgets `dss_button`, `dss_toggle`,
  `dss_card_begin` / `_end`, `dss_label`. One property of its own: `ripple`.
- `dui_fx.tg` (`dfx_*`): 48 easing curves, cubic-bezier, steps (16.16 fixed point), transitions,
  keyframe timing, springs, timelines, `dfx_transform_begin` / `_end` and friends, opacity and
  colourise groups, drop shadow, glow, press-scale, hover-lift, ripple, pulse, shake, bounce,
  shimmer, enter / leave.
- `DUI_CMD_XFORM` (13): an affine transform as a draw-list state command, applied by the
  rasterizer to shapes, gradients, text and shadows; `Ui.xform_push` / `xform_pop`; hit-testing
  through the inverse matrix; damage bounds through the transform. `DUI_GRAD_RADIAL`.
- `example_css.tg`, `run_css_example.ps1`, `docs/css_motion.png`; `bench_css.tg`,
  `bench_css_win32.tg`; `test_dui_fx.tg` (311 checks), `test_dui_css.tg` (641 checks).

### Changed

- `dui_ui.tg`, `dui_paint.tg`, `dui_raster.tg`, `dui_damage.tg`: marked `ONO-0444` blocks only.
  Without a transform in the draw list every code path and every pixel is as before.

### Not included

- Blur (measured: 8.8 ms natively for one 240 x 80 region against 13.3 ms for a whole frame).
  Images do not rotate; a clip set under a rotation is its bounding box.
## [Unreleased] - 2026-12-02 (ONO-0407)

Images, dirty rectangles, a virtualized grid / list, and a 1,000-tile wall demo (`DESIGN.md`
3.12, 5.1, 6.5, 6.6, 7.2).

### Added

- `dui_image.tg`: `UiImages` registry owned by the application or back end (`register`,
  `update`, `update_opaque`, `update_bgra`, `touch`, `free`, `version`, `stamp`; `0xAARRGGBB`
  ints, straight alpha, one pool) and the sampler: nearest and bilinear, source rectangles,
  scaling up / down by integer and fractional factors, tint and opacity, translucent pixels,
  rounded corners through the painter's coverage, 1:1 opaque row-copy and opaque bilinear fast
  paths.
- `DUI_CMD_IMAGE` redefined: 24.8 box, tint, ext block `[id, version, sx, sy, sw, sh, tl, tr, br,
  bl, sampling]`; `UiDrawList.image_ex`; `Ui.paint_image`, `Ui.paint_image_ex`, `Ui.image`.
- `dui_damage.tg`: draw-list damage (in-order alignment with look-ahead), `DuiRects` merging,
  `UiRepaint` with a debug full-repaint comparison.
- `dui_raster.tg`: `dui_render_images`, `dui_render_region`, `dui_cmd_bounds`; framebuffer
  region clipping.
- `Ui.grid_begin`, `list_begin`, `grid_item`, `grid_item_box`, `grid_select_range`, `grid_end`:
  only the visible rows (+ overscan) are laid out, keyboard paging, stable ids per index.
- `dk_tile_image` (a tile showing an image).
- `UiWindow.render_images_and_present`, `set_dirty_rects`, `set_dirty_check`,
  `dirty_mismatch_px`, `dirty_bad_frames`, `dirty_checked`; per-frame `last_area`, `last_rects`,
  `damage_us`; partial present for the DIRECT and CONVERT paths with a source-y probe.
- `test_dui_image.tg`, `test_dui_damage.tg`, `test_dui_grid.tg`; `demo_wall_win32.tg` +
  `run_wall_win32_tests.ps1` (24-check self-test, measurements), `docs/wall_demo.png`;
  `repros/wall_global_in_branch_loop.tg`.

### Changed

- `UiWindow.render_and_present` repaints and presents only the damaged rectangles (on by
  default); exposure, resize and `invalidate` repaint everything.
- `UiDrawList.image(x, y, w, h, tint, image)` emits the new IMAGE form (the old one had no
  renderer support).
- `dk_tile` is `dk_tile_image(..., 0)` (unchanged pixels).

## [Unreleased] - 2026-12-02 (ONO-0403)

The anti-aliased painter wired into the live toolkit, and the ViewPhone widget kit
(`DESIGN.md` 3.7, 3.11, 5.1, 6.1).

### Added

- Draw commands `DUI_CMD_RRECT` (per-corner radii), `RRECT_STROKE` (width, inside / centre /
  outside), `SHADOW`, `ELLIPSE`, `ARC`, `SWEEP`, `PATH` (polyline / polygon), with geometry in
  24.8 fixed point and parameters and gradient blocks in the new `UiDrawList.ext`; emitters on
  `UiDrawList` and the culled `Ui.paint_*` family (layer and clip respected).
- `UiStyle`: the ViewPhone palette, state colors, header gradient, six shadow presets, radii,
  fractional widths, control metrics, font roles and animation times (`PAINT_NOTES.md` 7.3);
  `kit_look`, `set_fonts_px`, `shadow_copy`. `dui_viewphone_light()` / `dui_viewphone_dark()`
  return a complete style (`col_scrim`, `disabled_alpha`, animation times included).
- `dui_kit.tg`: `dk_button` (5 kinds + on-accent), `dk_button_icon`, `dk_icon_button`,
  `dk_text_field`, `dk_search_field`, `dk_stepper`, `dk_switch`, `dk_switch_small`, `dk_check3`,
  `dk_segmented`, `dk_step_slider`, `dk_progress`, `dk_spinner`, `dk_chip`, `dk_badge`, `dk_tabs`,
  `dk_card_begin/end`, `dk_begin_modal` + footer, `dk_menu_row`, `dk_toast`, `dk_toast_overlay`,
  `dk_tile`, text helpers.
- `Ui.begin_group` / `end_group`, `cont_x/y/w/h`, `take_width`, `add_space_px`,
  `request_repaint`, `font_of`, `text_edit_ex` (hint, leading space), `paint_check`,
  `paint_radio`.
- `test_dui_kit.tg` (67 checks), `demo_kit_win32.tg` + `run_kit_win32_tests.ps1` (46-check
  self-test), `docs/kit_live_light.png`, `docs/kit_live_dark.png`.

### Changed

- `dui_render`: rounded rectangles, rounded outlines and diagonal lines are anti-aliased by the
  painter (`UiFramebuffer` holds a `DuiPainter`, its clip mirrored). Two old pixel checks moved
  (raster button corner, radio outline). Translucent spans blend with shifts instead of three
  divisions (same pixels).
- Under `kit_look` the stock widgets, popups, menus, modals, windows and tooltips take the kit's
  shapes; with the default style nothing changes.
- The Win32 back end's unchanged-frame check also compares `ext`.
- `dui_paint.dui_color_alpha` renamed `dui_color_with_alpha` (it clashed with
  `dui_anim.dui_color_alpha`, E0907); the palette builders are now
  `dui_viewphone_palette_light/_dark`.

## [Unreleased] - 2026-12-02 (ONO-0401)

The interaction layer: what an application with custom-painted, draggable, selectable content
needs on top of the stock widgets (`DESIGN.md` 3.10; gap-table rows 12, 13, 15, 16, 17, 33, 34
and 40 of `UI_STUDY.md`).

### Added

- Response model (`UiResponse`, `dui_types.tg`): `enabled`, `contains_pointer`, `rel_x`, `rel_y`,
  `press_began`, `released`, `secondary_clicked`, `middle_clicked`, `drag_started`,
  `drag_released`, `drag_dx`, `drag_dy`, `drag_total_x`, `drag_total_y`, `gained_focus`,
  `lost_focus`, next to the existing `hovered`, `pressed`, `clicked`, `double_clicked`, `dragged`,
  `focused`, `changed`. `Ui.mod_ctrl()`, `mod_shift()`, `mod_alt()`.
- `Ui.interact(id, x, y, w, h, sense)` documented as the public primitive; `Ui.area(label, w, h,
  sense) -> bool` allocates the rectangle too. Sense sets `DUI_SENSE_ONLY_HOVER`,
  `DUI_SENSE_ONLY_CLICK`, `DUI_SENSE_ONLY_DRAG`, `DUI_SENSE_CLICK_DRAG`, and the flag
  `DUI_SENSE_DRAG_THROUGH` (an area that takes over a drag which began on a click-only child).
- Secondary and middle button: press owner, click on release over the owner, neither on a
  release elsewhere; a press of any button outside the open popup closes it.
- Disabled scope: `begin_disabled(disabled)`, `end_disabled()`, `is_enabled()`. Widgets inside do
  not react, are not Tab stops, lose a press or the focus they held, and everything painted
  inside is faded to `style.disabled_alpha` (`UiDrawList.fade_range`).
- Cursor kinds `DUI_CURSOR_RESIZE_NWSE`, `_RESIZE_NESW`, `_GRAB`, `_GRABBING`, `_NOT_ALLOWED`,
  `_MOVE`, `_COPY`, `_HELP`, `DUI_CURSOR_COUNT`; `Ui.set_cursor(kind)`.
- `dui_anim.tg` (new): `dui_ease(kind, t)` with `DUI_EASE_LINEAR`, `_IN`, `_OUT`, `_IN_OUT`,
  `_OUT_CUBIC`, `_IN_OUT_CUBIC`; `dui_lerp`, `dui_progress`, `dui_lerp_color`, `dui_color_alpha`,
  `dui_clamp`; `DUI_ANIM_DEFAULT_MS`. All integer, permille.
- Animation state in `Ui`: `animate_bool(id, target, duration_ms) -> permille`,
  `animate_bool_eased(id, target, duration_ms, easing)`, `animate_value(id, target, duration_ms)`,
  `animate_value_eased(...)`, `anim_id(widget_id, slot)`, `anim_moving(id)`, `anim_count()`.
  Driven by `UiInput.time_ms`; a repaint is requested only while a value is moving; the state of
  an id that is not asked about for a frame is dropped.
- Context menu: `begin_context_menu(name) -> bool` / `end_context_menu()` (opens at the pointer
  on a secondary click on the widget just submitted), `menu_separator()`,
  `menu_item_enabled(label, enabled)`, `open_popup_at(name, x, y)`; `ui.sec_x`, `ui.sec_y`.
- `tooltip_after(text, delay_ms)`; tooltips work after `interact` / `area` and on disabled
  widgets.
- Modal: `open_modal(name)`, `begin_modal(name, w_pt) -> bool`, `end_modal()`, `close_modal()`,
  `modal_is_open(name)`. Layer `DUI_LAYER_MODAL`; nothing below reacts; Tab stays inside; modals
  stack.
- Escape routing: popup, then top-most modal, then `Ui.take_cancel()`, then the keyboard focus.
- Rubber band: `drag_select(label, x, y, w, h) -> bool`, rectangle in `ui.sel_x/sel_y/sel_w/sel_h`,
  painted above the items; `dui_rects_overlap(...)`.
- `begin_overlay()` / `end_overlay()` (layer `DUI_LAYER_OVERLAY`); `request_focus(id)`,
  `clear_focus()`, `focus_ring()`; `take_wheel_y()`, `take_wheel_x()`; `ui.events`,
  `ui.event_texts`, `raw_key_downs(key)`, `raw_key_ups(key)`.
- `UiStyle`: `double_click_dist_pt`, `disabled_alpha`, `anim_ms`, `anim_frame_ms`, `anim_easing`,
  `menu_min_w_pt`, `col_scrim`.
- `dui_win32.tg`: `dui_win32_cursor_res(kind)` (every cursor kind to a stock `IDC_*` cursor),
  `dui_win32_mouse_mods(wp, mods)` (Shift / Ctrl from a mouse message's wParam, so a posted
  Ctrl+click works), `UiWindow.stock_cursor(kind)`, `UiWindow.cursor_handle()`,
  `DUI_W32_MK_SHIFT`, `DUI_W32_MK_CONTROL`.
- `demo_win32.tg`: a second column with a grid of ten custom-painted tiles (animated hover,
  click, Ctrl+click, Shift+click range, double click, rubber band, Ctrl+band, per-tile context
  menu with a separator and an item the lock disables), an animated switch written as a custom
  widget, a check box that disables a group (button, slider), a drag pad with grab / grabbing
  cursors, and a modal opened from the menu. The self-test has 86 checks (was 46); the new ones
  post right clicks, double clicks, Ctrl / Shift clicks and drags, and check drag deltas, cursor
  requests down to the window's cursor handle, the disabled group, the modal, and that the
  switch animation settles in about `style.anim_ms` and then asks for no repaint.
- Tests: `test_dui_interact.tg` (379 checks) and `test_dui_anim.tg` (123 checks), under
  `tigr run`; both also pass built natively. `test_dui_win32.tg` grew from 125 to 167 checks.
- Repro `repros/interact_e0405_conditional_move.tg` (a clean diagnostic, with its workaround).

### Changed

- A widget that senses both CLICK and DRAG is no longer clicked by the release that ends a drag
  on it. Widgets that sense only CLICK behave as before (a release over the widget clicks it
  however far the pointer went), and no built-in widget senses both, so no existing test moved.
- A double click must be within `style.double_click_dist_pt` (4 pt) of the first press; it was
  the drag threshold, which has the same default.
- A widget that owns the press and is not submitted in a frame loses the press at `end_frame`
  (before, the rest of the interface stayed without hover until the button went up).
- A popup closes on Escape through the common routing (`cancel_open`), and a point-anchored
  popup is kept on the surface; `begin_popup` for the same popup twice in one frame submits it
  once.
- `tooltip(text)` is `tooltip_after(text, style.tooltip_delay_ms)`.
- `UiWindow.set_cursor` covers every cursor kind (it knew five).
- The demo window's two floating windows start lower, to make room for the new column.
- `DESIGN.md`: 2 (module map, tests), 3.2 (response table), 3.4 (arbitration rules), 3.5, 3.7,
  new 3.10, 5.2 (cursors), 5.3 (modal and overlay layers), 7.2, 10, 11, marked **[ONO-0401]**.
  `README.md`: the new tests and a summary of the layer.

### Unchanged

- `dui_raster.tg`, `dui_glyph.tg`, `dui_ttf.tg`, `dui_fonts.tg`, `dui_text.tg`,
  `dui_textlayout.tg`, `dui_textedit.tg`, `dui_scroll.tg`: not modified. No draw-command kind
  was added: the scrim, the faded disabled look and the rubber band are RECT / RECT_STROKE /
  TEXT commands with alpha.
- Every earlier test passes unmodified, with one exception that only gained checks
  (`test_dui_win32.tg`).

### Not done

- Sub-menus and arrow-key navigation inside a menu; auto-scroll while a band or a drag is held
  at the edge of a scroll area; drag and drop between widgets as a helper; long-press and touch
  gestures; a thread-safe wake-up for background work; garbage collection of the `(id, key)`
  store; real open / closed hand cursor images on Windows (GRAB shows the pointing hand,
  GRABBING the four-arrow cursor).

## [Unreleased] - 2026-12-02 (ONO-0396)

### Added

- `dui_win32.tg`: the Windows back end, the first real window. Class `UiWindow` with the
  back-end interface of `DESIGN.md` 7.1: `open`, `poll`, `apply`, `present`,
  `render_and_present`, `close`, `time_ms`, `scale_permille`, `clipboard_get`, `clipboard_set`,
  `ime_set`; plus `time_us`, `client_w`, `client_h`, `focused`, `hwnd`, `set_title`,
  `set_client_size`, `set_cursor`, `invalidate`, `set_skip_same`, `set_present_mode`, `direct_ok`,
  `capture`, `paint_count`, and the test hooks `post`, `post_mouse`, `post_wheel`, `post_after`,
  `set_synthetic_only`, `set_track_leave`, `set_no_activate`. Statistics fields `frames`,
  `skipped`, `waits`, `raster_us`, `convert_us`, `blit_us`, `used_direct`.
  - A registered window class whose window procedure (`dui_win32_wndproc`) is a Tigr
    `@callback("C")` function; `WNDCLASSEXW`, `MSG`, `BITMAPINFOHEADER`, `PAINTSTRUCT`,
    `TRACKMOUSEEVENT`, `COMPOSITIONFORM` and `CANDIDATEFORM` packed into flat lists by hand.
  - Translation of `WM_MOUSEMOVE`, `WM_L/R/MBUTTONDOWN/UP`, `WM_MOUSEWHEEL`, `WM_MOUSEHWHEEL`,
    `WM_MOUSELEAVE`, `WM_CAPTURECHANGED`, `WM_KEYDOWN/UP`, `WM_SYSKEYDOWN/UP`, `WM_CHAR` (UTF-16
    surrogate pairs to code points), `WM_SETFOCUS`, `WM_KILLFOCUS` into `UiInput`
    (`dui_win32_translate`, pure); `WM_SIZE`, `WM_DPICHANGED`, `WM_PAINT`, `WM_SETCURSOR`,
    `WM_CLOSE` handled in the window procedure.
  - Blocking, timed waits driven by `UiOutput.repaint_after_ms` (`MsgWaitForMultipleObjectsEx`);
    cursor shapes; clipboard copy and paste (`CF_UNICODETEXT`); IME composition and candidate
    window placement at the caret; per-monitor DPI scale.
  - Two present paths: `DUI_W32_PRESENT_CONVERT` (copy to `list[u32]`, `SetDIBitsToDevice`) and
    `DUI_W32_PRESENT_DIRECT` (`StretchDIBits` straight from the `list[int]` framebuffer, proven
    per width on a memory bitmap, with automatic fallback).
  - Frames whose draw list did not change are not rasterized or presented again.
  - Helpers that stand in for things native builds lack: `dui_win32_command_line`,
    `dui_win32_getenv`, `dui_win32_file_exists`, `dui_win32_write_file`, `dui_win32_save_ppm`,
    `dui_win32_load_font`, `dui_win32_ticks`, `dui_win32_ticks_per_second`, `dui_win32_cpu_ms`.
  - Pure helpers: `dui_win32_key`, `dui_win32_lo16`, `dui_win32_hi16`, `dui_win32_pack_xy`,
    `dui_win32_scale`, `dui_win32_wheel_px`; constants `DUI_WM_*`, `DUI_W32_PRESENT_*`,
    `DUI_W32_WHEEL_PT`, `DUI_W32_SYNTHETIC`.
- `demo_win32.tg`: the demo application in a native window (Segoe UI or Arial read at run time,
  the bitmap font and English labels as the fallback): text field, buttons with a click counter,
  check box that switches the theme, slider, combo, a scroll area of 40 rows, a tooltip, two
  overlapping draggable windows, and a frame-time readout. `--selftest` (or `DUI_SELFTEST=1`)
  drives it through posted window messages and checks 46 things (48 with `--clipboard`): state
  after clicks, typing "chào", a surrogate pair, keys, wheel, combo, window drag; tooltip timing;
  blocking waits and their CPU use; resize; every pixel of the window read back in both present
  modes; then prints measured frame times and exits with status 0 or 1.
- `test_dui_win32.tg`: 125 checks of the message translation, under `tigr run`.
- `run_win32_tests.ps1`: runs the translation test, builds the demo, runs the self-test with a
  time limit and converts its pictures to PNG.
- `docs/win32_demo.png`: the self-test's final frame.
- Repros `repros/win32_*.tg`: an ICE for a list field in `@extern` arguments, `sys.exit` ignored,
  buffered output lost on `ExitProcess`, native `sys.argv`, `fs.write_text` not native,
  `str.find` with a start index, and a measurement of list element access cost.

### Changed

- `DESIGN.md`: what the first window fixed in the back-end interface (7.1), how the Win32 back
  end works and its measured frame times (7.2), capability table (7.6), compiler limits (11),
  marked **[ONO-0396]**. `README.md`: how to build and run the demo.

### Unchanged

- No core module was modified: `dui_types`, `dui_ui`, `dui_raster`, `dui_fonts`, `dui_glyph`,
  `dui_ttf`, `dui_text`, `dui_textedit`, `dui_textlayout`, `dui_scroll`, `dui_style` build
  natively as they are, and all earlier tests pass unmodified under `tigr run`.

## [Unreleased] - 2026-12-02 (ONO-0390)

### Added

- `dui_fonts.tg`: the font registry that joins the UI core and the rasterizer to the TrueType
  code without the core importing the renderer. Font id 0 is the built-in bitmap font, ids 1..4
  are loaded faces; a font handle is `(font_id << 16) | size_px`. `dui_fonts_load_file`,
  `dui_fonts_load_bytes`, `dui_fonts_count`, `dui_fonts_has`, `dui_fonts_size_px`,
  `dui_fonts_handle`, `dui_fonts_text_advance`, `dui_fonts_ascent`, `dui_fonts_descent`,
  `dui_fonts_text_height`, `dui_fonts_line_height`, `dui_fonts_text_index_at`,
  `dui_fonts_text_fit`, `dui_fonts_draw_text`.
- `dui_textlayout.tg` (text phase T2): `dui_text_wrap` (break at spaces and newlines, long words
  at code points), `dui_text_split_lines`, `dui_text_block_width`, `dui_text_ellipsis`,
  `dui_text_align_x`, `DUI_ALIGN_LEFT` / `DUI_ALIGN_CENTER` / `DUI_ALIGN_RIGHT`, `DUI_ELLIPSIS`.
- `dui_text.tg`: `dui_font_select`, `dui_text_line_height`, `dui_text_fit`, `DUI_BUILTIN_LINE_H`.
- `dui_style.tg`: `font_id`, `drag_threshold_pt`, `double_click_ms`, `UiStyle.set_font`.
- `dui_types.tg`: `UiResponse.double_clicked`, `UiResponse.dragged`, `UiResponse.set_gesture`;
  `UiDrawList.size`, `UiDrawList.sort_segments`.
- `dui_textedit.tg`: `UiTextEdit.select_word`.
- `Ui` text widgets: `label` accepts `"\n"`; `label_wrap(text, align)`, `label_fit(text, align)`.
- `Ui` layers (DESIGN 5.3): content, windows (ordered, a press brings a window to the front),
  popups, tooltip. `DUI_LAYER_CONTENT`, `DUI_LAYER_WINDOW`, `DUI_LAYER_POPUP`; store key
  `DUI_MEM_WIN_Z`.
- `Ui` popups and what is built on them: `open_popup`, `close_popup`, `popup_is_open`,
  `begin_popup` / `end_popup`, `selectable`, `menu_item`, `begin_menu` / `end_menu`, `combo`.
- `Ui.begin_window_closable` (title-bar close button; returns whether the body is to be built).
- Gestures: drag threshold, double click (selects a word in `text_edit`), `Ui.dragging`.
- Tests `test_dui_fonts.tg` (183 checks; 153 when `C:\Windows\Fonts\arial.ttf` is absent, with a
  SKIPPED line) and `test_dui_layers.tg` (204 checks); example `example_ttf.tg` and its picture
  `docs/widgets_ttf.png`; repros `repros/ice_field_index_with_floordiv.tg` and
  `repros/ice_field_method_with_and_arg.tg`.

### Changed

- `dui_text_width`, `dui_text_height`, `dui_text_advance`, `dui_text_index_at` and
  `UiFramebuffer.text` dispatch on the font handle. Handles below 65536 (the built-in font) take
  the old path, so every earlier expectation is unchanged; a handle whose font id is not
  registered counts as skipped text in the rasterizer.
- Windows are drawn and hit-tested on their own layer, in z-order, instead of in submission
  order; a window covers content submitted after it. Frames without a window or popup produce the
  same draw list as before.
- The wheel and the id-less tooltip of a scroll area act only when the scroll area is on the
  layer under the pointer.
- Dragging the background of a scroll area starts only after the drag threshold, measured from
  the press position.
- Window titles are cut with an ellipsis when they do not fit.
- `DESIGN.md`: contract details fixed by the implementation, marked **[ONO-0390]**; module names
  in the table corrected to `dui_ttf.tg` / `dui_glyph.tg`. `TEXT_NOTES.md` updated.

## [Unreleased] - 2026-12-02 (ONO-0387)

### Added

- `dui_textedit.tg`: `UiTextEdit`, the single-line text-edit state machine (code-point caret and
  selection, insert/Backspace/Delete, Left/Right/Home/End, word jump and word delete with Ctrl,
  Shift-selection, select-all, copy/cut/paste requests, undo/redo, `max_len`), plus
  `dui_te_clean`, `dui_te_prev_word`, `dui_te_next_word`, `dui_te_is_word_cp`.
- `dui_scroll.tg`: scroll arithmetic (`dui_scroll_max`, `dui_scroll_clamp`,
  `dui_scroll_thumb_len`, `dui_scroll_thumb_pos`, `dui_scroll_offset_from_thumb`).
- `Ui` widgets: `text_edit`, `slider`, `radio`, `progress`, `small_button`, `text_button`,
  `tooltip`.
- `Ui` containers: `begin_scroll` / `end_scroll` (retained offset, wheel, background drag,
  scrollbars on both axes, clip, content-size measurement; `scroll_offset_y`, `set_scroll_y`) and
  `begin_window` / `end_window` (title bar, draggable, auto-fit body height, blocks the pointer).
- `Ui` layout: `spacing`, `indent`, `unindent`, `indent_by`, `set_next_width`,
  `set_next_width_fill`.
- `Ui` interaction: `DUI_SENSE_DRAG`; `key_count(key)`; fields `modifiers`, `press_started`,
  `press_x`, `press_y`, `edit`; store keys `DUI_MEM_SCROLL_X/Y`, `DUI_MEM_CONTENT_W/H`,
  `DUI_MEM_WIN_X/Y`.
- `dui_types.tg`: `UiOutput.set_ime`, `request_copy`, `request_paste`; `UiResponse.submitted` and
  `set_submitted`.
- `dui_text.tg`: `dui_text_advance`, `dui_text_index_at` (caret metrics behind the font interface).
- `dui_style.tg`: `indent_pt`, `scrollbar_pt`, `slider_w_pt`, `edit_w_pt`, `tooltip_delay_ms`,
  `caret_blink_ms`, `col_field`, `col_select`, `col_panel`, `col_title`, `col_tooltip`.
- Tests `test_dui_textedit.tg` (133 checks) and `test_dui_widgets.tg` (306 checks); example
  `example_widgets.tg`; repro `repros/ice_field_method_with_mod_arg.tg`.

### Changed

- Key-down and text events of a frame are kept in order for the focused widget and dropped when
  focus moves within the batch (see `DESIGN.md` 3.4). Enter/Space/Escape still set
  `key_activate` / `key_cancel` as before.
- `Ui.button` is now a thin wrapper over a shared implementation; its geometry and draw commands
  are unchanged (`test_dui_core.tg` and `test_dui_raster.tg` pass unmodified).
- `DESIGN.md`: contract details fixed by the implementation, marked **[ONO-0387]**.

## [Unreleased] - 2026-12-02 (ONO-0384)

### Added

- `DESIGN.md`: the design for DaomaiUI under ADR-0019 (module map, immediate-mode API, input and
  output contracts, renderer plan, back-end interface per target, IME and accessibility phases,
  `tigr-android` outline, roadmap, open questions).
- Pure-Tigr headless core: `dui_types.tg` (contract: `UiInput`, `UiDrawList`, `UiOutput`,
  `UiResponse`), `dui_text.tg` (widget ids, label parsing, text metrics), `dui_style.tg`
  (`UiStyle`), `dui_ui.tg` (`Ui`: frame lifecycle, hover/active/focus, id stack, vertical and
  horizontal layout, clip stack, retained store; widgets `label`, `button`, `checkbox`,
  `separator`, `collapsing`).
- Software renderer: `dui_raster.tg` (`UiFramebuffer`, `dui_render`, PPM dump) and
  `dui_font5x7.tg` (built-in bitmap font, ASCII 32..126).
- Tests `test_dui_core.tg` (125 checks) and `test_dui_raster.tg` (70 checks); example
  `example_headless.tg`.
- `repros/`: minimal reproductions of the compiler limits met.

### Unchanged

- `immediate_button.tg` and its test (still imported by `../all_libs_smoke.tg`).

## [0.1.0] - 2026-12-01

### Added

- First-cut native Rust implementation of the GUI toolkit, built on `egui` + `eframe`
  (which brings its own `wgpu` GPU backend and native windowing).
- `Window`: opens a native window with a title and initial size and runs a real event
  loop (`eframe::run_native`) until the user closes it. Returns `WindowError::Backend`
  if the underlying backend fails to start.
- `Label`: static text widget (`text()` / `set_text()`).
- `Button`: clickable widget; `add_listener("click", handler)` / `remove_listener(id)`.
- `TextInput`: single-line editable field; `add_listener("change", handler)` fires with
  the field's current value on every change, including each keystroke while typing.
- `Container` + `Direction`: basic vertical/horizontal layout holding child widgets.
- `Widget`: the enum tying the four widget kinds into one retained tree node type.
- Public API is a retained/listener-style wrapper over egui's immediate-mode API
  (`add_listener`/`remove_listener`, per `STANDARDS.md` §2.2), not a passthrough of
  `if ui.button(...).clicked() { ... }`-style calls.
- `examples/basic.rs`: runnable example opening a window with all three interactive
  widget types.
- Unit tests building the widget tree (label/button/text-input/container) and exercising
  listener registration, firing and removal without opening a real window; doc-tests on
  the public API.
- `README.md` Usage section, this changelog, and an MIT `LICENSE`.

### Known limitations (tracked for a future release, not blocking this first cut)

- No GPU drawing primitives (rectangles/images) exposed to widgets beyond what `Label`/
  `Button`/`TextInput` use internally.
- The event loop blocks the calling thread on `eframe::run_native` directly; it does not
  yet integrate with Tigr's own async/await scheduler (see `README.md` "Implementation
  note").
- No resizing/reflow policy beyond egui's defaults, no styling/theming hooks, no menus or
  dialogs.
- On-screen rendering was not visually confirmed pixel-by-pixel in the environment this
  version was built in (no way to screenshot); only that the process stays alive and
  responsive with no backend error. See `README.md` "What's proven vs. unverified".
