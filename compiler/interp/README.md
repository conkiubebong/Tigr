# MIR interpreter resources

## Entry and ownership

- [mir_interp.tg](mir_interp.tg) exposes the source/MIR entrypoints.
- [compile_session.tg](compile_session.tg) owns source compilation and retires front-end storage before returning.
- [machine_state.tg](machine_state.tg) stores one session's guest arenas and native bookkeeping.
- [ffi_callbacks.tg](ffi_callbacks.tg) roots each active Machine; nested sessions restore the outer callback root.
- A returning session is disposed; reset does not promise a reusable Machine or an idempotent public operation.

## Returning-session cleanup

- `interp_session_reset` runs while the Machine is still rooted.
- `interp_ffi_release_all` closes callback admission, invalidates the DLL memo and unloads owned loader references.
- DLL detach runs before pending C strings and their operand slots are released.
- `mi_arena_reset` releases the typed arena and bookkeeping owners after detach.
- The callback root is popped after cleanup; a subsequent run creates a fresh Machine.
- Process exit/trap is not a returning-session reset path.

## Cache contracts

- [string_interner.tg](string_interner.tg) has 256 indexed-character cache cells; other runtime characters remain counted values.
- [ffi_library_cache.tg](ffi_library_cache.tg) has a one-entry lookup memo.
- Loader references form a session resource ledger; memo capacity is not a limit of one loaded library.
- Guest arena high-water depends on live guest values; cache bounds do not bound arbitrary programs' memory.
- Disk build/MIR caches are separate from interpreter RAM resources.

## Reading measurements

- `--timings` reports compile, prepare, execute and reset durations for phases actually entered.
- Guest prepare/execute allocation deltas precede native teardown; a guest live count is not the final host heap balance.
- DLL lookup reports separate memo hits, owner probes and retained loader references.
- Native `--mem-stats` on the host probe measures host allocation balance after the entrypoint returns.
- Native `--mem-debug` quarantines freed blocks for diagnostics; measure working set separately without quarantine.
- Missing samples are unavailable measurements; they are not a zero working set.

## Component checks

- [mir_interp_session_lifetime.tg](../tests/mir_interp_session_lifetime.tg): cache reuse, typed owner release and subsequent sessions.
- [mir_interp_callback_sessions.tg](../tests/mir_interp_callback_sessions.tg): nested callback roots and decode failure.
- [mir_interp_dll_lifetime.tg](../tests/mir_interp_dll_lifetime.tg): Windows loader references and detach ordering.
- [mir_interp_pending_cstrings.tg](../tests/mir_interp_pending_cstrings.tg): transient native text ownership.
- [mir_interp_exception_unwind.tg](../tests/mir_interp_exception_unwind.tg): cleanup on returning exceptions.
- Keep repeated source-success/source-error workloads, exact executable hashes and RSS measurements in the coordination repository.
- Test source runs, native heap balance and target-platform execution separately; a raw-MIR loop does not cover source compilation.
