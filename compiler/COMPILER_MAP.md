# Compiler module map

This map is the refactor index for the self-hosted compiler. Keep the current
facades buildable while moving one responsibility at a time. Do not mix a
module move with a semantic or memory-management fix.

## Entrypoints

| Current source | Role | Compatibility / consumers | Status |
| --- | --- | --- | --- |
| `compiler/main.tg` | canonical compiler coordinator | self-host and release bootstrap | verified |
| `compiler/tigrc.tg` | compatibility compiler entry | older build scripts | verified |
| `cli/daomai.tg` | user-facing DaoMai wrapper | remains compatible with the compiler entry | verified |

The historical embedded demo at `compiler/pipeline/main.tg` was removed in `57f9b6ac`. The current pipeline source-evaluation entry is `compiler/pipeline/pipeline.tg`.

## Pipeline

```mermaid
flowchart LR
    S[Source] --> P[Feature preprocessing] --> L[Lexer] --> R[Parser]
    R --> A[AST] --> M[Module resolution] --> T[Type checking]
    T --> O[Ownership analysis] --> I[MIR lowering] --> U[Reachability]
    U --> C[Code generation] --> B[Target backend]
```

`compiler/main.tg` is the canonical coordinator. `compiler/tigrc.tg` remains
the compatibility compiler entry, while `cli/daomai.tg` remains the user-facing
wrapper.

| Current source | Target responsibility | Planned file(s) | Main consumers | Status |
| --- | --- | --- | --- | --- |
| `pipeline/pipeline.tg` | feature flags and conditional source | `pipeline/pipeline_config.tg` | CLI, pipeline driver | moved |
| `pipeline/pipeline.tg` | source feature directives | `pipeline/source_features.tg` | lexer, parser, driver | moved |
| `pipeline/pipeline.tg` | character and shared text helpers | `pipeline/text_utils.tg` | lexer, parser | moved |
| `pipeline/pipeline.tg` | integer literal normalization | `pipeline/numeric_literals.tg` | lexer, parser | moved |
| `pipeline/pipeline.tg` | float literal conversion and operators | `pipeline/float_literals.tg` | lexer, parser, MIR | verified |
| `pipeline/pipeline.tg` | reserved keyword table | `pipeline/lexer_keywords.tg` | lexer, parser | moved |
| `pipeline/pipeline.tg` | token data model | `pipeline/token.tg` | lexer, parser, type checker | moved |
| `pipeline/pipeline.tg`, `pipeline/module_loader.tg` | path spelling, search-root lookup, file identity and parent directory | `pipeline/module_paths.tg` (`mod_file_in`, `mod_same_file`, `mod_parent_dir`) | source map, module loader; import resolution and token lifetime probes | moved |
| `pipeline/pipeline.tg` | pure module-name transformations | `pipeline/module_names.tg` | module loader, diagnostics | moved |
| `pipeline/pipeline.tg` | AST-to-source location map | `pipeline/source_map.tg` | parser, diagnostics, loader | moved |
| `pipeline/pipeline.tg` | token kinds | `pipeline/token_kind.tg` | lexer, parser, ownership | verified |
| `pipeline/pipeline.tg` | lexical scanning | `pipeline/lexer_core.tg` | parser, tests | verified |
| `pipeline/pipeline.tg` | AST node kinds and storage | `pipeline/ast_kind.tg`, `pipeline/ast_model.tg` | parser, sema, MIR | verified |
| `pipeline/pipeline.tg` | recursive-descent parsing | `pipeline/parser_core.tg` | front end, parser contract probe | verified |
| `pipeline/parser_core.tg` | token position, diagnostics and import statements | `pipeline/parser_cursor.tg`, `pipeline/parser_statements.tg` | parser, module loader | moved |
| `pipeline/parser_core.tg` | declaration parameter grammar and bracket-list recovery | `pipeline/parser_declarations.tg` (`declaration_parameters`) and `pipeline/parser_cursor.tg` | `Parser` and `parser_contract_probe.tg`; strict Windows/Linux self-host and 104 rejection fixtures | verified |
| `pipeline/parser_core.tg` | match-case patterns and comprehension clauses | `pipeline/parser_patterns.tg`, `pipeline/parser_expressions.tg` | parser | moved |
| `pipeline/pipeline.tg` | source maps and module paths | `pipeline/source_map.tg`, `pipeline/module_paths.tg` | loader, diagnostics | moved |
| `pipeline/pipeline.tg` | source discovery, import resolution and namespace binding | `pipeline/module_loader.tg` | front end | moved |
| `pipeline/pipeline.tg` | pure module-name transforms | `pipeline/module_names.tg` | loader, diagnostics | moved |
| `pipeline/pipeline.tg` | primitive type IDs and interned type tables | `pipeline/type_model.tg` | checker, ownership, MIR lowering | moved |
| `pipeline/pipeline.tg` | byte literal decoding | `pipeline/type_literals.tg` | checker, MIR lowering | moved |
| `pipeline/pipeline.tg` | checker state and semantic analysis | `pipeline/type_checker_core.tg` (`TypeChecker`); Windows strict self-build passed | front end | moved |
| `pipeline/pipeline.tg` | built-in protocols and C struct synthesis | `pipeline/type_checker_protocols.tg`; Windows class and C struct fixtures passed | checker, MIR | moved |
| `pipeline/pipeline.tg` | argument binding, parameter rules and defaults | `pipeline/type_checker_calls.tg` | checker, MIR | moved |
| `pipeline/type_checker_core.tg` | keyword signature matching for function values | `pipeline/type_checker_calls.tg` | `TypeChecker.kw_callee` | verified |
| `pipeline/type_checker_core.tg` | match coverage, capture sites and sequence pattern types | `pipeline/type_checker_patterns.tg` (`pattern_binds`, `pattern_irrefutable`, `pattern_bool_mask`, `pattern_assigns`, `pattern_sequence_element`, `pattern_tuple_rest`) | type checker borrows AST and type data and keeps the subject class local to each `match`; positive fixtures and exact rejection diagnostics on Windows/Linux | verified |
| `pipeline/type_checker_core.tg` | exception classification and constructor delegation recognition | `pipeline/exception_rules.tg`, `pipeline/type_checker_protocols.tg` | type checker, ownership, MIR | verified |
| `pipeline/pipeline.tg` | ownership decisions consumed during lowering | `pipeline/ownership_bridge.tg` (`DropInfo`) | ownership checker, MIR | moved |
| `pipeline/pipeline.tg` | FFI declaration records | `pipeline/ffi_types.tg` | type model, checker, MIR | moved |
| `pipeline/pipeline.tg` | C ABI mapping and packing widths | `pipeline/ffi_abi.tg` | checker, MIR, ownership FFI | moved |
| `pipeline/pipeline.tg`, `pipeline/type_checker_core.tg` | C declaration syntax, ABI checks and redeclaration matching | `pipeline/ffi_checker.tg` | type checker owns diagnostics, registration and runtime requirements; Windows/Linux FFI and rejection fixtures | verified |
| `pipeline/module_loader.tg`, `pipeline/pipeline.tg` | standard-module imports and runtime calls | `pipeline/stdmod_registry.tg` | loader, checker, MIR | moved |
| `pipeline/pipeline.tg` | lowered MIR data and text encoding | `pipeline/mir_model.tg` | compiler CLI, codegen | moved |
| `pipeline/pipeline.tg` | stateful typed MIR lowering | `pipeline/mir_lowering.tg` (`MirLowerer`) | codegen, interpreter | moved |
| `pipeline/mir_lowering.tg` | per-lowering loop, exception and function tables | `pipeline/mir_lowering_state.tg` (`MirLoopState`, `MirExceptionRegions`, `MirFunctionState`) | `MirLowerer` owns and releases the tables with its copied drop plan; standalone allocation probe, repeated builds and Windows/Linux parity | verified |
| `pipeline/mir_lowering.tg` | class layouts, inherited field reference masks and default object text | `pipeline/mir_class_layout.tg` (`mir_emit_class_layout`, `mir_class_field_mask`, `mir_emit_default_object_text`) | MIR lowerer borrows type tables and drop plan; parser cursor, alias lifetime, wide field and multiple inheritance fixtures on Windows/Linux | verified |
| `pipeline/mir_lowering.tg` | borrowed temporary arguments and cleanup when a call unwinds | `pipeline/mir_lowering.tg` (`held_arg_drop`, `match_safe`), `pipeline/mir_lower_stmt.tg` (`mir_pattern_borrows_sequence`) | direct and virtual call lowering; scalar list and tuple match probe, including an exception caught by the caller | verified |
| `pipeline/mir_lowering.tg` | temporary list arguments passed through copying callees | `pipeline/mir_lowering.tg` (`stmt_safe`, `call_safe`) | existing held-argument cleanup proves fresh local results and the built-in list copy contract; `tests/check_borrowed_temp_arguments.ps1` checks 1/10/50/100 rounds, returned copies, aliases, captures, callee/argument unwind and E0403 | verified |
| `pipeline/mir_lowering.tg` | interpreter cleanup for scalar star captures with local reads | `pipeline/mir_pattern_lifetime.tg` (`mir_retire_interp_star_captures`) | `daomai run`; Windows and Linux allocation probes, return and exception unwind | verified |
| `pipeline/mir_lowering.tg` | interpreter cleanup for fresh built-in exceptions | `pipeline/mir_lowering.tg` (`exc_fresh_raise`, `exc_lower_try`, `exc_report_function`), `pipeline/mir_class_layout.tg` (`mir_emit_class_refs`) | `daomai run`; catch, reraise, replacement, escaping bindings and uncaught reporting | verified |
| `pipeline/mir_lowering.tg` | explicit fresh string result of the JSON runtime encoder | `pipeline/mir_lower_calls.tg` (`mir_call_fresh_string`), `MirLowerer.temp_str` | existing temporary cleanup and return transfer; `runtime_string_call_ownership.tg` covers concat, empty/Unicode, aliases, borrowed runtime controls and later-argument unwind | verified |
| `pipeline/mir_lowering.tg` | expression and statement lowering | `pipeline/mir_lower_expr.tg`, `pipeline/mir_lower_stmt.tg` | codegen, interpreter | further split pending |
| `pipeline/mir_lowering.tg` | call binding, invocation, held arguments, defaults, kwargs, starred calls, closures, method/super calls and FFI evaluation | `pipeline/mir_lower_calls.tg` (`mir_call_*[L]`) | 25 preserved `MirLowerer` method APIs and three FFI facade APIs forward to statically specialized functions borrowing the same lowerer; Windows/Linux fixed points, native/WASM parity and source-frozen retirement | verified |
| `pipeline/mir_lowering.tg` | function-value adapters and class method dispatch | `pipeline/mir_lower_calls.tg` | MIR lowerer, codegen, interpreter | moved |
| `pipeline/mir_lowering.tg` | closure and bound-method classification, name loads and closure prologues | `pipeline/mir_lower_calls.tg` (`mir_is_closure_node`, `mir_is_bound_method`, `mir_is_field_call`, `mir_emit_name_value`, `mir_emit_closure_prologue`) | MIR lowerer and ownership expression checks through the lowerer; eight closure and callable fixtures on Windows and WSL Linux | verified |
| `pipeline/mir_lowering.tg` | exception propagation targets for direct, virtual and function-value calls | `pipeline/mir_lower_calls.tg` (`mir_exception_call_targets`) | MIR exception analysis; six exception fixtures with MIR, binary and runtime parity on Windows and WSL Linux | verified |
| `pipeline/mir_lowering.tg` | call groups and fixed-point exception propagation | `pipeline/mir_exception_flow.tg` (`MirExceptionFlow.analyze`, `MirExceptionFlow.group_for`) | MIR unwind rewriting borrows the analysis for a single instruction stream; Windows/Linux self-host and six exception parity fixtures per host | verified |
| `pipeline/mir_lowering.tg` | catchable arithmetic, container and library runtime checks | `pipeline/mir_fault_guards.tg` (`mir_emit_guarded_arithmetic`, `mir_emit_guarded_fault`) | MIR unwind rewriting supplies the destination and receives the next label counter; native DLL and ELF shared-library fault oracles and executable parity | verified |
| `pipeline/mir_lowering.tg` | pure collection literal, string-copy, scalar-slice, dictionary-projection and sorted-set join classifiers | `pipeline/mir_lower_expr.tg` (`coll_literal_key`, `str_method_copies`, `mir_scalar_print_slice`, `mir_dict_projection`, `mir_list_dict_projection`, `mir_join_sorted_set_source`) | MIR lowerer and ownership checker through preserved lowerer exports; classifiers borrow AST/type metadata and preserve builtin shadow guards; Windows/Linux strict self-host and image/runtime parity | verified |
| `pipeline/mir_lowering.tg` | float, fixed-width, and 128-bit scalar numeric MIR emission | `pipeline/mir_lower_expr.tg` | MIR lowerer, codegen, interpreter | moved |
| `pipeline/mir_lowering.tg` | range step emission and loop control transfers | `pipeline/mir_lower_stmt.tg` | MIR lowerer, codegen, interpreter | moved |
| `pipeline/mir_lowering.tg` | counted binding rewrites and module exit roots | `pipeline/mir_drop.tg` (`m8_rewrite`, `m8_exit_globals`) | MIR lowerer; standalone binding probe and 60 MIR/drop parity fixtures | verified |
| `pipeline/mir_lowering.tg` | counted class and imported module exit roots | `pipeline/mir_drop.tg` (`mir_class_exit_globals`, `mir_imported_exit_globals`) | MIR lowerer and module exit walk; imported-global, explicit exit and temporary-container fixtures | verified |
| `pipeline/module_loader.tg` | file-local nested-class scopes and hoist tables | `NcPass`, `NcScopes`, `NcMoves`; `nc_prepare_module` lends the AST and owns the scratch tables | module loader; `nested_class_lifetime_probe.tg`, module-binding retention and native parity probes | verified |
| `pipeline/mir_lowering.tg` | iterator opcode selection, literal enumerate ownership and exception cleanup emission | `pipeline/mir_lower_stmt.tg` | MIR lowerer, ownership checker | verified |
| `pipeline/mir_lowering.tg` | count transfers for temporary container index, slice, pop, length and membership | `MirLowerer`, with policy shared by `pipeline/ownership_drops.tg` and `pipeline/ownership_ffi.tg` | `win_test_temp_list_elements.tg`, memory probes, Linux narrow-list and Android ARM QEMU tests | verified |
| `pipeline/mir_lowering.tg` | string accumulation loop rewrite (`mir_rewrite_strbuild_loop`) | `pipeline/mir_lower_stmt.tg` | MIR lowerer; strict Windows/Linux self-host, shadowed conversions and label-collision tests | verified |
| `pipeline/pipeline_driver.tg` | hash-table runtime selection and dictionary MIR rewriting | `pipeline/mir_dict_lowering.tg` | front end and MIR pipeline | moved |
| `pipeline/pipeline_driver.tg` | AST inspection output and backend source diagnostic attribution | `pipeline/ast_dump.tg`, `pipeline/source_diagnostics.tg` | pipeline facade and native build driver | moved |
| `pipeline/pipeline_driver.tg` | scalar-list field lifetime and scoped loop storage reuse | `pipeline/mir_list_storage.tg` | compiler driver and pipeline facade | moved |
| `pipeline/pipeline_driver.tg` | source-text compilation and JSON result formatting | `pipeline/pipeline_source_ir.tg` | canonical pipeline entry and compatibility facade | moved |
| `pipeline/pipeline_driver.tg` | file loading, runtime support discovery and front-end diagnostics | `pipeline/pipeline_frontend.tg` | `pipeline_driver.tg`, ownership checking via `compile_front` | verified |
| `pipeline/mir_lowering.tg` | static drop, tracked drop and exit-walk emission | `pipeline/mir_drop.tg` | MIR lowerer | moved |
| `pipeline/pipeline.tg` | MIR reachability and class pruning | `pipeline/mir_reachability.tg` (`prune_unreachable`) | native, wasm | moved |
| `pipeline/pipeline.tg`, `pipeline/mir_lowering.tg` | FFI declarations, argument conversion, call emission and packed-list cleanup | `pipeline/ffi_lowering.tg` | MIR, native | emission moved, expression evaluation stays in the lowerer |
| `pipeline/pipeline.tg` | Cranelift IR JSON emission | `pipeline/codegen_ir.tg` | pipeline source evaluation | moved |
| `pipeline/pipeline.tg` | compilation session and orchestration | `pipeline/compilation.tg`, `pipeline/pipeline_driver.tg` | CLI, build worker | moved |
| `pipeline/pipeline.tg` | canonical implementation | `pipeline/pipeline.tg` | all compiler importers | verified |
| `pipeline/pipeline_v2.tg` | compatibility re-export | `pipeline/pipeline_v2.tg` (shim) | legacy external importers | verified |

### Pipeline metadata registry

| Target file | Public symbols | Importers | Tests | Status |
| --- | --- | --- | --- | --- |
| `pipeline_config.tg` | `PIPELINE_FEATURES`, `pipeline_set_features`, `pipeline_feature_enabled`, `pipeline_features_key` | `pipeline.tg`, CLI | `check_feature_conditionals.ps1` | moved |
| `source_features.tg` | `pipeline_conditional_source` | `pipeline.tg` | `check_feature_conditionals.ps1` | moved |
| `text_utils.tg` | `int_to_str`, character predicates, string prefix helpers | `pipeline.tg` | lexer/golden tests | moved |
| `numeric_literals.tg` | `int_literal_text` | `pipeline.tg` | numeric literal tests | moved |
| `float_literals.tg` | `float_literal_end`, `float_literal_bits`, `math_const_bits`, `float_op_instr`, `float_cmp_code`, `flit_*` | `pipeline.tg` | `compiler/tests/float_literals_split.tg`, float golden/native tests | verified |
| `lexer_keywords.tg` | `lexer_keywords` | `pipeline.tg` | lexer tests | moved |
| `token.tg` | `Token` | `pipeline.tg` | lexer/parser tests | moved |
| `token_kind.tg` | `TK_*`, `token_kind_is_error`, `token_kind_is_layout`, `token_kind_is_literal`, `token_kind_is_name`, `token_kind_is_delimiter` | `lexer_core.tg`, `pipeline.tg` parser facade | `lexer_contract_probe.tg`, lexer/golden tests | verified |
| `lexer_core.tg` | `Lexer`, `lex_errors`, `lex_strip`, pure `lex_*` scanners | `pipeline.tg`, module loader, parser facade, tests | `lexer_contract_probe.tg`, invalid-input tests, strict compiler build | verified |
| `ast_kind.tg` | `N_*`/`PARAM_*`/`IMPORT_SUBMODULE` constants, `kind_name`, `kind_name_ext`, `coll_kind_name` | `pipeline.tg`, parser, sema, MIR | `compiler/tests/ast_contract_probe.tg` | verified |
| `ast_model.tg` | `Node`, `Ast`, `AST_NODE_LIMIT`, `ast_limit_text`, `seqpat_star`, `star_count`, `pattern_capture_names`, `comp_targets` | `pipeline.tg`, parser, module resolution, type checker, ownership, MIR | `compiler/tests/ast_contract_probe.tg`, compiler strict build | verified |
| `parser_core.tg` | `Parser`, `call_has_kwargs`, `str_list_contains` | `pipeline.tg`, parser tests, module loader | `parser_contract_probe.tg`, strict/self-built compiler build | verified |
| `type_literals.tg` | `bytes_literal_hex`, `hex_byte_text` | `pipeline.tg` (type checker and MIR lowering) | Windows strict release build, `win_test_bytes_lit.tg`, `win_test_bytes_high.tg` | moved |
| `format_spec.tg` | `FormatSpec`, `parse_format_spec`, `format_spec_problem` | `type_checker_core.tg`, MIR expression lowering | strict Windows and Linux self-build, f-string golden output and malformed format parity | moved |
| `ast_dump.tg`, `source_diagnostics.tg` | `dump_ast`, `dump_stmts`, `compile_locate`, `locate_in` | pipeline facade and native build driver | exact AST/diagnostic output parity, native/WASM retirement fixture and Windows/Linux strict self-build | moved |
| `mir_list_storage.tg` | `mir_close_scalar_list_fields`, `mir_closed_list_use`, `mir_empty_list_store`, `mir_reuse_loop_body`, `mir_reuse_scalar_loops` | `pipeline_driver.tg` and facade exports | strict Windows and Linux self-build, loop lifetime and field storage parity | moved |
| `pipeline_source_ir.tg` | `CompileResult`, `Pipeline`, `escape_str`, `format_result` | `pipeline_driver.tg`, `pipeline.tg` and `pipeline_v2.tg` | exact JSON parity, compatibility import and strict Windows/Linux self-build | moved |
| `pipeline_frontend.tg` | `compile_front`, `compile_front_failure`, `front_too_large`, `check_program` | `pipeline_driver.tg` and pipeline facade | `compilation_session_probe.tg` through both facades, strict Windows/Linux stage2/stage3, native parity and front-end rejects | verified |
| `type_model.tg` | `TypeInfo`, `ClassHierarchy`, `T_*`, `TK_*`, `FK_*`, numeric type helpers | `pipeline.tg` (type checker, ownership and MIR lowering) | Windows strict self-build, ownership classifier comparison, Linux bytes fixture | moved |
| `type_model.tg` | `ClassDeclarationTables` owns AST-backed class metadata | `TypeChecker`, `MirLowerer`, and front-end cleanup | MRO, reflection, inference, compilation session and Windows/Linux strict self-host | verified |
| `type_model.tg` | `TypeIndexes`, `TypeInfo.retire_ast`, `TypeInfo.prepare_indexes` | compile-session cleanup and late signature/hierarchy consumers | declaration and runtime probes, MRO rebuild, strict Windows/Linux self-host | verified |
| `type_model_tables.tg` | `InternedTypes`, `TypedSyntax`, `ClassSignatures`, `FunctionSignatures`, `TypeBindings`, `CallableTypes` | `TypeInfo` owns the tables for checker, ownership and MIR lowering | type model lifetime probe, compilation session, MRO rebuild, strict Windows/Linux self-host | verified |
| `ffi_types.tg` | `FfiInfo`, `FFI_*` | `type_model.tg`, `pipeline.tg` | Windows strict self-build and ownership classifier comparison | moved |
| `pipeline/module_loader.tg` → `pipeline/runtime_contract.tg` | `RT_CONTRACT`, `rt_folder_matches`; inspect `str.tg` in a candidate runtime directory | module loader and both pipeline facades | `win_test_rt_contract.tg`; direct imports and compatibility exports on Windows/Linux | verified |
| `module_loader.tg` | `ModuleLoader`, `ModNames`, `mod_resolve_names`, `rt_folder_matches`; owns source search and module ASTs | `pipeline.tg`, compiler driver through the facade | strict Windows self-build, module/stdlib imports, nested syntax and FFI module fixtures | moved |
| `module_loader_state.tg` | `LoadedModules`, `ModuleImports`, `ModuleInputs`; tables owned by one `ModuleLoader` | module resolution, compilation, MIR cache and graph extraction | loader lifetime, cache format and dependency validation, graph output parity and strict Windows/Linux self-host | verified |
| `module_loader.tg` | `ModNames`, `ModNameModules`, `ModNameBindings`, `ModNameScopes`; bounded resolution tables | module resolution and nested-class preparation | `module_names_lifetime.tg`, duplicate bindings, shadow restoration, import diagnostics and escaping resolved names | verified |
| `parser_statements.tg` | `ParserImportStatements`, `statement_global`, `statement_nonlocal`, `statement_for`, `statement_while`, `statement_if`, `statement_try`, `statement_raise`, `statement_assert` | `parser_core.tg` | parser import and scope declaration probes, loader token lifetime probe | moved |
| `parser_patterns.tg` | `pattern_case`, `pattern_at_match`, `pattern_case_clause` | `parser_core.tg` | parser contract, sequence and match pattern fixtures, strict Windows and Linux self-host | moved |
| `parser_expressions.tg` | `expression_comprehension`, `expression_at_compare`, `expression_compare`, `expression_at_infix`, `expression_infix` | `parser_core.tg` | comprehension and comparison contract probes, strict Windows and Linux self-host | moved |
| `type_checker_declarations.tg` | `TypeCheckerDeclarations`, annotation resolution, C3 linearization, field and signature collection, override linking and FFI declarations | `TypeChecker` drives the declaration and inference passes on the same position, type and runtime tables | strict self-host, front-end diagnostics, MRO, nested classes, method protocols, FFI and checker retirement probes | verified |
| `type_checker_expressions.tg` | Expression dispatch, member and index checks, operator protocols, displays, contextual literals, numeric conversions and formatting | `TypeChecker` passes itself as the generic receiver and retains call and statement hooks and schedules inference | Windows/Linux self-host, diagnostic and ownership parity, native expression fixtures and retirement counters | verified |
| `type_checker_statements.tg` | Statement and body dispatch, assignment and return flow, iteration, unpacking, exceptions, pattern bindings and closure capture checks | Generic functions borrow the current `TypeChecker` and AST. The checker owns inference state, diagnostics and runtime requirements. Core re-exports `for_source` and `has_call` for lowering. | Windows/Linux strict self-host, control-flow fixtures, diagnostic and ownership parity, allocation counters | verified |
| `type_checker_core.tg` | `TypeChecker` public API, pass coordination, inference worklist, name lookup and trusted runtime primitives | pipeline facade, MIR lowerer | Windows/Linux strict self-host, public signatures and export checks | verified |
| `type_checker_state.tg` | `TypeCheckerPosition`, `DeclaredTypes`, `RuntimeRequirements` | the type checker owns annotation snapshots and runtime feature tables for one checker lifetime | Windows/Linux self-host, compilation sessions, inference and native parity | verified |
| `type_checker_calls.tg` | Call resolution, argument binding, defaults, callable values, constructors, class protocols, built-ins and FFI checks | Private checks borrow the same `TypeChecker`, AST and argument types. Lowering shares the public binding helpers including `bind_call_args` and `calls_next_keyword_candidate`. | Windows/Linux strict self-host, call and keyword diagnostics, native images, MIR, drops and allocation counters | verified |
| `exception_rules.tg`, `type_checker_protocols.tg` | `exc_builtin_names`, `exc_builtin_index`, `exc_has_mark`, `exc_is_stmt`, `exc_int`, `exc_mir_raises`, `exc_mir_faults`, `exc_is_super_call`, `exc_is_super_init`, `is_init_delegate` | `type_checker_core.tg`, ownership and MIR through the pipeline facade | Windows/Linux strict self-host, exception and inheritance native parity | verified |
| `ownership_bridge.tg` | `DropInfo` | ownership checker, MIR lowerer | strict Windows self-build, kwargs and module fixtures | moved |
| `stdmod_registry.tg` | `mod_is_builtin`, `mod_is_reserved`, `mod_from_ok`, `mod_builtin_provides`, `stdmod_pick` | `module_loader.tg`, `pipeline.tg` | `win_test_stdmods_import.tg`, Windows strict self-build | moved |
| `mir_model.tg` | `Mir`, `mir_text_line` | lowering, pipeline, compiler driver | byte literal and FFI module fixtures, Windows strict self-build | moved |
| `mir_lower_expr.tg` | `mir_float_*`, `mir_fx_*`, `mir_wide_*` | `mir_lowering.tg` | strict Windows and Linux self-build, Windows numeric MIR/EXE parity, WSL float smoke | moved |
| `mir_lower_expr.tg` | `mir_collection_kind_code`, `mir_collection_repr_code`, `mir_emit_collection_compare`, `mir_emit_collection_truth`, `mir_collection_minmax_helper`, `mir_dict_key_op`, `mir_collection_str_flag`, `mir_rt_call` | `mir_lowering.tg` | Windows and Linux strict self-host, list/dict/set MIR and executable parity | verified |
| `mir_lower_stmt.tg` | `CollLoop`, `coll_range_call`, `mir_emit_range_loop`, `mir_emit_loop_close`, `mir_emit_loop_jump`, `mir_release_loop_iterators` | `mir_lowering.tg` | Windows and Linux strict self-build, native parity for range and collection loops, Windows trap parity | moved |
| `mir_lower_stmt.tg` | `mir_enumerate_literal`, `mir_iterable_len_op`, `mir_iterable_index_op`, `mir_release_cut_iterators`, `mir_emit_iterator_unwind` | `mir_lowering.tg`, ownership checker through the pipeline facade | strict Windows/Linux self-host, `win_test_tuple_ext.tg`, `win_mem9_enumerate_literal.tg` | verified |
| `mir_dict_lowering.tg` | `hd_uses_dicts`, `hd_rewrite`, `hd_guarded_read` | `pipeline_driver.tg` and facade exports | strict Windows/Linux self-build, guarded-read probe and dictionary native byte parity | moved |
| `ffi_lowering.tg` | `ffi_lower_def`, `ffi_emit_callback_address`, `ffi_emit_direct_argument`, `ffi_emit_pack`, `ffi_emit_call`, `ffi_lower_unpack`, `ffi_emit_mem_float` | `mir_lowering.tg` | Windows and Linux strict self-build, FFI call and packed-buffer parity | moved |
| `mir_drop.tg` | `mir_emit_destroy_names`, `mir_emit_exit_walk_function`, `trk_is`, `mir_emit_tracked_drop` | `mir_lowering.tg` | strict Windows/Linux self-host, tracked drop MIR and native parity | verified |
| `compilation.tg`, `pipeline_driver.tg` | `Compilation`, `compile_front`, `compile_lower`, `compile_program` | pipeline facade, CLI, ownership | strict Windows/Linux self-build and 104 Windows negative front-end cases | moved |
| `codegen_ir.tg` | `Codegen.emit` | pipeline source evaluation | Cranelift IR JSON smoke | moved |
| `ffi_checker.tg` | `ffi_convention_is_c`, `ffi_mem_width`, `ffi_plain_name` | `type_checker_core.tg` | Windows FFI fixture parity, strict self-build | moved |
| `pipeline_v2.tg` | compatibility import/re-export shim | legacy external importers | focused import check | verified |

### Canonical gate/import map

| Source | Feature boundary | Public entry/symbols | Current importers | Verification | Status |
| --- | --- | --- | --- | --- | --- |
| `compiler/main.tg`, `cli/daomai_driver.tg` | compiler entry, native argument normalization and source-first commands | `tigrc_entry` | release bootstrap, canonical self-host gates | `check_cli_entry.sh`, `check_version_provenance.ps1`, fixed-point gate | verified |
| `compiler/pipeline/pipeline.tg` | front-end compilation pipeline | `compile_front`, `compile_program`, `compile_lower` | `main.tg`, ownership driver, native/SSA tests | ownership 197/197, Windows native 436/436 | verified |
| `compiler/pipeline/pipeline_v2.tg` | compatibility facade only | re-export of `pipeline` | legacy external callers | compatibility import check | verified/facade |
| `compiler/pipeline/ownership.tg` | public ownership facade | `own_compile`, `own_build_drops`, `own_build_counts` | DaoMai and native compilation | `check_ownership.ps1` | verified |
| `compiler/pipeline/ownership_checker.tg` | pass/summary scheduling, preserved traversal API, state/borrow primitives, effect summaries and findings | `OwnershipChecker`, `own_m8_countable` | ownership compile stage and runner | strict self-host and ownership fixtures | verified |
| `compiler/pipeline/ownership_traversal.tg` | complete function-run, hoist, block/statement/expression traversal family, including exceptions, captures, branches, loops and ordered scope drops | `own_traverse_*` (66 generic functions), `own_flag`; concrete generic receiver borrows the existing checker | `OwnershipChecker` forwards every original signature; existing compile, graph and CLI importers unchanged | exact body/API proof; Windows/Linux strict self-host, ownership1023/1023 and Linux197/197, 197-fixture exact parity, source-memory and retirement/profile/RSS observations |
| `compiler/pipeline/ownership_classification.tg` | alias resolution, shared-type closure, binding and drop classes, explanations and runtime reports | `OwnershipClassification`, `own_classification_countable` | `OwnershipChecker` inherits the classifier on the existing scalar, result and flow storage | 197 exact diagnostics, MIR and drop comparisons, checker lifetime, Windows ownership and strict Windows/Linux self-host | verified |
| `compiler/pipeline/ownership_tables.tg` | bounded analysis and published-result storage | `OwnCheckerScalars`, `OwnCheckerResults`, `OwnCheckerFlow` and leaf table owners | `OwnershipChecker`, ownership compile stage, CLI graph export and tests | `ownership_checker_lifetime.tg`, ownership corpus, graph suites and repeated native builds | verified |
| `compiler/pipeline/ownership_compile.tg` | front-end integration and publication of drop, swap and count plans | `own_compile`, `own_build_drops`, `own_build_swaps`, `own_build_counts` | native compile driver and CLI through the facade | ownership fixtures and native memory checks | verified |
| `compiler/pipeline/ownership_compile.tg` | private hoist-index lifetime | `own_compile` retires the three per-node indexes after publishing ownership results | native compile driver and CLI through the facade | hoist lifetime probe covers strict rejection, permissive lowering and caller-owned checker state | verified |
| `compiler/pipeline/ownership_model.tg` | stage options, value states, expression shapes and drop kinds | `OwnOptions`, `OWN_*`, `DK_*`, `CL_*`, `EK_*`, `own_join` | ownership checker, compile stage, diagnostics | Windows strict self-build and ownership fixtures | moved |
| `compiler/pipeline/ownership_model.tg` | analysis switches and diagnostic storage lifetime | `OwnOptionsScalars`, `OwnOptions` | ownership compile stage and build options | `ownership_options_lifetime.tg`, repeated native builds and Windows/Linux strict self-host | verified |
| `compiler/pipeline/ownership_checker.tg` → `compiler/pipeline/ownership_scan.tg` | syntax traversal for call operands, bind sites, handler names, jumps, line selection and mutation | `own_scan_*` | `ownership_checker.tg` | normal imports, concatenated self-check and strict Windows/Linux self-host | verified |
| `compiler/pipeline/ownership_drops.tg` | unique-value drop filtering and emission | `own_drop_observable`, `own_emit_unique_drop`, `own_counted_list_dict` | checker, compile stage and MIR | `ownership_drops_probe.tg` | moved |
| `compiler/pipeline/ownership_paths.tg` | effect sets, links and runtime source paths | `STEP_*`, `fx_has`, `fx_add`, `fx_hits`, `fx_first_hit`, `own_runtime_file` | ownership checker | ownership 197/197 | moved |
| `compiler/pipeline/ownership_diagnostics.tg` | diagnostic labels and ordering | `own_class_name`, `own_reason_code`, `own_kind_name`, `own_sort*` | ownership checker and harnesses through direct imports | ownership 197/197 | moved |
| `compiler/pipeline/ownership_ffi.tg` | FFI packed-list storage and drop eligibility | `own_is_ffi_packed`, `own_ffi_preserve_list_header` | ownership checker and drop planner | Windows packed-list lifetime and Linux packed copy-back fixture | moved |
| `compiler/pipeline/ownership_dataflow.tg` | post-MIR control flow and ownership observer | `build_cfg`, `find_leak_candidates`, `own_diff_lines` | ownership checker, `--own-diff` | standalone CFG 9/9 and multi-module build | moved |
| `compiler/pipeline/ownership_state_dataflow.tg` | AST ownership state transfers, joins and borrow liveness | `own_state_*` | `ownership.tg` | `ownership_state_dataflow_probe.tg` | moved |
| `compiler/interp/mir_interp.tg` | interpreter entry facade | `interp_run_mir`, `interp_run_mir_mem`, `interp_main` | CLI and interpreter regression drivers | Windows/WSL session lifetime and callback cleanup checks | verified |
| `compiler/native/win_codegen.tg` | Windows native emission coordinator | `win_cg_program` and compatibility exports | Windows PE writer and existing native consumers | stack and SSA PE byte parity, Windows/WSL self-host | moved |
| `compiler/native/win_codegen_stack.tg` | function-local stack, labels and frame operands | `WinCg`, `win_cg_label_at`, `win_cg_call`, `win_cg_load_name`, `win_cg_store_name` | Windows emission coordinator | MIR driver stack parity for arithmetic, branches, class dispatch and callbacks; invalid stack diagnostic parity | verified |

The `Status` column describes the current implementation boundary, not a plan
to delete a facade. A `pending split` row remains buildable through its current
facade until its target files, importer list and focused tests are verified.
The Resource Inspector checkout still uses the historical module name. Keep
`pipeline_v2.tg` available until that caller uses the canonical facade.

## Ownership

| Current source | Target responsibility | Planned file(s) | Status |
| --- | --- | --- | --- |
| `pipeline/ownership.tg` | value states and state joins | `pipeline/ownership_model.tg`, `pipeline/ownership_state_dataflow.tg` | moved |
| `pipeline/ownership.tg` | function, hoist, block, statement and expression traversal with transfer orchestration | `pipeline/ownership_traversal.tg`, `pipeline/ownership_state_dataflow.tg`; `OwnershipChecker` retains its method API and owns all tables | 66 exact traversal bodies moved; preserved API/state owners; strict self-host and focused parity verified |
| `pipeline/ownership.tg` | path, branch and loop analysis | `pipeline/ownership_paths.tg`, `pipeline/ownership_traversal.tg` | join primitives in paths; stateful branch/loop visits and ordered drop scheduling in traversal |
| `pipeline/ownership.tg` | drop/count generation | `pipeline/ownership_drops.tg`, `pipeline/ownership_compile.tg` | unique drop emission and count planning moved |
| `pipeline/ownership_bridge.tg` | compilation-owned drop plans and independent MIR copies | `DropInfo` owns `DropStores`, `DropTransfers`, and `CountedBindings`; producers pass populated rows to MIR lowering | verified with clone lifetime, strict ownership fixtures and repeated builds |
| `pipeline/ownership.tg`, `pipeline/ownership_checker.tg` | FFI list storage and runtime adapter ownership rules | `pipeline/ownership_ffi.tg` (`own_is_ffi_packed`, `own_manual_names`, `own_manual_kind`, `own_manual_from`); ownership checker; strict self-host, ownership acceptance and runtime contract parity | verified |
| `pipeline/ownership.tg` | diagnostics and public entry point | `pipeline/ownership_diagnostics.tg`, `pipeline/ownership.tg` | facade |

## Interpreter and memory

| Current source | Target responsibility | Planned file(s) | Status |
| --- | --- | --- | --- |
| `interp/mir_interp.tg` | machine and interpreter session state | `interp/machine_state.tg` (`Machine`); Windows repeated-session and FFI tests | moved |
| `interp/mir_interp.tg` | source compilation, run options and MIR session preparation | `interp/compile_session.tg`; Windows cache and invalid-input fixtures | moved |
| `interp/compile_session.tg`, `pipeline/compilation.tg` | `interp_compile_and_run`, `Compilation.retire_ast`, `Compilation.retire_mir` | Source runs retire syntax before invoking the MIR runner and release temporary instruction entries after it returns. Windows and WSL self-host, cache, and diagnostic parity checks | verified |
| `pipeline/pipeline_frontend.tg`, `pipeline/pipeline_driver.tg` | `compile_front_failure`, `compile_program` | Interpreter source errors omit the unused checker. The general compilation API retains its default error session. Windows and WSL compilation-session probes and diagnostic parity | verified |
| `interp/compile_session.tg`, `interp/ffi_callbacks.tg` | `interp/session_metrics.tg` (`interp_phase_start`, `interp_phase_done`, `interp_guest_alloc_report`) | `run --timings` reports compile, prepare, execute and reset times. With `--mem-stats`, prepare and execute also report guest allocation deltas. Windows and WSL Linux CLI checks | verified |
| `interp/opcode_handlers.tg` | native host service dispatch | `interp/host_operations.tg` (`op_host_cwd`, `op_host_monotonic_ms`, `op_host_pid`, `op_host_platform`, `op_host_stdout_ansi`, `op_host_replace`) | interpreter opcodes use the native host runtime; Windows and Linux host-service regression and packaged smoke gates | verified |
| `interp/ffi_callbacks.tg`, `interp/session_metrics.tg` | `interp_run_callback_session` with timing and memory diagnostics enabled | Packaged Windows and Linux repeat returning sessions 100 times. The Windows host allocation report must end at zero live blocks. | verified |
| `interp/ffi_library_cache.tg` | `interp_ffi_load_library`, `interp_ffi_release_libraries`, `interp_ffi_report_lookup` | A one-entry borrowed lookup memo indexes the session-owned DLL ledger. Interpreter decode and callbacks share the ledger. Windows alias, nested callback and loader-detach checks | verified |
| `interp/mir_interp.tg` | MIR declaration indexing, class layouts and virtual tables | `interp/mir_loader.tg`; Windows metadata and decoder probes and WSL dispatch and isinstance comparisons | moved |
| `interp/mir_interp.tg` | MIR operand resolution and label fixups | `interp/mir_decoder.tg`; Windows and Linux decoder checks | moved |
| `interp/mir_decoder.tg`, `interp/mir_loader.tg` | decoder symbol and class scratch ownership | owned decoder records released on returning decode paths; Windows metadata, invalid MIR and repeated decoder-only checks | moved |
| `pipeline/mir_lowering.tg` → `interp/mir_decoder.tg`, `interp/opcode_handlers.tg` | `mi_list_pop_kind`, `op_list_pop` | Interpreter lowering records the element arena when a temporary list transfers an owned slot. The decoder and runtime use it for diagnostic retains. Windows and WSL nested-list and full temporary-list probes passed. | verified |
| `interp/mir_interp.tg` | arena slot initialization, reuse and iterative reference release | `interp/value_arenas.tg` (`mi_arenas_init`, `mi_*_new`, `mi_arena_*`); Windows memory and Linux mixed-arena checks | moved |
| `interp/ffi_callbacks.tg` | returning-session release of string, list and object arena owners after DLL detach | `interp/arena_lifetime.tg`; Windows and WSL 1/10/100-session, returning-error and callback probes | verified |
| `interp/machine_state.tg`, `interp/ffi_callbacks.tg` | returning-session release of `MachineClassFields` and `MachineCallbackArgumentWidths` | `interp/arena_lifetime.tg`; Windows and WSL 1/10/50/100-session loads, returning errors, nested callbacks and DLL detach | verified |
| `interp/machine_state.tg`, `interp/ffi_library_cache.tg` | returning-session release of `MachineNativeCallNames` | `interp/arena_lifetime.tg`; Windows and WSL self-host, DLL detach and nested callback parity | verified |
| `interp/ffi_callbacks.tg`, `interp/string_interner.tg` | retire per-session string and character-cache storage after DLL detach | `interp/string_interner.tg`; returning success and decoder-failure fixture, Windows and WSL repeated-session memory comparisons | moved |
| `interp/ffi_callbacks.tg`, `interp/value_arenas.tg` | retire the guest list arena after DLL detach | `interp/value_arenas.tg`; Windows and WSL 1/10/100-session tests on success and caught exceptions | moved |
| `interp/value_arenas.tg`, `interp/mir_decoder.tg` | ownership of guest tuple descriptors, tuple payload rows and closure captures on returning sessions | `interp/value_arenas.tg`, `interp/arena_lifetime.tg`; consumed by the decoder, opcode handlers and session teardown; `mir_interp_tuple_sessions.tg`, Windows and WSL 1/10/50/100 rounds | verified |
| `interp/ffi_callbacks.tg` | retire the object rows, reference counts and free slots after DLL detach | Windows and WSL 1/10/100-session object workload and nested-arena lifetime checks | moved |
| `interp/value_arenas.tg` | string slots, interning, recycling and indexed-character caching | `interp/string_interner.tg` (`mi_str_new`, `mi_str_recycle`, `mi_str_index`); strict arena probe, Windows parity and WSL smoke | moved |
| `interp/mir_interp.tg` | C word call dispatch and result widths | `interp/ffi_dispatch.tg` (`interp_ffi_dispatch`, `interp_ffi_truncate`, `interp_ffi_ret_code`); Windows nested FFI fixture | moved |
| `interp/machine_state.tg`, `interp/opcode_handlers.tg` | native C-string address and stack-slot tables | `MachineNativeCallRows`; native calls and exception unwind; 1/10/50/100 sessions, raw buffer accounting and callbacks | verified |
| `interp/machine_state.tg`, `interp/arena_lifetime.tg` | release operand, global and argv backing storage at session return | `MachineExecutionStorage`; decoder, dispatch, unwind and callback cleanup; exception, callback and 1/10/50/100-session Windows/WSL checks | verified |
| `interp/compile_session.tg`, `interp/opcode_handlers.tg` | release the formatted interpreter memory report | `interp_mem_report`; normal return and guest exit; Windows allocation profiles and Linux session probes at 1/10/50/100 | verified |
| `interp/machine_state.tg`, `interp/arena_lifetime.tg` | retire dictionary backing rows and callback thunk address storage with the session | `MachineDictArena` and `MachineNativeCallRows`; interpreter, DLL detach and callback dispatch; success and failure workloads at 1/10/50/100 sessions | verified |
| `interp/ffi_callbacks.tg`, `interp/ffi_library_cache.tg`, `interp/arena_lifetime.tg` | `interp_session_reset`, `interp_ffi_release_all`, `mi_arena_reset` | active callback session; DLL detach, pending raw buffer release and disposal of arena owners | verified |
| `interp/ffi_buffers.tg` | transient `c_str_args` allocation, tracking and release; symbols `ffi_buffers_alloc_text`, `ffi_buffers_release`; tests `mir_interp.tg`, Windows FFI focused fixtures, `check_mem.ps1` | `ffi_buffers.tg` | verified |
| `interp/ffi_buffers.tg`, `interp/mir_interp.tg` | per-call ownership of transient FFI argument buffers; Windows callback re-entry and trap fixtures | `interp/ffi_buffers.tg` | moved |
| `interp/opcode_handlers.tg` | retire packed-list FFI cache rows (`op_call_rt_ffipack_forget`, `ffipack_free_blocks`) | interpreter copyback and session teardown | `mir_interp_ffipack_lifetime.tg` checks row bounds and repeated drains on Windows, Linux and Android QEMU/Bionic | verified |
| `interp/opcode_handlers.tg` | retire deleted dictionary lookup keys (`mi_dict_del`, `op_dict_clear`) | interpreter dictionary operations preserve insertion order and missing-key traps | `mir_interp_dict_index_retention.tg` checks bounded rows, duplicates and reinsertion on Windows/Linux | verified |
| `interp/mir_interp.tg` | active callback roots, thunk dispatch and DLL detach ordering; nested sessions and Windows/Linux callback fixtures | `interp/ffi_callbacks.tg` (`interp_run_callback_session`, `interp_cb_dispatch`), `interp/compile_session.tg` | moved |
| `interp/mir_interp.tg` | DLL lookup and per-session loader references | `interp/ffi_library_cache.tg` (`interp_ffi_load_library`, `interp_ffi_get_proc`, session release); Windows private DLL and Linux empty-cache fixtures | moved |
| `interp/mir_interp.tg` | opcode dispatch, fast path and callback re-entry loop | `interp/opcode_dispatch.tg`, `interp/opcode_handlers.tg`; Windows parity and WSL Linux smoke | moved |
| `interp/mir_interp.tg` | exception landing-pad transfers and discarded FFI operand release | `interp/exception_unwind.tg`; Windows exception/memory and Linux smoke passed | moved |
| `interp/mir_interp.tg` | compatibility entry point | `interp/mir_interp.tg` | facade |

## Native backend and DaomaiUI build integration

- `packaging/release_stage.tg` stages the current interpreter on macOS and Android through the portable host capability boundary. `check_macos_packaged_interp.sh` exercises each native Mac archive after checksum and provenance validation.
- `tests/check_selfhost_fixedpoint_linux.ps1` cross-builds the canonical compiler from a Windows DaoMai seed. WSL verifies the Linux fixed point, runs the current stage 3 interpreter with memory diagnostics, and compares the native corpus against the Windows interpreter.
- `packaging/android_release_gate.sh` checks the selected revision's exact ABI archive, interpreter ownership and reset, and native Bionic FFI. The corresponding archive probes passed under QEMU. Verification on an ADB device is pending.
- Split `native/win_runtime.tg` by memory, process, FFI, thread and file APIs.
- Split `native/win_codegen.tg`, `native/linux_codegen.tg` and register allocation by ABI, emit, calls and spills.
- `native/win_codegen.tg` → `native/win_codegen_scan.tg`. `win_scan` indexes flat MIR and returns the program and diagnostics. Windows, Linux and Android native consumers retain their existing entry points. Self-host and FFI, class, MRO and Android shared-library bytes matched.
- `native/x64_regalloc_frame.tg` → `native/x64_regalloc_spill_slots.tg`. `xra_spill_slots` assigns stack displacements and reuses spill slots. Windows SSA passed 0/3/5/13-slot cases with identical PE bytes and allocation dumps.
- `native/ssa_inline.tg` preserves the original `rt.release` when it packs an exact fresh file-byte result. `check_ssa_packed_release.tg` verifies layout, output and shared lifetimes on Windows and Linux.
- Split native runtime/codegen only; keep Windows, Linux and Android backends separate and share ABI/model code.
- `native/armv7_host.tg`: discovers and emits host services, including Bionic imports and SSA label registration. Host-service and shared-object byte parity passed.
- `native/armv7_string.tg` → `native/armv7_string_index.tg`. `armv7_emit_string_index`, `armv7_emit_string_slice`, `armv7_emit_string_ord` and scalar UTF-8 emission. Fourteen ELF images matched and Bionic QEMU output and errors matched in default and release modes.
- `native/armv7_ffi.tg`: owns C export validation, address recording and AAPCS32 argument normalization. ARMv7 shared-object and loader parity passed.
- `native/arm64_ssa.tg`: `arm64_c_export_needs_adapter` and `arm64_emit_c_export_adapter` share the AAPCS64 emitter with outbound calls. Default and release .so parity and API 21/33 Bionic loader checks passed.
- `native/linux_codegen.tg` → `native/linux_ffi_callback.tg`: `linux_ffi_emit_thunk`; SysV x64 callback argument mapping; Linux qsort, eight-argument ABI tests and Linux self-host passed.
- `native/linux_codegen.tg` → `native/linux_ffi_calls.tg`: discover native FFI call metadata for the Linux x64 backend.
- `native/linux_codegen.tg` → `native/linux_codegen_rodata.tg`: encode read-only strings and byte constants. Linux ELF parity and the three locked Android shared-library outputs matched.
- `native/x64_sysv_abi.tg`: share the SysV x64 integer argument register order between Linux outgoing calls, callback thunks and ELF exports. Native Linux arity fixtures, an eight-argument ELF export and Android shared-library parity passed.
- `native/x64_depth_guard.tg`: share depth operations between inlining, SSA and native emission. Windows x64 depth tests and Linux x64 per-thread shared-library tests pass. The Linux release smoke runs `check_linux_depth_library.sh` with the packaged compiler.
- `native/linux_codegen.tg`, `native/linux_elf.tg` and `native/win_x64.tg`: dynamic glibc executables share a TLS template for depth, pending exception and ownership. `native/win_gc.tg` preserves the exception words through finalizers. The Linux release suite repeats the four-thread exception fixture and still checks the shared-library depth ABI.
- `native/linux_ffi_call.tg` → `native/linux_ffi_call_frame.tg`: prepare and restore x64 foreign call frames. Linux ELF byte parity covers up to eight arguments, stack alignment, and preservation of older operands.
- `native/win_runtime.tg` → `native/win_runtime_model.tg`: `TargetEnv`, `WinFloat`, `WinRtFix` and object layout; Windows strict self-build and Linux callback fixture passed.
- `native/win_runtime_model.tg`: `TargetEnvOwned` holds eight managed target helpers, including `WinSizedState` with five fixed-width-operation tables. The scalar-only `TargetEnv` leaf inherits their release mask. `target_env_lifetime.tg` checks populated and replaced helpers and an escaping text alias; Windows/Linux package gates verify teardown and emitted-image comparisons cover sized values and UEFI.
- `native/win_runtime.tg` → `native/win_rt_emit_faults.tg`: `win_rt_emit_faults`, `win_rt_fault_write`, `win_rt_fault_kinds`; Windows strict self-host, native format and fault parity with SSA and stack backends.
- `native/win_runtime.tg` → `native/win_runtime_abi.tg`, `win_runtime_files.tg` and `win_runtime_process.tg`: framed ABI helpers, file operations, argv and process exit; Windows argv and file fixture parity passed.
- `native/win_runtime_process.tg`: Windows EXE and DLL entry emission and stack guarantee setup.
- `native/win_rt_emit_io.tg`: Windows stdout and fatal stderr/exit emission. The shared decimal formatter lives in `native/win_runtime_abi.tg`, beside its frame layout.
- `native/win_runtime.tg` → `native/win_runtime_memory.tg`: `win_rt_emit_alloc`, `win_rt_emit_heap`, `win_rt_grow`, `win_rt_collection_new`; Windows strict self-build and native memory ownership fixtures passed.
- `native/win_runtime.tg` → `native/win_runtime_dict.tg`: `win_rt_emit_dict` and `win_rt_emit_coll` emit dictionary lookup, mutation and iteration. The runtime retains the original call order and uses shared `win_rt_index_check` from `win_runtime_abi.tg`. Windows SSA and stack images and Linux ELF images matched; dictionary ownership and missing-key fixtures passed. Verified.
- `native/win_runtime.tg` coordinates runtime labels and emission order and re-exports the string helpers consumed by native backends.
  - `native/win_runtime_strings.tg` emits decimal conversion, string construction, join, repetition, comparison, substring search and count, ord/chr, and string output. Emitters borrow the caller's assembler and target state and append code to the assembler. The emitted routines borrow input text and list elements. Conversion, concat, join and repeat return owned strings. Comparisons, search, count and ord return scalars. ASCII chr returns an immortal character. Non-ASCII chr returns an owned string.
  - `native/win_runtime_strings_utf8.tg` owns the tag and character-table helpers and emits code-point length, offsets, indexing and slicing. `win_str_tag_of` borrows the input byte list and returns a scalar tag. `win_str_chars_table` transfers a new byte list to the image builder. Index and slice borrow their source, return an immortal table entry when applicable, and otherwise return an owned string. Fused ord/index releases the character it receives from indexing.
- `native/win_runtime.tg` → `native/win_runtime_list.tg`: `win_rt_emit_list` emits list construction, reads, mutation and release of managed elements. Linux uses `win_rt_emit_append_in_capacity` and `win_rt_emit_list_pop_string` while keeping its own list growth routine. Both emitters use the shared slice clamp from `win_runtime_abi.tg`. Windows SSA and stack PE, Linux ELF and Android ARM list-slice probes passed.
- `tests/win_mem9_displaced_strings.tg` checks fresh string replacement and string-key deletion in persistent containers, retained displaced aliases, self-assignment and scalar integer-key deletion controls. `check_mem.ps1` discovers the fixture; `check_displaced_strings.ps1` checks exact source/native markers and zero Windows live blocks at 1/10/100 with release optimization enabled/disabled. Linux source/native semantics also pass. Current dictionary MIR calls `rt_coll_hd_del_s`/`rt_coll_hd_del_w`; the legacy shared native removal label is not the string-key ownership path.
- `native/win_memstats.tg`, `native/win_runtime_memory.tg`: common-heap allocation sites by caller RVA and physical frees. `check_win_alloc_profile.ps1` covers thread concurrency, debug quarantine, table exhaustion, trap behavior and plain memstats.
- `native/win_ffi.tg` → `native/win_ffi_abi.tg`. `win_ffi_emit_call` and `win_ffi_emit_thunk` emit Win64 calls and callbacks with C-width normalization. Windows PE, Linux ELF, MIR, runtime output and error fixtures matched.
- `native/win_ffi.tg` → `native/win_ffi_thread.tg`: Windows native thread creation and join emission. The SSA and stack fixtures matched the previous compiler.
- `native/win_codegen.tg` → `native/win_codegen_calls.tg`: Windows x64 argument register selection and register/stack call emission (`win_arg_reg`, `win_emit_stack_call`, `win_emit_register_call`, `win_emit_stack_closure_call`).
- `native/win_codegen.tg` → `native/win_codegen_model.tg`: `WinProgram`, program indexes and scanner input functions. Seven class fixtures passed in both stack and SSA backends with identical executables.
- `native/win_codegen_stack.tg`: `WinCgScalars` owns scalar cursor state and `WinCgLabels` owns label names, IDs, depths and their index. `WinCg` owns the bounded local and label tables. `win_cg_lifetime.tg` covers cleanup and an escaping diagnostic string.
- `native/win_codegen_model.tg` and `native/win_ffi.tg` own bounded groups in `native/win_codegen_tables.tg` and `native/win_ffi_tables.tg`. Native emitters borrow program, layout, import and callback metadata. The Windows release gate checks that a completed scan releases those tables. Windows/Linux parity and the Android shared-library matrix passed.
- `native/win_memstats.tg`: `WinMemStatsScalars` holds switches and counter labels. `WinMemStats` owns class names, report text and read-only-data offsets. `win_memstats_lifetime.tg` checks populated report teardown and returned text aliases. Packaged Windows/Linux gates cover the fixture.
- `native/win_codegen.tg` → `native/win_codegen_layout.tg`: class field layout, inheritance numbering and method resolution order.
- `native/compile_driver.tg`: retires the build driver's private MIR after the final emitter or diagnostic. The native and WASM retirement probe passed; Windows output matched the baseline byte-for-byte, and the Android shared-library matrix passed structural checks.
- `native/compile_driver.tg`: `BuildInvocationScalars` holds 18 scalar switches and trace settings; `BuildInvocation` owns six managed fields under the existing reference-mask bound. `build_invocation_lifetime.tg` checks defaults, replacement storage, all flags and escaping text under strict memory debug; its opt-in permissive shared-alias case checks a caller's feature list after invocation destruction.
- `rt/json.tg` builds quoted strings in an owned string-fragment list, including on direct module imports; `native/build_reporting.tg` owns encoded fields until JSON assembly finishes. `json_serialization_lifetime.tg` covers Unicode, all escape categories, nested encoding, returned aliases and reporting events. Strict Windows allocation probes finish live0 through 1000 calls; Windows/Linux selfhosts, JSON output/error parity and affected ownership/runtime gates verify the shared implementation.
- `native/win_pe.tg`: PE construction retires its private read-only data buffer after use. EXE and DLL parity checks passed.
- `tests/macos_macho_lifetime.tg` exercises the existing `MachoLayout` and command writers: copied inputs and rodata replacement, borrowed aliases, partial constructor errors, returned imports and emitted image aliases surviving layout destruction. Run modes `ctor`, `populated`, `tables`, `invalid`, `x64`, `arm64` at trailing arguments `1/10/100 mode`. Strict Windows release memory-debug runs end live0 with balanced allocations; Linux source/native semantics pass, and emitted x64/ARM64 images match Windows byte-for-byte. This complements `macos_macho_probe.tg` and its format checker; no native macOS execution or Linux allocation-counter claim is made.
- `vendor/tigr_pe/pe/images/pe_writer.tg` supplies the official v0.2.1 `PeImageNames`/`PeImage` ownership layout. Native PE/EFI emitters use the compatibility entry points. The preserved174-case writer check, EFI structural check and repeated Windows builds verify image identity and complete teardown.
- `native/x64_regalloc.tg` → `x64_regalloc_state.tg`, `x64_regalloc_liveness.tg`, `x64_regalloc_assign.tg`: allocator state, intervals, register assignment and spill slots; Windows SSA parity and Linux inline-depth fixture passed.
- `native/x64_regalloc.tg` → `native/x64_regalloc_split.tg`: `xra_split` mutates the machine IR around loops and `xra_ins_copy` also serves rematerialization. Windows/Linux scalar and rematerialization probes passed. Full-fixture binaries matched the baseline. The module exception landing-pad fix subsequently made the full fixture exit successfully on Windows and Linux, with splitting enabled and disabled.
- `native/x64_regalloc.tg` → `native/x64_regalloc_remat.tg`: `xra_remat` identifies cheap spilled definitions and clones them at plain-operand uses. The allocator facade re-exports the entrypoint and retains rescan coordination; `xra_ins_copy` and `xra_split` stay in the split module. Strict release self-host stages 1/2/3 matched on Windows and Linux. The complete split, rematerialization and join fixtures preserved PE/ELF bytes, allocation dumps, output and zero exits with rematerialization enabled/disabled and with splitting disabled for the split fixture.
- `native/ssa_ir.tg` → `native/ssa_function_tables.tg`: `SsaFn` owns `SsaInstructions` and `SsaBlocks` through lowering, optimization, and native emission. The Windows release allocation probe and the SSA verifier cover their lifetime and layout.
- `native/ssa_build.tg`: `SsaBuild` owns variable and operand tables and `SsaBuildLabels` owns label names, target blocks, binding flags and exception-pad names. `ssa_build_lifetime.tg` checks normal construction and duplicate-label diagnostics. Repeated native builds verify table cleanup and stable generated images.
- `native/ssa_ir.tg` → `native/ssa_backend_tables.tg`: `SsaBackend` owns program, foreign-call, inline-cache and reporting tables. The foreign labels live with their foreign tables so owned fields fit the x64 release mask. The build-result probe checks teardown after the caller consumes the result.
- `native/linux_dyn.tg`: `ElfImports` owns its six import/export lists through the bounded `ElfImportScalars` base/managed-leaf layout, preserving public field paths. `elf_owner_lifetime.tg` checks constructors, populated tables, valid borrows, replacement snapshots and error teardown. `ElfImage` and `Elf32Bionic` already release their fields and remain unchanged; ELF serialization and target runtime setup are outside this owner change.
- `native/arm64_ssa.tg`: `Arm64Frame` owns seven copied tables/snapshots over the six-field `Arm64FrameScalars` base, preserving public fields and constructor behavior. `arm64_frame_lifetime.tg` checks private/returned frames, copied inputs, shared call objects and returned text aliases. Android ARM64 repeated CLI/shared builds finish live=0; macOS ARM64 retains its separate image-writer baseline. No lowering algorithm, ABI, caller or mask-policy change is included.
- `native/x64_regalloc_assign.tg` → `native/x64_regalloc_frame.tg`: spill-frame layout separated from register assignment.
- `native/x64_mir.tg` → `native/x64_machine_tables.tg`: `XmFn` owns the instruction, operand, block, virtual register and allocation tables. Selection, liveness, register allocation and emission share the existing instruction indexes. The Windows release probe checks teardown, and precise liveness matches the baseline.
- `native/win_runtime_files.tg` → `native/win_runtime_file_transfer.tg`: `win_rt_emit_file_transfer` handles whole-file text and byte-list transfers. Windows SSA/stack PE parity and Linux shared helper parity passed.
- `native/x64_emit.tg`: `xe_emit` owns the ordinary entry rank until the borrowed `xe_emit_body` call completes. `x64_ordinary_rank_lifetime.tg` verifies empty-body teardown; recursion, early-return and depth fixtures preserve native output.
- `native/x64_emit.tg` → `native/x64_emit_frame.tg`: shared SSA frame sizing, stack probing, register save/restore and depth-guard entry/exit; Windows PE and WSL ELF parity.
- `native/x64_emit.tg` → `native/x64_emit_float.tg`: SSE2 scalar binary64 slot and register encodings, arithmetic and comparisons (`xe_float_arith`, `xe_float_compare`). The emitter borrows allocated MIR operands and receives the division trap label from the caller. Verified with Windows and WSL Linux float fixture parity and strict self-host.
- The Web capability workflow builds DaoMai from checkout, then runs `daomai install` for the pinned `tigr_daomaiui` release before Web tests.
- The Windows release runs `daomai install` in its source export and builds the Web MCP bridge from the installed DaoMaiUI example.
- `native/arm64_codegen.tg` shares the AAPCS64 export entry between native callback addresses and ELF export values. The ARM64 shared-library callback fixture passed with API 21 and API 33 loaders on physical Android API 33.
- `tigr.modules.lock` records the DaoMaiUI version, asset URL and SHA-256. Release packaging checks that installation preserves the lock bytes.

### POSIX x64 eligibility registry

| Module | Public symbols | Importers | Tests / evidence | Status |
| --- | --- | --- | --- | --- |
| `native/linux_codegen_eligibility.tg` | `LINUX_SSA_OPS`, `linux_ssa_op_allowed`, `linux_sized_op`, `linux_sized_scalar_op`, `linux_ssa_call_allowed` | `linux_codegen.tg` keeps compatibility re-exports and uses the predicates during image preparation | `linux_codegen_driver.tg --eligibility-contract`; exact allow-list/body inventory, source-based Windows/Linux fixed points and native/emission parity | verified |
| `native/linux_codegen_eligibility.tg` | `linux_ssa_region_ok`, `linux_ssa_program_ok` | `linux_codegen.tg` preflight; existing test driver through the facade | Borrow program/MIR metadata and retain module-first/function-order first errors and encountered `LinuxFfiCalls.used` marks. Before/after counters at0/1/10/50/100 match; paired source rejections and FFI execution pass. Runtime setup, fallback diagnostics and all prior runtime imports stay in the coordinator. | verified |

## Refactor gates

- Before each move: record commit, affected importers and baseline tests.
- Move only one responsibility; preserve the old facade until all imports move.
- Run `daomai run` tests and affected native gates after each move.
- Compare compiler RSS at build 1, 10 and 100; inspect arena/cache/FFI counters.
- Update this map and `docs/development/compiler-changes.jsonl` in the same phase commit.
- Remove a facade only after `rg` finds no direct importer and self-host tests pass.

- `native/armv7_ssa.tg` keeps scalar, managed-list and snapshot declarations in bounded owner classes; public frame fields and lowering remain unchanged. `tests/armv7_frame_owner.tg` verifies constructor, populated fields and aliases. Windows strict allocation probes end live0 through100 iterations; Android ARMv7 emission parity and paired QEMU are verified, hardware remains pending.
- `native/linux_bootstrap_runtime.tg` contains the relocation-free byte blobs used by the bootstrap x64 emitter and its concatenated test driver.
- `native/linux_runtime.tg` allocates POSIX x64 runtime labels, preserves emission order and re-exports the runtime emitter helpers.
  - `native/linux_runtime_memory.tg` owns raw and managed heap emission, managed and slot destruction adapters, and collection growth. Emitters borrow the assembler and target state and append code. The emitted allocators return owned storage. Free consumes an address and its associated size. Growth reads the current slot buffer through its owning collection and publishes the new pointer and capacity.
  - `native/linux_runtime_files.tg` owns path staging, file open and whole-file transfers. The emitted routines borrow paths, text and write lists. A short path borrows frame storage. A longer path uses an owned raw buffer that the release helper frees after open. File open transfers the descriptor to its caller, and whole-file reads return owned text or byte lists.
  - `native/linux_runtime_abi.tg` provides the shared write retry and trap emitters for stream output and file transfers. It uses the existing `PosixX64` syscall and adapter boundary.
  - `native/linux_runtime_strings.tg` owns POSIX x64 string construction, scalar conversion, comparison, length and UTF-8 emission. The emitted routines borrow source strings. Construction produces owned strings, while indexed characters and empty slices can come from the shared immortal table.
  - `native/linux_runtime_collections.tg` emits list and dictionary construction and operations using the shared object layout. Its emitters borrow the assembler and target state. Emitted collection mutation uses the heap module for slot growth.
  - `native/linux_runtime_process.tg` emits process exit and argv assembly from the host's borrowed C argument vector. The argv routine builds and returns an owned managed list of copied strings.
  - `native/linux_runtime_io.tg` emits stream output and fatal diagnostics using the shared write loops. It borrows message and output bytes and delegates emission of the exit entry to the process module. The depth trap retains its process-wide termination path.
- `native/linux_codegen.tg`: `_posix_x64_build_image` borrows `input_lines` and owns the distinct rewritten MIR local `lines` through emission and error returns. `linux_rewrite_owner_lifetime.tg` checks real rewritten MIR, unchanged caller aliases, keyword wrapper calls and escaped diagnostics; repeated Linux/Android x86_64 cross-emission and native Linux parity evidence stays in coordination.

- Integrated `fe6f787c` native-product probes verify balanced teardown at0/1/10/50/100 for11 CLI/shared configurations on the Windows host. Source,checksums,RSS and explicit scope: coordination `work/compiler-integrated-retention-fe6f787c`; target execution and device release gates remain separate.

- `native/win_gc.tg` initializes class masks as full64-bit words; signed32-bit constants retain the existing RIP/TLS immediate store. `tests/win_mem9_class_mask_words.tg` covers bits31/32/62, negative scalar successors and alias teardown with9000balanced allocations in1000 rounds.

- `pipeline/mir_class_layout.tg` accepts counted flat `list[str]` fields for wide class masks when M8 is enabled. `tests/win_mem9_wide_text_list.tg` checks that the caller retains a shared list after object teardown. Full-word GC mask initialization remains a prerequisite; nested managed shapes keep their existing restrictions.

- `pipeline/mir_lowering.tg`: collection comparisons hold only proven owned operands through their final builtin borrow. Normal and chained comparisons register exception-site cleanup, preserve middle-operand evaluation and short-circuiting, and leave unproven user dispatch and borrowed runtime results unchanged. `comparison_temp_strict.tg` and `win_mem9_comparison_temporaries.tg` cover strict fresh results and classifier-mode aliases/error paths.

- `pipeline/mir_lower_expr.tg` owns complete stateful expression dispatch/plain/extended lowering and numeric, collection, formatting and object expression helpers as generic functions borrowing the existing lowerer. `mir_lower_comparisons.tg` owns comparison operands, holds/releases, builtin/object/tuple comparisons and chained short circuit. MirLowerer retains every public signature as a delegate; no state owner or execution/drop policy changes. `tests/mir_expression_exports.tg` checks wildcard exports, direct/facade output and shared state counters. Statement lowering and exception rewriting remain in the coordinator.
  - Public `mir_expr_*[L]` and `mir_cmp_*[L]` functions borrow the existing lowerer, AST, type information, input text and output/import buffers. They mutate the same borrowed state and buffers under the facade contracts; no receiver, list or state owner transfers. Bool/int results are scalar values. `mir_expr_coll_tmp` and `mir_cmp_compare_hold` return the existing temporary-name result (the empty hold remains the static empty string); `mir_cmp_compare_temp_drop` returns an opcode constant. Emitted operand releases consume runtime operand counts exactly as before, not the compiler-side buffer owners.
