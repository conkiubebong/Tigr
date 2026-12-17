# DaoMaiUI Web capability roadmap

This is the completion checklist for the full native/Web UI target. Every
capability must be explicit, testable, accessible, and retain a server HTML
fallback when JavaScript is unavailable.

## Runtime interaction

- [x] CSS transitions, declarative keyframe animations and reduced-motion fallback;
  enter/exit hooks remain opt-in through the enhancement runtime.
- [x] Realtime WebSocket transport with reconnect backoff, JSON heartbeat,
  bounded backpressure queue, error state, revision ordering and server fallback;
  authentication remains application/bridge-owned.
- [x] Drag-and-drop for mouse, touch/pointer and keyboard, with accessible drop
  targets and zero-JS semantic fallback.
- [x] Keyboard-accessible drag source/drop target hooks with zero-JS semantic fallback.
- [x] Optimistic updates with pending, commit, rollback, conflict and retry
  states, while retaining a normal form fallback.
- [x] Backend-neutral revisioned state store with optimistic commit/rollback and
  bounded keys/key lengths/value lengths.
- [x] Opt-in browser state store with get/set/subscribe/snapshot and `tigr:state` event,
  verified in the Chrome asset smoke.
- [x] Full browser transaction hooks (`begin`, `commit`, `rollback`, `conflict`)
  share monotonic revision checks with the backend-neutral state store.
- [x] Monotonic state revisions in HTML metadata and realtime browser patches;
  stale revisions are ignored.
- [x] Exact-path router with bounded route table and back/forward history.
- [x] Client routing enhancement with partial page updates, browser
  back/forward, synchronous navigation guard hook and scroll/focus restoration;
  failed requests fall back to normal navigation.
- [x] File upload/download, accessible progress and cancellation hooks with a
  normal multipart/download fallback; resumable transfer protocol remains
  application-owned.
- [x] CSS-only tooltip lifecycle with keyboard focus, hover and
  `aria-describedby` fallback.
- [x] Zero-JS popover, menu and toast primitives with accessible semantics.
- [x] Dialog native close path plus opt-in Escape/focus entry/Tab trap runtime.

## Shared UI and styling

- [x] Automatic shared lowering for portable controls including slider and
  progress; unsupported widgets remain explicit rather than silently lowered.
- [x] Semantic form controls: checkbox, textarea, select and focus-visible ring.
- [x] Semantic composite primitives: tabs, table, tree and dialog.
- [x] Shared native/Web lowering for checkbox, textarea, select and tabs.
- [x] Opt-in tabs state runtime with ARIA selection updates.
- [x] Tabs emit linked tabpanels with roving tabindex and keyboard traversal.
- [x] Virtual-list fallback markup and opt-in viewport windowing runtime.
- [x] Semantic widget mapping covers labels, tables, trees, lists, tabs,
  select/combo, date/time, slider, menu, canvas fallback and escaped rich text;
  application-owned raw HTML remains explicit.
- [x] Responsive viewport and bounded Web media rules with shared style tokens.
- [x] Web flex/grid/container-query declarations are available as explicit
  style primitives; native measurement parity remains application-owned.
- [x] Theme tokens, dark mode, high contrast, responsive breakpoints, density,
  typography, images and application-owned custom font URLs.
- [x] Packaged icon/font asset discovery via the Web manifest and explicit icon
  declarations; native font metric parity remains an application/backend
  acceptance concern until platform font measurement is available.
- [x] CSS theme custom properties and prefers-color-scheme dark overrides.
- [x] CSS prefers-contrast high overrides for accessible theme tokens.
- [x] Opt-in CSS selector scoping for style, responsive, focus and motion rules;
  component lifecycle cleanup remains application-owned.
- [x] Virtualized list windowing with overscan, spacer height and ARIA position
  metadata; server-rendered full-list fallback remains available.
- [x] Safe locale metadata and explicit RTL/LTR document direction.
  Plural rules and timezone formatting remain application-owned follow-up work.

## Accessibility and security

- [x] Semantic labels, stable ids, roles and live status region primitives.
- [x] Fallback accessible names for text, textarea and select controls plus
  dialog title linkage.
- [ ] WCAG-oriented keyboard navigation, focus trap/restore, ARIA roles/states,
  live regions and screen-reader smoke tests.
  The static server/enhanced accessibility contract gate now covers skip links,
  landmarks, labels, tabs, live regions, tables and virtual-list roles; real
  keyboard/focus and screen-reader acceptance remains open.
- [x] Web DOM semantic projection for the shared inspection frame: widget roles,
  reliable `aria-disabled`/`aria-hidden` states, and keyboard tab stops for
  custom slider/checkbox controls. `check_web_dom_accessibility.ps1` exercises
  the generated WASM DOM host; this is a bounded interoperability slice, not a
  full WCAG or screen-reader conformance claim.
- [x] Chromium browser accessibility fixture executes real DOM focus and
  keyboard events for tabs/menu, verifies ARIA selection/focus movement and
  live-region mutation in desktop and mobile/reduced-motion runs; screen-reader
  tree capture remains open.
- [x] Keyboard-visible skip-link primitive with safe landmark target.
- [x] Browser smoke asserts the server-mode skip link and landmark survive
  scripting-disabled rendering.
- [x] Opt-in keyboard traversal for semantic menu items with zero-JS fallback.
- [ ] CSP-compatible assets, CSRF helpers, origin checks, safe URL policy,
  trusted HTML boundaries and security headers. Baseline CSP/CSRF/origin/URL
  helpers and a sanitized fragment boundary are implemented; the opt-in CSP
  Trusted Types enforcement header is available. A full browser security
  acceptance matrix and application custom-script audit remain open.
- [x] CSRF token field helper for normal and optimistic forms (server validation
  remains application-owned).
- [x] Application-provided CSP nonce on inline CSS fallback.
- [x] CSP and baseline response-header helpers for application-owned HTTP
  responses.
- [x] Error boundaries, loading/empty/error states and offline/retry behavior;
  boundaries retain an alert/link fallback and the opt-in runtime reports
  uncaught errors, promise rejections and offline retry state.
- [x] Server-rendered loading/empty/error status panels and opt-in online/offline
  network events.

## MCP and debug parity

- [x] MCP Web/native adapters with the same `inspect_tree`, `inspect_node`,
  `accessibility_tree`, `pick`, `click`, `type`, `scroll`, `highlight`,
  `key`, `touch`, `stress`, `watch_events`, profile selection and bounded
  `tigr-ui-screenshot/1` semantic screenshot schema. Native apps can now
  replay the shared bounded `ui.scenario` step payload through `UiInput` and
  publish a post-render PPM pixel snapshot; automatic platform window/GPU
  readback remains adapter-owned.
- [x] Browser debug runtime and native MCP wrapper expose bounded
  `inspect_node`, `type` and `scroll` commands.
- [x] Browser MCP exposes bounded `ui.accessibility_tree` snapshots with
  roles, names, states and tab/panel relationships, verified through the real
  Chrome bridge.
- [x] DOM-side debug contract with snapshot/pick/click/highlight and bounded event trace.
- [x] DOM inspector redacts password and `data-sensitive` node text/labels.
- [x] Stable `data-tigr-id`/role identity emitted by the shared view renderer.
- [x] DOM-to-DuiView identity mapping via stable id/role/view-kind attributes,
  bounded bounds/style/state dump and event trace transport.
- [x] Browser debug nodes include bounded computed style and redacted control state.
- [x] Browser WebSocket command contract for local debug clients, with shared
  command names and bounded JSON responses.
- [x] Native loopback WebSocket transport with bounded messages, token/origin
  checks and shared command dispatch.
- [x] Bridge optionally checks bearer tokens and rejects handshakes without an
  Origin header; tokenless mode remains loopback-only for local development.
- [x] CLI passes an optional exact Origin allowlist to the native bridge.
- [x] `daomai bridge-mcp-web [PORT] [TOKEN]` built-in command launches the
  Tigr-native MCP wrapper from the source/module tree; Node.js is optional and
  used only by interoperability fixtures.
- [x] MCP stdio end-to-end fixture forwards a `tools/call` through the Tigr
  wrapper and WebSocket browser transport.
- [x] MCP E2E fixture covers both standalone wrapper and full `daomai
  bridge-mcp-web` CLI invocation.
- [x] MCP E2E fixture replays bounded pick/click/type/scroll/highlight/event and
  screenshot commands through the same WebSocket bridge.
- [x] Real-browser MCP E2E gate starts Chrome headless, loads the generated
  debug asset, and drives it through the Tigr-native bridge.
- [x] Per-command deadline, frame/response limit and session request budget.
- [x] Installed module-root discovery and packaged optional dependency paths for
  the built-in `daomai bridge-mcp-web` command.
- [x] Bounded native stress gate accepts 1..1000 repeated MCP commands without
  Node; browser resize/DPI/theme, navigation, drag/drop and long-lived memory
  leak scenarios remain separate acceptance work. Browser reconnect is covered
  by the real-browser MCP gate and the bounded reconnect runtime contract.
- [x] Bounded MCP transport stress fixture with repeated `tools/call` traffic.
- [x] Tigr-native WebSocket/MCP stress client and parameterized PowerShell
  orchestration gate without a Node runtime dependency.
- [x] Compile-time debug/MCP isolation and production string scan for a built
  Web application, plus zero-JS executable smoke test.
- [x] Web production asset scan rejects debug inspector/MCP markers from server
  and ordinary enhanced bundles.

## Compiler, packaging and verification

- [ ] `--web`, `--web=enhanced` and `--web=wasm` produce complete, reproducible
  bundles with manifest, hashes and runtime assets. Selector smoke now checks
  byte-for-byte repeatability and WASM host execution. `web_write_assets` now
  copies explicitly declared flat local assets and records deployment files,
  sizes and optional integrity; compiler-level multi-target packaging remains
  open.
- [x] `web_write_assets` emits a deterministic `tigr-web-manifest/1` describing
  mode, sibling assets and opt-in capabilities; deployment-owned hashes remain.
- [x] Optional `web-hash` feature adds SHA-256 integrity entries without making
  `tigr_sha256` a default DaoMaiUI dependency.
- [x] `daomai bridge-mcp-web` starts the supported local WebSocket/MCP bridge
  through installed module roots without requiring users to compile an example
  project.
- [x] Web manifests emit compiler-visible capability diagnostics with requested,
  enabled and unavailable arrays; unavailable or unknown enhancements never
  silently become runtime code.
- [ ] Fine-grained widget source maps.
  [x] Enhanced runtime bundles emit a deterministic file-level `.js.map` and
  manifest `source_map` entry pointing to `daomaiui/web/enhance.tg`; the
  string-based runtime emitter does not yet have widget/line-level mappings.
  [x] Tigr-native loopback `daomai web-dev` serves emitted assets, exposes
  bounded diagnostics/version endpoints and provides opt-in HTML hot reload;
  production asset emission does not import the dev server.
- [ ] Browser matrix covering scripting-disabled server mode, Chromium,
  Firefox/WebKit where available, mobile viewport, touch and reduced motion.
  The matrix runner now covers desktop/mobile/reduced-motion Chromium plus a
  real mobile MCP replay with touch/key/stress calls; it reports explicit
  Firefox/WebKit skips. Those engines remain open until their adapters are
  available.
- [ ] Native/Web golden fixtures, interaction replay, performance budgets and
  leak checks in CI. A Tigr-native 10000-iteration renderer/state/router stress
  gate now exists with a 512 MiB working-set budget; host memory profilers,
  golden replay and long-lived native leak checks remain open. The real Chrome
  MCP gate now replays bounded DOM/accessibility/highlight calls and records
  browser working-set start/end/peak/growth in `tigr-web-mcp-stress/1`.
- [x] Deterministic Web HTML/CSS/runtime/source-map/manifest golden hashes are
  checked by `compiler/tests/check_web_golden.ps1` under
  `tigr-web-golden/1`; pixel-level cross-browser goldens and long-lived native
  heap profiling remain open.

## Current baseline

Implemented: server HTML/CSS renderer, safe escaping, basic forms/links,
`WebStyle`, shared `DuiViewNode`, explicit `partial-navigation`, animation,
drag/drop, optimistic update and endpoint-based realtime runtimes, asset build
gate, browser smoke gate, native/Web compiler selectors, and realtime state
patch reconciliation. Remaining items still need dedicated implementation and
acceptance tests.
