# Self-hosted compiler

Build the canonical compiler entrypoint with an existing DaoMai compiler. The [build instructions](../docs/self-hosting.md) list the required source paths and show how to verify the resulting compiler.

`main.tg` is the only source file at the top of this folder. Everything else is a package, imported the way Python packages are: `from mir.lowering.expr import *`, with `compiler` on the search path.

| Path | Role |
| --- | --- |
| `main.tg` | Compiler entrypoint: dispatches the command line to the CLI driver |
| `ast/` | Syntax tree model, kinds and dump |
| `lexer/` | Tokens, keywords, literals and text helpers |
| `parser/` | Parser for declarations, statements, expressions and patterns |
| `source/` | Source features, source map and diagnostics |
| `loader/` | Module search, names, paths and the standard module registry |
| `typeck/` | Type model and type checker |
| `ownership/` | Ownership and lifetime analysis |
| `mir/` | MIR model, passes and `mir/lowering/` |
| `ffi/` | Foreign function ABI, types, checks and lowering |
| `graph/` | Dependency graph extraction and storage |
| `pipeline/` | Compilation driver, configuration and the `pipeline/pipeline.tg` front-end facade |
| `interp/` | VM used by `daomai run --interpret`, and by `daomai run` on hosts other than Windows x64 (`interp/ffi/`, `interp/opcode/`) |
| `native/` | Machine code generation: `x64/`, `arm64/`, `armv7/`, `riscv/`, `win/`, `linux/`, `macos/`, `ssa/`, `build/` |
| `wasm/` | WebAssembly back end, browser host and demos |
| `runtime/` | Runtime library: the standard modules that compiled programs import (`fs`, `json`, `time`, ...) |
| `modules/` | Git submodules, each tracking `main` of its own repository: `tigr_pe`, `tigr_bytesutil`, `tigr_sha256`, `tigr_checksums` and `tigr_daomaiui`. Run `git submodule update --init` after cloning. The `bump-modules` workflow moves the pinned commits to the newest `main` once the compiler still builds |
| `packaging/` | Release staging and packaging |
| `tools/` | Developer tools |
| `tests/` | Compiler, package import and platform regression checks |

Search paths for a self-build: `cli`, `compiler`, `compiler/native`, `compiler/runtime`, and `compiler/modules/tigr_pe`, `tigr_bytesutil`, `tigr_sha256`, `tigr_checksums`. `native/` stays on the path for the `__rt_*` host files that `cli/` imports by name.

Compiler source consumers import the facade with `from pipeline.pipeline import ...`. Update imports and direct file references that still use `pipeline.core` or `compiler/pipeline/core.tg`.
