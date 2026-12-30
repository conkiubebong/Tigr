# Third-party notices

The self-hosted compiler uses Tigr modules, kept as Git submodules under
`compiler/modules/`, for PE output, byte utilities, checksums and SHA-256.
These modules are maintained by the Tigr project under the accompanying
[MIT](LICENSE-MIT) and [Apache-2.0](LICENSE-APACHE) license terms. `tigr_pe`
records where its code came from in `pe/LICENSE-UPSTREAM` inside that module.

The `tigr_daomaiui` submodule contains the Lucide icon font
(`daomaiui/resources/lucide.ttf`), under the license in
`daomaiui/resources/LICENSE-lucide`. The compiler packages do not include the font; the source archives include it
with that license.

The runtime's floating-point power implementation and tables in
`compiler/runtime/float_pow.tg`, `float_pow_log.tg` and `float_pow_exp.tg`
are based on Arm math routines from musl libc 1.2.5. Their
[MIT license and attribution](MIT-Arm-musl.txt) ship with the source and the
compiler packages. See the [musl source](https://git.musl-libc.org/cgit/musl/tree/src/math/pow.c?h=v1.2.5).

The case tables in `compiler/runtime/str_case_data.tg`, used by `str.upper()`
and `str.lower()`, are generated from the behaviour of CPython 3.11.0 and hold
Unicode 14.0.0 character data. They are distributed under the
[Unicode License V3](Unicode-License-V3.txt).

The letter and numeric classes in `compiler/runtime/str_class_data.tg` come
from the Unicode 14.0.0 Character Database's `DerivedGeneralCategory.txt` and
`DerivedNumericType.txt`. They use the same [Unicode License V3](Unicode-License-V3.txt).

## Compiled programs

The runtime is compiled into the programs DaoMai builds. When you distribute a
program that uses float `**`, include [the Arm and musl notice](MIT-Arm-musl.txt);
when it uses `str.upper()`, `str.lower()`, `str.isalpha()` or `str.isalnum()`, include
[the Unicode license](Unicode-License-V3.txt).

The Linux x64 download that is a single executable carries no license files;
the portable archive of the same release holds them in `LICENSES/`.

The Windows installer is built with [NSIS](https://nsis.sourceforge.io/License).
Its installed files include the NSIS `COPYING` notices as
`LICENSES/NSIS-COPYING.txt`. The installer uses zlib compression.

## Python

Tigr syntax takes inspiration from Python. Tigr uses its own compiler and
runtime. When incorporating Python code, documentation or artwork, keep the
applicable license and copyright notice with that material.

See the [Python license](https://docs.python.org/3/license.html) and the
[PSF trademark policy](https://www.python.org/psf/trademarks/).
