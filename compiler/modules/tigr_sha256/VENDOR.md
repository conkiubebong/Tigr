# Vendored tigr_sha256

Published release: [v0.4.1](https://github.com/conkiubebong/tigr_sha256/releases/tag/v0.4.1).
Upstream commit: `fd989826cce78925722705496408b6e54cd4e9b9`.
Asset: `tigr_sha256-v0.4.1.zip`.
SHA-256: `93a80b3bc15254ff9cadd8f53c58bb8b948fecc3a19735f4ea48651426646ccd`.

The release files are unmodified, including the upstream MIT and Apache-2.0
licenses. `sha256.tg` is a byte-for-byte copy of the release's
`sha256/__init__.tg`, retaining the compiler's legacy flat import and all
previous public helpers. The sibling `sha2` package resolves through
`--path compiler/modules/tigr_sha256`; no extra package search path is required.

`test_vectors.tg` is the existing compiler vendor fixture and is retained
unchanged. `VENDOR.md` is local integration documentation.
