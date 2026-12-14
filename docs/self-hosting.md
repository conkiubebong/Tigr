# Building the self-hosted compiler

Use an existing self-hosted `daomai` on your host. Run the following command from the repository root. The command entry is `cli/daomai.tg`. Existing build scripts can also use the compatibility entry `compiler/tigrc.tg`. The vendor folders contain its source-level dependencies.

```sh
daomai build cli/daomai.tg --path compiler --path compiler/native --path compiler/pipeline --path compiler/interp --path compiler/wasm --path compiler/rt --path vendor/tigr_pe --path vendor/tigr_bytesutil --path vendor/tigr_sha256 --path vendor/tigr_checksums -o daomai
```

On Windows use `-o daomai.exe`. Build into a different directory if the seed compiler already occupies the output path. Check the rebuilt compiler with `daomai target list`, then use it to run and build an example.

The [release packaging instructions](../compiler/packaging/README.md) cover the release entry, Windows setup and portable archives. Official packages keep the executable named `daomai.exe` on Windows and `daomai` on other hosts. See the [naming policy](../LICENSES/TRADEMARKS.md) and [third-party notices](../LICENSES/THIRD_PARTY.md).
