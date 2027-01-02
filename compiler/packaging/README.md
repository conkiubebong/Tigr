# Self-hosted release packaging

## Building a release

Pushing a tag `vX.Y.Z` that matches `DAOMAI_VERSION` runs the [release workflow](../../.github/workflows/release.yml): it resolves the exact tag commit, builds every host from that revision, verifies the complete asset set and source archives, checks version provenance, tests the Windows, Linux and macOS packages, and publishes a pre-release. The workflow never promotes a release to latest automatically.

Before tagging, commit `docs/releases/vX.Y.Z.md` with at least one bullet in each section:

- `## Fixes` names the user-visible behavior that changed.
- `## Verification` records the checks already run and any checks still pending.
- `## Known limits` lists outstanding limits or states that none are known for this release.

The release workflow copies these notes to GitHub. Update verification on the release page after the final package checks.

## Seed and reproducibility

For new builds CI runs `bash compiler/packaging/self_host.sh --prepare-only seed`
from the checkout. This uses the same [seed pins](seed.SHA256SUMS) and module
checks as the [local self-build](../../docs/self-hosting.md). To rotate the seed,
verify all four desktop downloads against the selected upstream release's
`SHA256SUMS` and replace the four lines together in a reviewed change. The tag
comes from each filename. Testing an existing release by tag skips bootstrapping.

CI builds the packager and the release twice from the same seed and source SHA
in separate directories. Both runs use the source commit date for
`GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE` so the generated package commits
and archive timestamps are stable. Logs show compiler and asset hashes. CI
requires matching SHA-256 values for each portable archive and the standalone
Linux compiler. It also checks the native stage2/stage3 fixed point. Installer
and source archive hashes are logged separately, with their own smoke and
content checks. These comparisons precede any distribution signing.

## Local packaging

To build the same assets locally on Windows:

```sh
daomai build compiler/packaging/build_release.tg --path compiler/packaging --path compiler/runtime --path compiler/modules/tigr_bytesutil --path compiler/modules/tigr_checksums --path compiler/modules/tigr_sha256 -o build_release.exe
build_release.exe --seed daomai.exe --output <empty-dir> --makensis makensis.exe
```

The tool needs Git, and NSIS for the installer. `--rev` selects the revision (default
`HEAD`, resolved to its full commit) and `--git` selects the Git program. The assets
are written to `<empty-dir>/out`.

Before uploading or publishing, CI runs `verify_release_assets.sh`. It requires exactly
11 files, validates all 10 entries in `SHA256SUMS`, requires both source archives to
have the `tigr-v<VERSION>/` prefix and the expected compiler sources, and verifies the
tag/checkout commit. The Windows and POSIX smoke jobs also require `--version` to
contain the release version, the full source commit, and `clean` or `dirty` provenance.
This is an intentional release gate: a compiler that only prints a bare version must
first gain build provenance rather than being published as if it were identifiable.

The CLI keeps the compatibility line (`DaoMai <version>`) and adds `Build commit:`
and `Build source: clean|dirty`. An unstamped source build reports
`working-tree`/`dirty`; `build_release.tg` stamps the exported Git revision and
`clean` state before its self-build, so every packaged executable is traceable to
the source archive it came from. Run `compiler/tests/check_version_provenance.ps1`
for the source wiring, or pass a binary with `-Tigr` and its expected version and
commit for a runtime check.

## What it does

| Module | Work |
| --- | --- |
| [build_release.tg](build_release.tg) | Exports the revision, self-builds it, builds the six compilers, assembles the packages, the installer, the source archives and `SHA256SUMS`. |
| [release_stage.tg](release_stage.tg) | Generates the guarded `main.tg` compiler entry of each target. Release executables are named `daomai.exe` on Windows and `daomai` elsewhere; source builds use `compiler/main.tg` and the user-facing `cli/daomai.tg` wrapper remains compatible. |
| [release_icon.tg](release_icon.tg) | Attaches `compiler.ico` to the Windows compiler. |
| [release_xz.tg](release_xz.tg) | Writes the `.tar.xz` source archive. Its output is about a tenth larger than `xz -9`. |
| [release_host.tg](release_host.tg) | The Windows file and process calls. |
| [verify_release_assets.sh](verify_release_assets.sh) | Enforces the exact 11-file manifest, checksums, source archive prefix/content and source revision. |
| [verify_version_provenance.ps1](verify_version_provenance.ps1) / [`.sh`](verify_version_provenance.sh) | Requires version, full source commit and clean/dirty state in `--version`. |
| [verify_windows_package.ps1](verify_windows_package.ps1) | Checks the exact `Build commit` line and compares the ZIP and installed `runtime/` file sets and SHA-256 hashes with the selected revision. Windows smoke checks both asset digests before use and requires matching executable hashes for the installed and ZIP copies. |
| [verify_posix_package.sh](verify_posix_package.sh) | Checks Linux and macOS native architecture, the exact `Build commit` line, and the packaged `runtime/` file set and bytes against `compiler/runtime` exported from the selected revision. |
| [android_release_gate.sh](android_release_gate.sh) | Tests the exact Android archive on an ABI-matching self-hosted device. |

Git writes the ZIP and `.tar.gz` archives, which records the execute bit of the POSIX command. The installer payload also holds `windows/user-path.ps1` and the NSIS notice in `LICENSES/NSIS-COPYING.txt`, and the uninstaller lists the payload files and directories explicitly.

The Windows package builds its Web MCP bridge from the DaoMaiUI release pinned
in `tigr.modules.lock`. The packager runs `daomai install --locked` with the
compiler built from the source export, checks the lock bytes, and builds
`examples/web_mcp_project/bridge.tg`. When `--rev` selects a historical export
whose CLI predates the flag, the packager uses ordinary install and verifies
that the lock bytes still match the export afterward.

## Android gate

GitHub-hosted runners do not provide adb devices, so the tag workflow does not pretend
that Android smoke passed. To run the automatable gate, dispatch the workflow with
`android_gate=true` on repository self-hosted runners labelled `android`, and provide
one online ABI-matching serial in each of `android_arm64_serial` and
`android_armv7_serial`. The matrix calls:

```sh
bash compiler/packaging/android_release_gate.sh SERIAL dist VERSION android-arm64 SOURCE_COMMIT 36
bash compiler/packaging/android_release_gate.sh SERIAL dist VERSION android-armv7 SOURCE_COMMIT 36
```

The helper verifies the downloaded release checksums and the compiler's ELF
architecture before pushing the exact archive binary and `runtime/` tree. It checks
`--version` against the release version and full Git SHA, checks nested-list ownership
and session reset under interpreter diagnostics, and verifies a native Bionic FFI
program built on-device. Use the selected revision's lowercase SHA as
`SOURCE_COMMIT` for a local archive as well. It requires `arm64-v8a` for
`android-arm64` and `armeabi-v7a` for `android-armv7`. A device that reports both
ABIs can run both archives. Pass its serial for both inputs.
On Windows run the script with Git Bash and pass `DIST` and `SCRATCH` in `/c/...` form,
with `ADB` naming the adb program. It copies with `push-daomai` when that adb offers it;
`ADB_PUSH` overrides the copy command.

Record the two `ANDROID-RELEASE-GATE-PASS` lines before manually promoting the
pre-release to latest. Each line identifies the target, device API, ABI and
validated source commit. It also records the archive filename in `archive`, its
SHA-256 in `archive_sha256`, and the SHA-256 of the extracted executable pushed
to the device in `daomai_sha256`.

Each release must contain exactly these 11 files: the Windows installer and embeddable ZIP; Linux x64 executable and archive; macOS x64 and ARM64 archives; Android ARM64 and ARMv7 archives; gzip and xz source archives; and `SHA256SUMS` covering the other 10 files. The release workflow checks this set before publishing and again after downloading the GitHub Release.

Verify the archives after extraction on their target systems. Run a source
file, build it and run the result. A renamed compiler must report the
expected name and exit with status 2. On Windows, exercise installation,
optional user PATH registration, upgrade and uninstall. Verify the
published assets against the release SHA-256 list.

Linux smoke requires matching checksum entries for the standalone executable
and portable archive. Before executing the compiler, it compares the standalone
bytes with the archive's `daomai`, then runs smoke with the extracted executable
and its verified sibling `runtime/` directory.
