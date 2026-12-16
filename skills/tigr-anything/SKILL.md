---
name: tigr-anything
description: Port and validate an application in Tigr with an MCP-driven UI workflow. Use when a port includes a DaomaiUI screen and a debug build can expose the DaomaiUI UI Inspector; combines source inventory, UI tree inspection, picking, screenshots, layout/style comparison, event replay, stress testing, and production-build verification.
---

# Tigr-anything UI port workflow

Use this workflow when porting an application or a substantial UI to Tigr.
`framework-to-daomaiui` translates the source framework, and
`tigr-ui-porting` remains the authority for component status and visual
verification. This skill adds the runtime inspection and interaction loop for a
debug build.

## Preconditions

- Keep the original application available as the visual and interaction reference.
- Build the Tigr port with the UI Inspector/MCP feature enabled. Do not rely on a runtime `DEBUG=true` switch for production capability.
- For a standalone source file, use `daomai build app.tg --features ui-debug`; a `tigr.toml` is only needed for package/product selection.
- Record the source-to-target component mapping in `work/port-gaps.md` or the port's equivalent manifest.
- Start the MCP server/adapter on localhost and use an explicit debug token or capability when the adapter requires one.
- Keep source and target at the same window size, DPI, theme, locale, data state, and selected controls before comparing them.

## Cross-backend portability target

Treat DaomaiUI as one application API with multiple render backends. A port
must keep view construction, semantic node identity, events, state, and style
tokens backend-neutral. Do not put Win32, native drawing, DOM, or browser-only
calls in shared view code.

Use the target explicitly during validation:

```text
daomai run app.tg                    # native development run
daomai run app.tg --web               # build web dev package + print serve/open commands
daomai build app.tg -o app.exe       # native production artifact
daomai build app.tg --web -o dist/   # WASM + JS + HTML/CSS web package
node compiler/wasm/host/serve.mjs dist/ 8080  # local browser host
```

`run --web` creates `<source-name>.web/` and prints the portable serve/open
commands. It does not spawn a browser process; use the printed command or the
explicit build-and-serve flow when validating in a browser.

The web target is a separate backend, not a conversion of a native executable
into JavaScript. The shared UI tree/layout/style representation should feed a
native renderer and a web renderer (WASM runtime plus JS/DOM/CSS glue). When a
feature is backend-specific, record it as a capability or an explicit port gap
instead of silently changing the shared API.

The web host's `web_dom_set_style` / `dui_web_apply_style` bridge may be used
for DOM-backed controls and applies the same CSS declarations as the shared
style tokens. The current portable draw-list path is canvas-backed; do not
claim full DOM widget parity until the semantic tree is emitted and tested.
For an opt-in semantic tree, call `dui_web_render_dom(ui.inspect)` in a
`ui-debug` build and verify `data-tigr-node`, parentage, ARIA labels, bounds and
computed style in the browser/host DOM before using DOM selectors for parity.
Bind DOM interaction with `dui_web_bind_dom_input(root_id)` and compare the
resulting `web_on_pointer` / `web_on_text` event trace against native input
replay before claiming click or text-input parity.
For application code, `DuiWebInputBridge(inp)` normalizes those callbacks into
the same `UiInput` event batch consumed by `Ui.begin_frame(inp)`; verify the
post-consumption UI state, not just the raw browser event.
For MCP automation, install the app frame callback with
`DuiWebDebugBridge.set_input_handler(frame)` and inspect again after `click` or
`type_text`. Treat the 10,000-event stress command as a bounded transport burst;
do not force it through one oversized UI frame.
For a fully Tigr-controlled Web check, build
`compiler/daomaiui/examples/web_mcp_project/bridge.tg`. It owns the localhost
WebSocket port and drives the same MCP JSON contract; the app's WASM WebSocket
client connects outbound to it. A JavaScript runtime may still host WASM in a
headless check, but it is not the MCP peer or protocol implementation.
When using a release package, prefer `daomai bridge-mcp-web`: the package ships
the prebuilt `web-mcp-bridge.exe` beside `daomai.exe`, so the debug peer does
not need a project build. Keep the bridge foregrounded during the test and
pass bridge-specific arguments after the subcommand.
For native/headless stress, run `compiler/daomaiui/test_dui_native_debug_stress.tg`
with `--features ui-debug`; it consumes eight 10,000-event bursts through the
same `Ui.begin_frame` and rasterizer lifecycle, checks the semantic tree after
each round, and verifies `UiInput.frame_done()` releases the batch.

For every major view, run the same scenario on both targets and compare:

- semantic tree shape, stable node IDs, roles, labels, bounds, and states;
- computed style tokens such as color, background, spacing, radius, border,
  font, shadow, and responsive rules;
- event order and state transitions for click, keyboard, focus, drag, scroll,
  resize, popup, modal, theme, and DPI changes;
- native screenshots against browser screenshots at the same logical viewport.

Verify that a style call such as `ui.style.apply(color="#fff", radius=8)` has a
defined mapping in every supported backend. Native may apply it to a drawing
primitive while web emits an equivalent CSS rule; backend differences must be
documented in the component manifest. `ui.style.<token>` remains supported for
existing ports.

The MCP inspector contract is shared across targets. Native adapters may report
native handles and web adapters may report DOM selectors/handles, but
`inspect_tree`, `inspect_node`, `pick`, `click`, `type`, `scroll`, `highlight`,
and event traces must use the same request/result schema. Run MCP parity and
bounded stress tests on both debug targets before marking a port verified.

## Inspect before changing layout

For every major view, capture a baseline from the running source and the Tigr debug build:

1. `ui.inspect_tree` with a useful depth and the `minimal`, `debug`, or `design` field set.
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

For each important control, verify the full chain:

`input → hit test → widget state → handler → business state → rendered refresh`

Capture `ui.watch_events` around the interaction and check that the expected event order and target node are present. Include focus, keyboard, popup, scrolling, resize, DPI, theme, and modal transitions where the source supports them.

Run bounded stress scenarios in the debug build. Use a fixed seed and virtual time when supported, and always set a maximum step count and timeout. Cover:

- repeated click, double-click, keyboard, focus, and Tab/Escape sequences;
- rapid open/close of dialogs, menus, popups, and overlays;
- drag outside bounds, large and reversed scroll values, and window resize;
- Unicode, Vietnamese/CJK/Thai text, emoji, empty text, and long text;
- theme/DPI changes and repeated navigation between views;
- controls appearing or disappearing while input is in flight.

After each scenario collect the result, final tree, screenshot, event trace, and available metrics such as frame time, node count, repaint count, memory, and error/crash status. A failed step must identify the node and preserve the smallest reproducible scenario in the port work notes.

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

## Branch and worktree cleanup

After a task is verified and merged, remove the temporary branch and worktree
created for that task so completed work does not accumulate as repository
debris. Before deleting anything, verify that the branch is merged into the
intended base and that its worktree is clean. Preserve any branch or worktree
with uncommitted changes, unresolved review findings, or a required follow-up;
report those explicitly instead of forcing deletion.

