# Module map

**tigr_sha256**: hashing (SHA-2 family, SHA-3, SHAKE) and constant-time helpers.

- Distribution: `tigr_sha256`. Import names: `sha256`, `sha2`, `sha3`, `md5`, `sha1`, `subtle`.
- Dependencies: none.

## Capabilities

| Task | Public API | Source owner |
| --- | --- | --- |
| One-shot and streaming SHA-224/256/384/512/512-224/512-256 | `sha2.*` | `sha2/` |
| SHA3 and SHAKE | `sha3.*` | `sha3/` |
| LEGACY MD5 and SHA-1 (not for security) | `md5.*`, `sha1.*` | `md5/`, `sha1/` |
| Constant-time compare, select, zeroize | `subtle.*` | `subtle.tg` |
| Original SHA-256 API | `sha256.*` | `sha256/` |

## Source ownership

- `sha256/__init__.tg`: original API and block helpers; imports `sha2._core256`, `sha2._hasher`.
- `sha2/__init__.tg`: public one-shot functions and constructors; imports `sha2._hasher`.
- `sha2/_hasher.tg`: class `Hasher` (variants 0-5); the eight-field state owns `_HashWords` and the input buffer. `_HashWords` owns four word/workspace lists. This bounded ownership cleanup was introduced in `5b6adfb`; its representation and all method bodies are retained unchanged. Imports `sha2._core256`, `sha2._core512`.
- `sha2/_core256.tg`: SHA-256/224 compression and IVs.
- `sha2/_core512.tg`: SHA-512 family compression and IVs.
- `sha3/__init__.tg`: public functions; imports `sha3._sponge`.
- `sha3/_sponge.tg`: class `Sha3` (absorb, squeeze); imports `sha3._keccak`.
- `sha3/_keccak.tg`: Keccak-f[1600].
- `md5/__init__.tg`, `md5/_hasher.tg` (class `Hasher`), `md5/_core.tg` (compression); same layout in `sha1/`.
- `subtle.tg`: constant-time helpers.

## Public API

- `sha2`: `Hasher`, `new_hasher(name)`, `new_sha224/256/384/512/512_224/512_256()`, `sha224/256/384/512/512_224/512_256(data)` and `*_hex(data)`, `bytes_to_hex`.
- `Hasher`: `update(data)`, `update_range(data, start, end)`, `digest()`, `finalize()`, `hexdigest()`, `copy()`, `reset()`, `name()`, fields `block_size`, `digest_size`.
- `sha3`: `Sha3`, `new_sha3_224/256/384/512()`, `new_shake128()`, `new_shake256()`, `sha3_224/256/384/512(data)`, `shake128(data, n)`, `shake256(data, n)`; `Sha3.read(n)`, `digest()`, `hexdigest()`, `update`, `update_range`, `copy`, `reset`.
- `subtle`: `ct_eq_bytes`, `ct_eq_int`, `ct_is_zero`, `ct_select_int`, `ct_select_bytes`, `ct_less_int`, `zeroize`.
- `sha256`: `sha256`, `sha256_hex`, `sha256_h0`, `sha256_k`, `sha256_compress`, `rotr32`, `be_word_from`, `u32_to_be_bytes`.
- `md5`, `sha1`: `new_md5()`/`new_sha1()` returning `Hasher` (same methods as `sha2.Hasher`), `md5(data)`, `md5_hex(data)`, `sha1(data)`, `sha1_hex(data)`, `bytes_to_hex`. Legacy, not for security.

## Documentation, tests and benchmarks

- `sha256/docs/`: user documentation; [index](docs/README.md).
- `tests/`: run `tests/run_tests.ps1`; benchmarks in `tests/benchmarks/`.
- `tests/test_sha2_owner_lifetime.tg`: strict native constructor, snapshot digest and all-variant populated/copy/reset/return lifetimes. `tests/test_sha2_owner_vectors.tg` checks all stored SHA-2 vectors across streaming, independent copies and reset, and prints digest bytes for before/after comparisons.
