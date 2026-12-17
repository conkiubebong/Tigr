"""Contract test for the MCP-to-DaomaiUI app-adapter command mapping.

The current adapter protocol deliberately uses the canonical MCP tool name as
the app command name.  This test exercises the complete path instead of only
testing SocketProvider in isolation:

    MCP tools/call -> dispatch -> SocketProvider -> adapter JSON line

Keeping this as a separate contract test makes a future app-side command
renaming an explicit protocol change rather than an accidental implementation
detail.
"""

from __future__ import annotations

import json
import pathlib
import socket
import sys
import threading
from typing import Any

sys.path.insert(0, str(pathlib.Path(__file__).parent))

from server import SocketProvider, dispatch


def check(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


CASES: tuple[tuple[str, dict[str, Any]], ...] = (
    ("ui.inspect_tree", {"depth": 3, "mode": "full"}),
    ("ui.pick", {"x": 120, "y": 80}),
    ("ui.click", {"x": 120, "y": 80, "button": "primary"}),
    ("ui.type_text", {"text": "Save ✓"}),
    ("ui.stress", {
        "steps": [{"action": "click", "x": 120, "y": 80}],
        "repeat": 4,
        "seed": 17,
        "timeout_ms": 2500,
    }),
    ("ui.scenario", {
        "steps": [
            {"action": "click", "x": 120, "y": 80},
            {"action": "key", "key": "ENTER"},
            {"action": "wait", "ms": 3},
        ],
        "seed": 19,
        "timeout_ms": 2500,
    }),
    ("ui.clear_highlight", {}),
)


def test_mcp_calls_reach_app_adapter_unchanged() -> None:
    app, host = socket.socketpair()
    received: list[dict[str, Any]] = []
    adapter_error: list[BaseException] = []

    def adapter() -> None:
        reader = host.makefile("rb")
        writer = host.makefile("wb")
        try:
            check(reader.readline() == b"DAOMAIUI-DEBUG/1 contract-token\n", "adapter handshake")
            writer.write(b"OK\n")
            writer.flush()
            for index, (expected_tool, expected_arguments) in enumerate(CASES):
                line = reader.readline()
                check(line, f"adapter command {index} missing")
                command = json.loads(line.decode("utf-8"))
                check(command == {
                    "tool": expected_tool,
                    "arguments": expected_arguments,
                }, f"adapter command {index}: {command!r}")
                received.append(command)
                writer.write(json.dumps({"accepted": expected_tool}).encode("utf-8") + b"\n")
                writer.flush()
        except BaseException as exc:  # propagate thread failures to the test
            adapter_error.append(exc)
        finally:
            reader.close()
            writer.close()

    thread = threading.Thread(target=adapter)
    thread.start()
    provider = SocketProvider(app, "contract-token")
    try:
        for request_id, (tool, arguments) in enumerate(CASES, start=1):
            response = dispatch({
                "jsonrpc": "2.0",
                "id": request_id,
                "method": "tools/call",
                "params": {"name": tool, "arguments": arguments},
            }, provider)
            check(response is not None, f"MCP response missing for {tool}")
            check(response["result"]["structuredContent"] == {"accepted": tool},
                  f"MCP response mismatch for {tool}")
    finally:
        provider.close()
        thread.join(timeout=2)

    check(not thread.is_alive(), "adapter did not finish")
    if adapter_error:
        raise AssertionError("adapter contract failed") from adapter_error[0]
    check([item["tool"] for item in received] == [tool for tool, _ in CASES],
          "tool mapping order")


if __name__ == "__main__":
    test_mcp_calls_reach_app_adapter_unchanged()
    print("DAOMAIUI MCP APP ADAPTER CONTRACT PASSED")
