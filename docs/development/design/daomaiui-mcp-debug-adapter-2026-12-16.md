# DaomaiUI MCP and debug-adapter contract

Status: design and implementation contract. The schema, debug-only native
bridge, semantic recorder and bounded transport are implemented; pixel capture,
scenario replay and long-running resource acceptance remain follow-up gates.

Date: 2026-12-16

## Goals

`daomaiui.mcp` is the host-side MCP surface for inspecting and exercising a
DaomaiUI application. `daomaiui.debug_adapter` is the optional app-side
bridge. The first implementation must support:

- a frame-consistent UI snapshot and tree dump;
- node lookup and point picking;
- configurable highlight overlays and screenshots;
- deterministic pointer, keyboard, text, scroll and resize input;
- event watching;
- bounded scenarios, stress loops and assertions;
- debug/staging authorization and a production build with the feature absent.

The MCP server should be a separate process. The adapter may use a local IPC or
loopback transport, but the transport is not part of the DaomaiUI core
contract.

## Repository and import constraints

The applicable import standard is [`docs/modules.md`](../../modules.md).
DaomaiUI currently uses flat local modules and imports public names with:

```tg
from dui_types import UiInput, UiDrawList, UiOutput, UiResponse
from dui_raster import UiFramebuffer, dui_render
```

The name `daomaiui.mcp` is therefore a public/API name for the future MCP
package, not a reason to introduce dotted imports into the existing core. A
future released package may expose `daomaiui_mcp` or another documented import
name, but the selected name must be recorded in its package `update.json` and
README before release.

## Architectural boundary

DaomaiUI is immediate-mode. The application submits widgets during every
frame; `Ui` does not currently retain a general widget object tree. The
adapter must consequently publish a snapshot assembled during the frame (or
from a future explicit inspection recorder), not infer a durable tree from a
screenshot.

Existing sources of information are:

| Source | Adapter use |
| --- | --- |
| `UiInput` and its event records | input coordinate space, timing, raw events |
| `UiResponse` | the response of the widget currently being submitted |
| `Ui.prev_hits`, `hit_keys`, `hit_owners` | previous-frame hit testing and layer ownership |
| `Ui.draw` / `UiDrawList` | paint commands and render bounds |
| `Ui.out` / `UiOutput` | repaint, cursor, clipboard and IME requests |
| `UiStyle` and stylesheet records | design/debug style metadata where available |
| `UiFramebuffer` and `dui_render` | screenshot capture in a renderer-specific adapter |

The implementation is an explicit recorder/provider hook owned by debug code.
It does not reach into private core fields through reflection or alter event
arbitration. The native bridge checks the configured capability mask before
dispatching every tool; a read-only session can inspect/capture while input,
stress and future mutation tools remain denied.

## Session and capability model

The adapter is disabled unless the compile-time feature `ui-debug` is present.
When present, it still requires a session handshake:

```json
{
  "protocol": "daomaiui.debug/1",
  "app": "example",
  "pid": 1234,
  "capabilities": ["inspect", "interact", "capture", "stress"],
  "auth": "local-token"
}
```

Capabilities are independent:

- `inspect`: tree, node, pick and event reads;
- `capture`: screenshot and highlight overlay;
- `interact`: input injection;
- `stress`: scenario repetition, resize and metric collection;
- `mutate`: future theme/style/test-data mutation, not in v1.

The adapter must bind to localhost or an equivalent private IPC endpoint,
require an explicit token in staging, and impose request, event-buffer,
scenario-step, repetition and timeout limits. A release build must not contain
the adapter module, MCP endpoint, overlay path or stress runner.

## Common data types

All wire values are JSON-compatible scalars, arrays and objects. Coordinates
are physical pixels in the application surface unless a request says
`space: "logical"`; the response always reports the space and scale.

```json
{
  "Rect": {"x": 0, "y": 0, "w": 120, "h": 40},
  "NodeRef": {"id": "button.login", "generation": 42},
  "Style": {
    "foreground": "#ffffffff",
    "background": "#2563ebff",
    "border_color": "#00000000",
    "border_width": 0,
    "radius": {"top_left": 8, "top_right": 8, "bottom_right": 8, "bottom_left": 8},
    "opacity_permille": 1000,
    "font": "default",
    "font_size_px": 14
  }
}
```

An inspected node contains `id`, `type`, `parent`, `children`, `label`,
`role`, `bounds`, `clip`, `layer`, `z`, `visible`, `enabled`, `focusable`,
`state`, `style` and `source` metadata when available. `generation` prevents a
stale node reference from targeting a later immediate-mode frame.

## MCP tools

Tool names are stable lower-case names. Every result includes `protocol`,
`request_id`, `frame`, `generation`, `warnings` and `duration_ms`.

### `ui.inspect_tree`

Request:

```json
{
  "root": "surface",
  "depth": 5,
  "include": ["role", "label", "bounds", "clip", "state", "style", "hit_test"],
  "layers": "all",
  "format": "tree"
}
```

Options are `minimal`, `debug`, `design` and `full` presets; explicit
`include` fields override a preset. Result is a frame snapshot, not a live
iterator. If no frame is available, return `NO_FRAME`.

### `ui.inspect_node`

Accepts a `NodeRef` or stable id, plus `include` and `wait_for_frame_ms`.
Returns one node, its ancestor path, and optionally its immediate children.
Stale or ambiguous references return `STALE_NODE` or `AMBIGUOUS_NODE`.

### `ui.pick`

Request:

```json
{
  "mode": "point",
  "x": 420,
  "y": 240,
  "space": "physical",
  "include": ["path", "hit_test", "style"],
  "highlight": {"border": "#00aaffff", "width": 2, "fill": "#00aaff33", "label": true}
}
```

`mode: "click"` waits for the next pointer click and returns the selected
node, event trace and screenshot. It must not itself activate the application
unless `activate: true` is explicitly requested with `interact` capability.

### `ui.highlight`

Applies an inspect-only overlay to a node or list of nodes. Options include
`border`, `width`, `fill`, `radius`, `label`, `show_bounds`, `show_id` and
`duration_ms`. The overlay is a debug layer and must not be included in normal
application hit testing. `ui.clear_highlight` is the idempotent cleanup call.

### `ui.screenshot`

Captures the current surface or a crop. Request options are `format` (`ppm`,
`png` when a backend provides it), `scale`, `crop`, `include_overlay` and
`include_tree`. Result includes media metadata and the matching frame/generation
so a screenshot cannot be confused with a later tree dump.

### Input actions

The v1 action names are:

```text
ui.pointer_move, ui.pointer_down, ui.pointer_up, ui.click,
ui.double_click, ui.drag, ui.scroll,
ui.key_down, ui.key_up, ui.type_text,
ui.focus, ui.resize_window, ui.wait
```

Actions accept either physical coordinates or a `NodeRef` target. Node targets
resolve to the node's center by default and fail with `STALE_NODE` if the frame
changed. `click` is down+up; `drag` reports start, intermediate points and
release; `type_text` is committed text and must preserve Unicode code points.
Every action returns the resulting frame, changed node ids and a bounded event
trace. `wait` is virtual-time only in deterministic scenario mode.

### `ui.watch_events`

Starts, stops or reads a bounded event subscription. Filters include
`pointer`, `keyboard`, `text`, `focus`, `layout`, `paint`, `window` and
`error`; `node_id` narrows the stream. Each record contains timestamp/frame,
kind, target, coordinates, modifiers, consumed status and a compact payload.
The server must support a maximum record count and a drop counter rather than
allowing an unbounded event buffer.

### `ui.scenario`

Runs a named finite list of actions and assertions. A scenario has `seed`,
`virtual_time`, `step_timeout_ms`, `max_steps`, `stop_on_failure`, and an
optional artifact directory controlled by the caller. Results contain the
first failure, all assertion results, final tree, screenshot reference,
event trace and metrics.

### `ui.stress`

Runs a bounded scenario with `repeat`, `seed`, `max_duration_ms`, optional
randomized action parameters and a failure policy. It must report the exact
replay seed and failing iteration. Hard limits are server-side and cannot be
raised by the app under test. Metrics include frame time, repaint count, node
count, draw-command count, event latency, dropped events and adapter errors.

### `ui.assert`

Assertions are read-only and may be used standalone or inside a scenario:

```json
{
  "kind": "node",
  "node": "button.login",
  "property": "visible",
  "op": "eq",
  "value": true
}
```

Supported v1 kinds are `node`, `tree`, `hit_test`, `style`, `screenshot` and
`metric`. Operators are `eq`, `ne`, `contains`, `matches`, `within` and
`exists`. Assertions must name the observed frame in their result.

## Error contract

Errors are stable objects with `code`, `message`, `retryable`, `frame` and
`details`. Minimum codes are:

```text
NOT_CONNECTED, UNAUTHORIZED, CAPABILITY_DENIED, NO_FRAME,
STALE_NODE, AMBIGUOUS_NODE, INVALID_ACTION, TARGET_NOT_FOUND,
TIMEOUT, LIMIT_EXCEEDED, UNSUPPORTED, ASSERTION_FAILED,
APP_CLOSED, ADAPTER_ERROR
```

No error may include text input, clipboard content or application state that
the caller did not request when redaction is enabled.

## Skeleton and implementation order

`compiler/modules/daomaiui/dui_debug_adapter.tg` is intentionally schema-only. It
defines tool/capability identifiers and the plain-data request/result records;
it does not import `dui_ui`, mutate a `Ui`, open a socket, or claim that an
inspection tree already exists. The next implementation slices are:

1. recorder/provider contract for one frame;
2. adapter session and transport outside the core;
3. tree/pick/highlight/screenshot;
4. input and event watch;
5. scenario/stress/assert with deterministic replay;
6. compile-time `ui-debug` exclusion and production binary checks.

## Acceptance criteria

- A debug build can return a frame-consistent tree and pick result.
- A click/keyboard/drag scenario is replayable from its seed and trace.
- Stress runs are bounded and report the first failure plus artifacts.
- Overlay options never affect hit testing.
- The server rejects stale node references.
- No change to `dui_ui.tg` is required by this design note or skeleton.
- A production build has no adapter/MCP symbols, endpoint or overlay path.
- The eventual public module follows `docs/modules.md` and has package tests.

