# tigr_bytesutil

Read integers and convert byte buffers, text and hexadecimal in Tigr. No external dependencies. The release declares Windows x64 and Linux x64.

## Install

```sh
daomai install tigr_bytesutil
```

## Quick start

Save as `app.tg` and run `daomai run app.tg`.

```tigr
from byteints import u16le_at
from hexcodec import hex_to_bytes
from strbytes import str_to_hex

print(u16le_at(hex_to_bytes("3412"), 0))
print(str_to_hex("Tigr"))
```

This prints `4660` and `54696772`. Byte buffers are `list[int]` with values from 0 to 255.

## Imports

| Import | Gives | Page |
|---|---|---|
| `byteints` | fixed-width little- and big-endian integers | [Integers](tigr_bytesutil/docs/integers.md) |
| `hexcodec` | bytes to lowercase hex and back | [Hexadecimal](tigr_bytesutil/docs/hex.md) |
| `strbytes` | text to hex-encoded UTF-8 and back | [Text](tigr_bytesutil/docs/text.md) |
| `tigr_bytesutil` | all of the above; not in release v0.1.5 | [The single import](tigr_bytesutil/docs/README.md#the-single-import) |

Full index, including how to run the test: [tigr_bytesutil/docs/README.md](tigr_bytesutil/docs/README.md). Licence: [MIT](tigr_bytesutil/LICENSE-MIT) or [Apache-2.0](tigr_bytesutil/LICENSE-APACHE).
