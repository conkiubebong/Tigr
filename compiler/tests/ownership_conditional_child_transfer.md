# Accepted conditional child transfer regression

`ownership_conditional_child_transfer.tg` is an ordinary accepted program. It
creates an empty local list, optionally populates it, and moves it into a
caller-owned outer list only when nonempty. Every iteration exercises both
`False` and `True`; the assertions verify zero or one outer element respectively.
There is no raw memory, address inspection or storage-reuse workload.

The expected functional marker is `PASS conditional child transfer N`, with
exit status zero. The required allocation result is **live=0** at 1, 10 and
100 iterations. The following are unresolved observed failures, not accepted
heap expectations:

| Iterations | Allocations | Frees | Live blocks |
|---|---:|---:|---:|
| 1 | 16 | 14 | 2 |
| 10 | 88 | 68 | 20 |
| 100 | 808 | 608 | 200 |

Both diagnostic compilers produced these counts with `--strict --release
--mem-stats --mem-debug --no-cache`:

- Baseline `F:/tigr-release-checks/compiler-linux-runtime-layout/windows-s3.exe`,
  SHA-256 `5d722ae787e6780886364d6a2127077ee70f9ab975f403c82000e1683a45f17b`.
- Source-built `E:/github/Tigr-release-gates-main-sync-1b438224/stage1.exe`,
  SHA-256 `2d37fc6ebd65da9391d0b4b7e9f12d15716caf1cb5d56eab22dd03253248c5b1`.
  This is a diagnostic stage, not a fixed-point or release qualification.

The fixture SHA-256 is
`83a4a222f6290cc0babfec21cfcb23e16b41c7a90200975e7e1c3f378584f3a2`.
Build from the repository root using the explicit compiler roots returned by
`compiler/tests/check_common.ps1`'s `Get-ModulePaths`, plus `compiler/runtime`, then
run the resulting executable with arguments `1`, `10` and `100`.

Commands, compiler/source identities and complete outcomes are retained under
`E:/github/unique-global-ownership/ce3bcf35-first/minimal-{F,2d37}-*`. The larger
accepted source variant that originally exposed four residual blocks remains
frozen under `variants/state-copy-lists-older-seed/` in that evidence directory.
The independent scalar-scan helper avoids that allocation shape; it does not
resolve this language/compiler regression. Separate False/True and MIR/drop
controls are required before assigning the missing releases to a branch.
