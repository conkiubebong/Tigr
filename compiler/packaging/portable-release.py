"""Assemble portable self-hosted distributions from compiled release images."""

import argparse
from pathlib import Path
import shutil
import tarfile
import zipfile


def portable_mode(member: tarfile.TarInfo) -> tarfile.TarInfo:
    """Set POSIX archive permissions even on a Windows packaging host."""
    member.mode = 0o755 if member.isdir() or member.name.endswith("/daomai") else 0o644
    return member


def main() -> None:
    """Package the runtime modules, command, branding and legal notices."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("version")
    parser.add_argument("targets", nargs="+")
    args = parser.parse_args()
    source = Path(__file__).resolve().parents[2]
    args.output.mkdir(parents=True, exist_ok=True)

    for target in args.targets:
        command = "daomai.exe" if target == "windows-x64" else "daomai"
        label = f"tigr-v{args.version}-{target}"
        stage = args.output / label
        stage.mkdir()
        shutil.copyfile(args.images / target / command, stage / command)
        (stage / command).chmod(0o755)
        (stage / "VERSION").write_text(args.version + "\n", encoding="utf-8")
        shutil.copytree(source / "LICENSES", stage / "LICENSES")
        runtime = stage / "rt"
        runtime.mkdir()
        for module in (source / "compiler" / "rt").glob("*.tg"):
            shutil.copyfile(module, runtime / module.name)
        branding = stage / "branding"
        branding.mkdir()
        shutil.copyfile(source / "assets/branding/logo.png", branding / "logo.png")
        if target.startswith("macos-"):
            shutil.copyfile(source / "assets/branding/compiler.icns", branding / "compiler.icns")
        if target == "windows-x64":
            shutil.copyfile(source / "assets/branding/compiler.ico", branding / "compiler.ico")
        (stage / "README.md").write_text(
            f"# Tigr {args.version} for {target}\n\n"
            f"Extract the entire archive and run `{command} target list` from its directory. "
            "Keep the executable's filename and the sibling `rt` directory. "
            "Use `daomai build app.tg --path <extracted-directory>` to make the runtime "
            "search path explicit when building from another directory.\n",
            encoding="utf-8",
        )
        if target == "windows-x64":
            with zipfile.ZipFile(args.output / f"{label}-embeddable.zip", "w", zipfile.ZIP_DEFLATED) as archive:
                for path in sorted(stage.rglob("*")):
                    if path.is_file():
                        archive.write(path, path.relative_to(stage).as_posix())
        else:
            with tarfile.open(args.output / f"{label}.tar.gz", "w:gz") as archive:
                archive.add(stage, arcname=label, filter=portable_mode)


if __name__ == "__main__":
    main()
