"""Build lib_fault_probe.tg as a shared library and check that no fault ends this process.

usage: python lib_fault_probe_host.py DAOMAI SCRATCH_DIR [--path DIR]...
"""

import ctypes
import shutil
import subprocess
import sys
from pathlib import Path

EXPECTED = [
    "30b1one7",
    "IndexError:list index out of range",
    "IndexError:list index out of range",
    "IndexError:list assignment index out of range",
    "IndexError:list assignment index out of range",
    "IndexError:string index out of range",
    "KeyError:'missing'",
    "KeyError:42",
    "IndexError:pop from empty list",
    "ValueError:invalid literal for int() with base 10: 'zz'",
    "OverflowError:integer overflow in '+'",
    "OverflowError:integer overflow in '-'",
    "OverflowError:integer overflow in '*'",
    "OverflowError:integer overflow in '-'",
    "ValueError:list.remove(x): x not in list",
    "ValueError:max() arg is an empty sequence",
    "KeyError:'missing'",
    "KeyError:42",
    "OverflowError:integer overflow in '//'",
    "OverflowError:integer overflow in '<<'",
    "ValueError:chr() arg not in range(0x110000)",
]


def main(daomai, scratch, extra):
    scratch = Path(scratch).resolve()
    scratch.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(Path(__file__).with_name("lib_fault_probe.tg"), scratch / "probe.tg")
    (scratch / "tigr.toml").write_text(
        '[package]\nname = "probe"\nversion = "0.1.0"\n\n[[lib]]\nname = "probe"\npath = "probe.tg"\n',
        encoding="utf-8")
    subprocess.run([str(Path(daomai).resolve()), "build", "--lib=probe", "--release", *extra], cwd=scratch, check=True)
    name = "probe.windows-x64.dll" if sys.platform == "win32" else "probe.linux-x64.so"
    probe = ctypes.PyDLL(str(scratch / name)).fault_probe
    probe.argtypes = (ctypes.c_int64, ctypes.c_void_p, ctypes.c_int64)
    probe.restype = ctypes.c_int64
    buffer = ctypes.create_string_buffer(256)
    failed = 0
    for case, expected in enumerate(EXPECTED):
        size = probe(case, buffer, len(buffer))
        actual = buffer.raw[:size].decode("utf-8")
        if actual != expected:
            failed += 1
            print(f"case {case}: expected {expected!r}, got {actual!r}", flush=True)
    print(f"{len(EXPECTED) - failed}/{len(EXPECTED)} faults match", flush=True)
    wrong = check_arithmetic(ctypes.PyDLL(str(scratch / name)).fault_arithmetic)
    return 1 if failed or wrong else 0


def check_arithmetic(call):
    """Compare overflow detection with Python's unbounded ints around the limits."""
    call.argtypes = (ctypes.c_int64, ctypes.c_int64, ctypes.c_int64, ctypes.c_void_p)
    call.restype = ctypes.c_int64
    low, high = -(1 << 63), (1 << 63) - 1
    values = [0, 1, -1, 2, -2, 3, -3, 7, 63, 64, 1 << 31, -(1 << 31), 3037000499, 3037000500, -3037000500,
              1 << 62, -(1 << 62), high // 3, low // 3, high - 1, high, low, low + 1]
    operations = [lambda a, b: a + b, lambda a, b: a - b, lambda a, b: a * b,
                  lambda a, b: a // b, lambda a, b: a << b]
    output = ctypes.c_int64()
    wrong = total = 0
    for op, python in enumerate(operations):
        for a in values:
            for b in values:
                if (op == 3 and b == 0) or (op == 4 and not 0 <= b <= 200):
                    continue
                exact = python(a, b)
                status = call(op, a, b, ctypes.byref(output))
                total += 1
                if low <= exact <= high:
                    good = status == 0 and output.value == exact
                else:
                    good = status == 1
                if not good:
                    wrong += 1
                    if wrong <= 5:
                        print(f"op {op} a={a} b={b}: status {status}, value {output.value}, exact {exact}")
    print(f"{total - wrong}/{total} arithmetic results match Python", flush=True)
    return wrong


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1], sys.argv[2], sys.argv[3:]))
