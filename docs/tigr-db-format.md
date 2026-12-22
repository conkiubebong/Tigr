# tigr-db on-disk page format (TDB-1, format version 1)

Status: format version 1, encode/decode implemented and tested. This document transcribes
`planning/design/tigr-db-design-2026-12-06.md` section 3 (the design) into the exact,
implementer-facing byte layout, plus the specific choices TDB-1 made where the design doc
left a choice open. The reference implementation (pure, in-memory encode/decode, no file
I/O) is `compiler/tests/tigrdb_format_vectors.tg`; see that file's header comment for
why it lives there rather than under `compiler/runtime/` (packaging is an open decision for
the lead, design doc section 10 item 1, to be made before TDB-2).

All integers little-endian unless stated otherwise. Page ids are `u32`. Default page size is
4096 bytes; the format supports any power of two from 512 to 65536 (the page-size field is
validated by the reader, not hardcoded).

## 1. Meta pages (page 0 and page 1)

Both meta pages share one 72-byte layout; the rest of the page is unused (zero-filled by the
encoder, ignored by the decoder).

| Offset | Size | Field |
|---|---|---|
| 0 | 8 | magic: the bytes of ASCII `"TIGRKV"` followed by `0x00, 0x01` |
| 8 | 4 | format version (`1`) |
| 12 | 4 | page size in bytes |
| 16 | 1 | page-id width (`4`) |
| 17 | 1 | endianness marker (`1` = little) |
| 18 | 2 | flags (reserved, `0`) |
| 20 | 12 | reserved (`0`) |
| 32 | 8 | `txn_id` of this commit (`0` = never written) |
| 40 | 4 | `catalog_root` page id (`0` = empty catalog) |
| 44 | 1 | catalog tree height |
| 45 | 4 | `free_root` page id (`0` = empty free tree) |
| 49 | 1 | free tree height |
| 50 | 4 | `page_high_water` (first page id never allocated) |
| 54 | 8 | `free_page_count` (statistics only) |
| 62 | 2 | reserved (`0`) |
| 64 | 8 | checksum of bytes `0..63` |

**Checksum (TDB-1 choice).** The design doc (section 3.5) left the meta-slot 64-bit checksum
as implementer's choice between "two independent CRC32C seeds" and FNV-1a-64. TDB-1 uses two
independent CRC32C passes over bytes `0..63`: one seeded `0xFFFFFFFF` (ordinary CRC32C init),
one seeded `0x00000000`, stored as two little-endian `u32` words at offsets 64 and 68. This
reuses the same CRC32C table/implementation as the node-page checksum instead of adding a
second algorithm (FNV-1a-64) to the codebase for one field.

A reader treats a meta page as valid only if both the magic and both checksum words match;
recovery (TDB-2+) picks the highest-`txn_id` valid meta page between 0 and 1.

**64-bit fields and the trapping `int` type.** `txn_id` and `free_page_count` are written via
two little-endian `u32` halves rather than a single 64-bit write, so that no step requires
converting a `u64` value above `2**63-1` to the self-hosted language's `int` (which traps in
that case, `type-system-g2.md`). This covers every realistic value (transaction counts and
page counts in the quintillions); a future format revision can widen this if ever needed.

## 2. Node page header (16 bytes, every leaf/branch/overflow page)

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | type: `1` leaf, `2` branch, `3` overflow, `4` reserved |
| 1 | 1 | flags (bit 0: page belongs to the free tree; informational only in TDB-1) |
| 2 | 2 | `n` = number of cells (slotted pages only; unused on overflow pages) |
| 4 | 2 | `upper` = start of the cell-content area (slotted pages only) |
| 6 | 2 | reserved (`0`) |
| 8 | 4 | low 32 bits of the txn id that wrote this page |
| 12 | 4 | CRC32C of the whole page with this field zeroed |

The checksum is computed over the **entire page** (`page_size` bytes), not just the header,
with bytes 12..16 treated as zero while hashing, then written back. Verification re-zeroes a
copy, recomputes, and compares.

## 3. Leaf and branch pages: slotted layout

`[header, 16 bytes][slot array: n × u16 cell offsets, index order == key order][free gap]
[cells packed from the end of the page, in the same order as the slots]`.

A slot holds the absolute byte offset of its cell within the page. `upper` is the lowest such
offset (the start of the packed-cell region); an empty page (`n == 0`) sets `upper = page_size`.

### 3.1 Leaf cell

```
varint klen
varint vlen
u8     vflags        (bit 0: value stored via overflow pages)
u8[klen]  key
-- if vflags bit 0 is clear --
u8[vlen]  value
-- if vflags bit 0 is set --
u32    first_overflow_page
u32    page_count
```

`vlen` is always the **true, original length of the value**, whether stored inline or via
overflow -- the reader needs it either way (to size the inline copy, or to know when to stop
reading the last overflow page). `klen`/`vlen` are unsigned LEB128 varints (see section 5).

### 3.2 Branch cell

```
u32    child           (page id)
varint klen
u8[klen]  key
```

Cell 0 conventionally carries an empty key (`klen == 0`): child 0 holds every key less than
cell 1's key. TDB-1 only implements encode/decode of whatever cells it is given; choosing
*which* keys to put in a branch page (shortest separators, splits) is TDB-3/4's job, not this
layer's.

### 3.3 Sizing is the caller's responsibility

This codec layer does not reject a cell list that would overflow the page: the slotted-page
encoder packs cells from the end of the page and writes slot offsets as it goes. Keeping
cells within budget (the design doc's max-key-size rule, `page_size / 4 - 32`, which
guarantees a B+tree split always succeeds) is TDB-3/4's concern. This also keeps the codec
layer free of `raise`/`try`, which the self-hosted bootstrap compiler does not yet support in
a program that also holds a module-level owned global (a list, a set, or a class instance) --
see the implementation file's comments for the exact diagnostic.

## 4. Overflow pages

A value that does not fit inline spans `page_count` **contiguous** pages starting at
`first_overflow_page`:

- The **first** page carries the ordinary 16-byte node header (`type = 3`), then raw value
  bytes fill the rest of that page (`page_size - 16` bytes of capacity).
- Every **continuation** page is raw value bytes only, the full `page_size`, with **no**
  header at all. The run is addressed and read as one contiguous span via the leaf cell's
  `first_overflow_page`/`page_count` pointer, so only the first page needs to be
  self-describing; a continuation page is never independently located or typed.
- Reading stops after `vlen` bytes total, which may leave the tail of the last page unused
  (not zeroed by this layer; the allocator, not the codec, owns that page's lifetime).

Checksum coverage in TDB-1 is the first page only (same CRC32C-over-the-whole-page scheme as
every other node page); continuation pages carry no per-page integrity check of their own in
format version 1 (a format-version-2 candidate, matching the design doc's note that per-page
Merkle-style checksums are deferred).

## 5. Varint

Unsigned LEB128, the same encoding used by Protobuf/WASM: each byte holds 7 value bits, low
bit of the *value* first, with the top bit of the byte set on every byte except the last.
Used for `klen` on both cell kinds and `vlen` on leaf cells. Decoding returns `(value,
bytes_consumed)`.

## 6. CRC32C (Castagnoli)

Table-driven, reflected/bit-reversed form, polynomial `0x1EDC6F41` (reflected `0x82F63B78`) --
the standard algorithm used by iSCSI/SCTP/ext4/btrfs (RFC 3720 Appendix B.4). Implemented from
the public specification, not copied from zlib/any CRC library. Known check values used by
the test suite (verified against the public CRC Catalogue "CRC-32/ISCSI" entry and RFC 3720,
not just trusted from self-consistency):

- `CRC32C("") = 0x00000000`
- `CRC32C(0x00) = 0x527D5351`
- `CRC32C("123456789") = 0xE3069283`

## 7. Key codecs (order-preserving)

Byte order of the encoding must equal the value's natural order, so a B+tree range scan over
raw bytes matches Tigr's own ordering.

- **`bytes`**: identity.
- **`str`**: UTF-8 of the string's code points (byte order == code-point order, the same
  property `compiler/runtime/utf.tg`'s UTF-8 encoder relies on for other purposes). TDB-1's
  encoder/decoder are self-contained in the test file rather than calling into `runtime/utf.tg`,
  because the `__rt_*` primitives that file is written with are restricted by the
  self-hosted compiler to files already recognised as `rt` files (`require_rt`), which this
  standalone test file deliberately is not (section "why not under rt/" above). `ord()`/
  `chr()` (public builtins) give the same codepoints.
- **`int`**: 8 bytes, big-endian, with the sign bit (bit 63 of the two's-complement value)
  flipped. Flipping the top bit is exactly `value + 2**63 (mod 2**64)` for every value (no
  carry from the all-zero low 63 bits of `2**63`), so it is computed as a trap-free
  `i64.wrapping_add(i64::MIN)` followed by a `cast_unsigned()`, never as a direct `int()` /
  `u64` conversion (which traps above `2**63-1`, `type-system-g2.md`). The result: unsigned
  big-endian byte order of the 8-byte encoding equals numeric order, across the full `i64`
  range including the sign boundary (`-1` vs. `0`) and both extremes.
- **`tuple`** of the above (design doc 6.3, TDB-6 stretch): not implemented by TDB-1 (it is
  explicitly out of this task's scope; TDB-6 owns the public `tigr_db` API and its codecs
  table).

## 8. What TDB-1 deliberately does not do

- No file I/O (TDB-0's job) and no allocator (TDB-3/4/5's job): every function here is a pure
  `bytes-in, bytes-out` (or `struct-in, bytes-out`) transform.
- No B+tree traversal, search, insert, split, or merge: this is the page *layout*, not the
  tree *algorithm*.
- No named-table catalog semantics beyond the meta page's three root-pointer fields (TDB-6).
- No 1-phase+checksum commit (branch-cell child checksums), which is a format-version-2
  candidate per the design doc (section 5.3) and would change the branch-cell layout above.
