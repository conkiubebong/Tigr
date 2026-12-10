"""Prepare target-specific Tigr compiler inputs for a named release executable."""

import argparse
from pathlib import Path
import shutil


def main() -> None:
    """Write the compiler entry and its native filename check into scratch."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    packaging = Path(__file__).resolve().parent
    cli = packaging.parents[1] / "cli"
    original = (cli / "daomai.tg").read_text(encoding="utf-8")
    import_line = "from daomai_driver import tigrc_entry"
    entry_line = "sys.exit(tigrc_entry(sys.argv))"
    if original.count(import_line) != 1 or original.count(entry_line) != 1:
        parser.error("DaoMai entry changed; verify the release entry before staging")
    driver = original.replace(import_line, import_line + "\nfrom release_name import release_name_valid")
    driver = driver.replace(
        entry_line,
        'if not release_name_valid():\n'
        '    eprint("Use daomai.exe on Windows or daomai on POSIX.")\n'
        '    sys.exit(2)\n'
        + entry_line,
    )
    posix = (packaging / "release-name-posix.tg.in").read_text(encoding="utf-8")
    targets = {
        "windows-x64": None,
        "linux-x64": "libc.so.6",
        "macos-x64": "libSystem.B.dylib",
        "macos-arm64": "libSystem.B.dylib",
        "android-arm64": "libc.so",
        "android-armv7": "libc.so",
    }
    for target, libc in targets.items():
        root = args.output / target
        root.mkdir(parents=True, exist_ok=True)
        if libc is None:
            guard = (packaging / "release-name-windows.tg").read_text(encoding="utf-8")
        else:
            host = "macos" if target.startswith("macos-") else "linux"
            if target == "linux-x64":
                host = "linux-x64"
            image = (packaging / f"release-image-{host}.tg.in").read_text(encoding="utf-8")
            abi = "x64" if target.endswith("-x64") else "arm"
            compare = (packaging / f"release-compare-{abi}.tg.in").read_text(encoding="utf-8")
            guard = posix.replace("@IMAGE_PATH@", image).replace("@COMPARE@", compare).replace("@LIBC@", libc)
            if abi == "x64":
                guard = guard.replace("usize", "int")
        for module in cli.glob("*.tg"):
            if module.name != "daomai.tg":
                shutil.copyfile(module, root / module.name)
        if target == "windows-x64":
            (root / "install_list_files.tg").write_text(
                "import fs\n\n"
                "def install_text_files(folder: str) -> list[str]:\n"
                "    return fs.list_dir(folder)\n",
                encoding="utf-8",
            )
        (root / "tigrc.tg").write_text(driver, encoding="utf-8")
        (root / "release_name.tg").write_text(guard, encoding="utf-8")


if __name__ == "__main__":
    main()
