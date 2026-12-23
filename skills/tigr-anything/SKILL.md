---
name: tigr-anything
description: Port and validate an application in Tigr with an MCP-driven UI workflow. Use when a port includes a DaomaiUI screen and a debug build can expose the DaomaiUI UI Inspector; combines source inventory, UI tree inspection, picking, screenshots, layout/style comparison, event replay, stress testing, and production-build verification.
---

# Tigr-anything UI port workflow

Use this workflow when porting an application or a substantial UI to Tigr.
[`framework-to-daomaiui`](https://github.com/conkiubebong/tigr-anything/blob/main/skills/framework-to-daomaiui/SKILL.md) translates the source framework, and
[`tigr-ui-porting`](https://github.com/conkiubebong/tigr-anything/blob/main/skills/tigr-ui-porting/SKILL.md) remains the authority for component status and visual
verification. This skill adds the runtime inspection and interaction loop for a
debug build.

## Preconditions

- Keep the original application available as the visual and interaction reference.
- Build the Tigr port with the UI Inspector/MCP feature enabled. Do not rely on a runtime `DEBUG=true` switch for production capability.
- For a standalone source file, use `daomai build app.tg --features ui-debug`. Project layout: see the `tigr-repository-layout` skill.
- Record the source-to-target component mapping in `work/port-gaps.md` or the port's equivalent manifest.
- Start the MCP server/adapter on localhost and use an explicit debug token or capability when the adapter requires one.
- Keep source and target at the same window size, DPI, theme, locale, data state, and selected controls before comparing them.
- Prefer declarative Web motion (`keyframes`/`motion`) for baseline effects so
  animation survives server rendering and respects reduced-motion; use the
  enhancement runtime only for interaction-dependent transitions.
- For file workflows, validate the normal multipart/download fallback first,
  then enable the opt-in `upload` runtime and verify progress, cancellation,
  error state and application-owned authorization/size limits.
- Include at least one non-LTR locale in the comparison matrix; verify the
  emitted `lang`/`dir`, keyboard order, tooltip placement and responsive layout
  rather than assuming an LTR screenshot is representative.
- For partial navigation, exercise click, browser back/forward, a rejected
  `__daomaiuiBeforeNavigate` guard, failed HTTP response fallback, and focus /
  scroll restoration before declaring the route port complete.
- For drag/drop, exercise HTML5 mouse, pointer/touch and keyboard Enter/Space
  paths, and assert the same `tigr:drop` payload reaches the application.
- For optimistic forms, capture pending, successful commit, HTTP 409 conflict,
  rollback and explicit retry events; verify the normal form still works with
  scripting disabled.
- For shared state, exercise browser `begin/commit/rollback/conflict` with
  stale and newer revisions, and confirm stale server patches cannot overwrite
  a newer local state.
- For shared widgets, compare native and Web values/semantics for sliders and
  progress bars (`aria-valuenow`, bounds and keyboard behavior); unsupported
  native widgets must produce an explicit port gap, never a silent mismatch.
- Use `data-tigr-id`, `role` and `data-tigr-view-kind` together when mapping a
  Web inspector node back to its shared `DuiViewNode`; do not infer the native
  widget only from its HTML tag.
- When porting reusable components, set an explicit CSS scope and verify style,
  responsive, focus and motion selectors stay under that root; document any
  application-owned teardown/lifecycle cleanup.
- Include `prefers-contrast: more` and reduced-motion checks in visual
  comparisons; theme tokens must remain readable without JavaScript.
- For large lists, test the server full-list fallback and enhanced virtual
  window together; verify overscan, scroll position, `aria-setsize`/
  `aria-posinset`, and that off-window rows leave the live DOM.
- Begin keyboard checks from the skip link, then verify landmark focus, tab
  order, visible focus rings, dialog escape/restore and live-region updates;
  do not treat a visual screenshot alone as an accessibility pass.

## Cross-backend portability target

Treat DaomaiUI as one application API with multiple render backends. A port
must keep view construction, semantic node identity, events, state, and style
tokens backend-neutral. Do not put Win32, native drawing, DOM, or browser-only
calls in shared view code.

Use `view_style(...)` for portable colour, background, radius, border, padding
and typography tokens. It must produce equivalent native `UiStyle` and Web
fallback output; keep renderer-specific effects in the backend layer.

Use the target explicitly during validation:

```text
daomai run app.tg                                      # native development run
daomai build app.tg -o app.exe                         # native production artifact
daomai build app.tg --web -o app.exe                   # server Web mode, zero-JS baseline
daomai build app.tg --web=enhanced -o app.exe          # server Web + explicit enhancement feature
daomai build app.tg --web=wasm --path compiler/wasm/lib -o app.wasm  # WASM enhanced mode
daomai build app.tg --target wasm32 --path compiler/wasm/lib -o app.wasm  # WASM enhanced mode
daomai run modules/tigr_daomaiui/test_web_server.tg --path modules/tigr_daomaiui  # server renderer fixture
powershell -File compiler/tests/check_web_assets.ps1 -Runner daomai -ModuleRoot modules/tigr_daomaiui -Output .tmp/web-assets
```

`daomai run --web app.tg` and `daomai run --web=enhanced app.tg` now select the
server-side interpreter feature. `--web=wasm` is build-only because it requires a
browser host. `daomai build --web` is a real build selector: server modes enable
compile-time features and require the app to use `WebDocument`; they do not
statically translate arbitrary native `Ui` calls.

The web target is a separate backend, not a conversion of a native executable
into JavaScript. The intended default is a server-rendered HTML/CSS backend:
basic admin views must work with scripting disabled. WASM plus JS/DOM glue is an
explicit enhanced backend for client-side or realtime features. The shared UI
tree/layout/style representation should feed both. When a feature is
backend-specific, record it as a capability or an explicit port gap instead of
silently changing the shared API. See
`compiler/modules/tigr_daomaiui/docs/WEB_ZERO_JS.md` for the contract and gates.
Use `compiler/modules/tigr_daomaiui/docs/WEB_CAPABILITY_ROADMAP.md` as the complete Web
capability checklist; do not silently mark a native-only feature as portable.
Run `compiler/tests/check_web_assets.ps1` to verify that server output has no
script tag or JavaScript asset, while enhanced output links only the requested
runtime.
For deployment-owned files, declare `page.asset_file(...)` with a flat relative
name; the emitter copies the file and records its size/integrity in the Web
manifest. External icon/font URLs remain application-owned.
When a Chrome-compatible executable is available, also run
`compiler/tests/check_web_browser.ps1`; it covers scripting-disabled server
rendering and JavaScript-enabled enhancement startup. Add `-RequireDebug` only
when the fixture was generated with `--features ui-debug`.
Run `compiler/tests/check_web_production_scan.ps1` as the final production
gate; it scans server and ordinary enhanced assets for inspector/MCP markers
and ensures the server fixture emits no JavaScript asset.
Run the browser gate at least once with a mobile viewport and reduced motion:
`check_web_browser.ps1 -ViewportWidth 390 -ViewportHeight 844 -ReducedMotion`.
The server fixture must remain usable with scripting disabled; the enhanced
fixture must start only the capabilities it requested.
Run Web inspector fixtures with `--features ui-debug`; run the production scan
without that feature. The scan builds and executes a real production binary,
so do not replace it with a source-only string check.
Run `compiler/tests/check_web_stress.ps1` after major renderer/state changes;
it exercises 10000 Tigr-native render/state/router iterations with bounded time
and working-set budgets before a port is considered stable.
For Web MCP debug work, first run `daomai bridge-mcp-web --help` and record the
bridge contract. The command is
`daomai bridge-mcp-web [PORT] [TOKEN] [ORIGIN]`:

For local Web iteration, use `daomai web-dev [DIRECTORY] [PORT] [--no-reload]`.
This is a Tigr-native loopback server for emitted assets; it provides bounded
`/__tigr_dev/diagnostics.json` and `/__tigr_dev/version` endpoints and injects
reload polling only in development. It must not be used as a production
server, and Node is not a runtime dependency. Run
`compiler/tests/check_web_dev.ps1` plus `check_web_dev_cli.ps1` after changing
the server or CLI dispatch.
The emitted `<stem>.manifest.json` also contains deterministic capability
diagnostics (`server_fallback`, `enhanced_runtime`, `capability_count`). When
running browser smoke tests, pass `-Runner` and `-ModuleRoot` so the gate
serves the fixture through the Tigr-native Web dev server instead of Python.

- `PORT` is optional and defaults to `8765`; the listener is loopback-only
  (`127.0.0.1`).
- `TOKEN` is optional for local development. When present, the browser URL must
  include `?token=...`; use it on shared machines and in CI.
- `ORIGIN` is optional and is an exact browser Origin allowlist such as
  `http://localhost:3000`. Without it, tokenless mode accepts only local
  `http://localhost`, `http://127.0.0.1` or `http://[::1]` Origins with an
  optional numeric port; an explicit `ORIGIN` must match exactly.

Examples:

```powershell
daomai bridge-mcp-web
daomai bridge-mcp-web 8765 dev-token
daomai bridge-mcp-web 8765 dev-token http://localhost:3000
```

It starts the Tigr-native wrapper and must only be used with a debug-inspector
endpoint. Never call `debug_inspector` or this bridge from a production build.
The Web and native tool lists include `ui.screenshot`, which returns bounded
`tigr-ui-screenshot/1` semantic data (viewport, DPR/scale and tree); it is not
a pixel capture. Pixel screenshots must come from the target browser/native
adapter.
The end-to-end fixture is `compiler/tests/web_mcp_e2e.mjs`; it sends MCP stdin
first so the bridge can bind, then connects the browser WebSocket and replays
pick/click/type/scroll/highlight/event-watch/screenshot commands. Run
`compiler/tests/web_mcp_stress.mjs`
with a bounded count (for example `100`) to exercise repeated inspect/control
traffic and the bridge request budget; begin with the default 20-command run
and increase the count only when the target host has a longer startup budget.
The primary no-Node gate is `compiler/tests/check_web_mcp_native.ps1`, which
builds and runs a Tigr-native WebSocket client. Node E2E is optional external
client interoperability coverage; never add Node as a runtime requirement for
a DaoMaiUI Web app or its MCP bridge.
The native stress workload alternates `ui.inspect_tree` and
`ui.accessibility_tree`; run it with `-Count 100` (or another bounded value)
when changing transport framing or inspector payloads.
When Chrome is available, also run `compiler/tests/check_web_mcp_browser.ps1`;
it loads the real debug HTML in headless Chrome and drives it through the
Tigr-native bridge, not a fake WebSocket responder. Pass `-StressCount 20` (the
CI default) to repeat DOM/accessibility/highlight calls against the real page;
the gate serves the page with Tigr-native `web-dev`, not Python.
The gate writes `mcp-browser-stress.json` with schema
`tigr-web-mcp-stress/1` and browser working-set start/end/peak/growth; inspect
that artifact when evaluating long-lived UI changes rather than relying only
on the pass line.
Run `compiler/tests/check_web_golden.ps1` for deterministic HTML/CSS/runtime,
source-map and manifest hash regression coverage. It is a textual golden
contract; it does not replace pixel goldens or browser heap profiling.
For a repeatable engine/viewport report, run
`compiler/tests/check_web_browser_matrix.ps1`; it runs Chromium desktop and
mobile/reduced-motion checks and reports Firefox/WebKit as explicit skips when
their executables are unavailable. A skip is not a pass for that engine.
Run `compiler/tests/check_web_a11y.ps1` as well; it verifies the server HTML
fallback's skip link, landmark, labels, tabs, live region and table semantics,
plus the enhanced virtual-list roles. This is a contract gate, not a substitute
for a real screen reader audit.
The Chromium matrix additionally emits `test_web_a11y_browser.tg` and verifies
tab/menu keyboard focus plus live-region mutation through the running browser.
Treat Firefox/WebKit and actual screen-reader tree capture as separate
coverage, not as implied by the Chromium result.
Enhanced bundles emit a deterministic file-level `<stem>.js.map` pointing to
`daomaiui/web/enhance.tg`; verify its manifest entry and integrity when using
`web-hash`. Do not describe this as widget-level source mapping.
Inspector snapshots are bounded before transport: pass `max_nodes` when a
smaller dump is useful and check `truncated` before treating a tree as complete.
Use `ui.accessibility_tree` when validating role/name/state relationships; it
returns `tigr-ui-accessibility/1` and is distinct from the visual DOM snapshot.
The default bridge snapshot is capped for the 64 KiB frame budget. Realtime
state is also budgeted; oversized inbound messages must close the socket rather
than being parsed into unbounded state.

For every major view, run the same scenario on both targets and compare:

- semantic tree shape, stable node IDs, roles, labels, bounds, and states;
- computed style tokens such as color, background, spacing, radius, border,
  font, shadow, and responsive rules;
- event order and state transitions for click, keyboard, focus, drag, scroll,
  resize, popup, modal, theme, and DPI changes;
- native screenshots against browser screenshots at the same logical viewport.
- server mode with browser scripting disabled; enhanced/WASM mode separately
  records the runtime capability used.
- enhanced navigation/optimistic/virtual responses pass through the fragment
  boundary; verify that script elements, event-handler attributes, `srcdoc` and
  unsafe URL schemes do not survive a replacement.
- error boundaries retain an ordinary alert/retry path without JavaScript, and
  retry controls are disabled while offline.

Verify that a style call such as `ui.style(color="#fff", radius=8)` has a
defined mapping in every supported backend. Native may apply it to a drawing
primitive while web emits an equivalent CSS rule; backend differences must be
documented in the component manifest.

The MCP inspector contract is shared across targets. Native adapters may report
native handles and web adapters may report DOM selectors/handles, but
`inspect_tree`, `inspect_node`, `pick`, `click`, `type`, `key`, `touch`, `scroll`,
`highlight`, `scenario`, `stress`, and event traces must use the same request/result
schema. Web `key` dispatches a bounded keyboard pair and `touch` dispatches a
bounded touch pointer pair, making mobile and keyboard stress replayable. Web and
native `scenario` accept the bounded `click`/`key`/`type`/`touch`/`drag`/`wait`
steps with seed, repeat and virtual timeout. Run MCP parity and bounded stress
tests on both debug targets before marking a port verified.

## Inspect before changing layout

For every major view, capture a baseline from the running source and the Tigr debug build:

1. `ui.inspect_tree` with a useful depth and the `profile` set to `minimal`,
   `debug`, `design`, or `full`; use `design` when comparing colour, radius,
   bounds and layout.
2. `ui.screenshot` for the same state.
3. `ui.pick` on important controls and regions; record the selected node, parent path, bounds, role, state, and hit-test result.
4. `ui.inspect_node` for nodes whose text, bounds, style, clipping, layer, or interaction state differs.

Treat the tree as evidence of what was rendered in the current frame, not as a replacement for the screenshot. Check both the semantic hierarchy and the visible pixels. A node that exists in a dump but is clipped, empty, covered, or not reachable from the render loop is not verified.

## Compare layout and design tokens

Prefer structured comparison before visual tweaking:

- Compare node identity, parent/child order, role, text, bounds, visibility, enabled/focused/hovered/pressed state, and clipping/layer information.
- Compare computed style where available: font, size, weight, line height, foreground/background colors, opacity, spacing, border width, corner radii, shadow, and image scale.
- Use a host-side layout/style diff when a dedicated compare tool is not available; save both inspection results and compare the same fields manually.
- Use `ui.highlight` with an explicit border, border width and radius to make a mismatch visible while investigating; call `ui.clear_highlight` before taking the final parity screenshot.
- Record every unresolved difference in the port manifest with source value, target value, and reason. Do not silently accept an approximation.

## Replay interactions, then stress them

Use semantic node IDs when possible; use coordinates only when testing pointer geometry itself. Replay the same workflow against the source and target:

```text
inspect_tree → pick → click/type/drag/scroll → inspect_tree → screenshot
```

The in-tree app bridge uses a localhost token handshake (`DAOMAIUI-DEBUG/1
<token>`) and bounded JSON-lines commands. A live adapter check should exercise
the real `SocketProvider`, not only a fake provider or socketpair.

For native app-side bridges, configure least privilege explicitly with
`DuiDebugBridge(token, capabilities)` and the `DUI_DBG_CAP_*` bits: `INSPECT`
for tree/node/pick, `CAPTURE` for semantic screenshots and highlight overlays,
`INTERACT` for input injection, `STRESS` for repeated/scenario work, and
`MUTATE` for future application-state mutation. A read-only porting agent
should receive only `INSPECT | CAPTURE`; verify that click, stress and mutation
requests return the typed capability error before they alter `UiInput` or the
overlay. The historical all-capability default is suitable only for a local
debug build, never for a shared or production process.

For each important control, verify the full chain:

`input → hit test → widget state → handler → business state → rendered refresh`

Capture `ui.watch_events` around the interaction and check that the expected event order and target node are present. Use bounded `ui.drag` and `ui.wait` for pointer paths and asynchronous transitions. Include focus, keyboard, popup, scrolling, resize, DPI, theme, and modal transitions where the source supports them.

Run bounded stress scenarios in the debug build. Use a fixed seed and virtual time when supported, and always set a maximum step count and timeout. Cover:

- repeated click, double-click, keyboard, focus, and Tab/Escape sequences;
- rapid open/close of dialogs, menus, popups, and overlays;
- drag outside bounds, large and reversed scroll values, and window resize;
- Unicode, Vietnamese/CJK/Thai text, emoji, empty text, and long text;
- theme/DPI changes and repeated navigation between views;
- controls appearing or disappearing while input is in flight.

After each scenario collect the result, final tree, screenshot, event trace, and available metrics such as frame time, node count, repaint count, memory, and error/crash status. A failed step must identify the node and preserve the smallest reproducible scenario in the port work notes.

The native headless contract in `compiler/modules/tigr_daomaiui/dui_debug_scenario.tg`
supports deterministic `click`, `key`, `type`, `touch`, `drag` and `wait`
steps with bounded `seed`, `repeat` and virtual `timeout` accounting. Run
`test_dui_debug_scenario.tg` before wiring a transport; it proves the scenario
result, trace and semantic snapshot are deterministic. The native debug bridge
now accepts the MCP `ui.scenario` payload and the step-based `ui.stress`
payload, translating actions through the same `UiInput` path used by ordinary
commands. Verify `test_dui_debug_bridge.tg --features ui-debug` as well: the
transport must enforce the session capability mask and return the first failing
step rather than only a final screenshot. The app still owns the frame loop,
so inspect the following rendered frame when validating state changes.

For native pixel evidence, call `publish_pixel_snapshot` after the software
framebuffer is rendered; `ui.screenshot` then returns a bounded PPM envelope.
If no provider is published, record that the result is semantic-only. Do not
call semantic output a pixel/golden pass, and do not assume GPU/window capture
is wired merely because the rasterizer can write PPM.

## Gate the port

Do not mark a component `VERIFIED` or `DONE` until all applicable evidence is available:

- native Tigr build succeeded;
- the component is imported, initialized, rendered, and reachable from real input handling;
- source and target screenshots were taken in equivalent state and inspected;
- tree, layout/style, hit-test, and event results match or have documented unresolved gaps;
- bounded replay and stress scenarios pass, with regressions checked;
- the production profile was built without the UI Inspector/MCP feature and the exact production binary was smoke-tested.
- the web production package was built without debug-only MCP code and its
  generated WASM, JavaScript, HTML, and CSS were smoke-tested in a browser;
- native and web component manifests agree on shared API behavior, with every
  capability difference or unsupported browser/native feature recorded.

## Production verification

The debug feature must be compile-time/profile controlled. For the production build verify all of the following:

- no MCP server, inspector, picker, overlay, recorder, or debug endpoint starts;
- the production artifact does not retain the debug module's public symbols or recognizable feature strings where the build system can check this;
- the app still renders the same production UI and accepts ordinary input;
- the debug build remains available separately for future port work.

Do not claim that compile-time removal prevents external screen capture or reverse engineering; it only removes the Tigr debug capability from the artifact.

## Agent handoff format

Each agent working on a UI wave reports:

```text
component/view:
status: PORTED | TESTED | WIRED | BUILT | VERIFIED | BLOCKED
MCP evidence: tree / pick / screenshot / compare / replay / stress
remaining gaps:
files changed:
```

Agents may work in parallel only when their views, manifests, and files are independent. Keep one owner for shared UI primitives and merge the manifests before the final production verification.

## Finish and clean the worktree

At the end of each port wave, perform this sequence:

1. Run the affected native/Web/MCP gates and record their exact commands and
   results in the development changelog.
2. Inspect `git diff --name-only` and stage only the files owned by that wave;
   never commit unrelated ownership, benchmark, generated-output, or another
   agent's changes.
3. Commit the scoped wave with a descriptive message, push its `codex/*`
   branch, and merge it into `main` only after the required checks pass.
4. Verify the merge commit and remote branch state, then delete the merged
   local/remote feature branch and its worktree. Do not delete a branch with
   unmerged commits; report those commits and keep them for review.
5. Remove only task-owned temporary output after recording durable artifacts;
   preserve user-owned `out/`, worktrees and unrelated changes.

For this Web workflow, the minimum handoff evidence is the production scan,
Web golden gate, browser matrix, real-browser MCP replay, native MCP stress,
and the module/compiler accessibility-tree tests. A green test result does not
authorize merging files outside the scoped wave.

