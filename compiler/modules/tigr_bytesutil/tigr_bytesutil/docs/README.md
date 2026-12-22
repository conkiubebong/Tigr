# tigr_bytesutil documentation

- [Integers](integers.md): fixed-width reads and appends, `byteints`.
- [Hexadecimal](hex.md): byte lists to lowercase hex and back, `hexcodec`.
- [Text](text.md): `str` to hex-encoded UTF-8 and back, `strbytes`.

Byte buffers are `list[int]` with values from 0 to 255.

## Install

Run from the consumer project's directory.

```sh
daomai install tigr_bytesutil
```

You can also pass the ZIP URL from the [latest release](https://github.com/conkiubebong/tigr_bytesutil/releases/latest) to `daomai install`. The module has no dependencies.

## The single import

This source tree also has `tigr_bytesutil`, which gives every function of the three imports from one place. Release v0.1.5 does not contain it: use it from a checkout with `--path`, or wait for a later release. The name is not `bytesutil` because [tigr_adb](https://github.com/conkiubebong/tigr_adb) already provides an import called `bytesutil`.

Save as `app.tg` and run `daomai run --path <checkout> app.tg`.

```tigr
from tigr_bytesutil import bytes_to_hex, str_to_hex, u16le_at

print(bytes_to_hex([52, 18]))
print(u16le_at([52, 18], 0))
print(str_to_hex("Tigr"))
```

This prints `3412`, `4660` and `54696772`.

## Platforms

The release declares Windows x64 and Linux x64. Other targets have not been verified.

## Test

From a checkout, build and run the test in the release profile. It prints `ALL OK: True` when it passes.

```sh
daomai build tests/smoke_test.tg --path . --release -o module-test
./module-test
```

On Windows use `module-test.exe` for the output and executable.

## Where the code is

The [module map](../MODULE_MAP.md) lists each file and its public names.
