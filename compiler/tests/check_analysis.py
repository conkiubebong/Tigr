# SPDX-License-Identifier: MIT OR Apache-2.0
"""Check source-only analysis against the native build frontend."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile


def check(driver):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        source = root / "main.tg"

        def run(command, *options, expected=0):
            proc = subprocess.run([driver, command, "main.tg", "--message-format=json", *options],
                                  cwd=root, text=True, capture_output=True, timeout=45)
            assert proc.returncode == expected, (proc.args, proc.stdout, proc.stderr)
            return [json.loads(line) for line in proc.stdout.splitlines()]

        source.write_text("from lib import answer\nprint(answer())\n")
        (root / "lib.tg").write_text("def answer() -> int:\n    return 42\n")
        events = run("check", "--strict", "--timings-detail", '--config=build.target-dir="missing"')
        assert events[-1] == {"reason": "build-finished", "success": True}, events
        phases = {e.get("phase") for e in events}
        assert {"typecheck", "ownership"} <= phases, events
        assert not {"lower", "codegen", "write", "compiler-read"} & phases, events
        for args in (("-o", "app"), ("--target-dir", "."), ("--emit-mir", "x"), ("--incremental", "-o", "app")):
            run("check", *args, expected=2)

        moved = Path(__file__).with_name("own_test_moved_in_arg.tg").read_text()
        for bad in ('x: int = "bad"\n', "from missing import item\n", moved):
            source.write_text(bad)
            got = run("check", "--strict", expected=1)
            want = run("build", "--strict", "--no-cache", "-o", "app", expected=1)
            assert got == want and got[0]["reason"] == "compiler-message", (got, want)
        source.write_text('x: int = "bad"\n')
        failed = run("check", "--timings-detail", expected=1)
        assert any(e.get("phase") == "typecheck" and e["count"] > 0 for e in failed), failed
        assert not any(e.get("phase") in ("ownership", "lower", "codegen") for e in failed)
        assert sorted(p.name for p in root.iterdir()) == ["lib.tg", "main.tg"]


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
    print("PASS source-only analysis")
