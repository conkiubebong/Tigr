# DaomaiUI MCP UI Inspector — test matrix and acceptance

Status: recorder, app bridge contract, bounded control/stress input, semantic
screenshot envelope, overlay and capability-mask enforcement implemented;
pixel screenshot and long-running resource acceptance remain in progress
(2026-12-17).

This note defines the testable boundary for the `DaomaiUI` UI Inspector and
MCP stress-testing adapter. The frame recorder, debug schema, compile-time
feature pruning, host-side dispatcher and transport tests now exist; the
app-connected provider is still incomplete. Implementation must keep the existing
immediate-mode contract and the headless-first test style described in
[`../DESIGN.md`](../DESIGN.md).

## Findings from the current tree

- `dui_ui.tg` owns frame lifecycle, identity, layout, interaction state, layers,
  retained state and the built-in widgets.
- `UiInput`, `UiDrawList`, `UiOutput` and `UiResponse` are flat data contracts.
  They are suitable for recording, replaying and asserting in tests.
- The previous-frame hit list already supplies the basis for `hit_test`, but it
  is not a public inspector tree and does not include a complete semantic/style
  record.
- The draw list, command bounds, raster PPM output and damage/full-repaint
  comparison provide useful visual and rendering oracles.
- `test_dui_core.tg`, `test_dui_interact.tg`, `test_dui_layers.tg`,
  `test_dui_css.tg`, `test_dui_fx.tg`, `test_dui_damage.tg` and the Win32
  self-tests establish the current conventions: deterministic synthetic input,
  explicit `OK`/`FAIL` assertions, exact values or pixels where practical,
  and exit status 0/1 for native self-tests.
- `dui_a11y.tg` is still planned. The inspector should therefore define a
  semantic node record that can later be shared with the accessibility tree,
  rather than pretending that an accessibility tree already exists.
- `dui_inspect.tg`, automatic `Ui.interact` recording, the debug schema,
  compile-time feature pruning, host-side MCP dispatcher, app-side command
  bridge, configurable selection overlay and capability-mask enforcement now
  exist. The bounded headless scenario contract and deterministic Web
  accessibility contract gate now exist. Native semantic screenshot envelopes
  and a bounded post-render pixel provider are implemented; automatic window/
  GPU readback and long-running stress/resource acceptance remain open.

The current executable evidence is `test_dui_inspect.tg`,
`test_dui_ui_inspect.tg`, `test_dui_debug_bridge.tg`,
`test_dui_debug_overlay.tg`, the Python MCP transport tests and
`check_standalone_features.ps1`. `dui_debug_scenario.tg` now provides a
headless bounded contract for click/key/type/touch/drag/wait steps with seed,
repeat, virtual timeout, deterministic trace and semantic snapshots. The native
bridge now accepts the MCP `ui.scenario` payload (and the same `steps` payload
for `ui.stress`), normalizes each action into the existing `UiInput` path, and
returns the scenario result envelope. The app still owns the frame loop:
injected events are consumed by the next normal frame, so this does not create
a second input path. The bridge also supports bounded pointer, click, scroll,
key, text, highlight/clear-highlight, drag/wait and repeated-click stress
commands. Each request is checked against the configured `DUI_DBG_CAP_*` mask
before dispatch; read-only sessions can inspect/capture without injecting
input. A native app can call `publish_pixel_snapshot` after rendering to make
`ui.screenshot` return a bounded PPM pixel envelope; without that provider the
portable semantic envelope remains the fallback. Automatic window/GPU readback
and the 10,000-iteration native resource acceptance remain open.

The Web renderer also has a bounded semantic-DOM gate:
`compiler/tests/check_web_dom_accessibility.ps1` builds
`test_dui_web_dom_tree.tg` and checks the real Tigr WASM host adapter for
roles, a disabled state, and keyboard tab stops on custom controls. This gate
does not imply full WCAG, browser-engine, or screen-reader conformance.

## Scope and build profiles

The feature is available only in a debug/staging build selected at compile time:

```text
daomai build app.tg --features ui-debug
daomai build app.tg --profile production
```

The exact CLI spelling is subject to the compiler feature-flag implementation,
but the acceptance requirement is not: production must not merely set a runtime
`DEBUG=false`; it must omit the inspector/MCP implementation and its endpoint.

The proposed split is:

```text
dui_inspect       frame/node records, tree queries, hit-test and style snapshot
dui_debug_adapter app-local transport, capability checks and event injection
daomaiui_mcp      MCP tools/resources in a separate process or adapter boundary
```

Names may change to follow module-import conventions. The test contract below
is independent of the final names.

## Observable contract

Every inspected node must have a stable frame-local identity and, where the app
provides one, the application/widget identity. The minimum record is:

```json
{
  "id": "button.login",
  "type": "Button",
  "parent": "window.main",
  "text": "Log in",
  "bounds": {"x": 120, "y": 80, "width": 160, "height": 44},
  "layer": "content",
  "state": {"visible": true, "enabled": true, "hovered": false,
            "pressed": false, "focused": false},
  "style": {"foreground": "#ffffff", "background": "#2563eb",
            "border_radius": 8}
}
```

The implementation may add fields, but must document field presence and
redaction rules. `minimal`, `debug`, `design` and `full` output profiles should
be deterministic: the same input, frame and scale produce the same JSON order,
numeric units and node ordering.

## Test matrix

| ID | Area | Test fixture/oracle | Acceptance | Profile |
|---|---|---|---|---|
| INS-01 | Frame capture | New headless inspector fixture using `Ui` and two frames | Capture begins/ends at frame boundaries; no partial node or stale node leaks to the next frame | debug |
| INS-02 | Tree structure | Nested window/panel/row/button scene; compare parent, child order and layer | Tree is deterministic and reflects submission order plus explicit layer order | debug |
| INS-03 | Identity | `##`/`###` labels, repeated widgets and disappearing widgets | IDs follow existing identity rules; duplicate IDs are reported; frame-local records do not retain vanished nodes | debug |
| INS-04 | Geometry | Layout, clip, DPI 100/125/150%, transformed CSS/FX scene | Bounds use documented pixel units; clipping and transforms agree with hit-test and draw command bounds | design |
| INS-05 | State | Synthetic hover, press, click, drag, focus, disabled, modal and popup sequences | Node state matches `UiResponse` and current interaction rules for every frame | debug |
| INS-06 | Hit-test | Overlapping windows, popup, clip, disabled and transformed widgets | `hit_test` returns the same target that the core would resolve; covered/clipped/disabled reasons are explicit | debug |
| INS-07 | Style snapshot | CSS light/dark, hover/pressed, radius, border, shadow and scale fixtures | Computed style contains only resolved values, uses stable color/length encoding and changes when state changes | design |
| INS-08 | Output profiles | Same scene under `minimal`, `debug`, `design`, `full` | Each profile is a strict documented subset/superset; no nondeterministic fields or accidental secrets | all |
| INS-09 | Pick | Native demo driven by posted messages plus a headless replay | A pointer coordinate returns selected node, ancestor path, bounds, style/state and frame number | debug |
| INS-10 | Overlay | Native demo and raster golden with configurable border/fill/label/radius | Highlight is drawn above the selected layer, does not change hit-test, and clear restores the original pixels | design |
| INS-11 | Screenshot | `dui_raster`/Win32 framebuffer capture | Screenshot dimensions, scale and selected-frame metadata agree with the tree; failure includes a reproducible artifact path | debug |
| INS-12 | Event trace | Click, double-click, drag, wheel, key, text, focus and modal scenarios | Trace preserves order, frame, coordinates/key/text and target; bounded duration/size prevents unbounded capture | debug |
| MCP-01 | MCP discovery | MCP client fixture against debug build | Server advertises only documented tools/resources and returns schema-valid results | debug |
| MCP-02 | Read tools | `inspect_tree`, `inspect_node`, `screenshot`, `pick` | Valid calls return deterministic structured data; `minimal`, `debug`, `design` and `full` profiles are bounded subsets; unknown node/invalid coordinates return typed errors, not crashes | debug |
| MCP-03 | Control tools | `pointer_move`, `click`, `scroll`, `key`, `type_text`, `drag`, `wait`, `highlight`, `clear_highlight` | Implemented through the app bridge and `UiInput`; drag is bounded to eight native pointer steps/32 Web steps and wait is bounded to five seconds | debug |
| MCP-04 | Scenario runner | Recorded login/dialog/tab workflow | Scenario supports seed, repeat count, timeout, step index and final tree/screenshot/trace on failure | stress |
| MCP-05 | Stress safety | Rapid click/key/touch, bounded drag/wait, resize, popup churn, Unicode text, wheel extremes and disappearing widgets | No crash, deadlock, invalid node, unbounded memory growth or event queue growth within declared limits | stress |
| MCP-06 | Capabilities | Separate inspect/interact/capture/mutate/stress capability masks | Read-only clients cannot inject events or mutate style; high-volume tools require explicit capability | debug/staging |
| MCP-07 | Transport boundary | Local process/IPC/WebSocket fixture | Default bind is loopback or private IPC; authentication, origin/peer checks and shutdown are tested | staging |
| PROD-01 | Compile-time exclusion | Build the same fixture with and without `ui-debug` | Production build has no inspector/MCP entry point, debug adapter, overlay/event recorder or debug listener | production |
| PROD-02 | Runtime exclusion | Launch production binary and probe expected debug transport | No port/IPC endpoint is opened and debug commands cannot be enabled by environment/configuration | production |
| PROD-03 | Artifact scan | Release binary/string/symbol scan | No documented MCP protocol markers, tool names or debug feature symbols remain, subject to the toolchain's documented limitations | production |
| PROD-04 | Behaviour parity | Headless/native app tests in both profiles | UI output, interaction and performance remain unchanged when inspector is absent, except for explicitly documented instrumentation costs in debug | both |
| PORT-01 | Porting workflow | `tigr-anything` sample app with known source/target checkpoints | Agent can inspect tree, pick nodes, capture screenshots and retain failure artifacts after each port milestone | debug |
| PORT-02 | Layout/style compare | Source/target normalized node snapshots | Differences identify node path, field, expected and actual value; tolerances are explicit for raster pixels and text metrics | debug |
| PORT-03 | Replay regression | Saved scenario + seed against a later build | Same scenario is replayable and reports the first divergent step/frame, not only a final screenshot diff | stress |

## Stress profiles and required limits

The stress runner must be deterministic and bounded. Each run records a seed,
build identity, screen size, scale, theme, iteration count and timeout.

| Profile | Workload | Minimum assertion |
|---|---|---|
| `interaction-burst` | 10,000 click/press/release cycles, including double-click and click-away | No lost ownership, stuck pressed state, duplicate click or crash |
| `layout-churn` | Repeated open/close of windows, popups, menus and tooltips while resizing | Tree remains balanced; no stale node or invalid parent; memory settles after the run |
| `input-fuzz` | Seeded Unicode, Vietnamese, emoji, key chords, wheel extremes and malformed sequences | No crash; text/event trace remains valid; limits reject oversized input |
| `visual-state` | Theme, DPI and hover/pressed/focus transitions with screenshots | No unexpected layout jump beyond declared tolerance; overlay does not alter base pixels |
| `port-replay` | Recorded source workflow replayed against the port | First mismatch includes step, frame, node path, tree diff and screenshot |

The first implementation should establish concrete limits for event count,
payload size, scenario duration, screenshot size and trace bytes. A limit breach
is a controlled test failure, never an allocation loop or process hang.

## Acceptance gates

The feature is ready for implementation review only when all of the following
are true:

1. The inspector contract and module/import names are documented against the
   actual implementation.
2. Headless tests cover tree, identity, geometry, state, hit-test, style and
   deterministic serialization before MCP transport is tested.
3. At least one native Win32 self-test proves pick, overlay, screenshot and
   injected input through the real backend message path.
4. MCP schema/error tests and bounded stress scenarios pass with a fixed seed.
5. `tigr-anything` can use the inspector to produce a useful tree/layout/style
   diff for one porting fixture.
6. Production builds pass the exclusion, endpoint-probe and artifact-scan
   checks. A runtime `DEBUG=false` switch alone is insufficient evidence.
7. Test names, fixture placement and commands are added to `DESIGN.md` and the
   component README only when implementation lands; this note is the planning
   baseline and does not update the main repository README yet.

## Test placement and reporting convention

Keep pure inspector tests beside the DaomaiUI modules (`test_dui_*.tg`), native
transport/self-tests beside the Win32 demo harness, and MCP protocol/scenario
fixtures in the future MCP component rather than in the core widget tests.
Follow existing conventions: explicit assertion output, exit code 0 on pass,
exit code 1 on self-test failure, deterministic PPM/golden artifacts, and no
network dependency for headless tests.

When implementation begins, update the component design/module map and record
the compiler/build-profile change in `docs/development/compiler-changes.jsonl`.
This planning note intentionally does not add a compiler-change entry because
no compiler or runtime implementation was changed by this task.
