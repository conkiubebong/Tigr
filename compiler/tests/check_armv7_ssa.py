"""Verify ARMv7 scalar source generation with QEMU and inspect the Android PIE."""

import argparse
import errno
import os
from pathlib import Path
import random
import re
import shutil
import struct
import subprocess
import tempfile

from check_arm_buffers import check_buffers
from check_arm_float import check_float
from check_arm_raw_blocks import check_raw_blocks
from check_callable_lifetime import check_callable_lifetime


def check(driver: Path, work: Path, qemu: str) -> None:
    """Verify paired words, stacked calls, checked overflow and clean failures."""
    source = Path(__file__).with_name("arm_ssa_portable_probe.tg")
    elf, android = work / "source.elf", work / "android.elf"
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, android, "android"], check=True)
    blob = android.read_bytes()
    assert blob[:7] == b"\x7fELF\x01\x01\x01"
    assert struct.unpack_from("<2H", blob, 16) == (3, 40)
    assert struct.unpack_from("<I", blob, 36) == (0x05000200,)
    assert b"/system/bin/linker\0" in blob and b"libc.so\0" in blob
    elf.chmod(0o700)
    command = [qemu, "-cpu", "cortex-a9", elf]
    assert subprocess.run(command, check=False).returncode == 42

    probe = work / "arithmetic.tg"
    rng = random.Random(0)
    pairs = [(-9223372036854775808, 1), (-9223372036854775808, 0), (9223372036854775807, -1)]
    pairs.extend((rng.randrange(-2**31, 2**31), rng.randrange(-2**31, 2**31)) for _ in range(24))
    case_source = "import sys\ndef product(a: int, b: int) -> int:\n    return a * b\n"
    for left, right in pairs:
        case_source += f"if product({left}, {right}) != {left * right}:\n    sys.exit(1)\n"
    probe.write_text(case_source, encoding="utf-8")
    subprocess.run([driver, probe, elf, "linux"], check=True)
    elf.chmod(0o700)
    assert subprocess.run(command, check=False).returncode == 0

    for expression, left, right in (
        ("a + b", 9223372036854775807, 1),
        ("a - b", -9223372036854775807, 2),
        ("-a", -9223372036854775808, 0),
        ("a * b", 4294967296, 4294967296),
        ("a * b", -9223372036854775808, -1),
        ("a // b", -9223372036854775808, -1),
    ):
        probe.write_text(
            f"import sys\ndef test(a: int, b: int) -> int:\n    return {expression}\n"
            f"sys.exit(test({left}, {right}))\n",
            encoding="utf-8",
        )
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == 70 and result.stderr == b"trap: integer overflow\n", result

    _check_division(driver, probe, elf, command, rng)
    _check_shifts(driver, probe, elf, command, rng)
    console = Path(__file__).with_name("armv7_output_probe.tg")
    subprocess.run([driver, console, elf, "linux"], check=True)
    subprocess.run([driver, console, android, "android"], check=True)
    elf.chmod(0o700)
    run = subprocess.run(command, capture_output=True, check=False)
    expected = "Tiếng Việt 💡\n-9223372036854775808\nTrue\n\n9223372036854775807\nFalse\n0\n4294967296\n-4294967296\n"
    assert run.returncode == 42 and run.stdout.decode() == expected and run.stderr.decode() == "lỗi thử nghiệm\n", run

    # A string table larger than the first ELF page moves text without moving
    # any of the literal addresses. The leading UTF-8 payload contains NUL.
    large = "ụ" * 1800
    probe.write_text('print("a\\0b")\nprint("' + large + '")\n', encoding="utf-8")
    subprocess.run([driver, probe, elf, "linux"], check=True)
    subprocess.run([driver, probe, android, "android"], check=True)
    elf.chmod(0o700)
    run = subprocess.run(command, capture_output=True, check=True)
    assert run.stdout == b"a\0b\n" + large.encode() + b"\n" and run.stderr == b"", run
    assert struct.unpack_from("<I", android.read_bytes(), 24)[0] > 4096
    print("PASS ARMv7 UTF-8 console, full-width decimal, and ELF string data across pages")

    body = "    current = current + 1\n" * 850
    probe.write_text(
        "import sys\ndef accumulate(current: int, unused: int, adjustment: int) -> int:\n"
        + body + "    return current + adjustment\n"
        "sys.exit(42 if accumulate(4294967295, 0, -4294967296) == 849 else 2)\n",
        encoding="utf-8",
    )
    subprocess.run([driver, probe, elf, "linux"], check=True)
    assert struct.pack("<I", 0xE24DDA01) in elf.read_bytes()
    elf.chmod(0o700)
    assert subprocess.run(command, check=False, timeout=30).returncode == 42
    print("PASS ARMv7 page-probed frame and paired slots beyond the 4 KiB immediate range")
    probe.write_text(
        "import sys\nsteps: int = 0\n" + "steps = steps + 1\n" * 650
        + "origin: int = 4294967338\ndef read() -> int:\n    return origin - 4294967296\nsys.exit(read())\n",
        encoding="utf-8",
    )
    subprocess.run([driver, probe, elf, "linux"], check=True)
    elf.chmod(0o700)
    assert subprocess.run(command, check=False, timeout=30).returncode == 42
    print("PASS ARMv7 global initialization from a distant SSA frame slot")
    _check_owned_lists(driver, work, elf, android, command)
    root = Path(__file__).resolve().parents[1]
    exceptions = Path(__file__).with_name("arm_exception_probe.tg")
    paths = f"--path={exceptions.resolve().parents[1]}"
    subprocess.run([driver, paths, exceptions, elf, "linux"], check=True)
    subprocess.run([driver, paths, exceptions, android, "android"], check=True)
    elf.chmod(0o700)
    handled = subprocess.run(command + ['handled'], capture_output=True, check=True)
    assert handled.stdout == b"cleanup\narm propagation\n9000000001\nhandled\n" and not handled.stderr, handled
    uncaught = subprocess.run(command + ['uncaught'], capture_output=True, check=False)
    assert uncaught.returncode == 1 and uncaught.stdout == b"cleanup\n", uncaught
    assert uncaught.stderr == b"ValueError: arm propagation\n", uncaught

    buffers = Path(__file__).with_name("arm_buffer_probe.tg")
    subprocess.run([driver, paths, buffers, elf, "linux"], check=True)
    subprocess.run([driver, paths, buffers, android, "android"], check=True)
    elf.chmod(0o700)
    check_buffers(command)
    print("PASS ARMv7 scalar buffer resize, copy and bounds")

    raw_blocks = Path(__file__).with_name("arm_raw_blocks_probe.tg")
    subprocess.run([driver, raw_blocks, elf, "linux"], check=True)
    elf.chmod(0o700)
    check_raw_blocks(command, [command[0], "-strace", *command[1:]], narrow=True)

    callable_probe = Path(__file__).with_name("arm_callable_probe.tg")
    subprocess.run([driver, callable_probe, elf, "linux"], check=True)
    elf.chmod(0o700)
    check_callable_lifetime([command[0], "-strace", *command[1:]])

    subprocess.run([driver, f"--path={root}", root / "tests/arm64_list_text_probe.tg", elf, "linux"], check=True)
    elf.chmod(0o700)
    result = subprocess.run(command, capture_output=True, check=False)
    assert result.returncode == 42, result
    print("PASS ARMv7 formatted Unicode string using list concatenation")
    _check_files(driver, work, elf, android, command)
    _check_indexed_text(driver, work, elf, command)
    _check_host_services(driver, work, elf, android, command)
    _check_worker(driver, work, elf, android, command)
    _check_ffi_image(driver, work, android, qemu)

    floating = Path(__file__).with_name("arm_float_probe.tg")
    subprocess.run([driver, paths, floating, elf, "linux"], check=True)
    subprocess.run([driver, paths, floating, android, "android"], check=True)
    elf.chmod(0o700)
    check_float(command)
    print("PASS ARMv7 scalar SSA, 64-bit carry and borrow, AAPCS32 calls and checked overflow")


def _check_shifts(driver: Path, probe: Path, elf: Path, command: list, rng: random.Random) -> None:
    source = Path(__file__).with_name("armv7_shift_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    elf.chmod(0o700)
    assert subprocess.run(command, check=False).returncode == 42

    code = "import sys\ndef left(a: int, b: int) -> int:\n    return a << b\n"
    code += "def right(a: int, b: int) -> int:\n    return a >> b\n"
    for amount in (0, 1, 15, 31, 32, 33, 62, 63, 64, 127, 256, 1 << 32, (1 << 63) - 1):
        for value in (0, -1, -(1 << 63), (1 << 63) - 1, rng.randrange(-(1 << 63), 1 << 63)):
            code += f"if right({value}, {amount}) != {value >> amount}:\n    sys.exit(2)\n"
        if amount < 64:
            # Generate an operand whose exact left shift stays within signed int64.
            value = rng.randrange(-(1 << (63 - amount)), 1 << (63 - amount))
            code += f"if left({value}, {amount}) != {value << amount}:\n    sys.exit(3)\n"
        else:
            code += f"if left(0, {amount}) != 0:\n    sys.exit(4)\n"
    probe.write_text(code, encoding="utf-8")
    subprocess.run([driver, probe, elf, "linux"], check=True)
    elf.chmod(0o700)
    assert subprocess.run(command, check=False).returncode == 0

    for op, value, amount, status, diagnostic in (
        ("<<", 1, 63, 70, b"trap: integer overflow\n"),
        ("<<", -2, 63, 70, b"trap: integer overflow\n"),
        ("<<", 1, 1 << 32, 70, b"trap: integer overflow\n"),
        ("<<", 1, -1, 1, b"ValueError: negative shift count\n"),
        (">>", 0, -(1 << 63), 1, b"ValueError: negative shift count\n"),
    ):
        probe.write_text(
            f"import sys\ndef test(a: int, b: int) -> int:\n    return a {op} b\nsys.exit(test({value}, {amount}))\n",
            encoding="utf-8",
        )
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == status and result.stderr == diagnostic, result
    print("PASS ARMv7 signed 64-bit shifts across 78 successful cases and five traps")
    for body, value, status, diagnostic in (
        ("return int(u32(n).wrapping_shl(-1))", 1, 1, b"ValueError: negative shift count\n"),
        ("return int(u32(n))", 1 << 32, 70, b"trap: integer out of range in u32()\n"),
        ("return int(u64(n))", -1, 70, b"trap: integer out of range in u64()\n"),
        ("return int(u64(n).wrapping_shl(63))", 1, 70, b"trap: integer out of range in int()\n"),
        ("return int(i8(n))", 128, 70, b"trap: integer out of range in i8()\n"),
        ("return int(u64(n).wrapping_shl(63) * u64(2))", 1, 70, b"trap: integer overflow\n"),
    ):
        probe.write_text(f"import sys\ndef test(n: int) -> int:\n    {body}\nsys.exit(test({value}))\n", encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == status and result.stderr == diagnostic, result
    print("PASS ARMv7 fixed-width rotations, wrapping products, and checked conversions and overflow")


def _check_files(driver: Path, work: Path, elf: Path, android: Path, command: list) -> None:
    root = Path(__file__).resolve().parent
    source = work / "Tiếng Việt.txt"
    target = work / "output.txt"
    missing = work / "absent.txt"
    source.write_bytes("Tiếng Việt\n".encode())
    target.write_bytes(b"old")
    subprocess.run([driver, root / "arm64_files_probe.tg", elf, "linux"], check=True)
    subprocess.run([driver, root / "arm64_files_probe.tg", android, "android"], check=True)
    for symbol in (b"openat", b"close", b"lseek64", b"read", b"write"):
        assert symbol + b"\0" in android.read_bytes(), symbol
    elf.chmod(0o700)
    result = subprocess.run([*command, source, target, missing], capture_output=True, check=False)
    assert result.returncode == 42 and target.read_bytes() == b"", result

    subprocess.run([driver, root / "arm64_bytes_probe.tg", elf, "linux"], check=True)
    elf.chmod(0o700)
    for content in (bytes(range(256)) * 512, b""):
        source.write_bytes(content)
        result = subprocess.run([*command, source, target], capture_output=True, check=False)
        assert result.returncode == 42 and target.read_bytes() == content, result

    probe = work / "file_failure.tg"
    for value in ("[4294967297]", "[256]", "[-1]"):
        probe.write_text(f"import fs\nimport sys\nfs.write_bytes(sys.argv[1], {value})\n", encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        target.write_bytes(b"must not truncate")
        result = subprocess.run([*command, target], capture_output=True, check=False)
        assert result.returncode == 70 and result.stderr == b"trap: file I/O failed\n", result
        assert target.read_bytes() == b"must not truncate"
    probe.write_text('import fs\nimport sys\nprint(fs.exists(sys.argv[1] + "\\0rest"))\nprint(fs.read_text(sys.argv[2]))\n', encoding="utf-8")
    subprocess.run([driver, probe, elf, "linux"], check=True)
    elf.chmod(0o700)
    result = subprocess.run([*command, source, missing], capture_output=True, check=False)
    assert result.returncode == 70 and result.stdout == b"False\n" and result.stderr == b"trap: file I/O failed\n", result
    if Path("/dev/full").exists():
        probe.write_text('import fs\nfs.write_text("/dev/full", "value")\n', encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run([command[0], "-strace", *command[1:]], capture_output=True, check=False)
        error = result.stderr.index(b"No space left on device")
        assert result.returncode == 70 and b"close(" in result.stderr[error:], result
    print("PASS ARMv7 UTF-8 paths, file truncation, binary bytes and close on I/O failure")


def _check_indexed_text(driver: Path, work: Path, elf: Path, command: list) -> None:
    source = Path(__file__).with_name("arm64_text_file_index_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    elf.chmod(0o700)
    data = work / "indexed.txt"
    cases = ("", "aµ💡", "a" * 127 + "é", "s" * 4096, ("a" * 126 + "µ💡éΩ") * 26, "💡éΩ" * 213)
    for value in cases:
        data.write_bytes(value.encode())
        checksum = 2 * sum(map(ord, value)) - (ord(value[0]) if value else 0)
        expected = [str(len(value)), str(checksum)]
        if len(value) > 256:
            expected.extend([value[126:132], value[-130:-124]])
        result = subprocess.run([*command, data], capture_output=True, check=True)
        assert result.stdout.decode().splitlines() == expected and result.stderr == b"", result
    print("PASS ARMv7 cached UTF-8 character counts and checkpoint-boundary slices")


def _check_host_services(driver: Path, work: Path, elf: Path, android: Path, command: list) -> None:
    source = Path(__file__).with_name("arm64_host_services_probe.tg")
    modules = f"--path={source.resolve().parents[1] / 'native'}"
    subprocess.run([driver, modules, source, elf, "linux"], check=True)
    subprocess.run([driver, modules, source, android, "android"], check=True)
    elf.chmod(0o700)
    imports = android.read_bytes()
    for symbol in (b"clock_gettime", b"getcwd", b"getpid", b"isatty", b"rename", b"unlink"):
        assert symbol + b"\0" in imports, symbol
    result = subprocess.run([*command, work, "pipe"], cwd=work, capture_output=True, check=False)
    assert result.returncode == 42, result
    master, tty = os.openpty()
    try:
        result = subprocess.run([*command, work, "tty"], cwd=work, stdout=tty, check=False)
        assert result.returncode == 42, result
    finally:
        os.close(tty)
        os.close(master)
    print("PASS ARMv7 monotonic clock, cwd, terminal detection and atomic lockfile staging")


def _check_worker(driver: Path, work: Path, elf: Path, android: Path, command: list) -> None:
    source = Path(__file__).with_name("arm64_worker_probe.tg")
    modules = f"--path={source.resolve().parents[1] / 'native'}"
    subprocess.run([driver, modules, source, elf, "linux"], check=True)
    subprocess.run([driver, modules, source, android, "android"], check=True)
    elf.chmod(0o700)
    mode = "native"
    try:
        subprocess.run([elf], capture_output=True, check=False, timeout=15)
    except OSError as error:
        if error.errno != errno.ENOEXEC:
            raise
        mode = "no-binfmt"
    log = work / "worker output.txt"
    result = subprocess.run([*command, mode, log], cwd=work, capture_output=True, check=False, timeout=30)
    assert result.returncode == 42, result
    print(f"PASS ARMv7 worker validation, exclusive log and exact wait ({mode})")


def _check_ffi_image(driver: Path, work: Path, android: Path, qemu: str) -> None:
    source = Path(__file__).with_name("armv7_ffi_probe.tg")
    subprocess.run([driver, source, android, "android"], check=True)
    blob = android.read_bytes()
    assert struct.unpack_from("<2H", blob, 16) == (3, 40)
    for symbol in (b"openat", b"lseek64", b"pwrite64", b"pread64", b"close", b"llabs"):
        assert symbol + b"\0" in blob, symbol
    other = work / "ffi-static.elf"
    rejected = subprocess.run([driver, source, other, "linux"], capture_output=True, check=False)
    assert rejected.returncode == 1 and b"require Android libc.so" in rejected.stdout and not other.exists(), rejected
    loader = work / "win_memrun.tg"
    loader.write_text(
        '@extern("C", dll="kernel32.dll", name="GetLastError")\n'
        'def last_error() -> u32:\n    pass\n\n'
        'def run() -> u32:\n    return last_error()\n',
        encoding="utf-8",
    )
    test_host = work / "host_loader.tg"
    test_host.write_text(
        'import sys\nfrom win_memrun import run\n'
        'if len(sys.argv) > 1:\n    run()\n'
        'print("ordinary entry")\n',
        encoding="utf-8",
    )
    rejected = subprocess.run([driver, test_host, other, "android"], capture_output=True, check=False)
    assert rejected.returncode == 1 and b"kernel32.dll" in rejected.stdout.lower() and not other.exists(), rejected
    subprocess.run([driver, "--host-compiler", test_host, other, "linux"], check=True)
    other.chmod(0o700)
    normal = subprocess.run([qemu, other], capture_output=True, check=True)
    assert normal.stdout == b"ordinary entry\n" and normal.stderr == b"", normal
    optional = subprocess.run([qemu, other, "windows-only"], capture_output=True, check=False)
    assert optional.returncode == 2 and b"Windows in-memory loader is unavailable" in optional.stderr, optional
    print("PASS ARMv7 Android C imports and static-target rejection")


def _check_owned_lists(driver: Path, work: Path, elf: Path, android: Path, command: list) -> None:
    tests = Path(__file__).resolve().parent
    for source, args, stdout in (
        (tests / "arm64_list_probe.tg", [], b""),
        (tests / "armv7_class_probe.tg", [], b""),
        (tests / "arm_dispatch_probe.tg", [], b"PASS native dispatch\n"),
        (tests / "armv7_list_slice_probe.tg", [], b""),
        (tests / "armv7_string_probe.tg", [], b""),
        (tests / "armv7_argv_probe.tg", ["lệnh thử", "", 'quoted "value"'], 'lệnh thử\n\nquoted "value"\n'.encode()),
    ):
        subprocess.run([driver, source, elf, "linux"], check=True)
        subprocess.run([driver, source, android, "android"], check=True)
        elf.chmod(0o700)
        trace = subprocess.run([command[0], "-strace", *command[1:], *args], capture_output=True, check=False)
        assert trace.returncode == 42 and trace.stdout == stdout, trace
        allocations: dict[bytes, bytes] = {}
        observed = 0
        for line in trace.stderr.splitlines():
            mapped = re.search(rb"mmap2\(NULL,(\d+),.*\) = (0x[0-9a-f]+)$", line)
            unmapped = re.search(rb"munmap\((0x[0-9a-f]+),(\d+)\) = 0$", line)
            if mapped:
                length, address = mapped.groups()
                assert address not in allocations, line
                allocations[address] = length
                observed += 1
            if unmapped:
                address, length = unmapped.groups()
                assert allocations.pop(address) == length, line
        assert observed > 0 and not allocations, (source, observed, allocations)
        print(f"PASS ARMv7 {source.stem}: all {observed} allocations released")

    probe = work / "list_bounds.tg"
    for index in (-9223372036854775808, -2, 1, 4294967296):
        probe.write_text(
            "import sys\ndef read(values: list[int], index: int) -> int:\n    return values[index]\n"
            f"values: list[int] = [42]\nsys.exit(read(values, {index}))\n",
            encoding="utf-8",
        )
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == 70 and result.stderr == b"trap: index out of range\n", result
    probe.write_text(
        "import sys\ndef test() -> int:\n    values: list[int] = [0, 1, 2, 3]\n"
        "    values.append(4294967338)\n    values[-5] = -4294967296\n"
        "    if values[0] != -4294967296 or values[-1] != 4294967338:\n        return 2\n"
        "    return values.pop() - 4294967296\nsys.exit(test())\n",
        encoding="utf-8",
    )
    subprocess.run([driver, probe, elf, "linux"], check=True)
    elf.chmod(0o700)
    assert subprocess.run(command, check=False).returncode == 42
    print("PASS ARMv7 full-width list indices, bounds and 64-bit slots after growth")

    for index in (-9223372036854775808, -4, 3, 4294967296):
        probe.write_text(
            "import sys\ndef read(text: str, index: int) -> str:\n    return text[index]\n"
            f'print(read("é💡x", {index}))\n',
            encoding="utf-8",
        )
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == 70 and result.stderr == b"trap: index out of range\n", result
    print("PASS ARMv7 Unicode string bounds with signed 64-bit indices")
    for expression, message in (
        ('ord("")', b"TypeError: ord() expected a character\n"),
        ('ord("é💡")', b"TypeError: ord() expected a character\n"),
        ("chr(-1)", b"ValueError: chr() arg not in range(0x110000)\n"),
        ("chr(55296)", b"ValueError: chr() arg not in range(0x110000)\n"),
        ("chr(57343)", b"ValueError: chr() arg not in range(0x110000)\n"),
        ("chr(1114112)", b"ValueError: chr() arg not in range(0x110000)\n"),
        ("chr(4294967296)", b"ValueError: chr() arg not in range(0x110000)\n"),
    ):
        probe.write_text(f"print({expression})\n", encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == 1 and result.stderr == message and not result.stdout, result
    print("PASS ARMv7 checked ord/chr diagnostics and Unicode scalar bounds")


def _check_division(driver: Path, probe: Path, elf: Path, command: list, rng: random.Random) -> None:
    minimum, maximum = -(2**63), 2**63 - 1
    edges = [minimum, minimum + 1, -2**32, -7, -1, 0, 1, 7, 2**32, maximum]
    pairs = [(left, right) for left in edges for right in edges if right]
    divisors = [rng.randrange(1, 2**bits) for bits in (8, 16, 31, 32, 40, 63)]
    for divisor in divisors:
        for _ in range(8):
            pairs.append((rng.randint(minimum, maximum), rng.choice([-divisor, divisor])))

    checks = [
        "import sys",
        "def quotient(a: int, b: int) -> int:",
        "    return a // b",
        "def remainder(a: int, b: int) -> int:",
        "    return a % b",
    ]
    for left, right in pairs:
        if (left, right) != (minimum, -1):
            checks.extend([f"if quotient({left}, {right}) != {left // right}:", "    sys.exit(2)"])
        checks.extend([f"if remainder({left}, {right}) != {left % right}:", "    sys.exit(3)"])
    # Keep the top-level function within the ARMv7 frame-size limit.
    declarations, cases = checks[:5], checks[5:]
    for start in range(0, len(cases), 64):
        probe.write_text("\n".join(declarations + cases[start:start + 64]) + "\n", encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == 0, (start, result)

    for operator, message in (
        ("//", b"ZeroDivisionError: integer division or modulo by zero\n"),
        ("%", b"ZeroDivisionError: integer modulo by zero\n"),
    ):
        probe.write_text(
            f"import sys\ndef divide(a: int, b: int) -> int:\n    return a {operator} b\n"
            "sys.exit(divide(5, 0))\n",
            encoding="utf-8",
        )
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        result = subprocess.run(command, capture_output=True, check=False)
        assert result.returncode == 1 and result.stderr == message, result
    print(f"PASS ARMv7 checked floor division and remainder across {len(pairs)} signed operand pairs")


def main() -> None:
    """Run with a native Linux build of armv7_ssa_driver.tg."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("scratch", type=Path)
    args = parser.parse_args()
    qemu = shutil.which("qemu-arm")
    if qemu is None:
        parser.error("qemu-arm is required")
    with tempfile.TemporaryDirectory(dir=args.scratch) as work:
        check(args.driver.resolve(), Path(work), qemu)


if __name__ == "__main__":
    main()
