"""Build every release asset of one revision with an existing DaoMai.

Runs on Windows x64 (the icon is attached with Windows APIs). All six host images are
cross-built from a clean export of the revision, by a compiler that revision built.

usage: python build-release.py --seed DAOMAI.exe --output EMPTY_DIR
           [--rev HEAD] [--tag vX.Y.Z] [--makensis makensis.exe]
"""

import argparse
import hashlib
import lzma
from pathlib import Path
import re
import shutil
import subprocess
import sys
import zipfile

SEARCH = ["compiler", "compiler/native", "compiler/pipeline", "compiler/interp", "compiler/rt",
          "vendor/tigr-pe", "vendor/tigr-bytesutil", "vendor/tigr-sha256"]
TARGETS = ["windows-x64", "linux-x64", "macos-x64", "macos-arm64", "android-arm64", "android-armv7"]


def run(*command, cwd=None) -> None:
    """Run one build step and stop at the first failure."""
    subprocess.run([str(part) for part in command], cwd=cwd, check=True)


def source_paths() -> list[str]:
    """The --path options of an ordinary compiler build."""
    return [part for folder in SEARCH for part in ("--path", folder)]


def build_images(seed: Path, source: Path, work: Path) -> Path:
    """Self-build the revision, then build the named compiler for every host."""
    boot = work / "boot"
    boot.mkdir()
    run(seed, "build", "cli/daomai.tg", *source_paths(), "-o", boot / "stage1.exe", cwd=source)
    run(boot / "stage1.exe", "build", "cli/daomai.tg", *source_paths(), "-o", boot / "stage2.exe", cwd=source)
    stage = work / "stage"
    run(sys.executable, "-B", source / "compiler/packaging/stage-release.py", stage)
    images = work / "images"
    for target in TARGETS:
        name = "daomai.exe" if target == "windows-x64" else "daomai"
        image = images / target / name
        image.parent.mkdir(parents=True)
        entry = stage / target / "tigrc.tg"
        if target.startswith(("macos-", "android-")):
            # --host-compiler leaves out the Windows-only in-memory run.
            folders = [f"--path={folder}" for folder in [stage / target, *SEARCH]]
            run(boot / "stage2.exe", f"__bootstrap-{target}", "--host-compiler", *folders, entry, image, cwd=source)
        else:
            run(boot / "stage2.exe", "build", entry, "--path", stage / target, *source_paths(),
                "--target", target, "-o", image, cwd=source)
        print("built", target, image.stat().st_size, "bytes", flush=True)
    run(sys.executable, "-B", source / "compiler/packaging/windows/embed-icon.py",
        images / "windows-x64/daomai.exe", source / "assets/branding/compiler.ico")
    return images


def build_installer(makensis: Path, source: Path, work: Path, out: Path, version: str) -> None:
    """Package the Windows folder, the PATH helper and the NSIS notice with an explicit uninstall list."""
    payload = work / "payload"
    shutil.copytree(out / f"tigr-v{version}-windows-x64", payload)
    shutil.copyfile(source / "compiler/packaging/windows/user-path.ps1", payload / "user-path.ps1")
    notice = makensis.resolve().parent / "COPYING"
    if not notice.is_file():
        notice = makensis.resolve().parent.parent / "COPYING"
    shutil.copyfile(notice, payload / "LICENSES" / "NSIS-COPYING.txt")
    files = [path for path in sorted(payload.rglob("*")) if path.is_file()]
    folders = sorted((path for path in payload.rglob("*") if path.is_dir()), key=lambda p: -len(p.parts))

    def installed(path: Path) -> str:
        return '"$INSTDIR\\' + str(path.relative_to(payload)).replace("/", "\\") + '"'

    lines = [f"Delete {installed(path)}" for path in files]
    lines += [f"RMDir {installed(path)}" for path in folders]
    lines.append('Delete "$INSTDIR\\.path-owned"')
    removal = work / "remove-files.nsh"
    removal.write_text("\n".join(lines) + "\n", encoding="utf-8")
    run(makensis, "/V2", f"/DPAYLOAD={payload}", f"/DOUTPUT={out / f'setup-tigr-v{version}.exe'}",
        f"/DRELEASE_VERSION={version}", f"/DREMOVE_FILES={removal}",
        source / "compiler/packaging/windows/setup.nsi")


def main() -> None:
    """Export the revision, build, package and write SHA256SUMS into <output>/out."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rev", default="HEAD")
    parser.add_argument("--tag", help="fail unless the revision's version is this tag")
    parser.add_argument("--makensis", type=Path, help="omit to skip the Windows installer")
    args = parser.parse_args()
    repository = Path(__file__).resolve().parents[2]
    work = args.output.resolve()
    if work.exists() and any(work.iterdir()):
        parser.error(f"output directory is not empty: {work}")
    source, out = work / "src", work / "out"
    source.mkdir(parents=True)
    out.mkdir()
    git = ["git", "-c", "core.autocrlf=false", "-C", repository, "archive"]
    git[0] = shutil.which("git") or parser.error("git is not on PATH")
    run(*git, "--format=zip", "-o", work / "src.zip", args.rev)
    with zipfile.ZipFile(work / "src.zip") as archive:
        archive.extractall(source)

    declared = re.search(r'^DAOMAI_VERSION = "(\d+\.\d+\.\d+)"', (source / "cli/tool_update.tg").read_text(
        encoding="utf-8"), re.MULTILINE)
    if not declared:
        parser.error("cli/tool_update.tg has no DAOMAI_VERSION")
    version = declared.group(1)
    if args.tag and args.tag != f"v{version}":
        parser.error(f"tag {args.tag} does not match DAOMAI_VERSION {version}")

    images = build_images(args.seed.resolve(), source, work)
    run(sys.executable, "-B", source / "compiler/packaging/portable-release.py", images, out, version, *TARGETS)
    shutil.copyfile(images / "linux-x64/daomai", out / f"daomai-v{version}-linux-x64")
    prefix = f"--prefix=tigr-v{version}/"
    run(*git, "--format=tar.gz", prefix, "-o", out / f"tigr-v{version}-source.tar.gz", args.rev)
    tar = work / "source.tar"
    run(*git, "--format=tar", prefix, "-o", tar, args.rev)
    (out / f"tigr-v{version}-source.tar.xz").write_bytes(lzma.compress(tar.read_bytes(), preset=9))
    if args.makensis:
        build_installer(args.makensis, source, work, out, version)

    # portable-release.py leaves its staging folders beside the archives.
    for folder in [path for path in out.iterdir() if path.is_dir()]:
        shutil.rmtree(folder)
    sums = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n"
                   for path in sorted(out.iterdir()) if path.name != "SHA256SUMS")
    (out / "SHA256SUMS").write_text(sums, encoding="utf-8", newline="\n")
    print(f"{len(list(out.iterdir()))} assets in {out}")


if __name__ == "__main__":
    main()
