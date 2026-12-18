# Compiler module map

This map is the refactor index for the self-hosted compiler. Keep the current
facades buildable while moving one responsibility at a time. Do not mix a
module move with a semantic or memory-management fix.

## Pipeline

| Current source | Target responsibility | Planned file(s) | Main consumers | Status |
| --- | --- | --- | --- | --- |
| `pipeline/pipeline_v2.tg` | feature flags and conditional source | `pipeline/pipeline_config.tg` | CLI, pipeline driver | moved |
| `pipeline/pipeline_v2.tg` | character and shared text helpers | `pipeline/text_utils.tg` | lexer, parser | moved |
| `pipeline/pipeline_v2.tg` | integer literal normalization | `pipeline/numeric_literals.tg` | lexer, parser | moved |
| `pipeline/pipeline_v2.tg` | float literal conversion and operators | `pipeline/float_literals.tg` | lexer, parser, MIR | pending |
| `pipeline/pipeline_v2.tg` | reserved keyword table | `pipeline/lexer_keywords.tg` | lexer, parser | moved |
| `pipeline/pipeline_v2.tg` | token data model | `pipeline/token.tg` | lexer, parser, type checker | moved |
| `pipeline/pipeline_v2.tg` | token kinds and token data | `pipeline/token_kind.tg`, `pipeline/token.tg` | lexer, parser, ownership | pending |
| `pipeline/pipeline_v2.tg` | lexical scanning | `lexer/lexer_core.tg` | parser, tests | pending |
| `pipeline/pipeline_v2.tg` | AST node kinds and storage | `parser/ast_kind.tg`, `parser/ast_model.tg` | parser, sema, MIR | pending |
| `pipeline/pipeline_v2.tg` | recursive-descent parsing | `parser/parser_core.tg`, `parser/parser_expressions.tg`, `parser/parser_statements.tg`, `parser/parser_patterns.tg` | front end | pending |
| `pipeline/pipeline_v2.tg` | source maps and module paths | `sema/source_map.tg`, `sema/module_paths.tg` | loader, diagnostics | pending |
| `pipeline/pipeline_v2.tg` | module discovery and import resolution | `sema/module_loader.tg`, `sema/module_names.tg` | front end | pending |
| `pipeline/pipeline_v2.tg` | type representation and type utilities | `type_checker/type_model.tg`, `type_checker/type_literals.tg` | checker, ownership | pending |
| `pipeline/pipeline_v2.tg` | type checking | `type_checker/checker_core.tg`, `type_checker/checker_calls.tg`, `type_checker/checker_protocols.tg` | front end | pending |
| `pipeline/pipeline_v2.tg` | FFI and standard-module checks | `type_checker/ffi_checker.tg`, `type_checker/stdmod_checker.tg` | checker, MIR | pending |
| `pipeline/pipeline_v2.tg` | MIR data and lowering | `mir/mir_model.tg`, `mir_lowering/lower_expr.tg`, `mir_lowering/lower_stmt.tg`, `mir_lowering/lower_calls.tg` | codegen, interpreter | pending |
| `pipeline/pipeline_v2.tg` | drops and reachability | `mir_lowering/drop_lowering.tg`, `mir_lowering/reachability.tg` | native, wasm | pending |
| `pipeline/pipeline_v2.tg` | FFI and stdmod lowering | `mir_lowering/ffi_lowering.tg`, `mir_lowering/stdmod_lowering.tg` | native, wasm | pending |
| `pipeline/pipeline_v2.tg` | compilation result and orchestration | `pipeline/compilation.tg`, `pipeline/pipeline_driver.tg` | CLI, build worker | pending |
| `pipeline/pipeline_v2.tg` | compatibility exports | `pipeline/pipeline_v2.tg` | all existing importers | facade |

## Ownership

| Current source | Target responsibility | Planned file(s) | Status |
| --- | --- | --- | --- |
| `pipeline/ownership.tg` | ownership states and type predicates | `pipeline/ownership_model.tg` | pending |
| `pipeline/ownership.tg` | expression/use dataflow | `pipeline/ownership_dataflow.tg` | pending |
| `pipeline/ownership.tg` | path, branch and loop analysis | `pipeline/ownership_paths.tg` | pending |
| `pipeline/ownership.tg` | drop/count generation | `pipeline/ownership_drops.tg` | pending |
| `pipeline/ownership.tg` | FFI and manual ownership rules | `pipeline/ownership_ffi.tg` | pending |
| `pipeline/ownership.tg` | diagnostics and public entry point | `pipeline/ownership_diagnostics.tg`, `pipeline/ownership.tg` | facade |

## Interpreter and memory

| Current source | Target responsibility | Planned file(s) | Status |
| --- | --- | --- | --- |
| `interp/mir_interp.tg` | machine state and compilation session | `interp/machine_state.tg`, `interp/compile_session.tg` | pending |
| `interp/mir_interp.tg` | typed arenas and reset boundaries | `interp/value_arenas.tg`, `interp/arena_lifetime.tg` | pending |
| `interp/mir_interp.tg` | string interning and caches | `interp/string_interner.tg`, `interp/interpreter_cache.tg` | pending |
| `interp/mir_interp.tg` | FFI libraries, callbacks and buffers | `interp/ffi_library_cache.tg`, `interp/ffi_callbacks.tg`, `interp/ffi_buffers.tg` | pending |
| `interp/mir_interp.tg` | opcode dispatch and unwind | `interp/opcode_dispatch.tg`, `interp/exception_unwind.tg` | pending |
| `interp/mir_interp.tg` | compatibility entry point | `interp/mir_interp.tg` | facade |

## Native backend and DaomaiUI build integration

- Split `native/win_runtime.tg` by memory, process, FFI, thread and file APIs.
- Split `native/win_codegen.tg`, `native/linux_codegen.tg` and register allocation by ABI, emit, calls and spills.
- Split native runtime/codegen only; keep Windows, Linux and Android backends separate and share ABI/model code.
- Do not copy DaomaiUI sources into the compiler refactor.
- GitHub Actions run `daomai install` for the pinned `tigr_daomaiui` release before build/test.
- Keep the DaomaiUI version and SHA in `tigr.modules.lock`; update it through a tested PR.
- DaomaiUI build failures are dependency-gate failures, not compiler module moves.

## Refactor gates

- Before each move: record commit, affected importers and baseline tests.
- Move only one responsibility; preserve the old facade until all imports move.
- Run `daomai run` tests and affected native gates after each move.
- Compare compiler RSS at build 1, 10 and 100; inspect arena/cache/FFI counters.
- Update this map and `docs/development/compiler-changes.jsonl` in the same phase commit.
- Remove a facade only after `rg` finds no direct importer and self-host tests pass.
