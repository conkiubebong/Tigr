# DaomaiUI widget plan: parity with Qt Widgets, style sheets, motion (2026-12-03)

Owner request of 2026-12-03: add many more items (widgets, buttons and the like) to DaomaiUI, using
the widget lists of Qt 6 / Qt 5 as the reference for what a complete toolkit offers, plus functions
that transform buttons and other items, and CSS-like styling so the interface looks alive.

Qt is the reference for **what exists and how it behaves** (names of widgets, their states, keyboard
rules). Nothing is copied from Qt: no source, no artwork, no style sheets. DaomaiUI stays what
`DESIGN.md` says — one self-drawn, immediate-mode toolkit in pure Tigr, one call per widget, state
keyed by id, draw list → renderer → thin back end.

## Rules for every widget task

- New widgets are **free functions in a new module** taking `ui: Ui` first (the pattern of
  `dui_kit.tg`), not new methods of `Ui`: several tasks run in parallel and `dui_ui.tg` is one file.
  A change in `dui_ui.tg`, `dui_paint.tg` or `dui_style.tg` is a small marked block
  `# --- <task id>: ... ---`, only where the core really lacks something.
- Every top-level name carries the module's prefix (import hygiene, `../IMPORT_HYGIENE.md`).
- Every widget: mouse, keyboard (Tab focus, arrows, Enter/Space, Escape where it applies), disabled
  state (`ui.begin_disabled`), light and dark style, DPI scaling through `ui.px`, no frame requested
  while idle, text through the existing text layout (Vietnamese must render).
- Every widget takes its colours and metrics from `ui.style` and passes a **style class name**
  (a string such as `"primary"`, default `""`) where a caller may want to restyle it, so the style
  sheet engine of ONO-0444 can address it by type, class, id and state after the assembly task.
- Tests are headless: `test_<module>.tg` drives `Ui` with synthetic input and checks responses,
  state and the draw list; it ends with `ALL CHECKS PASSED`. One example page per module renders to
  a `.ppm`; one `.png` of it under `docs/` (no other binary files, nothing under `out/` committed).
- The oracle and runner is the Rust-hosted `tigr run` today; the code must stay inside the language
  the self-hosted compiler is being brought up to (no construct listed under `repros/`).

## Modules and tasks

| Task | Module (prefix) | Content |
|---|---|---|
| ONO-0444 | `dui_css.tg` (`dss_`), `dui_fx.tg` (`dfx_`) | Style sheets, transitions, keyframe animation, easing curves, transforms, effects |
| ONO-0445 | `dui_views.tg` (`dvw_`) | Tree, table, list and column views with headers, selection, sorting, virtualisation |
| ONO-0446 | `dui_inputs.tg` (`din_`) | Multi-line text, line-edit features, spin boxes, date/time, calendar, completer |
| ONO-0447 | `dui_controls.tg` (`dcl_`) | Button kinds, dials, sliders, scroll bar, indicators, display widgets |
| ONO-0448 | `dui_containers.tg` (`dct_`) | Group box, splitter, tab widget, tool box, stack, docks, menu/tool/status bars, layouts |
| ONO-0449 | `dui_dialogs.tg` (`ddl_`) | Message, input, colour, font, file, progress dialogs, wizard |
| ONO-0469 | `gallery_scenes.tg`, `demo_gallery_win32.tg`, `compiler/tests/test_gallery.tg` | Assembly: a navigable gallery app with one page per widget family (controls, containers, dialogs, inputs, views, css, fx), a dark/light toggle and a 100/125/150% UI-scale switch; a Win32 host with `--selftest`; a headless coverage test; one golden image (100% light, Controls page) under `golden/` |
| ONO-0477 | not started | Planned follow-up: wire the styling gaps the gallery surfaces (see below) into the affected widgets/sheets. Scoped separately from ONO-0469; do not assume it is done because ONO-0469 is. |
| ONO-0486 follow-up | `dui_raster.tg`, `dui_damage.tg`, `dui_win32.tg` | `gpu: bool = False` opt-in parameter added to the draw-call entry points (`dui_render`/`dui_render_images`/`dui_render_region`, `UiRepaint.render`, `UiWindow.render_and_present`/`render_images_and_present`), per the owner's "not an assumed-always-on GPU" directive. **Scaffolding only, see CHANGELOG.md**: no GPU back end exists in this tree; `gpu=True` and `gpu=False` currently rasterize identically in software. Tested in `test_dui_raster.tg`. |

## State per family (ONO-0469, 2026-12-07)

ONO-0469 is done for real as of 2026-12-07 (branch `sh/daomaiui-gallery`): a prior claim that this task (and a
follow-on ONO-0477/0479 styling-fix pass) was complete was false — `gallery_scenes.tg`, `demo_gallery_win32.tg`
and `test_gallery.tg` did not exist in the tree before this commit. They exist now, build, and run (headless
test, `tigr build` native Win32 demo launched interactively and through `--selftest`, golden image captured
and verified deterministic across repeated runs, and verified to fail loudly when the golden is corrupted).

There is no `docs/` directory under `compiler/modules/daomaiui` and no `gallery_findings.md`, `gallery.png` or
`wire_parts.png` — references to those in earlier versions of this file described work that was never done.
The gallery below is deliberately modest in scope: one or two representative calls per family (enough to prove
real end-to-end coverage, tracked by `GalleryApp.touched` and asserted in `test_gallery.tg`), not every
function each module exports.

| Family | Module | Gallery page | Representative calls used |
|---|---|---|---|
| Controls | `dui_controls.tg` (`dcl_`) | 0 Controls | `dcl_push_button`, `dcl_rating`, `dcl_progress_ex`, `dcl_avatar`, `dcl_status_light` |
| Containers | `dui_containers.tg` (`dct_`) | 1 Containers (and the nav bar on every page) | `dct_tab_bar`, `dct_group_box_begin` / `_end` |
| Dialogs | `dui_dialogs.tg` (`ddl_`) | 2 Dialogs | `ddl_open`, `ddl_info` |
| Inputs | `dui_inputs.tg` (`din_`) | 3 Inputs | `din_line_edit`, `din_spin_int` |
| Views | `dui_views.tg` (`dvw_`) | 4 Views | `dvw_table_begin` / `_next` / `_end`, `dvw_cell_text`, `dvw_cell_number` |
| CSS | `dui_css.tg` (`dss_`) | 5 CSS | `dss_load`, `dss_button`, `dss_toggle`, `dss_card_begin` / `_end` |
| FX | `dui_fx.tg` (`dfx_`) | 6 FX | `dfx_drop_shadow`, `dfx_glow`, `dfx_rotate_begin` / `dfx_transform_end` (static effects only; see the gap below) |

Genuine gap the gallery surfaced, for the separately scoped ONO-0477 follow-up (not fixed here): several
`dui_controls.tg` / `dui_fx.tg` functions (`DCL_PG_INDETERMINATE` progress, `dfx_shimmer`, `dfx_ripple`,
`dfx_pulse_begin`) animate off real wall-clock time with no caller-visible "settled" signal the way
`ui.animate_bool` exposes one; a gallery page using them would need its own ad hoc settle loop to ever reach a
deterministic golden snapshot. The FX page above sticks to the static (non-time-based) effects for exactly
that reason, so this gap was worked around rather than hit; ONO-0477 (or a dedicated task) should either give
those functions a settled/idle signal or document the ad hoc workaround every caller needs.

## Qt Widgets → DaomaiUI

State: **have** = exists today (with the task that added it); **no** = deliberately not planned.

### Buttons
| Qt | DaomaiUI | State |
|---|---|---|
| QPushButton | `ui.button`, `dk_button` (5 kinds), `dk_button_icon` | have |
| QPushButton with menu, default/auto-default, flat, checkable | `dcl_push_button` options | have (ONO-0447) |
| QToolButton (icon, text beside/under, arrow, popup menu, auto-raise, checkable) | `dcl_tool_button` | have (ONO-0447) |
| QRadioButton | `ui.radio` | have |
| QCheckBox (two- and three-state) | `ui.checkbox`, `dk_check3` | have |
| QCommandLinkButton | `dcl_command_link` | have (ONO-0447) |
| QButtonGroup (exclusive groups) | `dcl_button_group_*` | have (ONO-0447) |
| QDialogButtonBox (standard buttons, platform order) | `dcl_button_box` | have (ONO-0447) |
| Switch (Qt Quick Controls) | `dk_switch` | have |
| Segmented control | `dk_segmented` | have |
| Split button, floating action button, icon toggle | `dcl_split_button`, `dcl_fab`, `dcl_icon_toggle` | have (ONO-0447) |

### Input
| Qt | DaomaiUI | State |
|---|---|---|
| QLineEdit | `ui.text_edit`, `dk_text_field`, `dk_search_field` | have |
| QLineEdit: echo modes (password), placeholder, clear button, max length, read-only, input mask, validators (int, double, pattern), leading/trailing actions | `din_line_edit` | have (ONO-0446) |
| QTextEdit / QPlainTextEdit (multi-line, wrap, scroll, selection, undo, line numbers option) | `din_text_area` | have (ONO-0446) |
| QSpinBox | `dk_stepper` | have (basic) |
| QSpinBox / QDoubleSpinBox (typing, wheel, keys, prefix/suffix, range, step, wrap) | `din_spin_int`, `din_spin_float` | have (ONO-0446) |
| QDateEdit, QTimeEdit, QDateTimeEdit (sections, keys, popup) | `din_date_edit`, `din_time_edit`, `din_datetime_edit` | have (ONO-0446) |
| QCalendarWidget | `din_calendar` | have (ONO-0446) |
| QComboBox | `ui.combo` | have |
| QComboBox editable, with filter; QFontComboBox | `din_combo_edit`, `din_font_combo` | have (ONO-0446) |
| QCompleter (inline and popup completion) | `din_completer` | have (ONO-0446) |
| QKeySequenceEdit | `din_key_sequence` | have (ONO-0446) |
| QSlider (horizontal) | `ui.slider`, `dk_step_slider` | have |
| QSlider vertical, tick marks, two handles (range), value bubble | `dcl_slider_ex`, `dcl_range_slider` | have (ONO-0447) |
| QDial | `dcl_dial` | have (ONO-0447) |
| QScrollBar (stand-alone) | `dcl_scroll_bar` | have (ONO-0447) |
| Tag/token input, PIN/OTP boxes, rating | `din_tag_input`, `din_pin_input`, `dcl_rating` | have (ONO-0446 / ONO-0447) |

### Display
| Qt | DaomaiUI | State |
|---|---|---|
| QLabel (plain, wrapped, fitted) | `ui.label`, `ui.label_wrap`, `ui.label_fit`, `dk_label`, `dk_caption` | have |
| QLabel: elide left/middle/right, link, selectable text, simple rich text (bold, italic, colour, link spans) | `dcl_label_elide`, `dcl_link`, `dcl_rich_label` | have (ONO-0447) |
| QProgressBar | `ui.progress`, `dk_progress` | have |
| QProgressBar: text inside, indeterminate, vertical, circular, segmented | `dcl_progress_ex`, `dcl_progress_ring` | have (ONO-0447) |
| QLCDNumber | `dcl_lcd_number` | have (ONO-0447) |
| Busy indicator | `dk_spinner` | have |
| QToolTip | `ui.tooltip`, `ui.tooltip_after` | have |
| QStatusBar message, badge, chip | `dk_badge`, `dk_chip`, `dk_toast` | have |
| Status light, avatar, colour swatch, key cap, breadcrumb, pagination, skeleton placeholder, sparkline, gauge | `dcl_*` | have (ONO-0447) |
| Image | `ui.image`, `ui.paint_image` | have |
| QGraphicsView, QOpenGLWidget, QWebEngineView | — | no (custom painting is `ui.area` + `ui.paint_*`) |

### Containers and layout
| Qt | DaomaiUI | State |
|---|---|---|
| QScrollArea | `ui.begin_scroll` | have |
| QGroupBox (title, checkable, flat) | `dct_group_box` | have (ONO-0448) |
| QFrame (box, panel, sunken/raised, lines) | `dct_frame`, `ui.separator` | have (ONO-0448) |
| QTabWidget / QTabBar | `dk_tabs` | have (basic) |
| QTabWidget: closable, movable, scroll buttons, four positions, icons, add button | `dct_tab_bar`, `dct_tab_page` | have (ONO-0448) |
| QToolBox (accordion) | `dct_tool_box` | have (ONO-0448) |
| QStackedWidget | `dct_stack` (animated page change through ONO-0444 later) | have (ONO-0448) |
| QSplitter (two or more panes, nested, collapsible, saved sizes) | `dct_splitter` | have (ONO-0448) |
| QDockWidget (side panels that collapse, float, re-dock to an edge) | `dct_dock` (first cut: collapse and resize; float and re-dock after) | have (ONO-0448) |
| QMdiArea | — | no (`ui.begin_window` gives inner windows) |
| QMainWindow parts: QMenuBar, QToolBar (overflow), QStatusBar | `dct_menu_bar`, `dct_tool_bar`, `dct_status_bar` | have (ONO-0448) |
| QMenu, context menu | `ui.begin_menu`, `ui.begin_context_menu`, `dk_menu_row` | have |
| QMenu: sub-menus, checkable items, shortcuts column, icons, keyboard navigation | `dct_menu_*` | have (ONO-0448) |
| QHBoxLayout, QVBoxLayout, spacing | `ui.begin_row`, `ui.begin_column`, `ui.add_space` | have |
| QGridLayout (spans), QFormLayout, stretch factors, flow layout | `dct_grid_*`, `dct_form_*`, `dct_flow_*` | have (ONO-0448) |
| QSizeGrip, QRubberBand | `ui.begin_window`, `ui.drag_select` | have |
| Card, collapsible section | `dk_card_begin`, `ui.collapsing` | have |
| Drawer, side navigation rail, carousel | `dct_drawer`, `dct_nav_rail`, `dct_carousel` | have (ONO-0448) |

### Item views
| Qt | DaomaiUI | State |
|---|---|---|
| QListView / QListWidget (list mode, icon mode) | `ui.list_begin`, `ui.grid_begin` (virtualised) | have |
| QListView: keyboard selection, multi-select rules, drag reorder, sections | `dvw_list` | have (ONO-0445) |
| QTreeView / QTreeWidget (expand, lazy children, columns, check boxes) | `dvw_tree` | have (ONO-0445) |
| QTableView / QTableWidget (cells, selection by cell/row/column, in-place editing) | `dvw_table` | have (ONO-0445) |
| QHeaderView (resize, reorder, sort indicator, hide, stretch last) | `dvw_header` | have (ONO-0445) |
| QColumnView | `dvw_columns` | have (ONO-0445) |
| QSortFilterProxyModel (sorting and filtering of what is shown) | `dvw_order_*` helpers on index lists | have (ONO-0445) |
| QUndoView, QDataWidgetMapper | — | no |
| Property grid (tree with editors) | `dvw_property_grid` | have (ONO-0445) |

### Dialogs
| Qt | DaomaiUI | State |
|---|---|---|
| QDialog (modal) | `ui.begin_modal`, `dk_begin_modal` | have |
| QMessageBox (information, warning, critical, question; standard buttons; details) | `ddl_message` | have (ONO-0449) |
| QInputDialog (text, integer, real, item) | `ddl_input_*` | have (ONO-0449) |
| QColorDialog (hue/saturation/value, alpha, hex, swatches) | `ddl_color`, `ddl_color_picker` | have (ONO-0449) |
| QFontDialog | `ddl_font` | have (ONO-0449) |
| QFileDialog (open, save, folder; filters; places) | `ddl_file` (the directory listing is supplied by the application) | have (ONO-0449) |
| QProgressDialog | `ddl_progress` | have (ONO-0449) |
| QErrorMessage | `ddl_error` | have (ONO-0449) |
| QWizard | `ddl_wizard_*` | have (ONO-0449) |
| About box, command palette, notification centre | `ddl_about`, `ddl_command_palette`, `ddl_notifications` | have (ONO-0449) |
| QPrintDialog, QPageSetupDialog | — | no |

### Style, motion, effects
| Qt / CSS | DaomaiUI | State |
|---|---|---|
| QPalette, QStyle | `UiStyle`, `dui_viewphone_light/dark` | have |
| Qt Style Sheets: selectors by type, `.class`, `#id`, pseudo-states (`:hover`, `:pressed`, `:checked`, `:focus`, `:disabled`), sub-controls | `dss_load`, `dss_begin` (`DESIGN.md` 3.13) | have (ONO-0444) |
| Box model (margin, border, padding, radius), background colour and gradients, text colour, font, `box-shadow`, `opacity` | `dss_box_begin / _end`, `dss_font`, `dss_color` | have (ONO-0444) |
| CSS `transition`, `@keyframes` / `animation` | in a sheet: `transition`, `animation`, `@keyframes`; in code: `dfx_transition`, `dfx_animate`, `dfx_keyframes` | have (ONO-0444) |
| QPropertyAnimation, animation groups, QEasingCurve (the full set of curves), spring | `dfx_transition`, `dfx_tl_*` (sequence / parallel), `dfx_ease` (48 curves, bezier, steps), `dfx_spring` | have (ONO-0444) |
| CSS `transform`: translate, scale, rotate, skew, origin | `dfx_transform_begin / _end` (`DUI_CMD_XFORM`, applied by the rasterizer; hit-testing follows) | have (ONO-0444); images do not rotate |
| QGraphicsEffect: drop shadow, blur, opacity, colourise | `dfx_drop_shadow`, `dfx_glow`, `dfx_opacity_begin / _end`, `dfx_colorize_begin / _end` | have (ONO-0444), except blur: measured too slow for the software rasterizer, left out |
| Ripple, glow, shake, pulse, bounce, shimmer on any item | `dfx_ripple`, `dfx_glow`, `dfx_shake_begin`, `dfx_pulse_begin`, `dfx_bounce_begin`, `dfx_shimmer`, `dfx_press_begin`, `dfx_lift_begin`, `dfx_enter_begin` | have (ONO-0444) |
| Existing helpers | `dui_ease`, `dui_lerp`, `ui.animate_bool`, `ui.animate_value` | have |
