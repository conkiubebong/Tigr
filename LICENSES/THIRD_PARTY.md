# Third-party notices

The self-hosted compiler uses Tigr modules in `vendor/` for byte utilities,
binary formats, checksums and SHA-256. These modules are maintained by the
Tigr project and are distributed with the source under the accompanying
[MIT](LICENSE-MIT) and [Apache-2.0](LICENSE-APACHE) license terms.

The runtime's floating-point power implementation and tables in
`compiler/runtime/float_pow.tg`, `float_pow_log.tg` and `float_pow_exp.tg`
are based on Arm math routines from musl libc 1.2.5. Their
[MIT license and attribution](MIT-Arm-musl.txt) ship with the source and the
compiler packages. See the [musl source](https://git.musl-libc.org/cgit/musl/tree/src/math/pow.c?h=v1.2.5).

The Windows installer is built with [NSIS](https://nsis.sourceforge.io/License).
Its installed files include the NSIS `COPYING` notices as
`LICENSES/NSIS-COPYING.txt`. The installer uses zlib compression.

## Python

Tigr syntax takes inspiration from Python. Tigr uses its own compiler and
runtime. When incorporating Python code, documentation or artwork, keep the
applicable license and copyright notice with that material.

See the [Python license](https://docs.python.org/3/license.html) and the
[PSF trademark policy](https://www.python.org/psf/trademarks/).
