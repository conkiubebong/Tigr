# ViewBoost/Tigr 0.2.29 integration and memory audit (2026-12-17)

Build time is excluded. The test used the locally built and then installed
DaoMai 0.2.29 release binary.

| check | result |
| --- | ---: |
| `app/run.tg`, 100 `/api/health` requests | 100 OK, 0 failed |
| server RSS during 100 requests | 45,740,032 bytes first/last/peak |
| 200,000 loopback requests, 32 workers | 200,000 OK, 0 failed |
| 200,000 loopback elapsed time | 22,495 ms |
| 200,000 loopback RSS | 45,453,312 bytes first/last/peak (44 samples) |
| compiler exit cleanup | 18/18 tests, every normal/sys.exit/uncaught path `live=0` |
| managed list clear regression | `alloc=2010 free=2010 live=0` |
| release assets | 11, all checksum-verified |

The release matrix built Windows x64, Linux x64, macOS x64, macOS ARM64,
Android ARM64, and Android ARMv7. The exact published Android archives were
downloaded and executed on API 36 hardware; both printed `DaoMai 0.2.29`,
built the smoke program, and printed `download-smoke 10`.

The ARM list-clear runtime is native code, not a compatibility shim. It keeps
the loop state on the stack across managed `release` calls, preventing the
Windows-only `rt.list_clear_refs` bootstrap failure.
