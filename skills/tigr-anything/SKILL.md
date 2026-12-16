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

