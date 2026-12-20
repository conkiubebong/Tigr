# SHA-2

## One-shot

```tigr
from sha2 import sha256_hex, sha512

def main() -> None:
    print(sha256_hex([97, 98, 99]))        # ba7816bf...
    print(len(sha512([97, 98, 99])))       # 64

main()
```

`sha224`, `sha256`, `sha384`, `sha512`, `sha512_224` and `sha512_256` return the digest bytes. The same names with `_hex` return lowercase hex.

## Streaming

Use a hasher when the data arrives in pieces.

```tigr
from sha2 import new_sha256

def main() -> None:
    h = new_sha256()
    h.update([97, 98])
    h.update([99])
    print(h.hexdigest())                   # ba7816bf...

main()
```

| Method | Effect |
|---|---|
| `update(data)` | add bytes |
| `update_range(data, start, end)` | add `data[start:end]` without copying |
| `digest()`, `hexdigest()` | digest of everything so far; more data may follow |
| `finalize()` | digest without the copy; call `reset()` before reusing the hasher |
| `copy()`, `reset()` | duplicate or restart the state |

Constructors: `new_sha224`, `new_sha256`, `new_sha384`, `new_sha512`, `new_sha512_224`, `new_sha512_256`, and `new_hasher(name)` for a name such as `"sha256"` or `"SHA-512"`.

## The `sha256` import

`from sha256 import sha256, sha256_hex` is the original name of this module. It also keeps the block-level helpers of earlier releases (`sha256_h0`, `sha256_k`, `sha256_compress`, `rotr32`, `be_word_from`, `u32_to_be_bytes`). New streaming code should use `sha2`.
