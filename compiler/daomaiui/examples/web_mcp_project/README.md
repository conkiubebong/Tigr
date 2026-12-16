# DaomaiUI Web MCP project

This standalone Tigr project exercises the shared DaomaiUI tree, Web canvas
backend and debug WebSocket bridge. It intentionally has no `tigr.toml`;
module roots are explicit on the command line.

## Build and run

From the repository root:

```powershell
daomai build compiler/daomaiui/examples/web_mcp_project/app.tg `
  --web --features ui-debug `
  --path compiler --path compiler/daomaiui --path compiler/wasm/lib `
  -o out/web-mcp-project
```

For a headless live transport check:

```powershell
node compiler/tests/web_debug_bridge_check.mjs `
  compiler/wasm/host/run_node.mjs `
  out/web-mcp-project/app.wasm `
  web-mcp-project-token "Web MCP project" "Inspect secondary"
```

The project uses token `web-mcp-project-token`. The harness covers handshake,
tree dump, click/type refresh, split pointer handling and bounded stress.

## Contract test

```powershell
daomai run compiler/daomaiui/examples/web_mcp_project/test.tg `
  --features ui-debug --path compiler --path compiler/daomaiui
```

The contract test is pure Tigr. The Node harness is only the external
WebSocket peer needed to test the actual browser/WASM transport boundary.
