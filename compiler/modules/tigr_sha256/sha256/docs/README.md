# tigr_sha256 documentation

- [SHA-2](sha2.md): one-shot, streaming, choosing a variant.
- [SHA-3 and SHAKE](sha3.md): fixed digests and extendable output.
- [MD5 and SHA-1](legacy.md): compatibility only.
- [Constant-time helpers](constant-time.md): comparing secrets, and the limits of the guarantee.

Every function takes and returns bytes as a `list[int]` with values 0 to 255.

## Platforms

The tests are run on Windows x64 and Linux x64. Other targets have not been verified.

## Where the code is

The [module map](../MODULE_MAP.md) lists each file and its public names.
