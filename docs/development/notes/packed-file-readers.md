# Inlining read-only file consumers

A fresh `fs.read_bytes` result has no pre-existing aliases. Before
inlining several consumers, prove that each use of the result is either
a local read or lifetime operation, or a direct internal call passing the
result in exactly one slot. In every callee, trace the corresponding
parameter and accept only operations that inspect elements or length.
Reject stores, escapes, recursion, and other unproven uses before
changing any call sites. The group shares the normal inline size budget
and has a fixed limit of four calls.

After inlining, the existing packed-file pass validates the merged SSA
uses again before choosing byte storage. The change does not establish a
packed ABI for general lists or for argument values received from other
callers. The mutation fixture stores 777 to check that the word layout is
retained when one consumer writes.

See `benchmarks/results/self-hosted/2026-12-10-ono-0508-packed-readers.md`
for the Windows and WSL measurements and compiler dumps.
