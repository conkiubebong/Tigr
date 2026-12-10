# LINUXSSA-01 audit: WinEnv / X64Asm / x64_mir.tg / x64_regalloc.tg / x64_emit.tg / ssa_driver.tg Windows-only assumptions

Status: audit only, no code change. Branch `sh/linuxssa-01`. Confirms (with one
documentation-only exception, no functional exception) the central claim of
`docs/development/design/linux-ssa-rewire-design-2026-12-06.md` (commit `7f83f195`,
branch `sh/linux-ssa-design`): that only `WinEnv`'s *field values* differ
between a Windows and a Linux target, not the code that surrounds it in the
scoped files.

## Scope

Per LINUXSSA-01's task text: every use of `e: WinEnv` and every `win_`-prefixed
call inside `x64_mir.tg`, `x64_regalloc.tg`, `x64_emit.tg`, `ssa_driver.tg`.
(Also spot-checked one layer further out — `ssa_front.tg`, `ssa_passes.tg`,
`ssa_inline.tg`, `ssa_build.tg` — since they're on the same call path and the
design doc's claim in §2/§3 is about the whole pipeline; findings there are
consistent with and reinforce the four-file scope, reported below as
"extended check", not as the audit's primary deliverable.)

## Findings

### x64_mir.tg — no `WinEnv` dependency at all

Zero uses of `e: WinEnv` as a parameter anywhere in the file. Zero
`win_`-prefixed calls. One comment mentions `WinEnv.fl` (line 104, documenting
what `XM_FCALL`'s immediate slot means at the *emit* stage, in a different
file) and one comment mentions `win_cg_body` for context (line 169). Pure
instruction selection over machine-independent SSA, fully target-agnostic as
the design doc assumed.

### x64_regalloc.tg — no `WinEnv`/`win_` dependency at all

Zero matches for `WinEnv` or `win_` anywhere in the file. Pure CPU-level
linear-scan allocation (register classes, interval splitting, encoding
concerns only). Confirms the design doc's claim verbatim.

### ssa_driver.tg — passes `e: WinEnv` through unchanged, never reads a field itself

`ssa_backend_toplevel`, `ssa_backend_compile`, `ssa_backend_pipeline`,
`ssa_backend_function` all take `e: WinEnv` as a parameter and forward it to
`ssa_front`, `ssa_run_passes`, `xm_select`/`xra_allocate` (neither of which
takes `e`), and `xe_emit`. The driver itself never dereferences a field of
`e`. Confirmed env-polymorphic: it is a type lock only in the sense of the
literal `WinEnv` annotation (addressed by LINUXSSA-02), not in any behavior.

### x64_emit.tg — every use of `e: WinEnv` is a field read or a call to a `win_rt_*`/`win_sx_*`/`win_ffi_*`/`win_mem_kind` helper that itself only reads fields

`e: WinEnv` appears as a parameter in `xe_call`, `xe_stackop`, `xe_cover`,
`xe_prologue`, `xe_ins`, `xe_trap_message`, `xe_emit`. Every direct field
access found (`e.ms`, `e.fl.rvas[...]`, `e.l_fail`, `e.l_fail1`, `e.fl.msg_div`,
`e.msg_div`, `e.msg_index`, `e.msg_shift`, `e.msg_shl`, `e.msg_u32`,
`e.msg_u64`, `e.msg_mod`, `e.sx_msgs[...]`, `e.msg_to_int`) resolves to a
label address or a message-string RVA — values a `LinuxEnv` can supply with
its own addresses, never an operation. The `win_`-prefixed calls
(`win_rt_fail_with`, `win_rt_stack_sub` — see exception below —
`win_rt_depth_enter`, `win_rt_depth_leave`, `win_mem_kind`, `win_sx_emit`,
`win_ffi_emit_call`, `win_ffi_load`, `win_ffi_store`) were traced into their
defining files (`win_runtime.tg`, `win_memstats.tg`, `win_sized.tg`,
`win_ffi.tg`): each either (a) emits a `call`/`jmp` to a label read off `e`
(`win_rt_fail_with`, `win_rt_depth_enter/leave`), (b) stores an immediate at
an address read off `e`/`ms` (`win_mem_kind`), or (c) does pure
register/encoding logic independent of any OS call (`win_ffi_load/store`,
most of `win_sx_emit`'s arithmetic paths). None of them issue a raw Windows
API call or syscall directly inside these files — that only happens inside
the runtime-routine *bodies* bound at those labels (`win_runtime.tg`'s
`win_rt_declare`/`win_rt_emit` family), exactly as the design doc's §2
"Call sites / contract" section describes. This confirms the stated seam is
real and already minimal.

**Documented exception (behavior is fine for Linux; only the docstring's
framing is Windows-specific):** `win_rt_stack_sub(a: X64Asm, n: int, counter:
int, scratch: int)` (`win_runtime.tg:2093`, called unconditionally from
`xe_prologue` at `x64_emit.tg:1091`) takes **no** `WinEnv`/`LinuxEnv`
parameter at all — it is a free function, not gated through the env object,
so it is not an instance of "only field values differ." Its docstring frames
the page-touching stack-probe loop as Windows-specific ("Windows commits a
thread's stack through one guard page... a frame that jumps over it
faults"). Functionally this is not actually Windows-only: Linux's stack also
grows through a guard-page/VMA mechanism, and an allocation that subtracts
`rsp` by a page or more without touching intervening pages risks the same
class of fault/stack-clash issue on Linux (the "stack clash" problem). The
probe loop is harmless and arguably still correct/useful when reused verbatim
for `LinuxEnv`-driven code. No functional change needed; flagging only so a
later worker doesn't assume it needs a Linux-specific rewrite — it doesn't,
but its comment should eventually be reworded to stop implying Windows-only
applicability (cosmetic, not blocking any LINUXSSA-0x task).

**Out-of-scope, already-acknowledged exception:** `win_ffi_emit_call` and the
FFI-related `win_sx_emit_buf`/`win_ffi_*` paths exist to support `@extern`/
`call_c` (real C-ABI calls via the Windows IAT). Per the design doc §3 "Key
design decisions" point 3, FFI is explicitly out of first-milestone scope for
Linux (matching `linux_x64.tg`'s existing feature set, which has no FFI
either). No Linux program compiled under the first milestone will emit the
MIR ops that reach these paths, so this is not a blocking exception — just
noted for whoever eventually scopes Linux FFI support.

## Extended check (one layer beyond the named scope, for context)

`ssa_front.tg`, `ssa_passes.tg`, `ssa_inline.tg`, and `ssa_build.tg` also take
`e: WinEnv` as a parameter throughout (`ssa_front`, `ssa_run_passes`,
`ssa_inl_callee`, `ssa_inl_splice`, `ssa_build`, and the many `ssa_b_*`
helpers in `ssa_build.tg`). Every field access found in these files
(`e.ms.on`, `e.l_alloc_obj`, `e.l_print_int`, `e.l_str_cmp`, `e.l_dict_get`,
`e.g_exc`, `e.fl.names`, `e.rf.l_depth_enter`, `e.rf.l_str_len`, dozens more
in the same shape) is, again, a label address, a flag, or a message RVA —
never a direct OS call. The few `win_`-prefixed *function* calls from
`ssa_build.tg` (`win_ffi_is_mem`, `win_ffi_width`, `win_ffi_msg_null`,
`win_ffi_msg_code`, `win_ffi_msg_rva`, `win_ffi_find`, `win_sx_arity`) are all
pure string/table logic with no OS dependency, consistent with the pattern
above. This reinforces (does not contradict) the audited claim for the
four named files: the whole pipeline from `ssa_build.tg` through `xe_emit`
is parametrized correctly by `WinEnv`'s field values alone.

## Conclusion / recommendation for LINUXSSA-02

No corrections to the design doc's technical claims in §2/§3 are needed.
LINUXSSA-02 can proceed as planned: either rename `WinEnv` -> a target-neutral
shared class (preferred, per the design doc's own preference for option (a),
less churn) or introduce a same-shaped `LinuxEnv` and widen the `e: WinEnv`
annotations in `x64_mir.tg` (none needed there), `x64_regalloc.tg` (none
needed there), `x64_emit.tg`, `ssa_driver.tg`, `ssa_front.tg`,
`ssa_passes.tg`, `ssa_inline.tg`, and `ssa_build.tg` (all eight of the last
six files combined need the annotation widened/renamed if option (b) is
chosen instead of (a)). `win_rt_stack_sub` needs no code change; its comment
can be reworded whenever convenient. FFI call sites need no change because
Linux's first milestone doesn't reach them.
