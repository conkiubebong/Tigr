# Float cache regression evidence — 2026-12-16

The new `compiler/tests/check_float_cache.ps1` builds
`win_test_float_cache_bound.tg` with `--mem-stats`, runs the same workload at
500 and 1000 iterations, and rejects a live-allocation increase above the
configured bounded-cache allowance.

Stack backend:

```text
small=500 live=20 alloc=528 large=1000 live=20 alloc=1030 live_delta=0
FLOAT-CACHE-BOUND-OK
```

SSA backend:

```text
500:  alloc=528 free=508 live=20
1000: alloc=1030 free=1010 live=20
```

Allocation count grows with temporary work, while live allocations remain at
the same bounded float-runtime baseline. This prevents a cache baseline from
being mistaken for permission to accept a linear leak.
