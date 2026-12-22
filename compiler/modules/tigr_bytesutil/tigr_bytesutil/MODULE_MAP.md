# Module map

## Capabilities

Install `tigr_bytesutil` with `daomai install tigr_bytesutil`. Import `byteints`, `hexcodec` or `strbytes`. There are no external module dependencies. The release declares Windows x64 and Linux x64.

| Task | Public API | Source |
| --- | --- | --- |
| Read and write fixed-width little- and big-endian integers | `byteints.u16le_at`, `u32le_at`, `u32be_checked_at`, `u64le_checked_at`, `u64be_checked_at`, and `append_u32*` / `append_u64*` | `tigr_bytesutil/numeric/endian.tg` |
| Encode raw bytes as lowercase hex or decode hex pairs | `hexcodec.bytes_to_hex`, `hex_to_bytes`, `hex_to_byte_at` | `tigr_bytesutil/encoding/hex.tg` |
| Convert Unicode text to hex-encoded UTF-8 and back | `strbytes.str_to_hex`, `hex_to_str`, `utf8_encode_codepoint_hex` | `tigr_bytesutil/encoding/text.tg` |

Checked integer reads zero-fill beyond the supplied logical length. Hex decoding expects complete lowercase pairs and maps unrecognized digits to zero. Text decoding expects valid UTF-8.

See the [consumer example](../README.md#quick-start) and the [documentation](docs/README.md).

Generated from the current .tg source tree for **tigr_bytesutil**.

- Distribution/import identifiers: `byteints, hexcodec, strbytes`
- Main folder: `tigr_bytesutil/`, importable as `tigr_bytesutil` (not yet listed in `update.json` imports)

## Source ownership

- `tigr_bytesutil/__init__.tg`
- `tigr_bytesutil/encoding/hex.tg`
- `tigr_bytesutil/encoding/text.tg`
- `byteints.tg`
- `hexcodec.tg`
- `strbytes.tg`
- `tigr_bytesutil/numeric/endian.tg`

## Public API

- `tigr_bytesutil/encoding/hex.tg` — `byte_to_hex(b: int)`
- `tigr_bytesutil/encoding/hex.tg` — `bytes_to_hex(data: list[int])`
- `tigr_bytesutil/encoding/hex.tg` — `hex_byte_len(h: str)`
- `tigr_bytesutil/encoding/hex.tg` — `hex_char_to_nibble(c: str)`
- `tigr_bytesutil/encoding/hex.tg` — `hex_nibble_to_char(n: int)`
- `tigr_bytesutil/encoding/hex.tg` — `hex_to_byte_at(h: str, pos: int)`
- `tigr_bytesutil/encoding/hex.tg` — `hex_to_bytes(h: str)`
- `tigr_bytesutil/encoding/text.tg` — `hex_to_str(hex_str: str)`
- `tigr_bytesutil/encoding/text.tg` — `str_to_hex(s: str)`
- `tigr_bytesutil/encoding/text.tg` — `utf8_encode_codepoint_hex(cp: int)`
- `tigr_bytesutil/numeric/endian.tg` — `append_u32be(v: u32, out: list[int])`
- `tigr_bytesutil/numeric/endian.tg` — `append_u32le(v: int, out: list[int])`
- `tigr_bytesutil/numeric/endian.tg` — `append_u64be(v: u64, out: list[int])`
- `tigr_bytesutil/numeric/endian.tg` — `append_u64le(v: u64, out: list[int])`
- `tigr_bytesutil/numeric/endian.tg` — `byte_at(data: list[int], total_len: int, idx: int)`
- `tigr_bytesutil/numeric/endian.tg` — `u16le_at(data: list[int], i: int)`
- `tigr_bytesutil/numeric/endian.tg` — `u32be_checked_at(data: list[int], total_len: int, base: int)`
- `tigr_bytesutil/numeric/endian.tg` — `u32le_at(data: list[int], i: int)`
- `tigr_bytesutil/numeric/endian.tg` — `u64be_checked_at(data: list[int], total_len: int, base: int)`
- `tigr_bytesutil/numeric/endian.tg` — `u64le_checked_at(data: list[int], total_len: int, base: int)`

## Dependencies

- `tigr_bytesutil/encoding/text.tg` → `hexcodec`
- `byteints.tg` → `tigr_bytesutil.numeric.endian`
- `hexcodec.tg` → `tigr_bytesutil.encoding.hex`
- `strbytes.tg` → `tigr_bytesutil.encoding.text`
- `strbytes.tg` → `hexcodec`
- `tigr_bytesutil/__init__.tg` → `tigr_bytesutil.encoding.hex`, `tigr_bytesutil.encoding.text`, `tigr_bytesutil.numeric.endian`
