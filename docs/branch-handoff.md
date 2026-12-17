# Compiler pop/memory ownership handoff

- Project: Tigr compiler
- Branch: `codex/tigr-compiler-pop-memory`
- Base: `origin/main` at `8bc709c7`
- Scoped fix commit: `a14d1bc3` (list-pop ownership and wide text class references)
- Regression fixtures: `compiler/tests/win_mem8_pop_refs.tg`, `compiler/tests/win_mem8_wide_text.tg`
- Verification: clean source build; `compiler/tests/check_mem.ps1` = 54/54 pass, 0 known, 0 fail.
- Preserved unrelated worktree: `E:\github\Tigr` has an existing dirty/conflicted `feat/resource-inspector` worktree and was not modified.

The release/merge owner must rerun the compiler memory gate and DaoMaiVM memory audit after merging this branch.
