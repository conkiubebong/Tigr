# DaomaiUI MCP transport research — 2026-12-16

## Finding

Wave 2 can safely land an MCP stdio framing boundary and tests, but not a full
MCP server in pure Tigr yet. MCP stdio is newline-delimited JSON; the framing
below follows that protocol rather than the `Content-Length` framing used by
LSP-style transports.

Protocol reference: [MCP transports](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports).

| Area | Current evidence | Decision |
| --- | --- | --- |
| JSON-RPC payloads | `compiler/runtime/json.tg` serializes scalars/strings; no dynamic object parser | Keep payload JSON opaque; provide envelope constructors only |
| stdio | compiler tools can read all stdin, but application runtime has no portable incremental stdio API | Do not claim a stdio server; host process owns stdio |
| TCP/IPC | `compiler/runtime/net.tg` exposes native Windows Winsock TCP connect/listen/accept/send/recv | Reusable for a later localhost debug bridge, but not portable IPC/named pipes |
| native FFI | `@extern` is available in native builds and powers Win32/Winsock | Suitable for a platform adapter, not a portable transport contract |
| UI dispatch | `dui_debug_adapter.tg` is schema-only and `dui_inspect.tg` is a recorder | Transport must call a future provider; no fake end-to-end server |

## Implemented boundary

`compiler/modules/daomaiui/mcp/mcp_transport.tg` provides:

- incremental newline-delimited JSON framing;
- UTF-8 byte-count handling, including non-ASCII payloads;
- bounded frame size;
- JSON-RPC request/result/error envelope construction.

`test_mcp_transport.tg` verifies fragmented headers, coalesced frames,
Unicode byte counts, and envelope fields.

## Recommended next transport

Use a separate host executable for Codex/Claude integration:

```text
MCP stdio host <-> Content-Length framing <-> debug adapter IPC/TCP <-> UI provider
```

On Windows, the existing Winsock bridge can support a localhost TCP prototype.
Named pipes, portable Unix sockets, nonblocking I/O, authentication, and a
dynamic JSON parser should be added as separate capabilities. Until then the
feature name should be “MCP transport boundary” or “MCP-compatible framing”,
not “full MCP server”.
