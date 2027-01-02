# Building the self-hosted compiler

Run these commands from a Git checkout on macOS (Apple Silicon or Intel),
Linux x64 or Windows x64 (Git Bash). Use a native shell on macOS. The
[helper](../compiler/packaging/self_host.sh) uses Bash, Git, curl, SHA-256
tools and tar. On Windows it uses the tar.exe supplied with Windows to extract the seed ZIP.

```sh
git clone https://github.com/conkiubebong/Tigr.git
cd Tigr
# Check out the desired revision before initializing its four compiler modules.
git submodule update --init -- compiler/modules/tigr_pe compiler/modules/tigr_bytesutil \
  compiler/modules/tigr_sha256 compiler/modules/tigr_checksums
bash compiler/packaging/self_host.sh self-build
```

Choose a **new** output directory for each run. The helper checks the
submodule commits against the Git revision, selects the host archive from
[seed.SHA256SUMS](../compiler/packaging/seed.SHA256SUMS), and verifies both
the published checksum and the downloaded bytes before extraction. To use a
trusted local compiler instead, pass its executable path. This skips the
download and the archive checks.

```sh
bash compiler/packaging/self_host.sh --seed /path/to/daomai other-build
```

The helper prints the source revision, module pins, seed version and SHA-256
of each compiler. The seed builds stage1, stage1 builds stage2, and stage2
builds stage3. A seed from an earlier revision can produce a different
stage1. The helper requires byte-identical stage2 and stage3, then checks
that the interpreter and a release executable both print `2.0` for the
average of `1.5` and `2.5`.

Use `./self-build/stage3 --version` and `./self-build/stage3 target list`
(add `.exe` on Windows). Direct builds report `Build commit: working-tree`
and `Build source: dirty`. Include `--path /absolute/path/to/Tigr/compiler/runtime`
when running or building programs away from the source tree.

## Building one stage by hand

The compiler entry is `compiler/main.tg`. The `cli/daomai.tg` wrapper remains
available. From the same checkout, put an existing `daomai` on PATH and use a
different output path from the seed.

On **macOS**, select the host compiler as in
[build_release.tg](../compiler/packaging/build_release.tg). On Intel use
`__bootstrap-macos-x64`. The internal bootstrap command accepts
`--path=DIR` and positional source and output paths. `--host-compiler`
enables `portable-host-interp`, which excludes Windows-only in-memory
execution.

```sh
daomai __bootstrap-macos-arm64 --host-compiler \
  --path=cli --path=compiler --path=compiler/native --path=compiler/runtime \
  --path=compiler/modules/tigr_pe --path=compiler/modules/tigr_bytesutil \
  --path=compiler/modules/tigr_sha256 --path=compiler/modules/tigr_checksums \
  compiler/main.tg stage1
```

On **Linux x64** or **Windows x64** (use `-o stage1.exe` on Windows):

```sh
daomai build compiler/main.tg --path cli --path compiler --path compiler/native \
  --path compiler/runtime --path compiler/modules/tigr_pe \
  --path compiler/modules/tigr_bytesutil --path compiler/modules/tigr_sha256 \
  --path compiler/modules/tigr_checksums --no-cache -o stage1
```

For [release packaging](../compiler/packaging/README.md) initialize **all**
submodules with `git submodule update --init --recursive`. The packager
stamps the source commit and names the executable `daomai.exe` on Windows
and `daomai` elsewhere. See the [naming policy](../LICENSES/TRADEMARKS.md)
and [third-party notices](../LICENSES/THIRD_PARTY.md).
