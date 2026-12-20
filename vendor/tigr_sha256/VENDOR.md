# Vendored tigr_sha256

Published release: [v0.4.0](https://github.com/conkiubebong/tigr_sha256/releases/tag/v0.4.0).
Upstream commit: `815313c8ea9a1a6339b99dc06a62f5324a6accf0`.
Asset: `tigr_sha256-v0.4.0.zip`.
SHA-256: `badc3ce3c5cca156c1174aca9a79eab4e73619fbe1c3331b3acdcbd6976c8a1b`.

The release files are unmodified, including the upstream MIT and Apache-2.0
licenses. `sha256.tg` is a byte-for-byte copy of the release's
`sha256/__init__.tg`, retaining the compiler's legacy flat import and all
previous public helpers. The sibling `sha2` package resolves through
`--path vendor/tigr_sha256`; no extra package search path is required.

`test_vectors.tg` is the existing compiler vendor fixture and is retained
unchanged. `VENDOR.md` is local integration documentation.
