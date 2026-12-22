# DaomaiUI text notes (ONO-0388, DESIGN.md 6.2 phase T1)

## What exists

| File | Content |
|---|---|
| `dui_ttf.tg` | TrueType parser: table directory, `head`, `maxp`, `hhea`, `hmtx`, `cmap` (formats 4 and 12), `loca`, `glyf` (simple and composite glyphs, scaled / 2x2 / point-matched components), `kern` (version 0, format 0). Bounds-checked; errors are states (`TtfFont.err`), never traps. |
| `dui_glyph.tg` | Outline scaling, quadratic Bezier flattening, anti-aliased rasterizer (exact signed-area accumulation), per-face glyph cache keyed by (glyph, pixel size), `dui_glyph_draw_text`, `dui_glyph_measure_text`, line metrics. |
| `dui_ttf_testfont.tg` | A 468-byte hand-made font built in memory for tests (format 12 cmap, short `loca`, off-curve-only contour, composites, kern pair). |
| `test_dui_ttf.tg`, `test_dui_glyph.tg` | Tests. They read `C:\Windows\Fonts\arial.ttf` at run time and skip that part when it is absent. `test_dui_glyph.tg` writes `test_dui_glyph_specimen.ppm`. |

| `dui_fonts.tg` (ONO-0390) | Font registry: font id 0 = built-in bitmap font, ids 1..4 = loaded faces; handle `(font_id << 16) \| size_px`. Metrics and drawing for a handle. |
| `dui_textlayout.tg` (ONO-0390) | Phase T2: wrapping, explicit line breaks, alignment, ellipsis. Works on any font handle. |
| `test_dui_fonts.tg` (ONO-0390) | Registry, layout, labels and text field with the in-memory test font; an Arial part that is skipped with a message when the file is absent. |

No font file is stored in the repository.

Wiring (ONO-0390): `dui_text.tg` (metrics used by the UI core) and `dui_raster.tg`
(`UiFramebuffer.text`) both go through `dui_fonts.tg`; the UI core does not import the renderer.
`UiStyle.set_font(font_id, font_pt)` selects the font; the default is the built-in font. Pixel size
is `font_pt * scale_permille * 96 / (72 * 1000)`, rounded, clamped to 1..1024. Text is drawn with
its baseline at `y + ascent` for a command at `y`.

## Choices

- **Rasterizer**: cell cover/area accumulation (the scheme of FreeType's smooth rasterizer). Exact
  area coverage, 256 levels, cost proportional to outline length plus one pass over the bitmap.
  Curves are flattened to within 1/32 px.
- **Numbers**: integers only. Outlines in 24.8 fixed point, advances and pen in 26.6. Same pixels in
  `tigr run` and `tigr build`.
- **Cache**: parallel `list[int]` columns, an open-addressing hash table of ints, one coverage pool.
  Dropped whole at 512 entries or 1 MiB of coverage.
- **Blending**: straight-alpha source-over on 0xAARRGGBB, the formula of `UiFramebuffer.span`. Not
  gamma-corrected.

## Limits of this phase

- One glyph per code point, in string order. Vietnamese is correct for precomposed (NFC) input, which
  is what keyboards and IMEs produce. Decomposed input (base letter + combining marks) draws each mark
  as its own glyph at its own advance: there is no mark positioning.
- No hinting: glyph instructions, `fpgm`, `prep`, `cvt` are skipped. Text below about 11 px is soft.
- Glyph origins are rounded to whole pixels (the pen itself is kept in 26.6). No sub-pixel
  positioning, no LCD (sub-pixel colour) rendering.
- Kerning from the `kern` table only. Fonts that kern only through `GPOS` get none.
- Line metrics come from `hhea`. `OS/2` typographic and Windows metrics are not read.
- Fill rule is |winding area| clamped to 1. It equals non-zero winding unless two contours of opposite
  direction overlap, which valid TrueType outlines do not do. Overlapping same-direction contours
  (common in composites and variable-font instances) are handled.
- Composite flags `SCALED_COMPONENT_OFFSET`, `ROUND_XY_TO_GRID` and `USE_MY_METRICS` are ignored
  (offsets are taken unscaled, advances always come from `hmtx`).
- `cmap` lookup is a binary search per code point with no per-face code point cache yet.
- Glyphs larger than `8 * px + 16` pixels in either direction are treated as damaged and drawn empty.
  Pixel size is clamped to 1..1024.

## Later phases (out of scope here)

| Phase | Content |
|---|---|
| T2 | **Done in ONO-0390** (`dui_textlayout.tg`): wrapping at spaces and newlines, long words broken at code points, alignment, ellipsis, multi-line labels. Still open: breaks after hyphens and between CJK characters (UAX #14), justification, multi-line text editing |
| T3 | Font fallback chain; `.ttc` collections (most CJK system fonts ship as collections) |
| T4 | Shaping: `GSUB`/`GPOS` (ligatures, mark positioning, GPOS kerning); needed for decomposed Vietnamese, Arabic, Indic |
| T5 | Bidirectional text (UAX #9) |
| T6 | OpenType/CFF and CFF2 outlines (`.otf`, cubic curves, charstring interpreter); colour fonts (`COLR`/`CPAL`, `CBDT`, `sbix`, `SVG`) |
| later | TrueType hinting (bytecode interpreter) or auto-hinting; variable fonts (`fvar`/`gvar`); `cmap` format 14 (variation selectors); sub-pixel positioning and LCD filtering; gamma-correct blending; vertical metrics (`vhea`/`vmtx`); glyph atlas export for GPU renderers |
