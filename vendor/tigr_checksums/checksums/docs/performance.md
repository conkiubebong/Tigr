# Performance

Recorded with a native release build (DaoMai 0.2.4, Windows x64) on 1 MiB buffers with [the benchmark](../../tests/benchmarks/bench_checksums.tg). Results depend on the machine and compiler.

| Function | MB/s |
| --- | --- |
| `adler32` before (a modulo per byte) | 90 |
| `adler32` now (modulo once per 1 MiB block) | about 1240 |
| `crc32` (one table lookup per byte) | about 315 |

`adler32_update` adds bytes into two 64-bit sums and reduces them modulo 65521 once per `ADLER_BLOCK` (1 MiB) instead of once per byte. The sums cannot overflow in that span (about 2**48 at most), so the result is the same as the per-byte version; zlib needs a 5552-byte block only because it uses 32-bit sums.

To measure, from a source checkout:

```sh
daomai build tests/benchmarks/bench_checksums.tg --path . --release -o bench_checksums.exe
./bench_checksums.exe
```
