# Module map

## Capabilities

Install `tigr_checksums` with `daomai install tigr_checksums`. Public imports `crc32` and `adler32` resolve through the root files `adler32.tg` and `crc32.tg`. `checksums` resolves through `checksums/__init__.tg` and is not yet a declared import in a release. The module has no runtime distribution dependencies. See the [usage page](docs/usage.md).

| Capability | API | Implementation owner |
| --- | --- | --- |
| IEEE CRC-32 of a buffer or a series of blocks | `crc32`, `crc32_update` | `checksums/crc32.tg` |
| Combine CRC-32 values and reuse length operators | `crc32_combine`, `crc32_combine_gen`, `crc32_combine_op` | `checksums/crc32.tg` |
| Adler-32 one-shot, incremental, and combine | `adler32`, `adler32_bytes`, `adler32_update`, `adler32_combine` | `checksums/adler32.tg` |

Verified on Windows x64 and Linux x64.

- Declared import identifiers: `adler32, crc32`

## Source ownership

- `checksums/__init__.tg`
- `checksums/adler32.tg`
- `checksums/crc32.tg`
- `adler32.tg`
- `crc32.tg`

## Public API

- `checksums`: every name of the two lists below, plus `ADLER_BLOCK`.
- `adler32`: `adler32(data)`, `adler32_bytes(data)`, `adler32_update(previous, data)`, `adler32_combine(left, right, right_length)`, `ADLER_MOD`.
- `crc32`: `crc32(data)`, `crc32_update(previous, data)`, `crc32_combine(left, right, right_length)`, `crc32_combine_gen(right_length)`, `crc32_combine_op(left, right, operator)`, `CRC32_TABLE`.

## Dependencies

- `checksums/__init__.tg` → `checksums.adler32`, `checksums.crc32`
- `adler32.tg` → `checksums.adler32`
- `crc32.tg` → `checksums.crc32`
