# Python-to-Tigr porting

Map the entry points, packages, public signatures, dependencies and observable effects. Capture representative outputs and errors from the Python program. Translate a small boundary at a time and use the same fixtures in both programs.

| Python | Tigr |
| --- | --- |
| `app.py` | `app.tg`. Keep a small entry point and put reusable functions in importable modules. |
| `pkg/__init__.py` | `pkg/__init__.tg`. Export the public names explicitly. A small module can be `pkg.tg`. |
| `python app.py args` | `daomai run app.tg args`. A separator immediately after the source file is optional. Check [argument indexing](../../../specs/application-arguments.md) in source and native modes. |
| `pip install NAME` | Find a compatible Tigr module, install using its documented `daomai install tigr-NAME` ID and use the module's documented import and API names. |
| Untyped function and mixed list | Specify parameter, result and element types. Bind loop input lists to a local before iterating in strict ownership mode. Test empty collections and rejected inputs. |
| `int`, `float`, `//`, `%` | Python integers have arbitrary precision. Check Tigr's accepted range, overflow, rounding and behavior with negative operands. |
| `str`, `bytes`, `bytearray` | Decide whether the operation addresses characters or bytes. Check Unicode, NUL, encoding and boundary indexes. Use a suitable byte buffer for binary payloads. |
| Shared mutable objects and reassignment | Review aliases, ownership transfers, borrowing and cleanup. Test with strict checking and in native output. |
| Decorators, generators, async, metaclasses, dynamic dispatch and standard library APIs | Verify compiler or module support with a minimal Tigr program. Model missing behavior with explicit functions, loops, state or an available API. |

Keep domain names stable when the contract is compatible. Rename Python-specific entry files, distribution IDs and APIs where the Tigr equivalent uses a different name. Document changes visible to callers.

```python
def sum_squares(limit):
    total = 0
    for value in range(limit):
        total += value * value
    return total

for limit in [0, 1, 4, 10000]:
    print(sum_squares(limit))
```

Save the Tigr version below as `app.tg`. This port assumes all products and sums fit the Tigr integer type.

```tigr
def sum_squares(limit: int) -> int:
    total: int = 0
    for value in range(limit):
        total += value * value
    return total

limits: list[int] = [0, 1, 4, 10000]
for limit in limits:
    print(sum_squares(limit))
```

Both programs print `0`, `0`, `14` and `333283335000` on separate lines. Cover invalid inputs and overflow boundaries separately.
