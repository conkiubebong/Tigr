# Self-hosted compiler

Build the [DaoMai entry point](../cli/daomai.tg) with an existing DaoMai compiler. The [build instructions](../docs/self-hosting.md) list the required source paths and show how to verify the resulting compiler.

| Path | Role |
| --- | --- |
| `tigrc.tg` | Compatibility entry for existing build scripts |
| `pipeline/` | Module loading, parsing, type checking, ownership and lowering |
| `native/` | Native compile interface, machine code generation, executable formats and host integration |
| `interp/` | VM used by `daomai run` |
| `rt/` | Runtime source modules |
| `packaging/` | Release staging and packaging |
| `tests/` | Compiler, package import and platform regression checks |
