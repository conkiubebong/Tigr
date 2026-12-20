# tigr_sha256

Hashing for Tigr: SHA-2 (224, 256, 384, 512, 512/224, 512/256), SHA-3 and SHAKE, the legacy MD5 and SHA-1, and constant-time byte comparison. One-shot and streaming APIs. Tested on Windows x64 and Linux x64.

## Install

```
daomai install tigr_sha256
```

## Quick start

```tigr
from sha256 import sha256_hex

def main() -> None:
    print(sha256_hex([97, 98, 99]))    # ba7816bf...

main()
```

Data is a `list[int]` of bytes (0 to 255).

## Imports

| Import | Gives | Page |
|---|---|---|
| `sha256` | SHA-256 and the original block-level helpers | [SHA-2](sha256/docs/sha2.md) |
| `sha2` | the whole SHA-2 family, streaming hashers | [SHA-2](sha256/docs/sha2.md) |
| `sha3` | SHA-3 and SHAKE | [SHA-3 and SHAKE](sha256/docs/sha3.md) |
| `md5`, `sha1` | legacy hashes, not for security | [MD5 and SHA-1](sha256/docs/legacy.md) |
| `subtle` | constant-time comparison and selection | [Constant-time helpers](sha256/docs/constant-time.md) |

Full index: [sha256/docs/README.md](sha256/docs/README.md). Licence: MIT or Apache-2.0.
