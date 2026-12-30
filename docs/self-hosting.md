# Building the self-hosted compiler

Use an existing self-hosted `daomai` on your host. Run the following command from the repository root. The compiler entry is `compiler/main.tg`; the user-facing `cli/daomai.tg` wrapper remains available. `compiler/modules/` holds the compiler's source-level dependencies as git submodules, so clone with `git clone --recurse-submodules` or run `git submodule update --init` first.

```sh
daomai build compiler/main.tg --path cli --path compiler --path compiler/native --path compiler/runtime --path compiler/modules/tigr_pe --path compiler/modules/tigr_bytesutil --path compiler/modules/tigr_sha256 --path compiler/modules/tigr_checksums -o daomai
```

On Windows use `-o daomai.exe`. Build into a different directory if the seed compiler already occupies the output path. Check the rebuilt executable with `./daomai --version` and `./daomai target list` (on Windows, `.\daomai.exe`). Direct source builds report `Build commit: working-tree` and `Build source: dirty`. Record the Git revision and binary SHA-256 for local comparisons. The release packager stamps the full source commit into the executable.

The [release packaging instructions](../compiler/packaging/README.md) cover the release entry, Windows setup and portable archives. Official packages keep the executable named `daomai.exe` on Windows and `daomai` on other hosts. See the [naming policy](../LICENSES/TRADEMARKS.md) and [third-party notices](../LICENSES/THIRD_PARTY.md).
