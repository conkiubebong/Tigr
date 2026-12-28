# Native `str` operations (ONO-0382)

> Command examples using the `tigr` executable in this reference refer to the Rust bootstrap. For current self-hosted usage, see [`daomai`](../../README.md#install).

How `tigr build` (the Cranelift backend plus the `tigr_rt` runtime image) implements `str`, and
why. The reference is the evaluator (`tigr run`): every operation below must give the same
output, the same trap or exception text and the same exit status in both modes. The parity suite
is `crates/tigr_cli/tests/native_strings.rs`.

## Representation (unchanged)

A `str` value is two machine words, `(ptr, byte length)`, over UTF-8 bytes. There is no header
and no terminator. `bytes` and `tracked` share the representation. Two properties of the bytes
are relied on everywhere:

- **immutable**: no operation writes into an existing buffer;
- **never freed**: a buffer is either a constant of the program image or a `tigr_rt_alloc` block
  that is never passed to `tigr_rt_free`.

Because of that, an operation whose result is a part of its operand returns a pointer into the
operand instead of copying: `s[i]`, `s[a:b]` and the pieces of `s.split(sep)` are zero-copy.
`chr(n)` for `n < 128` points into a static 128-byte table. Only `a + b`, `str(int)`,
`str(float)`, `sep.join(xs)` and a non-ASCII `chr` allocate.

## Indexing is by code point

The evaluator's strings are sequences of Unicode code points: `len("chào") == 4`,
`"chào"[2] == "à"`, `"chào"[2:3] == "à"`, `ord("à") == 224`, and `for ch in s` yields four items.
Native code has the same semantics. Storage stays UTF-8, so an index has to be mapped to a byte
offset.

### Design chosen: a small index cache in the runtime, no layout change

`tigr_rt::text::IndexCache` (safe Rust, host-tested) remembers, for the eight texts indexed most
recently:

- the code-point count; the text is ASCII-only exactly when the count equals the byte length;
- for a non-ASCII text, a cursor: the last code point resolved and its byte offset.

The key is the buffer's `(address, byte length)`. That is sound because of the two properties
above: the pair names the same bytes for the whole life of the process. **If `str` buffers ever
become freeable, the cache must be invalidated when a buffer is freed** (or the key must change);
this is the one invariant this design adds.

A text of at most 32 bytes is never cached: scanning it directly costs about as much as a lookup,
and short strings (single characters, hex digit tables) would otherwise evict the long ones.

Cost per operation:

| Text | `len(s)` | `s[i]`, `s[a:b]` |
|---|---|---|
| at most 32 bytes | O(n), n <= 32 | O(n), n <= 32 |
| ASCII-only, in the cache | O(1) | O(1) |
| non-ASCII, in the cache | O(1) | O(distance from the previous index): O(1) amortized for a forward or backward walk (`for ch in s`, `while i < len(s)`), O(n) for a random jump |
| not in the cache | one O(n) scan, then as above | one O(n) scan, then as above |

So the loops the libraries run (`hex_to_bytes`, base64, `inflate(hexdata)`: an index walking an
ASCII text) are linear overall, and so is a walk over a non-ASCII text. Measured by the test
`ns_16_ascii_indexing_is_constant_time`.

Alternatives that were considered:

1. *Scan on every call for "is ASCII"* (no state): byte-exact, but every index is O(n), so the
   loops above are quadratic. Rejected: that is the performance requirement.
2. *An "is ASCII" bit in the value* (a third component, or the top bit of the length): O(1)
   without a cache, but it changes the layout every `components()` user, every `[ptr, len]`
   runtime routine and the `@extern` marshaling see. Rejected as too invasive for this task.
3. *Define native indexing as bytes*: diverges from the evaluator. Rejected by the lead.

### Known limits (follow-ups)

- Random access into a long non-ASCII text is O(n) per index. A real fix is a per-text index
  (for example one byte offset every 64 code points), which needs somewhere to live: a header on
  heap strings, or a larger cache entry.
- More than eight long texts indexed in rotation inside one loop evict each other; each eviction
  costs one scan of the text.
- `str` buffers are never freed, so `out = out + piece` in a loop uses memory quadratic in the
  length of the result. Unchanged by this task (it is how `bytes + bytes` already worked).

## Operations and their runtime routines

All routines are in `crates/tigr_rt/src/ffi.rs`; the arithmetic is in `crates/tigr_rt/src/text.rs`
(its part 1; part 2 of that module is the UTF-8/UTF-16 transcoding behind the FFI string helpers
`encode_utf16z`, `encode_utf8z`, `decode_utf16` and `decode_utf8`, which are native too and are
described in `docs/ffi.md`, "C strings").
A `str` result is written as `[ptr, len]` (two `i64`) through an `out` pointer to a stack slot.

| Tigr | MIR | Runtime routine | Failure |
|---|---|---|---|
| `a + b` | `Binary(StrConcat)` | `tigr_rt_bytes_concat` (shared with `bytes`) | - |
| `str(i)` | `Convert(ToStr)` on `int` | `tigr_rt_int_to_str` (`tigr_fmt::write_int`) | - |
| `str(x)` | `Convert(ToStr)` on `float` | `tigr_rt_float_to_str` (`tigr_fmt::write_float`) | - |
| `str(b)`, `str(None)`, `str(s)` | `Convert(ToStr)` | none: constants / identity | - |
| `len(s)` | `StrLen` | `tigr_rt_str_len` | - |
| `s[i]` | `StrIndex` | `tigr_rt_str_index` (located) | trap `string index out of range: index <i> but length <n>`, status 70 |
| `s[a:b]` | `StrSlice` | `tigr_rt_str_slice` | never (bounds clamp) |
| `ord(s)` | `Ord` | `tigr_rt_str_ord` | `TypeError: ord() expected a character`, status 1 |
| `chr(i)` | `Chr` | `tigr_rt_str_chr` | `ValueError: chr() arg not in range(0x110000)`, status 1 |
| `a < b` (and `<= > >=`) | `Compare(StrOrd)` | `tigr_rt_str_cmp` | - |
| `x in s`, `x not in s` | `Compare(StrContains)` | `tigr_rt_str_search` | - |
| `s.find/rfind/count/startswith/endswith` | `StrCall` | `tigr_rt_str_search` | - |
| `sep.join(xs)` | `StrCall(Join)` | `tigr_rt_str_join` | - |
| `s.split(sep)` | `StrCall(Split)` | `tigr_rt_str_split` (located) | - |
| `fs.read_bytes(path)` | `FsCall(ReadBytes)` | `tigr_rt_fs_read_bytes` (located) | trap, status 70 |
| `s.find(sub, start)` (ONO-0402) | `StrCall(Find)`, two operands | `tigr_rt_str_find_start` | - |
| `s.upper/lower/strip/lstrip/rstrip()` (ONO-0402) | `StrCall` | `tigr_rt_str_transform` | - |
| `s.isalpha/isascii/isalnum()` (ONO-0402) | `StrCall` | `tigr_rt_str_class` | - |
| `s.replace(old, new)` (ONO-0402) | `StrCall(Replace)` | `tigr_rt_str_replace` | - |
| `int(text)`, `int(text, base)` (ONO-0402) | `StrToInt` | `tigr_rt_str_to_int` (located) | trap `ValueError: invalid literal for int() with base <b>: '<text>'`, status 70 |

The formatting of `str(int)` and `str(float)` is the code `print` already used
(`tigr_fmt`), so the text is identical to what `print(x)` writes in both modes.

`int(text)` reads decimal digits. `int(text, 0)` infers base 2, 8 or 16 from
`0b`, `0o` or `0x`. Without a prefix, it reads decimal and permits leading
zeros only for zero. Underscores may separate digits and may follow a matching
base prefix. The result must fit in a signed 64-bit integer.

`ord` and `chr` raise through the uncaught-exception path, as the evaluator does for these two
built-in exceptions.

Since ONO-0402 an I/O failure of `fs.read_text`, `fs.read_bytes`, `fs.write_text`, `fs.remove`
and `fs.list_dir` traps with the evaluator's exact text: the system message of the Win32 error
(`FormatMessageW`, language 0, trailing white space removed, as the host standard library does)
followed by ` (os error <code>)`. `fs.write_bytes` keeps its `os error <code>` text, which the
evaluator was changed to print too (ONO-0393).

`upper`/`lower` use the per-character mappings of `char::to_uppercase`/`to_lowercase` (the ones
`str::to_uppercase`/`to_lowercase` apply). The final-sigma rule of `str::to_lowercase` is
approximated: `core` does not expose the "case-ignorable" property, so a capital sigma becomes
`ς` when a cased letter directly precedes it and none directly follows it. The strip methods
ignore an optional `chars` argument, as the evaluator does.

## Still not native

`format`, the `%` format operator, and `str()` of anything other than
`int`/`float`/`bool`/`None`/`str`. Each is rejected at build time with a message that names the
operation, the source location and the function, for example:

```
error: internal compiler error: code generation failed: str method Format: not supported in native mode yet (ONO-0142) (at main.tg:3:7, in function 'main')
```
