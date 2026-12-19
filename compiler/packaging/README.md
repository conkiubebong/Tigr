# Self-hosted release packaging

## Building a release

Pushing a tag `vX.Y.Z` that matches `DAOMAI_VERSION` runs the [release workflow](../../.github/workflows/release.yml): it builds every host from that revision, tests the Windows, Linux and macOS packages, and publishes a pre-release. Test the Android archives on a device with `smoke.sh`, then mark the release latest. Run the workflow manually for the same build and tests without publishing.

To build the same assets locally on Windows:

```sh
daomai build compiler/packaging/build_release.tg --path compiler/packaging --path compiler/rt --path vendor/tigr_bytesutil --path vendor/tigr_checksums --path vendor/tigr_sha256 -o build_release.exe
build_release.exe --seed daomai.exe --output <empty-dir> --makensis makensis.exe
```

The tool needs Git, and NSIS for the installer. `--rev` selects the revision (default `HEAD`) and `--git` the Git program. The assets are written to `<empty-dir>/out`.

## What it does

| Module | Work |
| --- | --- |
| [build_release.tg](build_release.tg) | Exports the revision, self-builds it, builds the six compilers, assembles the packages, the installer, the source archives and `SHA256SUMS`. |
| [release_stage.tg](release_stage.tg) | Generates the guarded `main.tg` compiler entry of each target. Release executables are named `daomai.exe` on Windows and `daomai` elsewhere; source builds use `compiler/main.tg` and the user-facing `cli/daomai.tg` wrapper remains compatible. |
| [release_icon.tg](release_icon.tg) | Attaches `compiler.ico` to the Windows compiler. |
| [release_xz.tg](release_xz.tg) | Writes the `.tar.xz` source archive. Its output is about a tenth larger than `xz -9`. |
| [release_host.tg](release_host.tg) | The Windows file and process calls. |

Git writes the ZIP and `.tar.gz` archives, which records the execute bit of the POSIX command. The installer payload also holds `windows/user-path.ps1` and the NSIS notice in `LICENSES/NSIS-COPYING.txt`, and the uninstaller lists the payload files and directories explicitly.

Verify the archives after extraction on their target systems. Run a source
file, build it and run the result. A renamed compiler must report the
expected name and exit with status 2. On Windows, exercise installation,
optional user PATH registration, upgrade and uninstall. Verify the
published assets against the release SHA-256 list.
