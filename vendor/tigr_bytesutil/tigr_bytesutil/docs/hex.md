# Hexadecimal: `hexcodec`

Convert byte lists to lowercase hex and back.

## Encode and decode

```tigr
from hexcodec import bytes_to_hex, hex_to_bytes, hex_to_byte_at, hex_byte_len, byte_to_hex

print(bytes_to_hex([0, 255, 16, 171]))
print(hex_to_bytes("00ff10ab"))
print(hex_to_byte_at("00ff10ab", 2))
print(hex_byte_len("00ff10ab"))
print(byte_to_hex(171))
```

This prints `00ff10ab`, `[0, 255, 16, 171]`, `255`, `4` and `ab`.

| Function | Gives |
|---|---|
| `bytes_to_hex(data)` | the hex text of a byte list |
| `hex_to_bytes(h)` | the byte list of a hex text |
| `byte_to_hex(b)` | two digits for one byte |
| `hex_to_byte_at(h, pos)` | the byte in the two characters starting at character offset `pos` |
| `hex_byte_len(h)` | the number of complete pairs, rounded down for an odd length |
| `hex_char_to_nibble(c)` | the value 0 to 15 of one digit |
| `hex_nibble_to_char(n)` | the digit for a value 0 to 15 |

## Invalid input

Decoding does not report errors. Check untrusted text before you decode it.

- Only `0`-`9` and lowercase `a`-`f` are digits. Every other character, uppercase `A`-`F` included, decodes as zero.
- `hex_to_bytes` needs an even length, and `hex_to_byte_at` needs both characters of the pair.

```tigr
from hexcodec import hex_to_bytes, hex_char_to_nibble

print(hex_to_bytes("FFzz"))
print(hex_char_to_nibble("A"))
```

This prints `[0, 0]` and `0`.
