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

## Next gate

Resolve the `__rt_host_cwd` runtime/ABI mismatch using the same source revision, then rerun self-host, Windows/Linux gates, and the RSS comparison before merging this phase into `main`.
