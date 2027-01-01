# mircheck: static release-exactly-once check of the MIR

`mircheck.tg` reads the text that `daomai build --emit-mir <file>` writes and reports, per
function, values that are not released exactly once on every path: never released, released
on only some paths, overwritten, dropped as a temporary, or released twice. The analysis is
in `mircheck_core.tg`; its tests are `compiler/tests/check_mircheck.tg`.

```sh
daomai build compiler/tools/mircheck.tg --path compiler --release -o mircheck
mircheck --allow compiler/tests/mircheck_allow.txt program.mir list.txt
```

A `.txt` argument lists one MIR file per line. Exit status 1 means a finding that the allow
list does not cover, a function that did not converge, or an unknown instruction.

## When CI reports `NEW`

The line names the function, the allocating instruction (`alloc@`), where the value was lost
(`seen@`, both counted from `func_begin`) and the variables that still hold it. Fix the
lowering. Add an allow line only with a class and a reason; a confirmed leak is `debt`.
A new MIR instruction must be taught to `step` in `mircheck_core.tg`.

## Limits

The MIR has no types, so ownership is inferred from the instructions that make and consume
values. Not followed: `list_pop`, `fn_call` results, most `rt_*` results, values inside
containers and fields, globals. The bodies of `rt_*` and `__finalize:*` functions are not
checked. The run-time routines that take a count (`rt_coll_hd_set*`, `rt_coll_list_insert`)
are named in the checker. A clean result is therefore not a proof; the run-time
`--mem-stats` gates stay.
