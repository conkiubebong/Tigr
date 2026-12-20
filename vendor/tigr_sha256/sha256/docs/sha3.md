# SHA-3 and SHAKE

## Fixed-size digests

```tigr
from sha3 import sha3_256

def main() -> None:
    print(len(sha3_256([97, 98, 99])))     # 32

main()
```

Also `sha3_224`, `sha3_384` and `sha3_512`.

## Extendable output (SHAKE)

```tigr
from sha3 import shake128, new_shake256

def main() -> None:
    print(len(shake128([97, 98, 99], 100)))    # 100
    x = new_shake256()
    x.update([1, 2, 3])
    print(len(x.read(48)))                     # 48

main()
```

`read(n)` returns the first `n` output bytes of what has been absorbed and leaves the state unchanged, so two calls with the same `n` give the same bytes.

## Streaming

`new_sha3_224`, `new_sha3_256`, `new_sha3_384`, `new_sha3_512`, `new_shake128` and `new_shake256` return a `Sha3` with `update`, `update_range`, `digest`, `hexdigest`, `read`, `copy` and `reset`.
