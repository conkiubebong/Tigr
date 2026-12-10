# Signed affine index proof

Range analysis may derive a new lower bound from a dominating signed
checked add or subtract by a constant. For index normalization only,
it can also use the shared stride in `(row * stride + offset) - stride`
when the row is at least one and the stride is nonnegative.

The matcher accepts signed integer operations and keeps the original
arithmetic and overflow checks. The normal bounds checking logic
still requires its separate index and length proofs. The bounded
search declines when the necessary facts are unavailable.
