"""Live app-to-MCP bridge test using a real localhost connection."""

from __future__ import annotations

import pathlib
import socket
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
from server import SocketProvider, dispatch


def main() -> None:
    compiler = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / ".scratch" / "win-native" / "fixedpoint" / "tigrc2.exe"
    command = [
        str(compiler), "run", "--manifest-path", str(ROOT / "compiler" / "daomaiui" / "tigr.toml"),
        "--features", "ui-debug", "--bin", "test_dui_debug_socket",
    ]
    app = subprocess.Popen(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    provider: SocketProvider | None = None
    last_error: BaseException | None = None
    try:
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            try:
                provider = SocketProvider.connect("127.0.0.1", 48973, "socket-test-token", timeout=1.0)
                break
            except (OSError, RuntimeError) as exc:
                last_error = exc
                if app.poll() is not None:
                    break
                time.sleep(0.05)
        if provider is None:
            raise AssertionError(f"live adapter did not connect: {last_error}")
        tree = dispatch({
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": {"name": "ui.inspect_tree", "arguments": {}},
        }, provider)
        assert tree is not None and tree["result"]["isError"] is False
        assert "Socket Button" in str(tree["result"]["structuredContent"]), tree
        click = dispatch({
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": {"name": "ui.click", "arguments": {"x": 10, "y": 10, "button": "primary"}},
        }, provider)
        assert click is not None and click["result"]["isError"] is False
        assert click["result"]["structuredContent"]["result"]["applied"] is True, click
        stress = dispatch({
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": {"name": "ui.stress", "arguments": {
                "steps": [{"action": "click", "x": 10, "y": 10}],
                "repeat": 4, "seed": 17, "timeout_ms": 1000,
            }},
        }, provider)
        assert stress is not None and stress["result"]["isError"] is False
        assert stress["result"]["structuredContent"]["result"]["repeat"] == 4, stress
    finally:
        if provider is not None:
            provider.close()
        try:
            stdout, stderr = app.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            app.kill()
            stdout, stderr = app.communicate()
            raise AssertionError("live adapter fixture did not exit")
        if app.returncode != 0:
            raise AssertionError(f"fixture failed ({app.returncode}): {stdout}\n{stderr}")
    print("DAOMAIUI LIVE MCP ADAPTER PASSED")


if __name__ == "__main__":
    main()
