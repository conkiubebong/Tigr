# DaomaiUI MCP transport boundary

This directory contains the Wave 2 transport boundary for the debug-only
DaomaiUI adapter. `mcp_transport.tg` implements incremental MCP stdio framing
(newline-delimited JSON with a UTF-8 byte limit) and constructors for JSON-RPC
request, result, and error envelopes.

It is intentionally not a complete MCP server:

- Tigr currently has no portable incremental stdio line/byte-stream API for an application.
- The self-hosted `net` runtime is currently a Windows-native Winsock TCP bridge;
  it is not a portable IPC or named-pipe abstraction.
- The runtime JSON module does not provide dynamic object parsing needed for a
  dispatcher.
- No transport loop, authentication, or UI provider is included here.

The future server should be a separate host process or native debug adapter that
owns I/O and dispatches these payloads to `dui_debug_adapter.tg`. Do not import
this directory from production builds. The current test proves framing across
fragmented lines, multiple messages, UTF-8 byte lengths, and envelope shape:

```powershell
daomai run --path ..\..\.. --path . test_mcp_transport.tg
```
