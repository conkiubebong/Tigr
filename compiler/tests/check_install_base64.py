"""Install the actual GitHub Base64 release and exercise both execution paths."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def run(directory: Path, *args: str | Path) -> str:
    """Run a CLI command and return its trimmed output on success."""
    result = subprocess.run(args, cwd=directory, text=True, capture_output=True, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    return result.stdout.strip()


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
        assert installed.startswith("Installed tigr-base64 "), installed
        assert (project / "modules/tigr-base64/base64.tg").is_file()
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
        assert not (project / "tigr.toml").exists()
        assert not list((project / "modules").glob(".*"))
    print("PASS GitHub ZIP installation, repeat install, VM import and native build")


if __name__ == "__main__":
    main()
