# SPDX-License-Identifier: MIT OR Apache-2.0
"""Exercise the success-only check cache in a disposable compiler installation."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def exercise(driver, root):
    exe = Path(shutil.copy2(driver, root))
    source = root / "main.tg"
    dep = root / "lib.tg"
    source.write_text("from lib import answer\nprint(answer())\n")
    good = "def answer() -> int:\n    return 123\n"
    dep.write_text(good)
    cache = root / "__tgcache__"
    entry = cache / "main.tg.check.mir"

    def run(*options, code=0):
        result = subprocess.run([exe, "check", "main.tg", "--message-format=json",
                                 "--timings-detail", *options], cwd=root, text=True,
                                capture_output=True, timeout=60)
        assert result.returncode == code and not result.stderr, (options, result)
        events = [json.loads(line) for line in result.stdout.splitlines()]
        assert events[-1] == {"reason": "build-finished", "success": code == 0}, events
        assert not any(e["reason"] in ("compiler-artifact", "build-cache-hit") for e in events)
        phases = {e["phase"]: e["status"] for e in events if e["reason"] == "build-detail"}
        assert not {"lower", "codegen", "mir-decode", "image-cache", "mir-store"} & phases.keys()
        return phases, [e for e in events if e["reason"] == "compiler-message"]

    def check(status, *args, code=0):
        phases, errors = run("--incremental", *args, code=code)
        assert phases["check-cache"] == status, (args, phases)
        if status == "hit":
            assert not {"typecheck", "ownership", "check-store"} & phases.keys(), phases
        else:
            assert phases["typecheck"] == "ran", phases
        if code:
            assert "check-store" not in phases and errors == run("--no-cache", *args, code=code)[1]
        return phases

    for args in ((), ("--incremental", "--no-cache")):
        assert "compiler-read" not in run(*args)[0]
        assert not cache.exists() and not (root / "cache.key").exists()
    # A check can fall back to full analysis. Outputless WASM builds must
    # still reject the native image cache even when only a dump is requested.
    run("--incremental", "--target", "wasm32")
    assert not cache.exists()
    dump = root / "dump.mir"
    wasm = subprocess.run([exe, "build", "main.tg", "--target", "wasm32", "--incremental",
                           "--emit-mir", dump], cwd=root, text=True, capture_output=True, timeout=60)
    assert wasm.returncode == 2 and not dump.exists(), wasm
    assert check("absent")["check-store"] == "stored"
    assert list(cache.iterdir()) == [entry]
    snapshot = entry.read_bytes()
    disabled = check("disabled", "--no-cache")
    assert "compiler-read" not in disabled and "check-store" not in disabled
    check("disabled", "--target", "android-armv7")
    # A text report still needs the complete analysis.
    cmd = [exe, "check", "main.tg", "--rt-report"]
    assert subprocess.check_output(cmd + ["--incremental"], cwd=root, timeout=60) == subprocess.check_output(
        cmd + ["--no-cache"], cwd=root, timeout=60)
    check("hit")
    assert "compiler-read" not in run()[0]
    assert entry.read_bytes() == snapshot
    # Same byte count and timestamp, different type.
    stamp = dep.stat().st_mtime_ns
    dep.write_text(good.replace("123", '"x"'))
    os.utime(dep, ns=(stamp, stamp))
    check("dependency", code=1)
    check("dependency", code=1)
    assert entry.read_bytes() == snapshot
    dep.write_text(good)
    check("hit")
    entry.write_bytes(snapshot[:-1] + bytes([snapshot[-1] ^ 1]))
    check("authentication")
    check("hit")
    entry.write_bytes(b"broken")
    check("key")
    check("hit")
    check("key", "--target", "linux-x64", "--strict")
    check("hit", "--target", "linux-x64", "--strict")
    check("key", "--target", "windows-x64", "--strict")
    check("key", "--target", "windows-x64", "--strict", "--features=other")
    check("key", "--path", "a", "--path", "b")
    check("key", "--path", "b", "--path", "a")
    if os.name == "posix":
        # Search permission can expose a new file inside an unreadable directory.
        first, last = root / "a", root / "b"
        first.mkdir()
        last.mkdir()
        dep.rename(last / dep.name)
        paths = ("--path", "a", "--path", "b")
        check("key", *paths)
        (first / dep.name).write_text(good.replace("123", '"x"'))
        try:
            first.chmod(0o111)
            check("dependency", *paths, code=1)
        finally:
            first.chmod(0o700)
    # A permissive success cannot satisfy a strict ownership check.
    source.write_text(Path(__file__).with_name("own_test_moved_in_arg.tg").read_text())
    check("key")
    check("hit")
    check("key", "--strict", code=1)
    check("hit")
    source.write_text('print(1)\n#if feature("bad")\ninvalid: int = "x"\n#endif\n')
    check("dependency")
    check("key", "--features=bad", code=1)
    check("hit")
    # Warnings cannot be replayed from a record, so every run repeats the analysis.
    source.write_text("def f(n: int) -> int:\n    if n > 0:\n        x: int = 1\n    return x\n\nprint(f(1))\n")
    for _ in range(2):
        result = subprocess.run([exe, "check", "main.tg", "--incremental"], cwd=root, text=True,
                                capture_output=True, timeout=60)
        assert result.returncode == 0 and "W0201" in result.stderr, result
    # The earlier record was left in place and matches its sources again.
    source.write_text('print(1)\n#if feature("bad")\ninvalid: int = "x"\n#endif\n')
    check("hit")
    # A successful check must never supply an empty instruction stream to a build.
    image = root / ("app.exe" if os.name == "nt" else "app")
    subprocess.run([exe, "build", "main.tg", "--incremental", "-o", image], cwd=root, check=True, timeout=60)
    assert subprocess.check_output([image], cwd=root, timeout=10).strip() == b"1"
    check("hit")
    cache.rename(root / "saved")
    cache.write_text("unavailable")
    assert check("absent")["check-store"] == "unwritable"
    assert cache.read_text() == "unavailable"
    cache.unlink()
    (root / "saved").rename(cache)
    key = root / "cache.key"
    key.write_text("invalid")
    assert "compiler-read" not in check("no-secret")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        exercise(Path(sys.argv[1]).resolve(strict=True), Path(tmp))
    print("PASS incremental analysis cache")
