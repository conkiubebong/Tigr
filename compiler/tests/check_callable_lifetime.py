"""Verify callable behavior and bounded live allocations in the static ARM runtime."""

from collections import Counter
import re
import subprocess


def check_callable_lifetime(command: list) -> None:
    live_counts = []
    for rounds in (0, 256):
        run = subprocess.run([*command, str(rounds)], capture_output=True, check=False, timeout=30)
        assert run.returncode == 0 and run.stdout == b"PASS callable ownership\n", (rounds, run)
        mapped = Counter(re.findall(rb"mmap(?:2)?\(NULL,(\d+),[^\n]+\) = (0x[\da-f]+)", run.stderr))
        unmapped = Counter((size, addr) for addr, size in re.findall(
            rb"munmap\((0x[\da-f]+),(\d+)\) = 0", run.stderr))
        assert mapped and not unmapped - mapped, (rounds, mapped.total(), unmapped.total())
        live_counts.append((mapped - unmapped).total())
    assert live_counts[1] == live_counts[0], live_counts
    print(f"PASS callable ownership across aliases and exceptions, {live_counts[1]} live baseline mappings")
