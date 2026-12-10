"""Verify source package imports and registry-installed modules via the native CLI."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile


def write(path: Path, contents: str) -> None:
    """Write a UTF-8 source or fixture file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(contents, encoding="utf-8")


def run(directory: Path, *args: str | Path) -> subprocess.CompletedProcess[str]:
    """Capture the output and status of a CLI operation."""
    return subprocess.run(args, cwd=directory, capture_output=True, text=True, check=False)


def expect(result: subprocess.CompletedProcess[str], output: str = "") -> None:
    """Check a successful invocation and any expected stdout."""
    assert result.returncode == 0, result.stderr + result.stdout
    if output:
        assert result.stdout.strip() == output, result.stdout


def verify(compiler: Path, scratch: Path) -> None:
    """Exercise both execution paths without using the source checkout as cwd."""
    project = scratch / "project"
    source = project / "src"
    external = scratch / "external"
    external.mkdir()
    write(source / "local_pkg/__init__.tg", "from .codec import value\n")
    write(source / "local_pkg/codec/__init__.tg", "def value() -> int:\n    return 11\n")
    write(source / "local_app.tg", "import local_pkg as pkg\nprint(pkg.value())\n")
    expect(run(external, compiler, "run", source / "local_app.tg"), "11")
    write(source / "local_app.tg", "import local_pkg.codec as codec\nprint(codec.value())\n")
    expect(run(external, compiler, "run", source / "local_app.tg"), "11")
    write(source / "local_pkg.tg", "def value() -> int:\n    return 17\n")
    write(source / "local_app.tg", "import local_pkg as pkg\nprint(pkg.value())\n")
    expect(run(external, compiler, "run", source / "local_app.tg"), "17")

    write(project / "modules/unpacked.tg", "def value() -> int:\n    return 19\n")
    write(source / "unpacked_app.tg", "import unpacked\nprint(unpacked.value())\n")
    expect(run(external, compiler, "run", source / "unpacked_app.tg"), "19")
    assert not (project / "tigr.toml").exists()
    assert not (project / "tigr.lock").exists()

    archive_path = scratch / "tigr-example.zip"
    with ZipFile(archive_path, "w") as archive:
        archive.writestr("installed_pkg/__init__.tg", "from .codec import value\n")
        archive.writestr("installed_pkg/codec.tg", "def value() -> int:\n    return 23\n")
    with ZipFile(archive_path) as archive:
        archive.extractall(project / "modules/tigr-example")
    write(
        project / "tigr.lock",
        '[[package]]\nname = "tigr-example"\nversion = "v1"\n'
        'url = "file:///tigr-example.zip"\nsha256 = "fixture"\n',
    )
    app = source / "app.tg"
    write(app, "from installed_pkg import value\nprint(value())\n")
    expect(run(external, compiler, "run", app), "23")
    expect(run(source, compiler, "run", "../src/app.tg"), "23")
    executable = scratch / "app.exe" if compiler.suffix == ".exe" else scratch / "app"
    expect(run(external, compiler, "build", app, "-o", executable))
    expect(run(external, executable), "23")
    (source / "Tigr-Graph").mkdir()
    expect(run(external, compiler, "graph", app))
    assert (source / "Tigr-Graph/graph.md").is_file()

    registry_lock = project / "tigr.lock"
    lock_contents = registry_lock.read_bytes()
    manifest = project / "tigr.toml"
    write(
        manifest,
        '[package]\nname = "import-app"\nversion = "0.1.0"\n'
        '[[bin]]\nname = "app"\npath = "src/app.tg"\n',
    )
    expect(run(external, compiler, "run", "--manifest-path", manifest), "23")
    assert registry_lock.read_bytes() == lock_contents
    expect(run(external, compiler, "run", "--manifest-path", manifest, "--locked"), "23")
    registry_lock.replace(project / "tigr.modules.lock")
    write(registry_lock, '{"format":1,"manifests":[]}\n')
    expect(run(external, compiler, "run", app), "23")

    # Existing local and explicit module paths take precedence over installed roots.
    override = scratch / "override"
    write(override / "installed_pkg.tg", "def value() -> int:\n    return 31\n")
    expect(run(external, compiler, "run", "--path", override, app), "31")
    write(source / "installed_pkg.tg", "def value() -> int:\n    return 41\n")
    expect(run(external, compiler, "run", "--path", override, app), "41")

    nested = source / "nested"
    write(nested / "tigr.toml", "[package]\n")
    write(nested / "app.tg", "import installed_pkg\n")
    inaccessible = run(external, compiler, "run", nested / "app.tg")
    assert inaccessible.returncode != 0
    assert "not found" in inaccessible.stdout + inaccessible.stderr


def main() -> None:
    """Run the registry and package import gate in a disposable directory."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--scratch", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="package-import-", dir=args.scratch) as folder:
        verify(args.compiler.resolve(), Path(folder).resolve())
    print("PASS package initializers, installed imports, lookup precedence and project isolation")


if __name__ == "__main__":
    main()
