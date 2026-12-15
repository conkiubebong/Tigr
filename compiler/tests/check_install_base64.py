"""Install the actual GitHub Base64 release and exercise both execution paths."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


PACKAGE_URL = re.compile(rb'(?m)^url = "[^"]+"')


def run(directory: Path, *args: str | Path) -> str:
    """Run a CLI command and return its trimmed output on success."""
    result = subprocess.run(args, cwd=directory, text=True, capture_output=True, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    return result.stdout.strip()


def check_restored_lock(
    project: Path, compiler: Path, package: str, version: str, original: bytes
) -> None:
    """A fresh checkout may have a lock and no extracted copy of its packages."""
    pinned = f"{package}-{version[1:]}"
    alternate = (
        f'url = "https://github.com/conkiubebong/{package}/releases/download/'
        f'{version}/{package}-{version}.zip?download=1"'
    ).encode()
    alternate_lock, changed = PACKAGE_URL.subn(alternate, original)
    assert changed == 1 and alternate_lock != original
    stale_lock, changed = re.subn(
        rb'(?m)^sha256 = "[0-9a-f]{64}"',
        b'sha256 = "' + b"0" * 64 + b'"',
        alternate_lock,
    )
    assert changed == 1 and stale_lock != alternate_lock
    for name, source in (
        ("relocated-asset", alternate_lock),
        ("duplicate-package", alternate_lock + original),
        ("changed-digest", stale_lock),
    ):
        restored = project / name
        restored.mkdir()
        lock = restored / "tigr.modules.lock"
        lock.write_bytes(source)
        assert run(restored, compiler, "install", "-y", pinned).startswith("Installed ")
        saved = lock.read_bytes()
        assert saved.count(b"[[package]]") == 1, saved
        if name == "changed-digest":
            assert PACKAGE_URL.sub(b"", saved).strip() == PACKAGE_URL.sub(b"", original).strip()
        elif name == "duplicate-package":
            assert saved.strip() == alternate_lock.strip()
        else:
            assert saved == alternate_lock
        assert not (restored / "modules-replaced").exists()


def main() -> None:
    """Use a disposable project and the calling user's optional GitHub authentication."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--scratch", required=True, type=Path)
    args = parser.parse_args()
    compiler = args.compiler.resolve()
    with TemporaryDirectory(prefix="daomai-install-", dir=args.scratch) as folder:
        project = Path(folder).resolve()
        usage = run(project, compiler, "install", "--help")
        assert "daomai install" in usage
        invalid = subprocess.run(
            [compiler, "install", "../tigr-base64"], cwd=project,
            text=True, capture_output=True, check=False,
        )
        assert invalid.returncode == 2
        installed = run(project, compiler, "install", "tigr-base64")
        action, package, version = installed.split()
        assert action == "Installed" and package in {"tigr_base64", "tigr-base64"}, installed
        module = project / "modules" / package
        assert (module / "base64.tg").is_file() or (module / "base64/__init__.tg").is_file()
        assert (project / "tigr.modules.lock").is_file()
        entry = project / "app.tg"
        entry.write_text(
            "import base64\nprint(base64.b64_encode([84, 105, 103, 114]))\n",
            encoding="utf-8",
        )
        assert run(project, compiler, "run", entry) == "VGlncg=="
        output = project / ("app.exe" if compiler.suffix == ".exe" else "app")
        run(project, compiler, "build", entry, "-o", output)
        assert run(project, output) == "VGlncg=="
        assert run(project, compiler, "install", "tigr-base64").endswith("already installed")
        lock = project / "tigr.modules.lock"
        original_lock = lock.read_bytes()
        assert version.startswith("v")
        digest = re.search(rb'sha256 = "([0-9a-f]{64})"', original_lock)[1]
        installed_id = sha256(version.encode() + b"\n" + digest).hexdigest()
        assert (module / f".tigr-installed-{installed_id}").is_dir()
        pinned = f"{package}-{version[1:]}"
        # An independently changed lock must not make the extracted package look current.
        changed_lock, changed = re.subn(rb'sha256 = "[0-9a-f]{64}"', b'sha256 = "' + b"0" * 64 + b'"', original_lock)
        assert changed == 1 and changed_lock != original_lock
        lock.write_bytes(changed_lock)
        mismatch = subprocess.run(
            [compiler, "install", pinned], cwd=project, text=True, capture_output=True, check=False,
        )
        assert mismatch.returncode == 1, mismatch.stdout + mismatch.stderr
        assert "cannot be confirmed" in mismatch.stderr
        assert run(project, compiler, "install", "-n", pinned).startswith("Kept the existing ")
        assert lock.read_bytes() == changed_lock
        repaired = run(project, compiler, "install", "-y", pinned)
        assert f"Installed {package} {version}" in repaired, repaired
        assert PACKAGE_URL.sub(b"", lock.read_bytes()).strip() == PACKAGE_URL.sub(
            b"", original_lock
        ).strip()
        assert len(list((project / "modules-replaced").glob(f"{package}-*"))) == 1
        assert run(project, compiler, "install", "-y", pinned).endswith("already installed")
        check_restored_lock(project, compiler, package, version, original_lock)
        assert not (project / "tigr.toml").exists()
        assert not list((project / "modules").glob(".*"))
    print("PASS GitHub ZIP installation, lock restoration and repair, repeat install, VM import and native build")


if __name__ == "__main__":
    main()
