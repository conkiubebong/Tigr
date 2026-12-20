# tigr_checksums

CRC-32 (IEEE, as used by ZIP, PNG and gzip) and Adler-32 (as used by zlib) checksums for Tigr. One-shot, incremental and combine APIs, with no runtime module dependencies. Tested on Windows x64 and Linux x64.

## Install

Run from the consumer project's directory.

```sh
daomai install tigr_checksums
```

## Quick start

```tigr
from adler32 import adler32
from crc32 import crc32

data: list[int] = [49, 50, 51, 52, 53, 54, 55, 56, 57]
assert adler32(data) == 0x091E01DE
assert crc32(data) == 0xCBF43926
print("checksums match")
```

Data is a `list[int]` of bytes (0 to 255).

## Imports

| Import | Gives | Page |
|---|---|---|
| `crc32` | CRC-32: one-shot, update, combine | [Usage](checksums/docs/usage.md), [Blocks](checksums/docs/blocks.md) |
| `adler32` | Adler-32: one-shot, update, combine | [Usage](checksums/docs/usage.md), [Blocks](checksums/docs/blocks.md) |
| `checksums` | both, plus `ADLER_BLOCK`; not in a release yet | [Usage](checksums/docs/usage.md#the-checksums-import) |

Full index: [checksums/docs/README.md](checksums/docs/README.md). Licence: [MIT](checksums/LICENSE-MIT) or [Apache-2.0](checksums/LICENSE-APACHE).
