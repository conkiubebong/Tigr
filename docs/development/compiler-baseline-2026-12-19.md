# Compiler cleanup baseline — 2026-12-19

## Source and toolchain

- Phase source revision: `codex/compiler-cleanup-phase1` at `183427b2` before this baseline record.
- Bootstrap compiler: DaoMai 0.2.37, build commit `working-tree`, from `E:\github\Tigr\.scratch\daomai-latest.exe`.
- `daomai --version` and `daomai update --check` ran before the build; installed 0.2.36 was older and was not used as the bootstrap seed.
- Build input: `compiler/main.tg` with the canonical `pipeline.tg` facade and explicit compiler/vendor paths.

## Build artifacts

| profile | result | size |
| --- | --- | ---: |
| debug | pass | 3,447,296 bytes |
| release | pass | 3,402,240 bytes |

## RSS build baseline

The build was repeated with `--no-cache`; each row is the peak working set of the compiler process at that iteration. The measurement harness is ignored under `work/measure_rss.ps1`.

| build count | peak RSS |
| ---: | ---: |
| 1 | 475.12 MiB |
| 10 | 476.25 MiB |
| 50 | 491.61 MiB |
| 100 | 491.53 MiB |

Peak RSS is roughly flat after the first build, but the 16.49 MiB spread from build 1 to build 50 is retained as the comparison baseline for the interpreter/session phase. This is not a leak proof by itself.

## Gates run

- Canonical interpreted entry: `daomai-latest.exe run ... compiler/main.tg --help` — pass.
- Direct `pipeline_v2` importer scan — no direct importer remains outside `pipeline/pipeline.tg` and one documentation comment in `win_prepare_frontend.tg`.
- Native artifact build — pass for debug and release.
- Native artifact self-run — not passed: the generated binary reports unsupported instruction `call __rt_host_cwd 0`. This remains a blocker for self-host/native verification and release.

## Historical next gate

The original baseline recorded `__rt_host_cwd` as a blocker. The rerun below resolves that specific blocker; the remaining next gates are the Windows/Linux/Android matrix and session/cache profiling before merging this phase into `main`.

## Self-host rerun after runtime ownership cleanup

- Source revision: `2a1e0126` (`codex/compiler-cleanup-phase1`).
- Bootstrap check: `daomai --version` reported `0.2.36`; `daomai update --check` completed successfully and reported no available newer installation.
- `check_selfhost_fixedpoint.ps1 -Tigr .scratch/tigrc-current.exe -NoPrograms`: `FIXEDPOINT-OK`.
- Stage 1/2/3 artifact: 3,509,248 bytes, SHA-256 `89f03ebd0eeb32610dccc0acbf0e238a46362886d970abd284136e3d0d6e903f`.
- Timings: stage 1 671.6 s, stage 2 14.9 s, stage 3 3.1 s.
- The old `__rt_host_cwd` blocker no longer reproduces. Stage 1 reached approximately 2.95 GiB RSS; this is recorded as a bootstrap peak and still requires the planned session/cache profiling before release.
