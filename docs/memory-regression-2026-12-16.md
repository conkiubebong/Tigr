# Native memory regression audit (2026-12-16)

The audit uses a self-hosted compiler rebuilt from the current checkout and runs
the Windows native stack and SSA targets with `--mem-stats --mem-debug`.

## Results

The hand-written MIR suite passed all seven programs, including the 100,000-node
and 10,000,000-node destruction stress cases. Every case reported `live=0`.

The ownership regression suite also passed `win_mem9_str`, dictionaries and the
owned-subexpression cases with `live=0`.

`win_mem9_ownership_variant13_gamepad_open` initially reported:

```
alloc=1016 free=500 live=516
```

The leak was the 500 constructor temporaries passed to a function whose body
combined scalar field reads with a method call on the same parameter. The
`call_safe` fast path treated the method receiver as opaque and refused to
release the temporary. After commit `a6ed35e`, the same probe reports:

```
alloc=1016 free=1000 live=16
```

The 500 application objects are now freed. The remaining 16 allocations are
the known float runtime working-set cache. A minimal float-only probe reports
17 live allocations and its table identifies the five reusable `RT_FLOAT_*`
lists plus their slots and associated runtime values. This is not yet accepted
as a zero-leak result: the gate still keeps variant 13 visible until the cache
baseline is represented explicitly and compared separately from per-iteration
growth.

`win_mem9_str` now reports `live=0`; its stale exception entry was removed in
commit `8770859`.

## Rules

An application port is not declared memory-safe from process RSS alone. A
compiler change needs a minimal reproducer, allocation counters, stack/SSA
comparison, a permanent regression test, and a self-host rebuild. Runtime
caches and intentional cycles must be measured as baselines, not silently
added to an exception list.
