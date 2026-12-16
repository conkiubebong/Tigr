"""Host-side DaomaiUI MCP dispatcher.

The transport is complete enough to expose the stable tool contract. A UI
process is supplied through a small provider boundary; the default provider is
disconnected so this server cannot accidentally control an arbitrary process.
"""

from __future__ import annotations

import argparse
import json
import socket
import sys
from typing import Any, BinaryIO, Protocol

from framing import FrameError, decode_messages, encode_message


PROTOCOL_VERSION = "2025-11-25"


class UiProvider(Protocol):
    """Operations supplied by a debug adapter connected to a UI process."""

    def call(self, tool: str, arguments: dict[str, Any]) -> dict[str, Any]:
        ...


class DisconnectedProvider:
    def call(self, tool: str, arguments: dict[str, Any]) -> dict[str, Any]:
        raise RuntimeError("DaomaiUI debug adapter is not connected")


class SocketProvider:
    """Small localhost provider bridge for a debug-built DaomaiUI app.

    The app-side bridge speaks one JSON request and one JSON response per line.
    Authentication is a first-line token handshake; the server never exposes
    this socket to MCP clients directly.
    """

    def __init__(self, connection: socket.socket, token: str, timeout: float = 10.0):
        self.connection = connection
        self.connection.settimeout(timeout)
        self.reader = connection.makefile("rb")
        self.writer = connection.makefile("wb")
        self.writer.write(("DAOMAIUI-DEBUG/1 " + token + "\n").encode("utf-8"))
        self.writer.flush()
        reply = self.reader.readline()
        if reply.rstrip(b"\r\n") != b"OK":
            self.close()
            raise RuntimeError("DaomaiUI adapter authentication failed")

    @classmethod
    def connect(cls, host: str, port: int, token: str, timeout: float = 10.0) -> "SocketProvider":
        if host not in ("127.0.0.1", "localhost", "::1"):
            raise ValueError("DaomaiUI adapter must bind to localhost")
        return cls(socket.create_connection((host, port), timeout=timeout), token, timeout)

    def call(self, tool: str, arguments: dict[str, Any]) -> dict[str, Any]:
        payload = json.dumps({"tool": tool, "arguments": arguments}, ensure_ascii=False, separators=(",", ":"))
        self.writer.write((payload + "\n").encode("utf-8"))
        self.writer.flush()
        line = self.reader.readline()
        if not line:
            raise RuntimeError("DaomaiUI adapter closed the connection")
        response = json.loads(line.decode("utf-8"))
        if not isinstance(response, dict):
            raise RuntimeError("DaomaiUI adapter returned a non-object response")
        if "error" in response:
            raise RuntimeError(str(response["error"]))
        return response

    def close(self) -> None:
        try:
            self.reader.close()
            self.writer.close()
            self.connection.close()
        except OSError:
            pass


def _tool(name: str, description: str, properties: dict[str, Any] | None = None,
          required: list[str] | None = None) -> dict[str, Any]:
    return {
        "name": name,
        "description": description,
        "inputSchema": {
            "type": "object",
            "properties": properties or {},
            "required": required or [],
            "additionalProperties": False,
        },
    }


UI_TOOLS = [
    _tool("ui.inspect_tree", "Read the current semantic DaomaiUI frame tree.", {
        "depth": {"type": "integer", "minimum": 0},
        "mode": {"type": "string", "enum": ["minimal", "debug", "design", "full"]},
    }),
    _tool("ui.inspect_node", "Read one node by stable id.", {
        "id": {"type": "string"},
    }, ["id"]),
    _tool("ui.pick", "Pick the topmost node at a screen coordinate.", {
        "x": {"type": "integer"}, "y": {"type": "integer"},
    }, ["x", "y"]),
    _tool("ui.highlight", "Draw a debug highlight overlay for a node.", {
        "id": {"type": "string"}, "border": {"type": "string"},
        "border_width": {"type": "integer", "minimum": 1},
        "radius": {"type": "integer", "minimum": 0},
        "label": {"type": "boolean"},
    }, ["id"]),
    _tool("ui.screenshot", "Capture the current UI surface.", {
        "include_overlay": {"type": "boolean"},
    }),
    _tool("ui.pointer_move", "Move the debug pointer.", {"x": {"type": "integer"}, "y": {"type": "integer"}}, ["x", "y"]),
    _tool("ui.click", "Click at a coordinate.", {"x": {"type": "integer"}, "y": {"type": "integer"}, "button": {"type": "string"}}, ["x", "y"]),
    _tool("ui.double_click", "Double-click at a coordinate.", {"x": {"type": "integer"}, "y": {"type": "integer"}}, ["x", "y"]),
    _tool("ui.drag", "Drag between two coordinates.", {"x1": {"type": "integer"}, "y1": {"type": "integer"}, "x2": {"type": "integer"}, "y2": {"type": "integer"}, "duration_ms": {"type": "integer", "minimum": 0}}, ["x1", "y1", "x2", "y2"]),
    _tool("ui.scroll", "Scroll at a coordinate.", {"x": {"type": "integer"}, "y": {"type": "integer"}, "dx": {"type": "integer"}, "dy": {"type": "integer"}}, ["x", "y", "dy"]),
    _tool("ui.key_down", "Press a key.", {"key": {"type": "string"}}, ["key"]),
    _tool("ui.key_up", "Release a key.", {"key": {"type": "string"}}, ["key"]),
    _tool("ui.type_text", "Type text through the UI input path.", {"text": {"type": "string"}}, ["text"]),
    _tool("ui.wait", "Wait for frames or virtual time.", {"ms": {"type": "integer", "minimum": 0}}),
    _tool("ui.watch_events", "Return the bounded event trace.", {"duration_ms": {"type": "integer", "minimum": 0}}),
    _tool("ui.scenario", "Replay a bounded deterministic UI scenario.", {"steps": {"type": "array"}, "seed": {"type": "integer"}, "timeout_ms": {"type": "integer", "minimum": 1}}, ["steps"]),
    _tool("ui.stress", "Run a bounded stress scenario.", {"steps": {"type": "array"}, "repeat": {"type": "integer", "minimum": 1}, "seed": {"type": "integer"}, "timeout_ms": {"type": "integer", "minimum": 1}}, ["steps", "repeat"]),
    _tool("ui.assert", "Assert a condition in the current UI state.", {"check": {"type": "string"}}, ["check"]),
    _tool("ui.clear_highlight", "Remove the debug overlay."),
]


def _error(request_id: object, code: int, message: str) -> dict[str, object]:
    return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}}


def _success(request_id: object, value: dict[str, Any]) -> dict[str, Any]:
    return {"jsonrpc": "2.0", "id": request_id, "result": {
        "isError": False,
        "content": [{"type": "text", "text": "ok"}],
        "structuredContent": value,
    }}


def dispatch(message: object, provider: UiProvider | None = None) -> dict[str, object] | None:
    if not isinstance(message, dict) or message.get("jsonrpc") != "2.0":
        return _error(None, -32600, "Invalid Request")
    method = message.get("method")
    request_id = message.get("id")
    is_notification = "id" not in message
    if not isinstance(method, str):
        return None if is_notification else _error(request_id, -32600, "Invalid Request")

    if method == "notifications/initialized":
        return None
    if method == "initialize":
        result = {
            "protocolVersion": PROTOCOL_VERSION,
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "daomaiui-mcp-transport", "version": "0.1.0"},
        }
        return None if is_notification else {"jsonrpc": "2.0", "id": request_id, "result": result}
    if method == "tools/list":
        result = {"tools": UI_TOOLS}
        return None if is_notification else {"jsonrpc": "2.0", "id": request_id, "result": result}
    if method == "tools/call":
        if is_notification:
            return None
        params = message.get("params")
        if not isinstance(params, dict) or not isinstance(params.get("name"), str):
            return _error(request_id, -32602, "tools/call requires params.name")
        arguments = params.get("arguments", {})
        if not isinstance(arguments, dict):
            return _error(request_id, -32602, "tools/call arguments must be an object")
        try:
            value = (provider or DisconnectedProvider()).call(params["name"], arguments)
            return _success(request_id, value)
        except KeyError as exc:
            return _error(request_id, -32602, f"unknown tool: {exc.args[0]}")
        except (RuntimeError, ValueError) as exc:
            return {"jsonrpc": "2.0", "id": request_id, "result": {
                "isError": True,
                "content": [{"type": "text", "text": str(exc)}],
                "structuredContent": {"code": "adapter_error"},
            }}
    return None if is_notification else _error(request_id, -32601, "Method not found")


def serve(reader: BinaryIO, writer: BinaryIO, *, max_bytes: int = 8 * 1024 * 1024,
          provider: UiProvider | None = None) -> None:
    for message in decode_messages(reader, max_bytes=max_bytes):
        response = dispatch(message, provider)
        if response is not None:
            writer.write(encode_message(response))
            writer.flush()


def main() -> int:
    parser = argparse.ArgumentParser(description="DaomaiUI MCP transport prototype")
    parser.add_argument("--max-bytes", type=int, default=8 * 1024 * 1024)
    parser.add_argument("--adapter-host", default="")
    parser.add_argument("--adapter-port", type=int, default=0)
    parser.add_argument("--adapter-token", default="")
    args = parser.parse_args()
    provider: UiProvider | None = None
    if args.adapter_host or args.adapter_port or args.adapter_token:
        if not args.adapter_host or args.adapter_port <= 0 or not args.adapter_token:
            print("daomaiui-mcp-transport: adapter host, port and token are required together", file=sys.stderr)
            return 2
        try:
            provider = SocketProvider.connect(args.adapter_host, args.adapter_port, args.adapter_token)
        except (OSError, RuntimeError, ValueError) as exc:
            print(f"daomaiui-mcp-transport: {exc}", file=sys.stderr)
            return 2
    try:
        serve(sys.stdin.buffer, sys.stdout.buffer, max_bytes=args.max_bytes, provider=provider)
    except (FrameError, BrokenPipeError) as exc:
        print(f"daomaiui-mcp-transport: {exc}", file=sys.stderr)
        return 2
    finally:
        if isinstance(provider, SocketProvider):
            provider.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

