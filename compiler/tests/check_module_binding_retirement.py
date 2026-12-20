"""Check Windows module binding retention after repeated native builds.

Usage: python check_module_binding_retirement.py DAOMAI BASELINE_ROOT
"""

import re
import subprocess
import sys
import tempfile
from pathlib import Path


PROBE = """
import sys
from build_reporting import BuildReporting
from compile_driver import BuildInvocation, compile_native_product

def main() -> int:
    args: list[str] = sys.argv
    invocation: BuildInvocation = BuildInvocation()
    invocation.no_cache = True
    invocation.quiet = True
    invocation.strict = True
    reporting: BuildReporting = BuildReporting()
    paths: list[str] = ["compiler", "compiler/pipeline", "compiler/rt"]
    ssa_args: list[str] = []
    for _ in range(int(args[3])):
        status: int = compile_native_product(args[1], args[2], paths, ssa_args, "windows", "windows-x64", "release", invocation, reporting)
        if status != 0:
            return status
    return 0

sys.exit(main())
"""


def run(args, root, expected=0):
    result = subprocess.run(args, cwd=root, capture_output=True)
    assert result.returncode == expected, result.stdout + result.stderr
    return result


def write_modules(scratch):
    imports = ["from typing import List"]
    for index in range(16):
        name = f"symbols_{index}"
        body = "\n\n".join(f"def value_{i}(x: int) -> int:\n    return x + {i}" for i in range(24))
        (scratch / f"{name}.tg").write_text(body + "\n", encoding="utf-8")
        imports.append(f"from {name} import value_0 as entry_{index}")
    calls = ", ".join(f"entry_{i}({i})" for i in range(16))
    main = scratch / "main.tg"
    main.write_text("\n".join(imports) + f"\nvalues: List[int] = [{calls}]\nprint(values[15])\n", encoding="utf-8")
    broken = scratch / "broken.tg"
    broken.write_text("from symbols_0 import missing\n", encoding="utf-8")
    return main, broken


def main(compiler, baseline):
    root = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory(prefix="tigr-module-bindings-") as directory:
        scratch = Path(directory)
        source, broken = write_modules(scratch)
        probe = scratch / "probe.tg"
        probe.write_text(PROBE, encoding="utf-8")
        images = []
        diagnostics = []
        slopes = []
        for version, checkout in (("before", baseline), ("after", root)):
            binary = scratch / f"{version}-probe.exe"
            args = [compiler, "build", probe, "--strict", "--release", "--no-cache", "--mem-stats-table", "-o", binary]
            for folder in (
                "cli", "compiler", "compiler/native", "compiler/pipeline", "compiler/interp",
                "compiler/wasm", "compiler/rt", "vendor/tigr_pe", "vendor/tigr_bytesutil",
                "vendor/tigr_sha256", "vendor/tigr_checksums",
            ):
                args.extend(("--path", folder))
            run(args, checkout)

            samples = []
            for builds in (1, 11):
                output = scratch / f"{version}-{builds}.exe"
                result = run([binary, source, output, str(builds)], root)
                live = re.search(rb"\blive=(\d+) peak=\d+ bytes=", result.stderr)
                requested = re.search(rb"\blive-requested=(\d+)", result.stderr)
                assert live and requested, result.stderr
                samples.append((int(live[1]), int(requested[1])))
                images.append(output.read_bytes())
                assert run([output], scratch).stdout.splitlines() == [b"15"]
            slopes.append(tuple((last - first) / 10 for first, last in zip(*samples)))

            bad_image = scratch / f"{version}-bad.exe"
            result = run([binary, broken, bad_image, "1"], root, expected=1)
            assert not bad_image.exists()
            assert b"module `symbols_0` has no top-level name `missing`" in result.stdout
            diagnostics.append(result.stdout)

        assert all(image == images[0] for image in images), "Native PE changed"
        assert diagnostics[0] == diagnostics[1], diagnostics
        blocks, requested = (before - after for before, after in zip(*slopes))
        assert blocks >= 384 and requested >= 32768, slopes
        print(f"PASS native bytes, stdout and diagnostics; saved {blocks:.0f} blocks and {requested:.0f} requested-live bytes/build")


if __name__ == "__main__":
    main(*(Path(arg).resolve(strict=True) for arg in sys.argv[1:]))
