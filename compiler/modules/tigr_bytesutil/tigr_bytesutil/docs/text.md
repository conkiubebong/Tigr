# Text: `strbytes`

Convert a `str` to the hex text of its UTF-8 bytes, and back.

```tigr
from strbytes import str_to_hex, hex_to_str, utf8_encode_codepoint_hex

print(str_to_hex("Tigr"))
print(str_to_hex("é€"))
print(hex_to_str("c3a9e282ac"))
print(utf8_encode_codepoint_hex(128512))
```

This prints `54696772`, `c3a9e282ac`, `é€` and `f09f9880`.

| Function | Gives |
|---|---|
| `str_to_hex(s)` | the UTF-8 bytes of `s` in lowercase hex |
| `hex_to_str(hex_str)` | the text for hex-encoded UTF-8 |
| `utf8_encode_codepoint_hex(cp)` | the UTF-8 bytes of one Unicode code point, in hex |

`hex_to_str` does not validate its input. Give it lowercase hex of complete, valid UTF-8. Digits are decoded as described in [Hexadecimal](hex.md#invalid-input).

`strbytes` also exports `byte_to_hex`, `hex_to_byte_at` and `hex_byte_len` from [`hexcodec`](hex.md).

To get a byte list instead of hex text, pass the result to `hex_to_bytes`:

```tigr
from hexcodec import hex_to_bytes
from strbytes import str_to_hex

print(hex_to_bytes(str_to_hex("é")))
```

This prints `[195, 169]`.
