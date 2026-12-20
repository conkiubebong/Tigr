# Checksums from blocks

The incremental and combine functions are available since v0.2.0.

## Incremental updates

Start with `0` for CRC-32 and `1` for Adler-32. Each update takes the value returned by the previous call, which is itself a finished checksum of the bytes so far.

## Combining

To combine two independently computed checksums, pass them in concatenation order with the byte count of the second part. When many right-hand blocks have the same length, make the CRC-32 operator once with `crc32_combine_gen` and reuse it.

```tigr
from crc32 import crc32, crc32_update, crc32_combine, crc32_combine_gen, crc32_combine_op
from adler32 import adler32, adler32_update, adler32_combine

left: list[int] = [49, 50, 51]
right: list[int] = [52, 53, 54, 55, 56, 57]
assert crc32_update(crc32_update(0, left), right) == 0xCBF43926
assert crc32_combine(crc32(left), crc32(right), len(right)) == 0xCBF43926
assert crc32_combine_op(crc32(left), crc32(right), crc32_combine_gen(len(right))) == 0xCBF43926
assert adler32_update(adler32_update(1, left), right) == 0x091E01DE
assert adler32_combine(adler32(left), adler32(right), len(right)) == 0x091E01DE
print("combined checksums match")
```

A negative length raises `ValueError`. See the [API reference](usage.md#api-reference).
