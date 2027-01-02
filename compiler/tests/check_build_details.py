# SPDX-License-Identifier: MIT OR Apache-2.0
"""Exercise opt-in native timing events with a private, writable installation."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def check(driver):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        exe = Path(shutil.copy2(driver, root))
        (root / "main.tg").write_text("from terms import value\nprint(value())\n")
        terms = root / "terms.tg"
        terms.write_text("def value() -> int:\n    return 1\n")
        out = root / ("app.exe" if os.name == "nt" else "app")

        def build(*flags, reads=1):
            log = subprocess.check_output(
                [exe, "build", "main.tg", "-o", out, "--message-format=json",
                 "--timings-detail", *flags], cwd=root, text=True, timeout=60)
            events = [json.loads(line) for line in log.splitlines()]
            assert events[-1] == {"reason": "build-finished", "success": True}, events
            details = [e for e in events if e["reason"] == "build-detail"]
            assert sum(e["phase"] == "compiler-read" for e in details) == reads, details
            assert all(e["elapsed_ms"] is None or e["elapsed_ms"] >= 0 for e in details)
            result = {e["phase"]: e for e in details}
            assert len(result) == len(details), details
            if reads:
                assert result["compiler-read"]["bytes"] == exe.stat().st_size
                assert result["compiler-hash"]["bytes"] == exe.stat().st_size
            return result

        first = build("--incremental")
        assert first["mir-cache"]["status"] == "absent"
        assert first["image-cache"]["status"] == "absent"
        assert first["typecheck"]["count"] >= 1
        assert "ownership" in first and "lower" in first
        original = out.read_bytes()
        plain = subprocess.check_output(
            [exe, "build", "main.tg", "-o", out, "--timings", "--no-cache", "--message-format=json"],
            cwd=root, text=True, timeout=60)
        events = [json.loads(line) for line in plain.splitlines()]
        assert [e["reason"] for e in events] == ["build-timing"] * 3 + ["compiler-artifact", "build-finished"]
        assert [e["phase"] for e in events[:3]] == ["frontend", "codegen", "write"]
        assert out.read_bytes() == original
        repeat = build("--incremental")
        assert repeat["mir-cache"]["status"] == repeat["image-cache"]["status"] == "hit"
        assert repeat["mir-cache"]["count"] >= 2
        assert not {"typecheck", "ownership", "lower"} & repeat.keys()
        assert repeat["mir-decode"]["status"] == "skipped"
        sidecar = root / (out.name + ".daomai-cache")
        stamp = sidecar.read_bytes()
        key, digest, receipt = stamp.splitlines()
        assert len(key) == len(digest) == 32 and len(receipt) == 64
        # The fast path requires the whole authenticated stamp. A legacy
        # stamp still works after decoding and confirming the exact MIR.
        for changed in (stamp[:66], stamp[:66] + b"0" * 64 + b"\n"):
            sidecar.write_bytes(changed)
            fallback = build("--incremental")
            assert fallback["mir-decode"]["status"] == "ran"
            assert fallback["image-cache"]["status"] == "hit"
        sidecar.write_bytes(b"0" * 32 + stamp[32:])
        assert build("--incremental")["image-cache"]["status"] == "key"
        emit = build("--incremental", "--emit-mir", "trace.mir")
        assert emit["mir-decode"]["status"] == "ran"
        assert (root / "trace.mir").stat().st_size > 0
        for profile in ("--release", "--debug"):
            selected = build("--incremental", profile)
            if profile == "--debug":
                assert selected["image-cache"]["status"] == "key"
                assert selected["mir-decode"]["status"] == "ran"
        build("--incremental")
        out.unlink()
        assert build("--incremental")["image-cache"]["status"] == "absent"
        assert out.read_bytes() == original
        sidecar.write_bytes(b"previous-format\n" + sidecar.read_bytes().splitlines()[1] + b"\n")
        assert build("--incremental")["image-cache"]["status"] == "key"
        terms.write_text("def value() -> int:\n    return 2\n")
        edit = build("--incremental")
        assert edit["mir-cache"]["status"] == "dependency"
        assert edit["image-cache"]["status"] == "key"
        assert out.read_bytes() != original
        out.write_bytes(b"broken")
        assert build("--incremental")["image-cache"]["status"] == "contents"
        entry, = (root / "__tgcache__").glob("*.mir")
        data = entry.read_bytes()
        entry.write_bytes(data[:-1] + b"?")
        assert build("--incremental")["mir-cache"]["status"] == "authentication"
        assert build("--incremental", "--no-cache")["mir-cache"]["status"] == "disabled"
        forced = build("--no-cache", reads=0)
        assert forced["mir-cache"]["status"] == forced["image-cache"]["status"] == "disabled"
        (root / "cache.key").write_bytes(b"")
        assert build(reads=0)["mir-cache"]["status"] == "no-secret"

        # All products (including workers) use the parent's one identity.
        (root / "cache.key").unlink()
        (root / "tigr.toml").write_text('[workspace]\nmembers = ["one", "two"]\n')
        for name in ("one", "two"):
            folder = root / name
            folder.mkdir()
            (folder / "main.tg").write_text("def T() -> int:\n    return 42\n\nprint(T())\n")
            (folder / "tigr.toml").write_text(
                f'[package]\nname = "{name}"\nversion = "0.1.0"\n[[bin]]\nname = "app"\npath = "main.tg"\n')
        args = [exe, "build", "--workspace", "--message-format=json", "--target-dir", root]
        for jobs in ("1", "2"):
            log = subprocess.check_output([*args, "--jobs", jobs, "--timings-detail", "--incremental"],
                                          cwd=root, text=True, timeout=60)
            events = [json.loads(line) for line in log.splitlines()]
            assert sum(e.get("phase") == "compiler-read" for e in events) == 1, events
            assert sum(e.get("phase") == "mir-cache" for e in events) == 2, events
        log = subprocess.check_output([*args, "--jobs=2", "--trace-ownership-site", "T"],
                                      cwd=root, text=True, timeout=60)
        assert "build-detail" not in log, log


def check_search_only_directory(driver):
    """A negative lookup must inspect the candidate even if its parent cannot be listed."""
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        exe = Path(shutil.copy2(driver, root))
        (root / "main.tg").write_text("from lib import value\nprint(value())\n")
        first, fallback = root / "first", root / "fallback"
        first.mkdir()
        fallback.mkdir()
        (fallback / "lib.tg").write_text("def value() -> int:\n    return 1\n")
        args = [exe, "build", "main.tg", "--path", "first", "--path", "fallback",
                "--message-format=json", "-o", "app"]
        subprocess.run([*args, "--incremental"], cwd=root, check=True, capture_output=True, timeout=60)
        (first / "lib.tg").write_text('def value() -> int:\n    return "bad"\n')
        try:
            first.chmod(0o111)
            fresh, repeat = [subprocess.run([*args, mode], cwd=root, capture_output=True, timeout=60)
                             for mode in ("--no-cache", "--incremental")]
            assert fresh.returncode == repeat.returncode == 1, (fresh, repeat)
            assert fresh.stdout == repeat.stdout and not fresh.stderr and not repeat.stderr
        finally:
            first.chmod(0o700)


if __name__ == "__main__":
    compiler = Path(sys.argv[1]).resolve()
    check(compiler)
    if os.name == "posix":
        check_search_only_directory(compiler)
    print("PASS native build details")
