# DaoMaiUI Web: zero-JS by default

DaoMaiUI Web has three deliberate delivery modes:

| Mode | Output | JavaScript | Intended use |
|---|---|---:|---|
| `server` | HTML + CSS and form metadata | none | admin CRUD, settings, reports and accessible fallback |
| `enhanced` | HTML + CSS + opt-in runtime | only enabled capabilities | realtime, drag/drop and richer navigation |
| `wasm` | WASM + browser host | required to bootstrap WASM | native-like client-side applications |

`server` is the default for a web build. It renders semantic HTML; normal links
and forms perform the interaction. It is not a WASM program rendered into HTML
after the fact, and the page must remain usable when scripting is disabled.

`web_write_assets(document, directory)` can emit a sibling HTML/CSS pair for a
server response or static fixture. It never creates a JavaScript asset; the
caller owns directory creation and HTTP serving.

In `WEB_MODE_ENHANCED`, only implemented capabilities create a runtime asset.
`partial-navigation`, `animation`, `drag-drop`, `optimistic-update` and
endpoint-based `realtime` are opt-in and retain normal HTML fallback behavior.

## Shared view and style contract

Application code describes the same semantic view for native and web:

```tg
page = view_page("Users")
form = view_form("/users", "post")
view_add(form, view_input("name", name, True))
view_add(form, view_button("Save", True))
view_add(page, form)
```

The native backend maps this to `Ui` widgets. The `server` backend maps it to
HTML elements and CSS declarations. Business handlers remain server-side and
must not depend on browser-only callbacks.

Style tokens are backend-neutral:

```tg
ui.style(color="#fff", background="#4f6bff", radius=8, padding=12)
```

Native rendering consumes the values directly; web rendering emits equivalent
CSS. Unsupported tokens must produce a diagnostic or a recorded capability gap,
never a silent visual change.

## Progressive enhancement

Enhancement is explicit and local:

```tg
ui.enhance("users", "realtime")
```

Without `enhance`, no application JavaScript is emitted. With it, only the
requested runtime and a stable `data-tigr-*` hook are emitted. The HTML/form
path remains the fallback if the runtime fails or is blocked.

The capability vocabulary includes `realtime`, `drag-drop`, `animation`,
`optimistic-update` and `partial-navigation`. They are not part of the
`server` baseline and must never be enabled implicitly by a widget. Each has an
explicit runtime and fallback test; realtime additionally requires an endpoint.

## Current boundary and acceptance gates

The package now contains executable `daomaiui.web.server` primitives and a
native/interpreter fixture. The compiler accepts `--web` (server),
`--web=enhanced`, and `--web=wasm`; the first two select compile-time features
while application code uses `WebDocument` at runtime. They do not statically
convert arbitrary native `Ui` calls into HTML. `--web=wasm` selects the existing
WASM target and its JavaScript browser host, so it is a separate
WASM-plus-JavaScript mode.

## DOM accessibility projection

When a WASM application opts into `dui_web_render_dom`, the shared inspection
frame is projected into semantic DOM metadata. Known widget kinds receive a
stable ARIA role; disabled and invisible nodes receive only the corresponding
states that the frame can prove; custom slider/checkbox nodes receive a
`tabindex="0"` when enabled. Unknown widgets stay generic, and the renderer
does not invent values, checked states, or DOM focus that the immediate-mode
frame did not provide. The regression gate is:

```powershell
powershell -ExecutionPolicy Bypass -File compiler/tests/check_web_dom_accessibility.ps1 `
  -Compiler out/daomai.exe -Output .tmp/web-dom-accessibility
```

This validates the Tigr WASM host and a deterministic DOM adapter. It is not a
substitute for full keyboard, browser-engine, or screen-reader acceptance.

The implementation is complete only when:

1. `daomai build app.tg --web` defaults to `server`, enables the `web` feature,
   and a WebDocument-based app emits HTML/CSS without a JavaScript asset when no
   enhancement is requested.
2. Native and web builds preserve semantic IDs, labels, style tokens and form
   behavior from the same view source.
3. `--web=enhanced` emits only the requested enhancement runtime and keeps the
   normal-link/form fallback.
4. `compiler/tests/check_web_browser.ps1` passes with Chrome once the
   server and enhanced assets are generated; it checks scripting-disabled
   server rendering and JavaScript-enabled enhancement execution.
5. Production output contains no UI Inspector, MCP endpoint, picker, recorder or
   debug capability strings.
