# Triage of WRONG-OUTPUT and CRASH verdicts (ONO-0435)

Run on main 8f7365c, `tigrc2.exe` (705,024 bytes), oracle `.scratch/bin-sh2/tigr.exe`. Each reproducer is
below 20 lines; "oracle" = Rust-hosted `tigr run`, "py" = CPython 3.11, "tigrc" = native executable of the
self-hosted compiler. Inside a cause, the corpus programs it explains are listed (all in `../SUMMARY.md`).

| # | cause | reproducer | oracle | tigrc | py | who is wrong |
|---|---|---|---|---|---|---|
| 1 | Integer overflow wraps silently (no trap) | `overflow_add.tg`, `overflow_mul.tg` | trap, exit 70 | prints wrapped value, exit 0 | big integer (no limit) | tigrc: the language traps (oracle `run` and `build` agree) |
| 2 | Integer `//` and `%` by zero: wrong exit status | `div_zero_exit.tg`, `mod_zero_exit.tg` | `ZeroDivisionError`, exit 1 | `trap: division by zero`, exit 70 | exit 1 | tigrc (oracle `build` and `run` and CPython all give 1; stdout is equal, only the status differs) |
| 3 | `str` is a byte string: `len`, index, slice, `ord`, `chr` count UTF-8 bytes for non-ASCII text | `str_unicode_len.tg`, `chr_unicode.tg` | code points (4, 3) | bytes (5, 9), broken slice | code points | tigrc |
| 4 | Duplicate key in a dict literal: first wins | `dict_dup_key.tg` | 6 (last wins) | 2 | 6 | tigrc |
| 5 | `__del__` is never called | `del_destructor.tg` | prints `-1 3 -3` | prints `3` | same as oracle | tigrc (not implemented; the Rust-hosted frees on replacement) |
| 6 | `super()` inside an inherited method | `super_inherited.tg` | `trap: stack overflow` | 11, 11 | 11, 11 | the ORACLE (`C().m()` re-enters `B.m` forever); tigrc is right |
| 7 | Stack exhaustion kills the process instead of trapping | `stack_overflow_trap.tg` | `trap: stack overflow`, exit 70 | exit 0xC00000FD | RecursionError exit 1 | tigrc (no guard, no trap) |
| 8 | Stack reserve too small: ordinary recursion of 40,000 frames dies | `recursion_depth_50000.tg` | prints 50000 (works to ~75,000) | 0xC00000FD (works to 30,000; 15,000 frames with 10 locals already die) | RecursionError at 1,000 | tigrc (reserve of the PE image; the oracle's limit is higher) |
| 9 | Function with about 2,900 or more locals: access violation | `gen_manylocals.py 4000` | 938359 | 0xC0000005 | 938359 | tigrc (frame larger than the stack probe distance; oracle handles it) |
| 10 | Not wrong: `sys.argv[0]` is the path of the program | `sys_argv0.tg` | the .tg path | the .exe path | the .tg path | neither: environment-dependent output; `import_sys_argv__001`, `process_io__003` |
| 11 | Oracle limit, not a tigrc fault: `mem.alloc` is unsupported in `tigr run` | `rs:ffi_mem__032` | trap, exit 70 | runs | n/a | the oracle (interpreter has no raw memory); needs a hand-written expected file |

Mapping of the 23 WRONG-OUTPUT and 31 CRASH programs of the full run (counts from `results.jsonl`):

- 1 (overflow): `rs:build__001`, `cli__001`, `native_list_access__028`, `native_security__013`, `native_strings__029`.
- 2 (exit status of `//` `%` by zero): `rs:build__002`, `cli__002`, `cli_conformance__004`, `cli_conformance__018`, `eval_command__007`, `native_security__012`, `native_security__014`.
- 3 (unicode `str`): `rs:builtins_ono0412__001`, `native_strings__003`, `native_strings__009`, `native_strings__030`, `lib:tigr-bytesutil/smoke_test` (`str_to_hex(chr(0xE9))` gives `c383c2a9`).
- 4: `rs:dict_literals__002`. 5: `rs:lists_native__021`. 6: `stress:deep/probe/s1`. 10: two `sys.argv` programs. 11: `rs:ffi_mem__032`.
- CRASH 7/8: `rs:native_security__005`, `rs:security__018`, and 27 `stress:deep/*` programs (`recdepth_*`, `probe/c`, `r1`, `so1`, `so2`).
- CRASH 9: `stress:deep/tg/manylocals_5000` and `deep/plain_tg/manylocals_5000`.

## After the merge of `sh/integration2` (ONO-0437)

Run on `sh/integration3`, `tigrc2.exe` 1,217,024 bytes, golden mode, same oracle. Counts, baseline of main
-> now: SAME 586 -> 880, TIGRC-REJECTS 762 -> 478, WRONG-OUTPUT 23 -> 13, CRASH 31 -> 31 (the same 31
programs), TIGRC-ACCEPTS-ORACLE-REJECTS 66 -> 80, REJECTED-BOTH 465 -> 451. No program that was SAME has
another verdict.

Causes of the table above that are gone: 1 (overflow traps: ONO-0424), 2 (`//` and `%` by zero are
`ZeroDivisionError`, exit 1: ONO-0419), 4 (a repeated key in a dict literal: last wins, ONO-0423). Their 13
programs are SAME. Still open: 3, 5, 6, 7, 8, 9, 10, 11.

Programs that moved to a dangerous verdict, each looked at:

| # | cause | reproducer | oracle | tigrc | who is wrong | programs |
|---|---|---|---|---|---|---|
| 3 | (as above) `str` is a byte string | `str_unicode_len.tg`, `chr_unicode.tg` | code points | bytes | tigrc | new WRONG-OUTPUT, were TIGRC-REJECTS: `lib:DaomaiUI/test_dui_textedit` (word motion in `chào bạn`: 6 instead of 5), `lib:tigr-viewphone-core/test_control` and `test_wire` (`chr(0xE9)` encodes as `c383c2a9`) |
| 12 | A block header at the end of the file without a block is accepted | `missing_block_eof.tg` | `error[E0101]: expected an indented block` | compiles, prints nothing, exit 0 | tigrc (`Parser.parse_block` returns an empty block when no INDENT follows; CPython: IndentationError). Old class (15 programs in the baseline of main); belongs to the strict front end of ONO-0426 | new: `rs:ffi__073`, `ffi__076`, `regression__041`, `regression__061` (their first line is accepted now) |
| 13 | An ownership rule of the oracle is not checked on tigrc's compile path | `unbound_temporary.tg` | `error[E0406]: the list built here is an unbound temporary` | prints 4 (as CPython) | tigrc accepts more: the ownership checker (`ownership.tg`, ONO-0432) is not part of `tigrc <file> -o` | new: `rs:ffi_mem__015` |
| 14 | The oracle does not have the construct yet; tigrc has it | `oracle_planned_features.tg` | `error[E0390]` / `E0290` / `E0302` "not supported yet (planned for G2)" | the output of CPython 3.11 | the oracle is behind; tigrc agrees with CPython on all nine | new: `rs:augmented_assign__011` (`+=` of lists), `cli_conformance__015` (comprehension as an argument), `hash_protocol__005` (int dict key), `slices__010` (slice step), `slices__013` (slice assignment), `stress:deep/plain_tg/loopnest_2` (`while ... else`), `rdatatree_8`, `_12`, `_16` (`__init__` parameters without annotations) |

Fixed in ONO-0437 instead of listed (they were WRONG-OUTPUT after the merge, exit 70 where the oracle exits 1):
`rs:native_conformance__007` (`//` by zero on `u8`), `native_conformance__008` (negative shift count on `u8`),
`security__013` and `security__014` (`range()` step 0). The oracle raises `ZeroDivisionError` / `ValueError`
there and `except` catches them; tigrc now does the same (`win_test_exc_sized.tg`, `win_test_exc_uncaught_fx*.tg`,
`win_test_coll_trap_range.tg`).

The 13 WRONG-OUTPUT programs now: cause 3: `rs:builtins_ono0412__001`, `native_strings__003`, `__009`, `__030`,
`lib:tigr-bytesutil/smoke_test` and the three new ones; 5: `rs:lists_native__021`; 6: `stress:deep/probe/s1`;
10: `rs:import_sys_argv__001`, `process_io__003`; 11: `rs:ffi_mem__032`.

With `TIGRC_EXTRA_ARGS=--backend=ssa` the verdicts are the same for every program except the ones listed in
`native/README_WIN.md`, section ONO-0437.

## After modules and the strict front end (ONO-0438)

Run on `sh/modules2`, `tigrc2.exe` 1,287,168 bytes, golden mode, same oracle. Counts, baseline of
`sh/integration3` -> now: SAME 880 -> 897, TIGRC-REJECTS 478 -> 458, WRONG-OUTPUT 13 -> 16, CRASH 31 -> 31
(the same 31 programs), TIGRC-ACCEPTS-ORACLE-REJECTS 80 -> 54, REJECTED-BOTH 451 -> 477. No program that was
SAME has another verdict. Every program whose verdict changed:

- **26 TIGRC-ACCEPTS-ORACLE-REJECTS -> REJECTED-BOTH** (cause 12 is gone, and its relatives): a block header
  without a block (19 programs: `rs:ffi__021`, `__027`, `__031`, `__073`, `__076`, `formatter__004`,
  `g7_conformance__039`, `__045`, `native_security__006`, `regression__016`, `__020`, `__038`, `__041`, `__044`,
  `__057`, `__061`, `__062`, `__065`, `security__019`), an unclosed bracket (`rs:eval_command__006`,
  `g7_conformance__029`, `__037`, `test_runner__010`), a missing `:` (`rs:ffi__103`), a module that does not
  exist (`rs:cli_conformance__024`, `modloader_imports__048`). The message is the oracle's in each.
- **17 TIGRC-REJECTS -> SAME** (programs of several files, rejected before because of their imports):
  `lib:DaomaiUI/test_dui_anim`, `_core`, `_damage`, `_grid`, `_image`, `_interact`, `_kit`, `_paint`,
  `lib:tigr-image/verify_fixture`, `verify_gray`, `verify_gray_alpha`, `verify_rgb`, `verify_tiny`,
  `lib:tigr-minidb/test_enc_import`, `lib:tigr-zip/read_real_zip`, `rs:modloader_imports__012`,
  `rs:module_system__011`.
- **3 TIGRC-REJECTS -> WRONG-OUTPUT**, cause 3 (`str` is a byte string), nothing of the module system:
  `lib:DaomaiUI/test_dui_layers` (`selection end = caret got 9 want 8` after selecting `chào`),
  `test_dui_raster` (`unknown glyph: 5x7 outline = 20 pixels got 29 want 20` for the text `é`),
  `test_dui_widgets` (`caret after 8 characters got 149 want 113` after typing `chào bạn`). They compile now
  that their modules load and end at their first check on non-ASCII text (a failed assertion, exit 70). This is why the
  count of WRONG-OUTPUT grew and the baseline was refreshed by hand.

The 16 WRONG-OUTPUT programs now: cause 3: the eight of ONO-0437 and these three; 5: `rs:lists_native__021`;
6: `stress:deep/probe/s1`; 10: `rs:import_sys_argv__001`, `process_io__003`; 11: `rs:ffi_mem__032`.
