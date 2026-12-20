#!/usr/bin/env python3
"""Verify that uniform 8 KiB live buffers use the Linux raw arena.

The probe intentionally keeps 4096 buffers live.  Before the 64 KiB pool
cutoff, this produced one 8192-byte mmap per buffer and made VMA exhaustion
possible under connection fan-out.  The allocator should instead map arena
extents and serve the size class from them.
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import tempfile
from collections import Counter
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("executable", type=Path)
    parser.add_argument("--mixed", action="store_true", help="assert the 64 KiB boundary and churn path")
    args = parser.parse_args()
    strace = shutil.which("strace")
    if strace is None:
        raise SystemExit("strace is required on Linux")
    with tempfile.NamedTemporaryFile(prefix="tigr-pool-", suffix=".strace") as trace:
        run = subprocess.run(
            [strace, "-f", "-qq", "-e", "trace=mmap,munmap", "-o", trace.name, str(args.executable)],
            check=False,
        )
        text = Path(trace.name).read_text(encoding="utf-8", errors="replace")
    classes = Counter(
        int(match.group(1))
        for line in text.splitlines()
        if (match := re.search(r"mmap\([^)]*?,\s*(\d+),.*?\) = 0x[0-9a-f]+", line))
    )
    if run.returncode != 0:
        raise SystemExit(f"probe exited {run.returncode}")
    if classes.get(8192, 0):
        raise SystemExit(f"dedicated 8 KiB mappings remain: {classes[8192]}")
    if classes.get(67108864, 0) == 0:
        raise SystemExit(f"raw arena extent missing: {dict(classes)}")
    if args.mixed:
        # mem.alloc adds a 16-byte header. Therefore 64 KiB user payload is
        # pooled (internal 65552), while 64 KiB + 1 is dedicated (65553).
        if classes.get(65552, 0):
            raise SystemExit(f"64 KiB boundary escaped the pool: {classes[65552]}")
        if classes.get(65553, 0) == 0:
            raise SystemExit(f"64 KiB + 1 dedicated mapping missing: {dict(classes)}")
    print(f"PASS classes={dict(classes)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
