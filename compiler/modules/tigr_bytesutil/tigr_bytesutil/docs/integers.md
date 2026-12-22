# Integers: `byteints`

Read fixed-width integers from a byte list, and append them to one.

## Read

```tigr
from byteints import u16le_at, u32le_at, u32be_checked_at, u64le_checked_at, u64be_checked_at

data: list[int] = [1, 2, 3, 4, 5, 6, 7, 8]

print(u16le_at(data, 0))
print(u32le_at(data, 0))
print(int(u32be_checked_at(data, len(data), 0)))
print(int(u64le_checked_at(data, len(data), 0)))
print(int(u64be_checked_at(data, len(data), 0)))
```

This prints `513`, `67305985`, `16909060`, `578437695752307201` and `72623859790382856`.

| Function | Bytes | Order | Returns |
|---|---|---|---|
| `u16le_at(data, i)` | 2 | little-endian | `int` |
| `u32le_at(data, i)` | 4 | little-endian | `int` |
| `u32be_checked_at(data, total_len, base)` | 4 | big-endian | `u32` |
| `u64le_checked_at(data, total_len, base)` | 8 | little-endian | `u64` |
| `u64be_checked_at(data, total_len, base)` | 8 | big-endian | `u64` |

Offsets must not be negative.

`u16le_at` and `u32le_at` do not check bounds: the caller supplies all the bytes.

## Short buffers

The `_checked_at` readers and `byte_at` take a logical length, `total_len`. A byte at or past that length reads as zero. `total_len` must not be greater than `len(data)`.

```tigr
from byteints import byte_at, u32be_checked_at

data: list[int] = [1, 2]

print(byte_at(data, len(data), 1))
print(byte_at(data, len(data), 10))
print(int(u32be_checked_at(data, len(data), 0)))
```

This prints `2`, `0` and `16908288` (the bytes `01 02 00 00`).

## Append

Each function appends to the list you pass in.

```tigr
from byteints import append_u32be, append_u32le, append_u64le, append_u64be

out: list[int] = []
append_u32be(u32(258), out)
append_u32le(258, out)
print(out)

wide: list[int] = []
append_u64le(u64(258), wide)
append_u64be(u64(258), wide)
print(wide)
```

This prints `[0, 0, 1, 2, 2, 1, 0, 0]` and `[2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2]`.

| Function | Value type | Appends |
|---|---|---|
| `append_u32be(v, out)` | `u32` | 4 bytes, big-endian |
| `append_u32le(v, out)` | `int` | the low 4 bytes, little-endian |
| `append_u64le(v, out)` | `u64` | 8 bytes, little-endian |
| `append_u64be(v, out)` | `u64` | 8 bytes, big-endian |
