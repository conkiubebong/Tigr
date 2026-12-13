"""Check native artifact reuse and invalidation using the DaoMai CLI."""
from argparse import ArgumentParser
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    compiler = parser.parse_args().compiler.resolve()
    with TemporaryDirectory(prefix="tigr-build-cache-") as temp:
        root = Path(temp)
        output = root / ("app.exe" if os.name == "nt" else "app")
        sidecar = output.with_name(output.name + ".daomai-cache")
        app = root / "app.tg"
        dependency = root / "input.tg"
        app.write_text("from input import value\nprint(value())\n", encoding="utf-8")
        dependency.write_text("def value() -> int:\n    return 71\n", encoding="utf-8")

        def build(*flags: str, hit: bool = False, fail: bool = False) -> None:
            result = subprocess.run(
                [compiler, "build", app, "--incremental", "--message-format=json", *flags, "-o", output],
                cwd=root, capture_output=True, text=True, timeout=45,
            )
            if (result.returncode != 0) != fail:
                raise AssertionError(result.stdout + result.stderr)
            reasons = [json.loads(line)["reason"] for line in result.stdout.splitlines()]
            if ("build-cache-hit" in reasons) != hit:
                raise AssertionError(f"expected cache hit={hit}: {result.stdout}")

        def run(expected: str) -> None:
            result = subprocess.check_output([output], text=True, timeout=5)
            if result.strip() != expected:
                raise AssertionError(result)

        build("--release")
        assert sidecar.is_file()
        original = output.read_bytes(), output.stat().st_mtime_ns
        fingerprint = 0x6C62272E07BB014262B821756295C58D
        for byte in original[0]:
            fingerprint = ((fingerprint ^ byte) * 0x1000000000000000000013B) % (1 << 128)
        assert sidecar.read_text(encoding="utf-8").splitlines()[1] == f"{fingerprint:032x}"
        build("--release", hit=True)
        assert original == (output.read_bytes(), output.stat().st_mtime_ns)
        run("71")
        dependency.write_text("def value() -> int:\n    return 97\n", encoding="utf-8")
        build("--release")
        build("--release", hit=True)
        run("97")
        output.write_bytes(b"corrupt artifact")
        build("--release")
        run("97")
        build("--debug")
        build("--debug", hit=True)
        output.unlink()
        build("--debug")
        run("97")
        build("--debug", "--backend-stats")
        saved = output.read_bytes()
        dependency.write_text("def value() -> int:\n    return \"invalid\"\n", encoding="utf-8")
        build("--debug", fail=True)
        assert output.read_bytes() == saved
    print("Native artifact cache hits, dependency edits, corruption, profiles and errors: OK")


if __name__ == "__main__":
    main()
