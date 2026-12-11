# Self-hosted release packaging

## Building a release

Pushing a tag `vX.Y.Z` that matches `DAOMAI_VERSION` runs the [release workflow](../../.github/workflows/release.yml): it builds every host from that revision, tests the Windows, Linux and macOS packages, and publishes a pre-release. Test the Android archives on a device with `smoke.sh`, then mark the release latest. Run the workflow manually for the same build and tests without publishing.

To build the same assets locally on Windows:

```sh
python compiler/packaging/build-release.py --seed daomai.exe --output <empty-dir> --makensis makensis.exe
```

## Individual steps

Run `stage-release.py` from a build host to generate a guarded compiler entry
and its CLI modules for each target. Build the staged `tigrc.tg` with the existing self-hosted
compiler and its usual source search paths. Name the outputs `daomai.exe` on
Windows and `daomai` on Linux, macOS and Android. Developer builds can
continue to use the main entry in the parent directory.

Run `portable-release.py <compiled-images> <output> <version> <targets…>`
to assemble the portable distributions. On Windows, first run
`windows/embed-icon.py` on a copy of the compiler with the project's
`compiler.ico`. The installer payload also includes `windows/user-path.ps1`
and the NSIS distribution's `COPYING` in `LICENSES/NSIS-COPYING.txt`.
Build the installer with NSIS using its `PAYLOAD`, `OUTPUT`,
`RELEASE_VERSION` and `REMOVE_FILES` definitions. The uninstall include
must list the payload files and directories explicitly.

Verify the archives after extraction on their target systems. Run a source
file, build it and run the result. A renamed compiler must report the
expected name and exit with status 2. On Windows, exercise installation,
optional user PATH registration, upgrade and uninstall. Verify the
published assets against the release SHA-256 list.
