# ARMv7 frame ownership

`compiler/native/armv7_ssa.tg` keeps the existing bounded declaring-class
ownership model: `Armv7FrameScalars` declares ten non-owning integers,
`Armv7FrameLists` declares eight managed list/text fields, and `Armv7Frame`
declares the FFI and context snapshots. All twenty public field names and
constructor parameters remain available on `Armv7Frame`. Constructor operations,
lowering algorithms and external calling conventions are unchanged.

The emitted MIR now contains `class_refs Armv7FrameLists 3FC00` and
`class_refs Armv7Frame FFC00` (module-qualified in the actual MIR). No managed
field reaches bit 63, and no ownership eligibility rule changes.

`compiler/tests/armv7_frame_owner.tg` accepts `ctor` or `populated` followed
by an iteration count. It checks every public field, copied input lists,
dynamic context strings, local ownership transfers, and a returned frame whose
constructor inputs have left scope. For example, build it with canonical
compiler/vendor module roots, `--strict --release --no-cache --backend=ssa
--mem-stats --mem-debug`, then run `frame.exe populated 100`.

The frozen baseline is `aa30e302ff8596eaac251318d871a06d28b57c00`.
The supplied source-4ae seed hashes to
`3B644E8044C44218E5DF22F8C8D2ECB895137AF3E870DE05382D23238B68AA41`;
aa30 changes integration metadata only. The seed's update check reports
installed 0.2.37 and latest 0.2.29, with no update required.
The seed itself reports `Build commit: working-tree` and `Build source: dirty`;
its identity is pinned by the supplied digest and parent integration evidence.

At 1/10/50/100 iterations, strict release memory-debug runs reproduce
28 live allocations per empty frame and 30 per populated frame before the
change; all corresponding runs finish at live=0 afterward. The original
attribution's standalone input and snapshot controls finish at zero.

The unchanged complete-emission workloads measure Android ARMv7 CLI retention
252/2520/12600/25200 and library retention 200/2000/10000/20000 before the change;
both become 0/0/0/0 afterward. These are Windows-host compiler allocation
measurements for these specific workloads, without memory-debug quarantine.
They do not establish that every ARMv7 compilation is retention-free.

All 644 emitted CLI/library images match their respective before/after image
hashes, and the callback library also matches byte-for-byte. ELF headers,
program headers and exports are recorded separately. API25 Bionic under
`qemu-arm -cpu max` runs both versions of the CLI, library loader and callback
loader successfully, with paired status 0 and identical stdout. This is
structural image parity plus QEMU execution, without device validation.

Strict release Windows self-host stages 1/2/3 match byte-for-byte. Strict Linux
self-host stages 1/2/3 also match under Debian WSL, including the final
interpreter pop-ownership smoke test. The focused fixture passes functionally
on Linux at all four counts for both modes. SSA verifier unit checks pass
75/75; the production ownership diagnostic runner passes 197/197 with explicit
canonical `own_paths.txt`. No adjacent runtime directory is placed beside the
tested compiler executables, and no top-level `compiler/rt` import root is used.

The supplemental `check_ssa_target_options.ps1` gate fails at its Windows
multiplier-option image-change assertion with both the supplied baseline seed
and the rebuilt compiler. All five preceding variants build and run with
status 0 and stdout `35` on both compilers. The gate stops before Linux;
this is a reproduced baseline gate limitation, not a passing result.

Raw artifacts, commands, per-run statuses and MIR:
`F:/tigr-release-checks/compiler-armv7-frame-owner`.
Coordination workloads and compact measurements:
`E:/github/tigr-anything/work/compiler-armv7-frame-owner`.
The branch remains separate for review; no integration, main push or release
is performed.
