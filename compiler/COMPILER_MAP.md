# Compiler module map

This map is the refactor index for the self-hosted compiler. Keep the current
facades buildable while moving one responsibility at a time. Do not mix a
module move with a semantic or memory-management fix.

## Pipeline

`compiler/main.tg` is the canonical coordinator entry; `cli/daomai.tg` remains
the compatibility wrapper until release workflows migrate after the entry gate.

| Current source | Target responsibility | Planned file(s) | Main consumers | Status |
| --- | --- | --- | --- | --- |
| `pipeline/pipeline_v2.tg` | feature flags and conditional source | `pipeline/pipeline_config.tg` | CLI, pipeline driver | moved |
| `pipeline/pipeline_v2.tg` | source feature directives | `pipeline/source_features.tg` | lexer, parser, driver | pending |
| `pipeline/pipeline_v2.tg` | character and shared text helpers | `pipeline/text_utils.tg` | lexer, parser | moved |
| `pipeline/pipeline_v2.tg` | integer literal normalization | `pipeline/numeric_literals.tg` | lexer, parser | moved |
| `pipeline/pipeline_v2.tg` | float literal conversion and operators | `pipeline/float_literals.tg` | lexer, parser, MIR | pending |
| `pipeline/pipeline_v2.tg` | reserved keyword table | `pipeline/lexer_keywords.tg` | lexer, parser | moved |
| `pipeline/pipeline_v2.tg` | token data model | `pipeline/token.tg` | lexer, parser, type checker | moved |
| `pipeline/pipeline_v2.tg` | portable module path primitives | `pipeline/module_paths.tg` | source map, module loader | moved |
| `pipeline/pipeline_v2.tg` | pure module-name transformations | `pipeline/module_names.tg` | module loader, diagnostics | moved |
| `pipeline/pipeline_v2.tg` | AST-to-source location map | `pipeline/source_map.tg` | parser, diagnostics, loader | moved |
| `pipeline/pipeline_v2.tg` | token kinds | `pipeline/token_kind.tg` | lexer, parser, ownership | pending |
| `pipeline/pipeline_v2.tg` | lexical scanning | `pipeline/lexer_core.tg` | parser, tests | pending |
| `pipeline/pipeline_v2.tg` | AST node kinds and storage | `pipeline/ast_kind.tg`, `pipeline/ast_model.tg` | parser, sema, MIR | pending |
| `pipeline/pipeline_v2.tg` | recursive-descent parsing | `pipeline/parser_core.tg`, `pipeline/parser_expressions.tg`, `pipeline/parser_statements.tg`, `pipeline/parser_patterns.tg` | front end | pending |
| `pipeline/pipeline_v2.tg` | source maps and module paths | `pipeline/source_map.tg`, `pipeline/module_paths.tg` | loader, diagnostics | moved |
| `pipeline/pipeline_v2.tg` | module discovery and import resolution | `pipeline/module_loader.tg` | front end | pending |
| `pipeline/pipeline_v2.tg` | pure module-name transforms | `pipeline/module_names.tg` | loader, diagnostics | moved |
| `pipeline/pipeline_v2.tg` | type representation and type utilities | `pipeline/type_model.tg`, `pipeline/type_literals.tg` | checker, ownership | pending |
| `pipeline/pipeline_v2.tg` | type checking | `pipeline/type_checker_core.tg`, `pipeline/type_checker_calls.tg`, `pipeline/type_checker_protocols.tg` | front end | pending |
| `pipeline/pipeline_v2.tg` | ownership bridge | `pipeline/ownership_bridge.tg` | checker, MIR | pending |
| `pipeline/pipeline_v2.tg` | FFI and standard-module checks | `pipeline/ffi_types.tg`, `pipeline/ffi_checker.tg`, `pipeline/stdmod_registry.tg` | checker, MIR | pending |
| `pipeline/pipeline_v2.tg` | MIR data and lowering | `pipeline/mir_model.tg`, `pipeline/mir_lower_expr.tg`, `pipeline/mir_lower_stmt.tg`, `pipeline/mir_lower_calls.tg` | codegen, interpreter | pending |
| `pipeline/pipeline_v2.tg` | drops and reachability | `pipeline/mir_drop.tg`, `pipeline/mir_reachability.tg` | native, wasm | pending |
| `pipeline/pipeline_v2.tg` | FFI lowering | `pipeline/ffi_lowering.tg` | native, wasm | pending |
| `pipeline/pipeline_v2.tg` | IR and compilation orchestration | `pipeline/codegen_ir.tg`, `pipeline/compilation.tg`, `pipeline/pipeline_driver.tg` | CLI, build worker | pending |
| `pipeline/pipeline_v2.tg` | compatibility exports | `pipeline/pipeline_v2.tg`, `pipeline/pipeline.tg` | all existing importers | facade |
| `pipeline/pipeline.tg` | canonical pipeline facade | `pipeline/pipeline.tg` | new compiler code | pending migration |

### Pipeline metadata registry

| Target file | Public symbols | Importers | Tests | Status |
| --- | --- | --- | --- | --- |
| `pipeline_config.tg` | `PIPELINE_FEATURES`, `pipeline_set_features`, `pipeline_feature_enabled`, `pipeline_features_key` | `pipeline_v2.tg`, CLI | `check_feature_conditionals.ps1` | moved |
| `source_features.tg` | `pipeline_conditional_source` | `pipeline_v2.tg` | `check_feature_conditionals.ps1` | moved |
| `text_utils.tg` | `int_to_str`, character predicates, string prefix helpers | `pipeline_v2.tg` | lexer/golden tests | moved |
| `numeric_literals.tg` | `int_literal_text` | `pipeline_v2.tg` | numeric literal tests | moved |
| `lexer_keywords.tg` | `lexer_keywords` | `pipeline_v2.tg` | lexer tests | moved |
| `token.tg` | `Token` | `pipeline_v2.tg` | lexer/parser tests | moved |
| `token_kind.tg` | token-kind constants and predicates | `lexer_core.tg`, parser facade | lexer tests | pending |
| `lexer_core.tg` | lexer scan entry points | parser facade, tests | `lexer_*.tg`, invalid-input tests | pending |
| `parser_core.tg` | parser entry points | type checker, MIR facade | parser/golden tests | pending |
| `module_loader.tg` | module discovery/import resolution | compiler driver | import tests | pending |
| `type_checker_core.tg` | type-check entry points | ownership bridge, MIR | type/stdlib/invalid tests | pending |
| `ownership_bridge.tg` | ownership handoff API | type checker, MIR | ownership tests | pending |
| `mir_model.tg` | MIR model types | lowering, interpreter, backend | MIR golden tests | pending |
| `ffi_checker.tg` | FFI validation API | type checker | FFI invalid tests | pending |
| `pipeline_v2.tg` | compatibility imports/re-exports | CLI and existing importers | self-host build | facade |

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
