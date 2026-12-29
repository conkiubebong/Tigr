# Self-hosting checks

Scripts that prove the self-hosted compiler `tigrc` (written in Tigr, `compiler/`) is correct. The plan
behind them is `planning/qa/selfhost-test-plan.md` (layers L0 to L11, gates in its section 5). All scripts
are Windows PowerShell 5.1, ASCII only, and write only under `repos/tigr/.scratch/` (git-ignored). Run them
with `TMP`/`TEMP` on `F:\tigr-target\tmp` (the scripts set it when that folder exists).

## Scripts

| Script | Layer | What it checks |
|---|---|---|
| `check_selfhost_fixedpoint.ps1` | L0 | The interpreter (Rust-hosted `tigr run`, or `daomai run` when that build is absent) builds `tigrc1`; `tigrc1` builds `tigrc2`; `tigrc2` builds `tigrc3`. `tigrc2 == tigrc3` byte for byte (and `tigrc1` too). Without `-NoPrograms` it also runs the stage-2 compiler over every test program. |
| `check_native_win.ps1` | L1 | Every test program compiled natively; stdout and exit status equal the Rust-hosted path, tie-broken by `tigr run`. With `-Compiler` the images must equal the interpreted compiler's. Verdicts PASS, DIFF-REF, FAIL. |
| `check_interp.ps1` | L2 | Compares `daomai run --interpret` with the same compiler's native build (stdout, stderr, exit status). Pass `-Compiler <daomai.exe>` and a repo-local `-Scratch <directory>`. Listed exclusions are reported as skips. |
| `check_ownership.ps1` | L4 | Verdicts and drop points of `ownership/` against the Rust-hosted checker (`-Tigr` is the build with the reference checker, `.scratch\bin-own`). |
| `check_leakmatrix.ps1` | L4l | The cases of `leakmatrix/`, debug and release: output values, traps and compile errors, and for scaled cases live allocations at N and 10N. `leakmatrix/known_failures.txt` lists today's defects; a new failure, a changed one or a listed case that passes fails the check. `-Compiler <daomai.exe>`, `-Only`, `-Jobs`. About 4 minutes with 8 jobs. |
| `check_wasm.ps1` | L2/L11 | The wasm32 target: every test program built with `daomai build --target wasm32` and run under Node; stdout and exit status equal the Windows executable of the same compiler. Programs a page cannot run are refused with a message that names the construct. `-Daomai <compiler>`. |
| `check_wasm_demo.ps1` | L11 | Real-time WebSocket echo (Node, and a headless Chrome or Edge over the DevTools protocol) and tigr-task driven by host timers. |
| `check_wasm_modules.ps1` | L11 | Released modules (tigr-json, tigr-bytes, tigr-websocket, tigr-cbor, tigr-url) compiled to wasm32 and compared with the Windows build. |
| `bench_wasm.ps1` | - | Sizes, start-up and throughput of wasm32 against Windows x64 (the table of `compiler/wasm/README_WASM.md`). |
| `check_determinism.ps1` | L9 | The native compiler compiles itself and five programs six ways (twice, other cwd, other TMP, two copies of the sources under paths with a space and non-ASCII characters); all outputs byte-identical to the first. |
| `record_cost.ps1` | L10 | Stage-2 compile time (median of 5), compiler size, peak working set; appends a line to `cost_history.jsonl`, flags changes above 20 %. Never fails. |
| `bootstrap_from_seed.ps1 -Seed <tigrc.exe>` | L0 | seed -> A -> B -> C from a native seed; B == C required; B must equal the Rust-seeded stage 2 (convergence). On failure it prints the first diagnostics of the seed: the construct the previous release cannot compile. |
| `check_all.ps1` | gates | Runs the layers of a gate, one line per layer. |
| `check_common.ps1` | - | Helpers shared by the new scripts (dot-sourced). |

## Gates: `check_all.ps1 -Gate merge|round|full [-Tigr <oracle>] [-OwnTigr <ref>] [-Json <path>] [-ReuseStage1]`

| Gate | Layers |
|---|---|
| merge | L0 fixedpoint, L1 native, L2i interp, L4 ownership, L4l leak matrix |
| round | merge + L3 strict, L2s ssa, L2m memrun, L5 corpus (each `ABSENT` until its script exists), L9 determinism, L10 cost (recorded, never fails) |
| full | round + L2w wasm, L4s ownership self-check |

L0 builds the compiler once (`.scratch/win-native/fixedpoint/tigrc2.exe`); L1, L2i, L9, L10 and the optional
scripts receive it through `-Compiler`. A layer script that does not exist yet is `ABSENT`: not a pass, not a
failure, and it is picked up automatically when the file appears. Convention for such a script: it declares
`-Tigr` and/or `-Compiler` (only declared parameters are passed), prints `SUMMARY key=value ...`, and exits
non-zero on failure. A layer needing a failed layer is `BLOCKED` (counts as a failure).

Defaults: oracle `<control>\.scratch\bin-sh2\tigr.exe` (found from a worktree under `.scratch\wt-*` too),
ownership reference `<control>\.scratch\bin-own\tigr.exe`. Exit code 0 = `GATE ...: PASS`.

Typical run times on the reference machine: merge about 7 to 9 minutes (round about 9; stage 1 about 20 s, L1 about 5 min and L2 about 2 min are the
bulk), determinism 12 s, cost 10 s, full adds the WebAssembly and ownership self-check runs (minutes each).

## Reading the JSON (`repos/tigr/.scratch/check_all/<gate>.json`)

`gate`, `result` (PASS or FAIL), `date`, `commit` and `dirty` (tracked files modified), `seconds`;
`oracle` and `ownership_reference` with `path` and `sha256`; `compiler` (the stage-2 `tigrc2.exe`:
`bytes`, `sha256`); `layers[]` with `layer`, `name`, `script`, `status` (OK, FAIL, ABSENT, BLOCKED),
`detail` (the same text as the console line), `seconds`, `counts` (numbers from the script's `SUMMARY`
and `IMAGES` lines, e.g. `pass`, `diff-ref`, `fail`, `images_different`) and `log` (full output of that layer).
`cost_history.jsonl` has one JSON object per line: `date`, `commit`, `dirty`, `compiler_bytes`,
`compiler_sha256`, `stage2_seconds_median`, `seconds_all`, `peak_working_set_bytes`.

## Rule that bootstrap_from_seed.ps1 enforces

The compiler's sources may only use what the previous release compiles. With the compiler of commit 004231f
as seed, the current sources fail on the builtin `eprint` (used in `interp/mir_interp.tg`).

## Ten-minute class lifetime run

- Build `leakmatrix/cases/s_class_string_tree.tg` in release mode with `--no-cache` and write the executable under the repo's `.scratch/`.
- Run the executable with `--soak 600`. One process repeats 256 inputs per batch and prints the completed batch count and checksum at exit.
- Sample process RSS during the run and compare warm samples with the final minutes. On Windows, record private bytes along with the working set.
- On Windows, build with `--mem-stats` to verify equal allocation and free counts and zero live allocations. Run a build with default memory settings to measure throughput.

## Ten-minute container callback run

- Build `leakmatrix/cases/s_container_callbacks_soak.tg` in native release mode with `--no-cache` and output under `.scratch/`.
- Run the executable with `--soak 600`. Each batch checks successful and throwing container callbacks and detaches a two-node cycle on every iteration.
- Check the batch checksum and sample RSS from the same process. Use `--mem-stats` on Windows to check balance and zero live allocations at exit.
