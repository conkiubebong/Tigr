"""Check ARM scalar binary64 semantics against the host's IEEE binary64 oracle."""

import random
import struct
import subprocess


def check_float(command):
    normal = subprocess.run(command, capture_output=True, check=True, text=True, encoding="ascii")
    assert normal.stdout == "float64 operations\n" and not normal.stderr, normal

    for sign in ("zero", "negative-zero"):
        failed = subprocess.run([*command, sign], capture_output=True, check=False, text=True, encoding="ascii")
        assert failed.returncode == 1 and not failed.stdout, failed
        assert failed.stderr == "ZeroDivisionError: float division by zero\n", failed

    caught = subprocess.run([*command, "caught"], capture_output=True, check=True, text=True, encoding="ascii")
    assert caught.stdout == "caught float division\n" and not caught.stderr, caught

    rng = random.Random(264)
    integers = [0, -1, 1, -(1 << 63), (1 << 63) - 1]
    for power in (31, 32, 52, 53, 54, 62):
        integers.extend(sign * ((1 << power) + delta) for sign in (-1, 1) for delta in range(-3, 4))
    integers.extend(rng.randrange(-(1 << 63), 1 << 63) for _ in range(160))
    converted = subprocess.run(
        [*command, *map(str, integers), "convert"], capture_output=True, check=True, text=True, encoding="ascii"
    )
    expected = [struct.unpack("<q", struct.pack("<d", float(value)))[0] for value in integers]
    assert list(map(int, converted.stdout.split())) == expected and not converted.stderr, converted
    print("PASS ARM float64 arithmetic, NaN, signed division by zero and 249 signed conversions")
