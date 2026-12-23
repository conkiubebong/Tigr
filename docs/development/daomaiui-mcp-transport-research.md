# DaomaiUI MCP transport research (2026-12-16)

## Finding

Tigr can currently host a useful native debug adapter, but it cannot yet host a
portable MCP stdio server entirely in Tigr without adding runtime/compiler
primitives.

| Area | Current evidence | Consequence |
| --- | --- | --- |
| Native FFI | `docs/ffi.md`; `@extern("C", dll=...)` and callbacks are native-only | Win32 and libc functions can be reached, but signatures and platform support are manual |
| Files | `compiler/runtime/fs.tg`, `fs_posix.tg` | File-backed fixtures and reports are available; files are not stdin/stdout streams |
| TCP/IPC | `compiler/runtime/net.tg`, `net_posix.tg`, `linuxnet.tg` | TCP exists for the supported native targets; Unix-domain support is only an internal Linux primitive and is not a public `net` API |
| Stdio input | native runtime has output paths, but no portable Tigr `stdin` byte-stream module | A Tigr MCP stdio loop cannot be implemented portably today |
| JSON | `compiler/runtime/json.tg` and `compiler/loader/stdmod_registry.tg` stdmod dispatch | Current self-hosted JSON support is scalar-oriented; arbitrary JSON-RPC objects/arrays are not a general dynamic value API |
| MCP | no existing MCP JSON-RPC transport/server | The repository must not claim full MCP support from the prototype |

## Minimal implementation chosen

`tools/daomaiui_mcp_transport/` contains a host-side Python stdio envelope.
It is intentionally separate from `compiler/modules/daomaiui` and does not import or
modify `dui_ui.tg`. The host dispatcher now has a localhost-only
`SocketProvider` with a token handshake; the DaomaiUI-side provider is still a
separate implementation step.

It implements:

- MCP 2025-11-25 stdio newline-delimited JSON framing counted in UTF-8 bytes;
- fragmented/multiple-frame decoding and size limits;
- JSON-RPC `initialize`, `notifications/initialized`, `tools/list`, and
  `tools/call` dispatch;
- the DaomaiUI inspection, input and stress tool schemas;
- a provider boundary whose default implementation stays disconnected until a
  debug adapter is explicitly attached.

It does **not** implement UI inspection, screenshots, input injection, event
stress, authentication, IPC to an app, or the complete MCP specification.

## Next runtime work before a pure Tigr server

1. Add a portable native byte-stream API for stdin/stdout, with explicit
   flushing and EOF/error behavior on Windows and POSIX.
2. Define a dynamic JSON value/object/array representation and parser, or add a
   narrowly scoped JSON-RPC parser module with bounded input.
3. Expose either a public localhost transport or a documented platform IPC
   transport. Keep it behind the `ui-debug` compile-time feature.
4. Connect the transport to `dui_inspect.tg` through a separately owned debug
   adapter; do not make production UI code depend on MCP.

The current prototype is therefore a tested protocol boundary, not evidence
that those runtime prerequisites are complete.

