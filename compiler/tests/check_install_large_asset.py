"""Install a published package larger than the CLI download guard."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


PACKAGE = "tigr_daomaiui"
VERSION = "v0.3.24"
EXPECTED_SHA256 = "547944bde0c8446a95d19ae4e28b290e70ee3d9116cd3aab960f010e8a9f18be"


def run(cwd: Path, compiler: Path, *args: str) -> str:
    result = subprocess.run(
        [str(compiler), *args], cwd=cwd, text=True, capture_output=True, check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    return result.stdout.strip()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--scratch", required=True, type=Path)
    args = parser.parse_args()
    compiler = args.compiler.resolve()
    with TemporaryDirectory(prefix="daomai-large-install-", dir=args.scratch) as folder:
        project = Path(folder).resolve()
        installed = run(project, compiler, "install", "-y", f"{PACKAGE}-{VERSION[1:]}")
        assert installed == f"Installed {PACKAGE} {VERSION}", installed
        lock = (project / "tigr.modules.lock").read_text(encoding="utf-8")
        digest = re.search(r'sha256 = "([0-9a-f]{64})"', lock)
        assert digest and digest.group(1) == EXPECTED_SHA256, lock
        archive = project / "modules" / PACKAGE / "daomaiui" / "__init__.tg"
        assert archive.is_file(), archive
        installed_id = sha256((VERSION + "\n" + EXPECTED_SHA256).encode()).hexdigest()
        assert (project / "modules" / PACKAGE / f".tigr-installed-{installed_id}").is_dir()
    print("PASS large GitHub release asset installation and SHA-256 verification")


if __name__ == "__main__":
    main()
