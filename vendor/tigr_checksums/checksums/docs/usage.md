# Usage

## Install

Run from the consumer project's directory.

```sh
daomai install tigr_checksums
```

You can also pass the ZIP URL from the [latest release](https://github.com/conkiubebong/tigr_checksums/releases/latest) to `daomai install`.

## One-shot checksums

The released imports are `crc32` and `adler32`. Save this as `app.tg` and run `daomai run app.tg` after installation.

```tigr
from adler32 import adler32
from crc32 import crc32

data: list[int] = [49, 50, 51, 52, 53, 54, 55, 56, 57]
assert adler32(data) == 0x091E01DE
assert crc32(data) == 0xCBF43926
assert crc32([]) == 0
assert adler32([]) == 1
print("checksums match")
```

To checksum data in several pieces, see [Checksums from blocks](blocks.md).

## The `checksums` import

`checksums` re-exports the public API of both checksums. It is the only import that gives `ADLER_BLOCK`. `adler32_bytes` is also exported by `adler32`, but it is newer than v0.2.0 and not in a release yet.

This import is not in a release yet. Use it from a source checkout by passing the repository root: `daomai run app.tg --path path/to/tigr_checksums`.

```tigr
from checksums import adler32, adler32_bytes, crc32

data: list[int] = [49, 50, 51, 52, 53, 54, 55, 56, 57]
packed: bytearray = bytearray(len(data))
for i in range(len(data)):
    packed[i] = u8(data[i])
assert adler32_bytes(packed) == adler32(data)
assert crc32(data) == 0xCBF43926
print("checksums match")
```

`adler32_bytes` computes Adler-32 of a packed `bytearray` without building an integer list. It has no incremental form and there is no `crc32` equivalent.

## API reference

Pass a buffer or block as `list[int]`, with each byte in `0..255`; the functions do not check the range. Checksums are unsigned 32-bit values represented as Tigr `int`.

| Name | Imports | Behavior |
| --- | --- | --- |
| `adler32(data)` | `adler32`, `checksums` | Adler-32 with the initial value `1`. Empty input returns `1`. |
| `adler32_bytes(data)` | `adler32`, `checksums` | The same for a `bytearray`. Not in a release yet. |
| `adler32_update(previous, data)` | `adler32`, `checksums` | Extend an Adler-32 with a block of bytes. |
| `adler32_combine(left, right, right_length)` | `adler32`, `checksums` | Combine two checksums in concatenation order. |
| `ADLER_MOD` | `adler32`, `checksums` | Modulus `65521` of the two Adler sums. |
| `ADLER_BLOCK` | `checksums` | Bytes added between two modulo reductions (1048576). |
| `crc32(data)` | `crc32`, `checksums` | Reflected IEEE CRC-32, the variant used by ZIP and PNG. Empty input returns `0`. |
| `crc32_update(previous, data)` | `crc32`, `checksums` | Extend a CRC-32 with a block of bytes. |
| `crc32_combine(left, right, right_length)` | `crc32`, `checksums` | Combine two CRC-32 values in concatenation order. |
| `crc32_combine_gen(right_length)` | `crc32`, `checksums` | Make a reusable operator for a right-hand byte count. |
| `crc32_combine_op(left, right, operator)` | `crc32`, `checksums` | Combine two values with that operator. |
| `CRC32_TABLE` | `crc32`, `checksums` | Lookup table of the CRC. Treat it as read-only. |

`adler32_combine`, `crc32_combine` and `crc32_combine_gen` raise `ValueError` for a negative length.

## Migration

- v0.2.0 had no breaking changes: every name kept its behavior.
- The entry files `crc32.tg` and `adler32.tg` moved from `checksums/exports/` (v0.1.x) to the repository root. The import names did not change.
