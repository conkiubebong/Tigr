# Linux ELF64 function imports

Use the normal ELF writer for static images. For an image that needs
shared libraries, add each function with `elf_dyn_import`, then call
`elf_dyn_prepare`, `elf_layout` and `elf_dyn_finish` in this order.
Each registered import index maps to a pointer slot through
`elf_dyn_slot`. Emit a RIP-relative indirect call against its slot
with the SysV x86-64 calling convention.

This is the low-level writer interface for unversioned function
names with glibc on Linux x86-64. As in ordinary ELF dynamic linking,
the loader resolves symbols in its global lookup scope. A SONAME
adds a dependency and does not bind an individual relocation to a
private symbol scope. ELF interpreter and program headers describe
the mappings. The import slots are in separate pages covered by
GNU_RELRO. Those pages are writable during relocation, then the
loader makes them read-only before entry.

At source level, select a direct ELF import through the existing
`@extern("C", dll="library.so", name="symbol")` syntax. The driver
keeps the original SONAME spelling, collects used imports from emitted
MIR regions and chooses the SysV word-argument bridge. Indirect C calls
and C callbacks still use the earlier Linux diagnostic path. The
source-level test calls FFmpeg through the compiled SSA path and checks
the exact frame output. See
`benchmarks/results/self-hosted/2026-12-10-ono-0508-linux-sysv-ffi.md`.

