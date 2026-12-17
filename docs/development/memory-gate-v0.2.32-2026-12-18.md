# Windows memory gate — DaoMai 0.2.32

Compiler binary used: locally rebuilt from the `v0.2.32` source tree after
`8095d77e` (`Fix Windows depth counter stack corruption`). The seed was built
with the published v0.2.29 compiler and the current `compiler/tigrc.tg` source;
the resulting binary reports `DaoMai 0.2.32`.

Commands:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File compiler/tests/check_mem.ps1 `
  -Tigr .scratch/daomai-v032-seed.exe -RunTimeoutSeconds 180
pwsh -NoProfile -ExecutionPolicy Bypass -File compiler/tests/check_leak_hypotheses.ps1 `
  -Compiler .scratch/daomai-v032-seed.exe
```

Results:

```text
SUMMARY programs=54 pass=54 fail=0 known=0
N=1/10/100/500/1000: live=2 at every size
LIVE-DELTA first=2 last=2 delta=0 max=0
LEAK-HYPOTHESES-BOUND-OK
```

The fixed `live=2` is a runtime baseline; allocation/free counts grow with N,
but the final live count does not. The old v0.2.29 seed produced 42 native
crashes in the ownership driver because of the extra Windows depth-leave pop;
those crashes are no longer present in the rebuilt v0.2.32 compiler.
