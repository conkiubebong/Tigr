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
- Direct `pipeline_v2` importer scan — no direct importer remains outside `pipeline/core.tg` and one documentation comment in `win_prepare_frontend.tg`.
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


## Same-process build replay on 2026-12-30

Source `8ca9ca4a67291b66f017ea3cbce64f9d4f6613e8` used the production compiler and runtime sources shipped at `ad167a71f79b4a5681d258aba0da9975c3f95d96`. The 16-module input came from `compiler/tests/check_module_binding_retirement.tg`. Each row started a fresh process and called `compile_native_product` repeatedly in that process, emitting a separate executable per build. Cache and debug quarantine were disabled. Debug and release refer to the emitted program.

### Windows x64

The kernel peak working set covers the entire worker lifetime. The packaged compiler SHA-256 was `68dc50d16cb52555ef9c33f792c169a8551d83c1e71ee88bf37573f0670a187d`. All 322 output files matched their respective CLI-built reference byte for byte. Both references printed `15`.

| Builds | Debug peak RSS (KiB) | Debug alloc = free | Release peak RSS (KiB) | Release alloc = free |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 6,696 | 58,435 | 6,692 | 65,240 |
| 10 | 6,896 | 583,387 | 7,000 | 651,437 |
| 50 | 6,936 | 2,916,507 | 7,036 | 3,256,757 |
| 100 | 6,960 | 5,832,907 | 7,180 | 6,513,407 |

### Linux x64

In WSL Debian the parent measured the native worker through the kernel's child resource usage. All 322 ELF products matched the public CLI build for their profile. The worker SHA-256 was `81d5010186ac45d9c30913508e4b39ab894c12bc839e91ab2359c3359610b0af`.

| Builds | Debug peak RSS (KiB) | Debug alloc = free | Release peak RSS (KiB) | Release alloc = free |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 1,240 | 91 | 1,264 | 91 |
| 1 | 5,312 | 57,848 | 5,900 | 64,653 |
| 10 | 6,528 | 577,661 | 6,496 | 645,711 |
| 50 | 6,508 | 2,887,941 | 7,068 | 3,228,191 |
| 100 | 5,524 | 5,775,791 | 6,496 | 6,456,291 |

The initial instrumented worker read its own peak RSS and retained one block on each positive-build run. Removing that measurement from the worker yielded zero live blocks at every count, including zero builds. The table reports the external measurements. The controls distinguish the two worker configurations but do not identify the retained allocation site.

### Ownership reports and MIR cache

On Windows and Linux, enabling `--own-notes`, `--own-diff`, `--profile-alloc` and `--mem-stats` in the tested combinations preserved MIR, drop plans and program output. The ownership reporter produced two existing notes in `unpack.tg`. The classifier diff produced zero findings. Windows reported seven or eight allocation sites according to the case. Linux reported aggregate counters. The native MIR cache format and retention probes passed on both hosts, with zero live blocks for both store and lookup at 1, 16 and 128 chunks.

The packaged checker-retirement gate ran successfully in GitHub Actions on [Windows x64](https://github.com/conkiubebong/Tigr/actions/runs/52783829265/job/163379322514) and [Linux x64](https://github.com/conkiubebong/Tigr/actions/runs/52783829265/job/163386326767).
