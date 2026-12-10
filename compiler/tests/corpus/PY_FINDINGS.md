# CPython 3.11 findings of the corpus (ONO-0462)

Source: `golden/python.jsonl` (recorded CPython 3.11 results) against the baseline verdicts. Nothing here is fixed;
this is the input for the next tasks. "exe" is the program built by `tigrc`.

## WRONG-PY (13 programs after ONO-0474; were 32): tigrc differs from CPython

One line per cause; the first differing output line comes from re-running exe and CPython (stdout split at `\n`).

- Stack depth (2): `stress:deep/plain_tg/recdepth_method_100000` and `recdepth_method_200000`. CPython computes the answer when it
  runs with a raised recursion limit (see "Recording rules"; stdout 7 bytes, exit 0); the exe traps with `stack overflow`
  (exit 70, empty stdout) at 100000+ frames. This is an accepted, documented difference of the current tigrc (fixed stack
  size), not a CPython limit. CPython completed every program of the corpus under the raised limit, so none is without a
  reference because of memory or a crash.- `__del__` is not run when the last reference goes (CPython runs it at once; refcount timing) (5):
  `rs:aggregates_native__018` (line 1: exe `--`, python `del widget 1`), `rs:lists_native__012` (line 2: exe empty, python
  `del 1 2 7`), `rs:lists_native__021` (line 2: exe `1`, python `-10`), `rs:process_io__015` (line 2: exe `0 2`, python `del 1`),
  `rs:native_loop_globals__004` (line 0: exe `30`, python `33`; the destructor adds to a global).
- Default-argument expressions are evaluated at call time, not at `def` time (1): `rs:exceptions_native__007`
  (`def bad(a: int = 1 // 0)`; python raises ZeroDivisionError at the `def`, exit 1, empty stdout; exe line 0 `11`, then traps
  `cannot convert float NaN to integer`, exit 70).
- A keyword-only parameter accepted a positional argument (1): `rs:function_params__014` (`def g(a, *, b)`, call `g(1, 2)`;
  python TypeError, exit 1; exe prints `3`, exit 0).
- Attribute assigned only in the parent `__init__` reads as 0 in a subclass whose `__init__` does not call it (1): `stress:deep/probe/h7`
  (python AttributeError `'D' object has no attribute 'w'`, exit 1; exe prints `0`).
- Float `**` accuracy and error (1): `rs:native_security__015` (line 1: exe `6.244267500698968e+87`, python
  `6.244267500234315e+87`; and `0.0 ** -1`: exe traps exit 70, python ZeroDivisionError exit 1).
- `str.upper()/lower()` use simple, not full, case mapping (1): `rs:native_stdlib_lists__015` (line 0: exe `STRAßE`, python
  `STRASSE`; also final sigma `σασ` against `σας`).
- `repr()` of a `str` returns the text unquoted (1): `stress:tg/06_mutual` (line 4: exe `c True`, python `'c' True`).

ONO-0470: defaults at `def` time (`rs:exceptions_native__007` now SAME-PY), keyword-only parameters
(`rs:function_params__014` now REJECTED-BOTH: a compile error, the Rust oracle rejects it too) and `repr()`
of str fixed. `stress:tg/06_mutual` stays WRONG-PY for another cause (line 19: `tr = []` filled only inside
an unannotated function keeps the type `list[unknown]`, so print shows the words of the elements).
`stress:tg/11_avl` became WRONG-PY (was REJECTED-BOTH: print of a tuple is accepted now; it then traps on a
64-bit `int` overflow where CPython has big ints).

## Without any CPython reference ("not Python")

The recorded run ended with an exception that comes from the Tigr-only part, so the program keeps its Rust-oracle verdict.
553 programs were recorded (Rust oracle rejects, or verdict `WRONG-OUTPUT`/`WRONG-PY`/`SAME-PY`): 240 ran under CPython, 313 are "not Python":

| reason | count | Rust-oracle verdict of these programs |
|---|---:|---|
| NameError (Tigr builtins such as `i32`, `u8`, `mem`, ...) | 128 | 118 REJECTED-BOTH, 10 TIGRC-ACCEPTS-ORACLE-REJECTS |
| ModuleNotFoundError (Tigr modules) | 71 | 70 REJECTED-BOTH, 1 WRONG-OUTPUT |
| IndentationError | 69 | 69 REJECTED-BOTH |
| SyntaxError | 38 | 38 REJECTED-BOTH |
| ImportError | 7 | 7 REJECTED-BOTH |

Still non-SAME and without a reference (11): `rs:ffi_mem__032` (WRONG-OUTPUT; imports the Tigr module `mem`),
`rs:del_name__001` (NameError, `del x` of an unassigned name), and `stress:deep/probe/{mc_257, mc_260, mc_270, mc_280, mc_300,
mc_400}`, `stress:deep/tg/{methodchain_257, methodchain_500, methodchain_2000}` (NameError: unbound-temporary programs; the typed `-> Acc`\nannotation inside `class Acc` is evaluated at `def` time in CPython 3.11. `methodchain_2000` was WRONG-PY before ONO-0474: under the default\nlimit CPython stopped with RecursionError before it reached the NameError; the Rust oracle rejects it with E0406).

Of the 240 that ran under CPython: 97 SAME-PY, 13 WRONG-PY, 129 REJECTED-BOTH (tigrc also rejects, nothing to compare),
1 TIMEOUT (`stress:deep/tg/hiernosuper_400`, tigrc compile timeout, unchanged).


## Recording rules (ONO-0474)

- Recursion limit: every program is first run as before (`runpy.run_path`, default limit 1000). Only a program whose run ends
  with an uncaught `RecursionError` is run a second time, in a thread with a 255 MiB stack (the largest `threading.stack_size`
  Windows CPython accepts; 256 MiB and above raise `ValueError`) and `sys.setrecursionlimit(50000000)`; its record carries
  `"deep": true`. Why not every program: a thread is not the main thread (`signal`, `threading.main_thread()`), so the
  records of all other programs stay exactly as recorded by ONO-0462 by construction. Exit codes are carried over
  (`SystemExit`, uncaught exception = 1 with traceback). 22 programs were re-run: 21 now `ran` with exit 0 (the deepest,
  `recdepth_method_200000`, takes 0.26 s), 1 (`deep/tg/methodchain_2000`) is `not-python` (see above).
- Path independence: both sides replace the program's own path by the token `<PROG>` before hashing (the source path with
  `\` and `/` variants for CPython, the executable's path for the exe; streamed, also across read boundaries; `run_proc(..., subs)`).
  `rs:import_sys_argv__001` and `rs:process_io__003` now record `1\n<PROG>\n` / `<PROG>\n1\n` (9 bytes). Recorded from a copy at
  `F:\tigr-target\tmp\otherdir\deeper dir\` (another directory, with a space) the hashes are identical to the ones recorded in the
  worktree (`d6f0a402...`, `2400f52b...`).
- Selection: the baseline now holds `SAME-PY`/`WRONG-PY` for programs that were `WRONG-OUTPUT` when ONO-0462 recorded, so
  `record-python` selects `WRONG-OUTPUT`, `WRONG-PY` and `SAME-PY` programs as well as the rejected ones (553 as before; the
  old selection would have dropped 21).