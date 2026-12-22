# Checked unique-global store tests

These ordinary source fixtures check module-binding provenance, transitive
replacement effects and non-promoting E0403 errors. The positive cases check
completed/dead borrows, imported binding identity, conservative unsupported
shapes and counted bindings. No fixture inspects heap addresses or reuses raw
storage.

Run from the repository root with a source-compatible Windows compiler:

```powershell
compiler/tests/check_global_ownership.ps1 -Daomai <compiler.exe>
```

The wrapper uses the explicit compiler module roots and source runtime. On a
branch where the independently maintained `win_mem8_global_replacement.tg`
fixture is elsewhere, pass its unchanged path with `-OriginalFixture`. It
must retain its final module-level `del GLOBAL`; a simpler replacement test
does not substitute for it.

The matrix has 56 individual checks plus its final marker. New still-unique
conflicts reject in default and strict modes, produce no lowering/count plan
and do not add an implicit-sharing explanation. Approved stores export exact
target AST nodes through `DropInfo.is_unique_global`; cloning preserves those
nodes. These tests check metadata, not native unique-global reclamation.

The initial isolated branch is based on `ce3bcf355d902a75a9ec23338c66f40e54e33b86`.
Its final Windows run with diagnostic seed SHA-256
`5d722ae787e6780886364d6a2127077ee70f9ab975f403c82000e1683a45f17b`
passed all 56 checks, state transfers and checker lifetimes at 1/10/100, with
zero live blocks in each executable. The cross-emitted Linux matrix passed
functionally; Linux supplied no heap-counter result. A separate frozen-base
comparison preserves diagnostics and explanations for all 197 pre-existing
ownership fixtures in both modes. Source, argv, executable hashes and full
logs are under `E:/github/unique-global-ownership/final-win` and
`E:/github/unique-global-ownership/final-controls`.

The accepted conditional child-transfer leak has its own adjacent fixture and
evidence note, `../ownership_conditional_child_transfer.md`. It remains an
independent unresolved regression; choosing a scalar-scan analysis helper
does not close it. Native reclamation, integrated compiler self-hosting and
release qualification are separate gates.
