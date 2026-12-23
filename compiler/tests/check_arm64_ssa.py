"""Verify scalar Tigr source lowering to ELF and signed Mach-O on Linux x64."""

import argparse
from collections import Counter
import errno
import os
from pathlib import Path
import re
import random
import shutil
import struct
import subprocess
import tempfile

from check_arm_buffers import check_buffers
from check_arm_float import check_float
from check_arm_raw_blocks import check_raw_blocks
from check_callable_lifetime import check_callable_lifetime
from check_macos_macho import check_signature


def check_macho(path: Path) -> None:
    """Check the AArch64 ABI marker and all signature page hashes."""
    blob = path.read_bytes()
    assert struct.unpack_from("<3I", blob) == (0xFEEDFACF, 0x0100000C, 0)
    cursor = 32
    text_size = 0
    signature = None
    for _ in range(struct.unpack_from("<I", blob, 16)[0]):
        op, size = struct.unpack_from("<2I", blob, cursor)
        if op == 25 and blob[cursor + 8 : cursor + 14] == b"__TEXT":
            text_size, = struct.unpack_from("<Q", blob, cursor + 48)
        if op == 29:
            signature = struct.unpack_from("<2I", blob, cursor + 8)
        cursor += size
    assert text_size > 0 and signature is not None
    check_signature(blob, *signature, text_size)


def check(driver: Path, work: Path, qemu: str) -> None:
    """Run scalar source, checked overflow and data layout cases."""
    source = Path(__file__).with_name("arm64_ssa_source_probe.tg")
    elf, macho = work / "sample.elf", work / "sample.macho"
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    elf.chmod(0o700)
    assert struct.unpack_from("<H", elf.read_bytes(), 18)[0] == 183
    assert subprocess.run([qemu, elf], check=False).returncode == 42
    check_macho(macho)

    subprocess.run([driver, source, elf, "android-static"], check=True)
    elf.chmod(0o700)
    android = elf.read_bytes()
    assert struct.unpack_from("<2H", android, 16) == (3, 183)
    phoff, = struct.unpack_from("<Q", android, 32)
    phentsize, phnum = struct.unpack_from("<2H", android, 54)
    for i in range(phnum):
        kind, _, offset, address, _, _, _, alignment = struct.unpack_from(
            "<2I6Q", android, phoff + i * phentsize
        )
        if kind == 1:
            assert alignment == 16384 and offset % alignment == address % alignment == 0
    assert subprocess.run([qemu, elf], check=False).returncode == 42

    console = Path(__file__).with_name("arm64_output_probe.tg")
    subprocess.run([driver, console, elf, "linux"], check=True)
    subprocess.run([driver, console, macho, "macos"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf], capture_output=True, check=False)
    expected = "Tiếng Việt\n\n42\n0\n9223372036854775807\n-9223372036854775808\nTrue\nFalse\n"
    assert run.returncode == 0 and run.stdout.decode() == expected and run.stderr == b"", run
    check_macho(macho)

    source_root = Path(__file__).resolve().parent.parent
    for probe, symbols in (
        ("macos_x64_ffi_probe.tg", (b"_llabs\0",)),
        ("macos_arm64_double_ffi_probe.tg", (b"_difftime\0", b"_nextafter\0")),
        ("macos_arm64_stack_ffi_probe.tg", (b"_openat\0", b"_mmap\0")),
    ):
        probe_path = source_root / "tests" / probe
        subprocess.run([driver, f"--path={source_root}", probe_path, macho, "macos"], check=True)
        check_macho(macho)
        imports = macho.read_bytes()
        for symbol in symbols:
            assert symbol in imports, symbol
    print("PASS Apple Silicon signed Mach-O with typed libSystem imports")

    exceptions = Path(__file__).with_name("arm_exception_probe.tg")
    paths = f"--path={exceptions.resolve().parents[1]}"
    subprocess.run([driver, paths, exceptions, elf, "linux"], check=True)
    subprocess.run([driver, paths, exceptions, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    handled = subprocess.run([qemu, elf] + ['handled'], capture_output=True, check=True)
    assert handled.stdout == b"cleanup\narm propagation\n9000000001\nhandled\n" and not handled.stderr, handled
    uncaught = subprocess.run([qemu, elf] + ['uncaught'], capture_output=True, check=False)
    assert uncaught.returncode == 1 and uncaught.stdout == b"cleanup\n", uncaught
    assert uncaught.stderr == b"ValueError: arm propagation\n", uncaught

    buffers = Path(__file__).with_name("arm_buffer_probe.tg")
    subprocess.run([driver, paths, buffers, elf, "linux"], check=True)
    subprocess.run([driver, paths, buffers, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    check_buffers([qemu, elf])
    print("PASS ARM64 scalar buffer resize, copy and bounds")

    raw_blocks = Path(__file__).with_name("arm_raw_blocks_probe.tg")
    subprocess.run([driver, paths, raw_blocks, elf, "linux"], check=True)
    subprocess.run([driver, paths, raw_blocks, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    check_raw_blocks([qemu, elf], [qemu, "-strace", elf])

    callable_probe = Path(__file__).with_name("arm_callable_probe.tg")
    subprocess.run([driver, paths, callable_probe, elf, "linux"], check=True)
    subprocess.run([driver, paths, callable_probe, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    check_callable_lifetime([qemu, "-strace", elf])

    dispatch = Path(__file__).with_name("arm_dispatch_probe.tg")
    subprocess.run([driver, dispatch, elf, "linux"], check=True)
    subprocess.run([driver, dispatch, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    call = subprocess.run([qemu, "-strace", elf], capture_output=True, check=False)
    assert call.returncode == 42 and call.stdout == b"PASS native dispatch\n", call
    mapped = re.findall(rb"mmap\(NULL,(\d+),[^\n]+\) = (0x[\da-f]+)", call.stderr)
    released = re.findall(rb"munmap\((0x[\da-f]+),(\d+)\) = 0", call.stderr)
    assert mapped and Counter(mapped) == Counter((length, addr) for addr, length in released), (len(mapped), len(released))
    print("PASS ARM64 virtual dispatch, all receiver allocations released")

    _check_argv(driver, work, qemu, elf, macho)
    _check_files(driver, work, qemu, elf, macho)
    _check_file_text_index(driver, work, qemu, elf, macho)
    _check_lists(driver, work, qemu, elf, macho)
    _check_division(driver, work, qemu, elf, macho)
    _check_classes(driver, work, qemu, elf, macho)
    _check_text_and_shifts(driver, work, qemu, elf, macho)
    paths = f"--path={Path(__file__).resolve().parents[1]}"
    runtime = f"--path={Path(__file__).resolve().parents[1] / 'rt'}"
    for name in ("arm64_list_text_probe.tg", "arm64_list_slice_probe.tg", "arm64_stack_args_probe.tg",
                 "arm64_decimal_probe.tg", "arm64_rotate_probe.tg", "arm64_sized_probe.tg"):
        source = Path(__file__).with_name(name)
        subprocess.run([driver, paths, runtime, source, elf, "linux"], check=True)
        subprocess.run([driver, paths, runtime, source, macho, "macos"], check=True)
        check_macho(macho)
        elf.chmod(0o700)
        assert subprocess.run([qemu, elf], check=False).returncode == 42, name
    print("PASS ARM64 list membership and slicing, string join, stack arguments, decimal formatting, rotates, fixed-width arithmetic and mem.fill")
    _check_sized_traps(driver, work, qemu, elf)
    _check_large_frame(driver, work, qemu, elf)
    _check_windows_loader(driver, work, qemu)
    host_services = Path(__file__).with_name("arm64_host_services_probe.tg")
    native = f"--path={host_services.resolve().parents[1] / 'native'}"
    subprocess.run([driver, native, host_services, elf, "linux"], check=True)
    subprocess.run([driver, native, host_services, macho, "macos"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf, work, "pipe"], cwd=work, capture_output=True, check=False)
    assert run.returncode == 42, run
    master, terminal = os.openpty()
    try:
        run = subprocess.run([qemu, elf, work, "tty"], cwd=work, stdout=terminal, check=False)
        assert run.returncode == 42, run
    finally:
        os.close(terminal)
        os.close(master)
    check_macho(macho)
    imports = macho.read_bytes()
    for symbol in (b"_clock_gettime", b"_getcwd", b"_getpid", b"_isatty", b"_rename", b"_unlink"):
        assert symbol + b"\0" in imports, symbol
    print("PASS ARM64 monotonic clock, working directory, terminal detection and lockfile staging")
    _check_workers(driver, work, qemu, elf, macho, native)

    for expression, left, right in (
        ("a + b", 9223372036854775807, 1),
        ("a - b", -9223372036854775807, 2),
        ("a * b", 4294967296, 4294967296),
        ("-a", -9223372036854775808, 0),
    ):
        source = work / "overflow.tg"
        source.write_text(
            f"import sys\ndef test(a: int, b: int) -> int:\n    return {expression}\n"
            f"sys.exit(test({left}, {right}))\n",
            encoding="utf-8",
        )
        subprocess.run([driver, source, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == 70, (expression, run)
        assert run.stderr == b"trap: integer overflow\n", (expression, run)

    portable = work / "print_args.tg"
    portable.write_text('print("left", "right")\n', encoding="utf-8")
    subprocess.run([driver, portable, elf, "linux"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf], capture_output=True, check=True)
    assert run.stdout == b"left right\n", run
    portable.write_text('print([1, -2, 0])\n', encoding="utf-8")
    subprocess.run([driver, paths, portable, elf, "linux"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf], capture_output=True, check=True)
    assert run.stdout == b"[1, -2, 0]\n", run
    portable.write_text(
        'def product(a: u64, b: u64) -> u64:\n    return a * b\n'
        'value: u64 = product(u64(4294967296), u64(4294967296))\n',
        encoding="utf-8",
    )
    subprocess.run([driver, portable, elf, "linux"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf], capture_output=True, check=False)
    assert run.returncode == 70 and run.stderr == b"trap: integer overflow in '*'\n", run
    for target, source_type, value, expected in (
        ("u8", "int", "-1", b"trap: integer out of range in u8()\n"),
        ("i16", "u64", "u64(18446744073709551615)", b"trap: integer out of range in i16()\n"),
        ("u16", "i64", "i64(65536)", b"trap: integer out of range in u16()\n"),
        ("i8", "int", "-128", b""),
        ("u8", "int", "255", b""),
    ):
        portable.write_text(
            f"def cast(value: {source_type}) -> {target}:\n    return {target}(value)\n"
            f"result: {target} = cast({value})\n",
            encoding="utf-8",
        )
        subprocess.run([driver, portable, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == (70 if expected else 0) and run.stderr == expected, run
    portable.write_text('def parse(value: str) -> int:\n    return int(value)\nprint(parse("not a number"))\n',
                        encoding="utf-8")
    subprocess.run([driver, paths, portable, elf, "linux"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf], capture_output=True, check=False)
    assert run.returncode == 70 and run.stdout == b"" and run.stderr.startswith(b"trap: ValueError:"), run
    floating = Path(__file__).with_name("arm_float_probe.tg")
    subprocess.run([driver, paths, floating, elf, "linux"], check=True)
    subprocess.run([driver, paths, floating, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    check_float([qemu, elf])
    print("PASS ARM64 scalar SSA, output, checked overflow and 16 KiB static PIE layout")


def _check_argv(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    source = Path(__file__).with_name("arm64_argv_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    run = subprocess.run(
        [qemu, "-strace", elf, "Tiếng Việt", "", "--literal"],
        capture_output=True,
        check=False,
    )
    assert run.returncode == 42 and run.stdout.decode() == "Tiếng Việt\n\n--literal\n", run
    maps = re.findall(rb" mmap\([^\n]*?\) = (0x[0-9a-f]+)", run.stderr)
    unmaps = re.findall(rb" munmap\((0x[0-9a-f]+),[^\n]*?\) = 0", run.stderr)
    assert len(maps) == 25 and sorted(maps) == sorted(unmaps), run.stderr
    run = subprocess.run([qemu, elf], check=False)
    assert run.returncode == 2, run

    bounds = work / "argv_bounds.tg"
    bounds.write_text("import sys\nprint(sys.argv[2])\n", encoding="utf-8")
    subprocess.run([driver, bounds, elf, "linux"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf], capture_output=True, check=False)
    assert run.returncode == 70 and run.stderr == b"trap: index out of range\n", run
    print("PASS ARM64 argv, negative indexing, bounds and owned string lifetime")


def _check_files(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    source = Path(__file__).with_name("arm64_files_probe.tg")
    input_path = work / "Tiếng Việt.txt"
    output_path = work / "output.txt"
    missing_path = work / "absent.txt"
    input_path.write_bytes("Tiếng Việt\n".encode())
    output_path.write_bytes(b"old content")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf, input_path, output_path, missing_path], check=False)
    assert run.returncode == 42 and output_path.read_bytes() == b"", run

    source = Path(__file__).with_name("arm64_bytes_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    for data in (bytes(range(256)) * 512, b""):
        input_path.write_bytes(data)
        run = subprocess.run([qemu, elf, input_path, output_path], check=False)
        assert run.returncode == 42 and output_path.read_bytes() == data, run

    errors = work / "fs_errors.tg"
    errors.write_text("import fs\nimport sys\nprint(fs.read_text(sys.argv[1]))\n", encoding="utf-8")
    subprocess.run([driver, errors, elf, "linux"], check=True)
    elf.chmod(0o700)
    run = subprocess.run([qemu, elf, missing_path], capture_output=True, check=False)
    assert run.returncode == 70 and run.stderr == b"trap: file I/O failed\n", run

    if Path("/dev/full").exists():
        errors.write_text('import fs\nimport sys\nfs.write_text(sys.argv[1], "write")\n', encoding="utf-8")
        subprocess.run([driver, errors, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, "-strace", elf, "/dev/full"], capture_output=True, check=False)
        write_failure = run.stderr.index(b"No space left on device")
        assert run.returncode == 70 and b"close(" in run.stderr[write_failure:], run
    print("PASS ARM64 text and binary I/O, truncation, missing file and write-error close")


def _check_file_text_index(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    source = Path(__file__).with_name("arm64_text_file_index_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    data = work / "indexed.txt"
    for value in ("", "aµ💡", "a" * 127 + "é", "s" * 4096, ("a" * 126 + "µ💡éΩ") * 26):
        data.write_text(value, encoding="utf-8")
        checksum = 2 * sum(map(ord, value)) - (ord(value[0]) if value else 0)
        expected = [str(len(value)), str(checksum)]
        if len(value) > 256:
            expected.extend([value[126:132], value[-130:-124]])
        result = subprocess.run([qemu, elf, data], capture_output=True, check=True)
        assert result.stdout.decode().splitlines() == expected and result.stderr == b"", result
    print("PASS ARM64 file string indices, Unicode offsets and checkpoint boundary slicing")


def _check_lists(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    source = Path(__file__).with_name("arm64_list_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    run = subprocess.run([qemu, "-strace", elf], capture_output=True, check=False)
    assert run.returncode == 42, run
    maps = Counter(re.findall(rb" mmap\([^\n]*?\) = (0x[0-9a-f]+)", run.stderr))
    unmaps = Counter(re.findall(rb" munmap\((0x[0-9a-f]+),[^\n]*?\) = 0", run.stderr))
    assert sum(maps.values()) > 75 and maps == unmaps, run.stderr

    bad = work / "list_bounds.tg"
    for statements in ("values.pop()", "values[0] = 1", "print(values[-9223372036854775808])"):
        bad.write_text(f"values: list[int] = []\n{statements}\n", encoding="utf-8")
        subprocess.run([driver, bad, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == 70 and run.stderr == b"trap: index out of range\n", run
    print("PASS ARM64 list growth, reference ownership and bounds")


def _check_division(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    source = Path(__file__).with_name("arm_integer_division_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    assert subprocess.run([qemu, elf], check=False).returncode == 42

    probe = work / "division.tg"
    minimum, maximum = -2**63, 2**63 - 1
    edges = [minimum, minimum + 1, -2**32, -7, -1, 0, 1, 7, 2**32, maximum]
    pairs = [(left, right) for left in edges for right in edges if right and (left, right) != (minimum, -1)]
    rng = random.Random(64)
    pairs.extend((rng.randint(minimum, maximum), rng.choice((-1, 1)) * rng.getrandbits(bits) or 1)
                 for bits in (8, 16, 32, 63) for _ in range(16))
    header = ("import sys\ndef quotient(a: int, b: int) -> int:\n    return a // b\n"
              "def remainder(a: int, b: int) -> int:\n    return a % b\n")
    for start in range(0, len(pairs), 32):
        assertions = []
        for left, right in pairs[start:start + 32]:
            assertions.extend([
                f"if quotient({left}, {right}) != {left // right}:\n    sys.exit(2)\n",
                f"if remainder({left}, {right}) != {left % right}:\n    sys.exit(3)\n",
            ])
        probe.write_text(header + "".join(assertions), encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == 0, (start, run)
    for expression, status, message in (
        ("quotient(5, 0)", 1, b"ZeroDivisionError: integer division or modulo by zero\n"),
        ("remainder(5, 0)", 1, b"ZeroDivisionError: integer modulo by zero\n"),
        (f"quotient({minimum}, -1)", 70, b"trap: integer overflow\n"),
    ):
        probe.write_text(header + f"sys.exit({expression})\n", encoding="utf-8")
        subprocess.run([driver, probe, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == status and run.stderr == message, run
    print(f"PASS ARM64 checked floor division and remainder on {len(pairs)} signed pairs")


def _check_classes(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    source = Path(__file__).with_name("arm64_class_probe.tg")
    subprocess.run([driver, source, elf, "linux"], check=True)
    subprocess.run([driver, source, macho, "macos"], check=True)
    check_macho(macho)
    elf.chmod(0o700)
    run = subprocess.run([qemu, "-strace", elf], capture_output=True, check=False)
    assert run.returncode == 42, run
    maps = Counter(re.findall(rb" mmap\([^\n]*?\) = (0x[0-9a-f]+)", run.stderr))
    unmaps = Counter(re.findall(rb" munmap\((0x[0-9a-f]+),[^\n]*?\) = 0", run.stderr))
    assert sum(maps.values()) == 6 and maps == unmaps, run.stderr

    finalizer = work / "class_finalizer.tg"
    finalizer.write_text(
        "class Example:\n    def __del__(self) -> None:\n        print(1)\n"
        "value: Example = Example()\n",
        encoding="utf-8",
    )
    invalid = work / "unsupported_finalizer.elf"
    run = subprocess.run([driver, finalizer, invalid, "linux"], capture_output=True, check=False)
    assert run.returncode == 1 and b"ARM64 class finalizers are not supported" in run.stdout, run
    assert not invalid.exists()
    print("PASS ARM64 class layouts, inheritance, string concatenation and owned fields")


def _check_text_and_shifts(driver: Path, work: Path, qemu: str, elf: Path, macho: Path) -> None:
    for name in ("arm64_text_probe.tg", "arm64_shift_probe.tg"):
        source = Path(__file__).with_name(name)
        subprocess.run([driver, source, elf, "linux"], check=True)
        subprocess.run([driver, source, macho, "macos"], check=True)
        check_macho(macho)
        elf.chmod(0o700)
        assert subprocess.run([qemu, elf], check=False).returncode == 42
    bad = work / "text_shift_failures.tg"
    for source, status, expect in (
        ('text: str = "💡"\nprint(text[-9223372036854775808])\n', 70, b"trap: index out of range\n"),
        ('text: str = ""\nprint(text[0])\n', 70, b"trap: index out of range\n"),
        ('text: str = "a💡"\nprint(ord(text))\n', 1, b"TypeError: ord() expected a character\n"),
        ('def char(code: int) -> str:\n    return chr(code)\nprint(char(55296))\n',
         1, b"ValueError: chr() arg not in range(0x110000)\n"),
        ("def shift(n: int, k: int) -> int:\n    return n >> k\nprint(shift(1, -1))\n",
         1, b"ValueError: negative shift count\n"),
        ("def shift(n: int, k: int) -> int:\n    return n << k\nprint(shift(1, 64))\n",
         70, b"trap: integer overflow\n"),
        ("def shift(n: int, k: int) -> int:\n    return n << k\nprint(shift(1, 63))\n",
         70, b"trap: integer overflow\n"),
    ):
        bad.write_text(source, encoding="utf-8")
        subprocess.run([driver, bad, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == status and run.stderr == expect, run
    print("PASS ARM64 Unicode indexing, slicing, chr/ord, substring search and checked shifts")


def _check_sized_traps(driver: Path, work: Path, qemu: str, elf: Path) -> None:
    """Statuses and texts match the x64 fixed-width and mem.fill traps."""
    source = work / "sized_trap.tg"
    paths = f"--path={Path(__file__).resolve().parents[1]}"
    cases = [
        ("u64", "a + b", 18446744073709551615, "u64(1)", 70, b"trap: integer overflow in '+'\n"),
        ("u8", "a - b", 0, "u8(1)", 70, b"trap: integer overflow in '-'\n"),
        ("i64", "a * b", 4294967296, "i64(4294967296)", 70, b"trap: integer overflow in '*'\n"),
        ("i8", "a // b", -128, "i8(-1)", 70, b"trap: integer overflow in '//'\n"),
        ("u64", "a // b", 1, "u64(0)", 1, b"ZeroDivisionError: integer division or modulo by zero\n"),
        ("u64", "a % b", 1, "u64(0)", 1, b"ZeroDivisionError: integer modulo by zero\n"),
        ("usize", "a << b", 1, "64", 70, b"trap: shift amount out of range\n"),
        ("u64", "a.wrapping_shl(b)", 1, "-1", 1, b"ValueError: negative shift count\n"),
        ("u32", "a.next_power_of_two()", 4294967295, "u32(0)", 70,
         b"trap: integer overflow in next_power_of_two()\n"),
    ]
    for kind, expression, left, right, status, message in cases:
        count = "int" if not right.startswith(kind) else kind
        source.write_text(
            f"def test(a: {kind}, b: {count}) -> {kind}:\n    return {expression}\n"
            f"print(test({kind}({left}), {right}) == {kind}(0))\n",
            encoding="utf-8",
        )
        subprocess.run([driver, paths, source, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == status and run.stderr == message, (expression, run)
    for arguments, message in (
        ("1, -5", b"trap: mem.fill: negative length -5\n"),
        ("0, 1", b"trap: mem.fill: null address\n"),
    ):
        source.write_text(
            "import mem\ndef test(address: int, count: int) -> None:\n    mem.fill(address, 1, count)\n"
            f"test({arguments})\n",
            encoding="utf-8",
        )
        subprocess.run([driver, paths, source, elf, "linux"], check=True)
        elf.chmod(0o700)
        run = subprocess.run([qemu, elf], capture_output=True, check=False)
        assert run.returncode == 70 and run.stderr == message, run
    print("PASS ARM64 fixed-width and mem.fill traps")


def _check_large_frame(driver: Path, work: Path, qemu: str, elf: Path) -> None:
    large = work / "large_frame.tg"
    body = "    value = value + 1\n" * 4500
    large.write_text(
        "import sys\ndef accumulate(value: int, a: int, b: int, c: int, d: int, "
        "e: int, f: int, g: int, offset: int) -> int:\n" + body +
        "    return value + offset\nsys.exit(42 if accumulate(1, 0, 0, 0, 0, 0, 0, 0, 42) == 4543 else 2)\n",
        encoding="utf-8",
    )
    subprocess.run([driver, large, elf, "linux"], check=True)
    # add x17, sp, #0 is the base-address setup for slots above 32 KiB.
    assert struct.pack("<I", 0x910003F1) in elf.read_bytes()
    elf.chmod(0o700)
    assert subprocess.run([qemu, elf], check=False, timeout=30).returncode == 42
    print("PASS ARM64 frame above the 32 KiB immediate-offset range")


def _check_windows_loader(driver: Path, work: Path, qemu: str) -> None:
    loader = work / "win_memrun.tg"
    loader.write_text(
        '@extern("C", dll="kernel32.dll", name="GetLastError")\n'
        'def last_error() -> u32:\n    pass\n\n'
        'def run() -> u32:\n    return last_error()\n',
        encoding="utf-8",
    )
    source = work / "host_probe.tg"
    source.write_text(
        'import sys\nfrom win_memrun import run\n'
        'if sys.argv[len(sys.argv) - 1] == "windows-only":\n    run()\n'
        'print("ordinary entry")\n',
        encoding="utf-8",
    )
    image = work / "compiler_host.elf"
    rejected = subprocess.run([driver, source, image, "android"], capture_output=True, check=False)
    assert rejected.returncode == 1 and b"kernel32.dll" in rejected.stdout and not image.exists(), rejected
    subprocess.run([driver, "--host-compiler", source, image, "linux"], check=True)
    image.chmod(0o700)
    normal = subprocess.run([qemu, image], capture_output=True, check=True)
    assert normal.stdout == b"ordinary entry\n" and normal.stderr == b"", normal
    windows = subprocess.run([qemu, image, "windows-only"], capture_output=True, check=False)
    assert windows.returncode == 2 and windows.stdout == b"", windows
    assert windows.stderr == b"run --native: the Windows in-memory loader is unavailable on this host\n", windows
    print("PASS ARM64 compiler host excludes the Windows in-memory loader")


def _check_workers(driver: Path, work: Path, qemu: str, elf: Path, macho: Path, native: str) -> None:
    mode = "native"
    try:
        subprocess.run([elf, work, "pipe"], cwd=work, capture_output=True, check=False)
    except OSError as error:
        if error.errno != errno.ENOEXEC:
            raise
        mode = "no-binfmt"
    source = Path(__file__).with_name("arm64_worker_probe.tg")
    subprocess.run([driver, native, source, elf, "linux"], check=True)
    subprocess.run([driver, native, source, macho, "macos"], check=True)
    elf.chmod(0o700)
    log = work / "worker output.txt"
    run = subprocess.run([qemu, elf, mode, log], capture_output=True, check=False, timeout=30)
    assert run.returncode == 42, run
    assert log.stat().st_mode & 0o777 == 0o600
    check_macho(macho)
    imports = macho.read_bytes()
    for symbol in (b"__NSGetExecutablePath", b"__NSGetEnviron", b"_posix_spawn", b"_waitpid"):
        assert symbol + b"\0" in imports, symbol
    print(f"PASS ARM64 worker validation, exclusive log and exact wait ({mode})")


def main() -> None:
    """Run tests using a native Linux build of arm64_ssa_driver.tg."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("scratch", type=Path)
    args = parser.parse_args()
    qemu = shutil.which("qemu-aarch64")
    if qemu is None:
        parser.error("qemu-aarch64 is required")
    with tempfile.TemporaryDirectory(dir=args.scratch) as work:
        check(args.driver.resolve(), Path(work), qemu)


if __name__ == "__main__":
    main()
