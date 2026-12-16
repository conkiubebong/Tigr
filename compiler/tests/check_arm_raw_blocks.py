"""Check raw ARM memory operations and the lifetime of their mappings."""

from collections import Counter
import re
import subprocess


def check_raw_blocks(command: list, trace_command: list, narrow: bool = False) -> None:
    run = subprocess.run(trace_command, capture_output=True, check=False)
    assert run.returncode == 42 and run.stdout == b"PASS raw memory blocks\n", run
    mapped = re.findall(rb"mmap(?:2)?\(NULL,(\d+),[^\n]+\) = (0x[\da-f]+)", run.stderr)
    freed = re.findall(rb"munmap\((0x[\da-f]+),(\d+)\) = 0", run.stderr)
    assert mapped and Counter(mapped) == Counter((size, addr) for addr, size in freed), (len(mapped), len(freed))

    failures = {
        "negative-alloc": b"trap: mem.alloc: negative size -17\n",
        "negative-copy": b"trap: mem.copy: negative length -4294967297\n",
        "null-copy": b"trap: mem.copy: null address\n",
        "too-large": b"trap: mem.alloc: out of memory\n",
        "null-span": b"trap: mem.write_u8s: null address\n",
        "negative-span": b"trap: mem.read_u64s: negative length -4294967297\n",
        "negative-span-index": b"trap: index out of range\n",
        "large-span-index": b"trap: index out of range\n",
        "overrun-span": b"trap: index out of range\n",
    }
    if narrow:
        failures["wide-copy"] = b"trap: raw memory address does not fit the ARMv7 pointer width\n"
    for mode, stderr in failures.items():
        run = subprocess.run([*command, mode], capture_output=True, check=False)
        assert run.returncode == 70 and not run.stdout and run.stderr == stderr, (mode, run)
    print(f"PASS raw memory operations, {len(mapped)} mappings released and {len(failures)} checked traps")
