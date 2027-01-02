# SPDX-License-Identifier: MIT OR Apache-2.0
"""Check the macOS bootstrap's full-file compiler identity against hashlib."""
import hashlib
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile


def check(driver: Path, target: str) -> None:
    compiler = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        source = root / "probe.tg"
        source.write_text(
            'import sys\n#if feature("macos-compiler-sha256")\n'
            'from native.macos.compiler_image import macos_compiler_digest\n'
            'print(macos_compiler_digest(sys.argv[1]))\n'
            '#else\nprint("missing macOS bootstrap feature")\n#endif\n',
            encoding="utf-8",
        )
        probe = root / "probe"
        subprocess.run(
            [driver, "__bootstrap-" + target, "--host-compiler", f"--path={compiler}",
             f"--path={compiler}/native", f"--path={compiler}/runtime", source, probe],
            cwd=root, check=True, timeout=60,
        )

        def identity(path: Path) -> str:
            return subprocess.check_output([probe, path], cwd=root, text=True, timeout=15).strip()

        image = root / "ảnh thử"
        assert identity(image) == ""  # open failed
        assert identity(root) == ""  # read failed
        for size in (0, 1, 55, 56, 63, 64, 65, 262143, 262144, 262145, 524288, 524289):
            data = (bytes(range(256)) * (size // 256 + 1))[:size]
            image.write_bytes(data)
            assert identity(image) == "sha256:" + hashlib.sha256(data).hexdigest(), size
            if size:
                stamp = image.stat().st_mtime_ns
                changed = data[:-1] + bytes([data[-1] ^ 1])
                image.write_bytes(changed)
                os.utime(image, ns=(stamp, stamp))
                assert identity(image) == "sha256:" + hashlib.sha256(changed).hexdigest(), size
        assert identity(driver) == "sha256:" + hashlib.sha256(driver.read_bytes()).hexdigest()


if __name__ == "__main__":
    host = "macos-arm64" if platform.machine() == "arm64" else "macos-x64"
    check(Path(sys.argv[1]).resolve(), sys.argv[2] if len(sys.argv) > 2 else host)
    print("PASS macOS compiler image identity")
