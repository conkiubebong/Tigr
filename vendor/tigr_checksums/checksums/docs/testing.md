# Testing

Tests live in `tests/` of the repository and are not part of the release ZIP. From a clean checkout, with `daomai` on the path:

```sh
powershell -NoProfile -ExecutionPolicy Bypass -File tests/run_tests.ps1
```

- `tests/test_checksums.tg`: published check values (`123456789`, the fox sentence, `Wikipedia`), 323 differential vectors made by Go `hash/crc32` and `hash/adler32` (lengths 0 to 300, the block edges 1023/1024/1025, 5551/5552/5553, 65535/65536/65537, 1048575/1048576/1048577, up to 5 000 000 bytes of `0xff` to stress the deferred modulo; generator `tests/generators/go/checksumgen`), `adler32_bytes`, incremental updates at awkward split points, byte-by-byte updates, `crc32_combine`, `adler32_combine` and the cached CRC operator.
- `tests/smoke_test.tg`: a short known-answer check.

## zlib comparison

`tests/chunks.tg` is not run by `run_tests.ps1`. It compares update and combine results with vectors written by `tests/zlib_reference.py`, which needs Python 3 and a system zlib library (run here under Linux):

```sh
python3 tests/zlib_reference.py vectors.txt
daomai build tests/chunks.tg --path . -o chunks.exe
./chunks.exe vectors.txt
```
