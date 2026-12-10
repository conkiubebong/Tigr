# Native SSA options

The self-hosted build command applies the SSA settings to the selected
target. Windows can select either backend. Linux builds use SSA for
all functions and report a command-line error for an explicit stack
backend or a partial SSA range. Pass-disable switches compose by bit
mask, so a repeated switch or a switch also included in
`--ssa-no-opt` has the same effect in either order.

Use `--backend-stats` to obtain the actual backend counts. Use
`--ssa-dump=<function>` and `--ssa-live-check` to check that a
Linux or Windows build reached the selected code generator. These
diagnostics preserve the image bytes. Disabling optional passes
preserves checked arithmetic, bounds and trap order.

A build and execution regression is available at
`compiler/tests/check_ssa_target_options.ps1`. Run it under
PowerShell 7 with `-Compiler` pointing to a Windows compiler and
`-Output` pointing to a new directory. The optional
`-Baseline` argument compares default PE and ELF hashes with
an earlier compiler. WSL2 is used for Linux execution. The test
uses paths with a space and a Unicode character.

The test validates five configurations for each target, with exact
output 35 and exit 0. Expected overflow pairs exit 70 after emitting
the same preceding output. Explicit Linux stack and partial SSA
range selections exit 2 without an output image. The default,
diagnostic and overlapping option checks compare actual hashes.
There is no language semantics change.

## Gate evidence for 2fcaa68c

- `check_ssa_target_options.ps1` exited 0. Each target passed five
  value configurations and two overflow configurations. The default
  PE and ELF images matched the previous compiler bytes.
- `check_selfhost_fixedpoint_linux.ps1` with Debian WSL2 exited 0.
  All three 1,796,888-byte ELF compilers were identical. The
  differential corpus passed 17/17.
- `check_all.ps1 -Gate round` exited 1. The fixed-point PE was
  2,810,880 bytes and its hash matched the compiler independently
  built for the targeted check. Native, SSA, in-memory execution
  and memory accounting each passed 388/388. SSA reported zero
  stack fallbacks. The strict fixtures passed 104/104, determinism
  passed 36/36, and the corpus reported zero regressions in 2,047
  programs. Fuzzing recorded nine known findings and zero new
  findings in 2,766 inputs.
- The Windows interpreter passed 344/347. The three database
  clients still reject the internal `mem.alloc` call. Ownership
  passed 963/968. Four database cases and the runtime audit with
  136 findings match the previous round. These two layers block the
  overall gate. The gate began before the source commit and
  recorded its parent with a dirty working tree.

`tigr-index` was unavailable.
