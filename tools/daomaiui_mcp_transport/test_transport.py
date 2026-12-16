from __future__ import annotations

import io
import json
import pathlib
import socket
import sys
import threading

sys.path.insert(0, str(pathlib.Path(__file__).parent))

from framing import FrameError, decode_messages, decode_one, encode_message
from server import dispatch, serve


def check(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


class FragmentedReader(io.BytesIO):
    def read(self, size: int = -1) -> bytes:
        if size == 0:
            return b""
        return super().read(1 if size < 0 else min(size, 2))


def test_framing() -> None:
    message = {"jsonrpc": "2.0", "id": 1, "method": "x", "params": {"text": "Xin chào"}}
    frame = encode_message(message)
    check(frame.endswith(b"\n") and b"Content-Length" not in frame, "newline framing")
    check(decode_one(frame) == message, "UTF-8 round-trip failed")

    split = frame[:3] + frame[3:]
    check(list(decode_messages(io.BytesIO(split))) == [message], "fragmented line failed")
    check(list(decode_messages(FragmentedReader(frame))) == [message], "fragmented payload failed")

    two = encode_message({"id": 1}) + encode_message({"id": 2})
    check(list(decode_messages(io.BytesIO(two))) == [{"id": 1}, {"id": 2}], "multiple frames failed")
    for bad in (b"\r\n{}", b"not-json\n", b"{\n"):
        try:
            list(decode_messages(io.BytesIO(bad)))
        except FrameError:
            pass
        else:
            raise AssertionError("malformed frame was accepted")
    try:
        decode_one(encode_message({"x": "0123456789"}), max_bytes=1)
    except FrameError:
        pass
    else:
        raise AssertionError("oversized frame was accepted")


def test_dispatch_and_server() -> None:
    init = dispatch({"jsonrpc": "2.0", "id": 7, "method": "initialize"})
    check(init is not None and init["result"]["serverInfo"]["name"] == "daomaiui-mcp-transport", "initialize")
    check(init["result"]["protocolVersion"] == "2025-11-25", "protocol version")
    check(dispatch({"jsonrpc": "2.0", "method": "notifications/initialized"}) is None, "notification")
    listed = dispatch({"jsonrpc": "2.0", "id": 8, "method": "tools/list"})
    check(listed is not None and len(listed["result"]["tools"]) >= 15, "tools/list")
    called = dispatch({"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {}})
    check(called is not None and called["error"]["code"] == -32602, "invalid tool call")

    class FakeProvider:
        def call(self, tool: str, arguments: dict[str, object]) -> dict[str, object]:
            check(tool == "ui.inspect_tree", "provider tool")
            check(arguments["depth"] == 2, "provider arguments")
            return {"frame": 7, "nodes": [{"id": "button.save"}]}

    result = dispatch({"jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": {
        "name": "ui.inspect_tree", "arguments": {"depth": 2}
    }}, FakeProvider())
    check(result is not None and result["result"]["structuredContent"]["frame"] == 7, "provider dispatch")
    missing = dispatch({"jsonrpc": "2.0", "id": 10, "method": "nope"})
    check(missing is not None and missing["error"]["code"] == -32601, "method error")

    reader = io.BytesIO(encode_message({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}))
    writer = io.BytesIO()
    serve(reader, writer)
    check(len(decode_one(writer.getvalue())["result"]["tools"]) >= 15, "server loop")


def test_socket_provider() -> None:
    from server import SocketProvider

    app, host = socket.socketpair()

    def adapter() -> None:
        reader = host.makefile("rb")
        writer = host.makefile("wb")
        check(reader.readline() == b"DAOMAIUI-DEBUG/1 secret\n", "adapter handshake")
        writer.write(b"OK\n")
        writer.flush()
        request = json.loads(reader.readline().decode("utf-8"))
        check(request["tool"] == "ui.inspect_tree", "socket tool")
        writer.write(b'{"frame":42,"nodes":[]}\n')
        writer.flush()
        reader.close()
        writer.close()

    thread = threading.Thread(target=adapter)
    thread.start()
    provider = SocketProvider(app, "secret")
    result = provider.call("ui.inspect_tree", {"depth": 1})
    check(result["frame"] == 42, "socket provider result")
    provider.close()
    thread.join(timeout=2)
    check(not thread.is_alive(), "adapter closes")


if __name__ == "__main__":
    test_framing()
    test_dispatch_and_server()
    test_socket_provider()
    print("DAOMAIUI MCP TRANSPORT CHECKS PASSED")

