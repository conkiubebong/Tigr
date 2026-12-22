# DaomaiUI Web MCP project

This standalone Tigr project exercises the shared DaomaiUI tree, Web canvas
backend and debug WebSocket bridge. It intentionally has no `tigr.toml`;
module roots are explicit on the command line.

## Build and run

Windows x64 release packages ship `web-mcp-bridge.exe` beside `daomai.exe`. Start the
prebuilt pure-Tigr bridge with:

```powershell
daomai bridge-mcp-web
```

It stays in the foreground and accepts optional bridge arguments. The manual
bridge build below is only needed from a source checkout.

From the repository root:

```powershell
daomai build compiler/modules/daomaiui/examples/web_mcp_project/app.tg `
  --web --features ui-debug `
  --path compiler --path compiler/modules/daomaiui --path compiler/wasm/lib `
  -o out/web-mcp-project
```

Build the Tigr bridge in a second terminal:

```powershell
daomai build compiler/modules/daomaiui/examples/web_mcp_project/bridge.tg `
  --path compiler --path compiler/modules/daomaiui/examples/web_mcp_project `
  -o out/web-mcp-bridge.exe
out/web-mcp-bridge.exe
```

Then build/serve the Web app. It defaults to the bridge endpoint
`ws://127.0.0.1:48977/debug`; pass another URL as the first runtime argument
when using a custom endpoint. The bridge owns the port, performs the
WebSocket upgrade, decodes browser masks and drives the MCP commands itself:

```powershell
daomai build compiler/modules/daomaiui/examples/web_mcp_project/app.tg `
  --web --features ui-debug `
  --path compiler --path compiler/modules/daomaiui --path compiler/wasm/lib `
  -o out/web-mcp-project
node compiler/wasm/host/serve.mjs out/web-mcp-project 8080
```

For a headless WASM host, Node may still be used only as the JavaScript/WASM
runtime; it is no longer the MCP/WebSocket peer:

```powershell
node compiler/tests/web_debug_bridge_check.mjs `
  compiler/wasm/host/run_node.mjs `
  out/web-mcp-project/app.wasm `
  web-mcp-project-token "Web MCP project" "Inspect secondary"
```

The Tigr bridge equivalent is the preferred full-control check:

```powershell
daomai build compiler/modules/daomaiui/examples/web_mcp_project/bridge.tg `
  --path compiler --path compiler/modules/daomaiui/examples/web_mcp_project `
  -o out/web-mcp-bridge.exe
out/web-mcp-bridge.exe
```

The project uses token `web-mcp-project-token`. The harness covers handshake,
tree dump, click/type refresh, split pointer handling and bounded stress.

## Contract test

```powershell
daomai run compiler/modules/daomaiui/examples/web_mcp_project/test.tg `
  --features ui-debug --path compiler --path compiler/modules/daomaiui
```

The contract test and bridge are pure Tigr. The Node command is only a
headless WASM host compatibility check; the MCP peer is the Tigr bridge.
