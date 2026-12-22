# DaomaiUI MCP transport prototype

This directory contains a small host-side transport prototype for the DaomaiUI
debug adapter. It is deliberately separate from `compiler/modules/tigr_daomaiui` and does
not modify `dui_ui.tg`.

## Current scope

`server.py` implements the MCP stdio envelope, tool schemas and a provider
dispatcher:

- `initialize`
- `notifications/initialized` (notification; no response)
- `tools/list` (the DaomaiUI inspection, input and stress tools)
- `tools/call` (dispatches to a supplied debug-adapter provider)
- JSON-RPC invalid-request/method-not-found/parse-error responses

Messages use newline-delimited MCP stdio framing:

```text
<one UTF-8 JSON-RPC message>\n
```

This is not yet a full app-connected MCP implementation. It is a real MCP
stdio dispatcher with a deliberately disconnected default provider.
The default provider is disconnected, so the prototype still has no direct UI
tree access, input injection, screenshot support or authentication. A real
debug adapter implements the provider boundary and is responsible for
localhost binding, capability checks and production-build integration.

For a connected debug adapter, start the MCP host with
`--adapter-host 127.0.0.1 --adapter-port PORT --adapter-token TOKEN`. The
adapter handshake and JSON-line bridge are intentionally localhost-only.

## Why this is host-side for now

The current Tigr runtime has native `@extern` FFI and TCP facilities, but no
portable byte-oriented stdin/stdout API. Its `json` runtime surface also
supports scalar values rather than arbitrary JSON objects and arrays. A pure
Tigr stdio MCP server would therefore require new runtime/compiler work.

The optional `SocketProvider` uses a localhost JSON-line bridge. The app-side
bridge still needs to be implemented in DaomaiUI; until then the default
provider remains disconnected.

## Run tests

```text
python tools/daomaiui_mcp_transport/test_transport.py
```

The test suite covers fragmented lines, UTF-8 byte lengths, multiple frames,
malformed input, oversized messages, JSON-RPC dispatch, notifications, and the
authenticated socket-provider boundary.

