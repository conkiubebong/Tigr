# x64 indexed loads and stores after allocation

Use an x86-64 scaled memory operand when an indexed word access
has at most one address component in a spill slot. A load can use
the reserved scratch register for that component. A store can use
its allocated temporary for the spilled component and still load
a spilled value into the reserved scratch register. The original
address calculation remains available for two spilled components.

A signed-index adjustment can use its allocated destination when
that register does not hold the length operand. If the destination
reuses the length register, normalize in scratch before copying
back. The length can die at this instruction while the negative
index path still needs to read it. These are instruction-selection
rules after allocation. Bounds checks, memory ordering and arithmetic
semantics are unchanged.

See `benchmarks/results/self-hosted/2026-12-10-ono-0508-indexed-emit.md`
for the paired native results, disassembly and application replays.
