# Constant-time helpers (`subtle`)

Use these to compare or choose between secret values, for example when checking a MAC.

```tigr
from subtle import ct_eq_bytes, zeroize

def main() -> None:
    expected = [1, 2, 3]
    received = [1, 2, 3]
    print(ct_eq_bytes(expected, received))     # True
    zeroize(expected)

main()
```

| Function | Result |
|---|---|
| `ct_eq_bytes(a, b)` | `True` when the lists are equal; a length mismatch returns `False` at once |
| `ct_eq_int(x, y)` | 1 when equal, else 0 |
| `ct_is_zero(x)` | 1 when zero, else 0 |
| `ct_less_int(x, y)` | 1 when `x < y`, else 0 |
| `ct_select_int(flag, x, y)` | `x` when `flag` is 1, `y` when 0 |
| `ct_select_bytes(flag, x, y)` | the same for two lists of equal length |
| `zeroize(buf)` | overwrite a list with zeros |

The integer functions need values from 0 up to, not including, 2**62.

## Limits

- The code avoids branches and table lookups that depend on secrets, but Tigr does not guarantee what the compiler emits, and no timing measurements were made on hardware.
- Lengths are treated as public.
- `zeroize` cannot reach copies made earlier by the program or the runtime.
