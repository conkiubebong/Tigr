# SPDX-License-Identifier: MIT OR Apache-2.0
"""Changing only the runtime contract must invalidate a cached selection."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def check(driver, root):
    # Isolate the compiler from its packaged runtime, which would win the search.
    exe = Path(shutil.copy2(driver, root))
    suffix = ".exe" if sys.platform == "win32" else ""
    time_file = {"darwin": "time_macos.tg", "linux": "time_posix.tg", "win32": "time.tg"}[sys.platform]
    (root / "app.tg").write_text("import time\ntime.sleep(0.0)\n")
    contract = "# rt-contract: 1\n"
    for name, result in (("a", 17), ("b", 42)):
        folder = root / name / "runtime"
        folder.mkdir(parents=True)
        (folder / time_file).write_text(f"def rt_time_sleep(secs: float) -> None:\n    print({result})\n")
    (root / "b/runtime/float.tg").write_text("# No float operations needed.\n")
    (root / "b/runtime/str.tg").write_text(contract)
    marker = root / "a/runtime/str.tg"
    incompatible = "# rt-contract: 0\n"

    def build(output, flag):
        path = root / (output + suffix)
        log = subprocess.check_output(
            [exe, "build", "app.tg", "--path", "a", "--path", "b", "--timings-detail",
             "--message-format=json", flag, "-o", path], cwd=root, text=True, timeout=60)
        events = [json.loads(line) for line in log.splitlines()]
        status = {e["phase"]: e["status"] for e in events if e["reason"] == "build-detail"}
        actual = subprocess.check_output([path], cwd=root, text=True, timeout=5)
        return actual.strip(), status

    for i, (value, expected) in enumerate(((incompatible, "42"), (contract, "17"),
                                           (incompatible, "42"), (None, "42"), (contract, "17"))):
        if value is None:
            marker.unlink()
        else:
            marker.write_text(value)
        for decision in ("dependency" if i else "absent", "hit"):
            log = subprocess.check_output(
                [exe, "check", "app.tg", "--path", "a", "--path", "b", "--timings-detail",
                 "--message-format=json", "--incremental"], cwd=root, text=True, timeout=60)
            events = [json.loads(line) for line in log.splitlines()]
            assert [e["status"] for e in events if e.get("phase") == "check-cache"] == [decision], events
        clean, _ = build(f"reference-{i}", "--no-cache")
        actual, status = build("app", "--incremental")
        assert clean == expected, (i, clean, expected)
        assert actual == clean, (i, value, actual, clean, status)
        assert status["mir-cache"] == ("dependency" if i else "absent"), (i, status)
        assert (root / ("app" + suffix)).read_bytes() == (root / (f"reference-{i}" + suffix)).read_bytes()
        repeat, warm = build("app", "--incremental")
        assert repeat == clean and warm["mir-cache"] == warm["image-cache"] == "hit", (i, warm)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(sys.argv[1]).resolve(strict=True), Path(tmp))
    print("PASS runtime contract invalidation")
