# tigr_checksums documentation

- [Usage](usage.md): install, imports, one-shot checksums, API reference.
- [Checksums from blocks](blocks.md): incremental updates and combining.
- [Performance](performance.md): recorded throughput and how to measure it.
- [Testing](testing.md): what the tests check and how to run them.

## Platforms

The interpreter and native builds are tested on Windows x64 and Linux x64 (native builds run under WSL Debian). Other targets have not been verified.

## Where the code is

The [module map](../MODULE_MAP.md) lists each file and its public names. [update.json](../../update.json) records each release ZIP, its SHA-256, the public imports and the dependencies.
