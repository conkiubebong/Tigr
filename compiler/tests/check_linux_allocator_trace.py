#!/usr/bin/env python3
"""Trace Linux native allocator mappings with strace.

This is deliberately external instrumentation.  The Linux native image uses
raw mmap/munmap syscalls, and currently has no Linux --mem-stats call-site
counter.  Running this helper on Debian therefore gives an allocation map
without changing the compiler/runtime binary.

Usage:
    python3 check_linux_allocator_trace.py ./agent -- --probe-args

The command before ``--`` is the executable and the remaining arguments are
passed to it.  The result is a JSON summary containing mapping size classes,
total bytes mapped/unmapped, and mappings still outstanding at process exit.
It is a diagnostic, not a leak verdict: process-lifetime arenas are expected
to remain outstanding.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path


_MMAP_RE = re.compile(
    r"\bmmap\([^)]*\)\s*=\s*(0x[0-9a-fA-F]+|-1)\s*(?:<[^>]+>)?"
)
_MUNMAP_RE = re.compile(
    r"\bmunmap\((0x[0-9a-fA-F]+),\s*(\d+)\)\s*=\s*(-?\d+)"
)


def _mmap_size(call: str) -> int | None:
    """Read the second mmap argument, tolerating strace pid prefixes."""
    start = call.find("mmap(")
    if start < 0:
        return None
    args = call[start + len("mmap(") :]
    # The first argument may itself contain commas only in a malformed trace;
    # a normal mmap(NULL, length, ...) always has this shape.
    comma = args.find(",")
    if comma < 0:
        return None
    rest = args[comma + 1 :].lstrip()
    match = re.match(r"(\d+)", rest)
    return int(match.group(1)) if match else None


def parse_trace(text: str) -> dict[str, object]:
    """Summarize successful mmap/munmap records from a strace transcript."""
    outstanding: dict[int, int] = {}
    classes: Counter[str] = Counter()
    mmap_calls = 0
    munmap_calls = 0
    mapped_bytes = 0
    unmapped_bytes = 0
    ignored = 0

    for line in text.splitlines():
        mmap = _MMAP_RE.search(line)
        if mmap:
            address = mmap.group(1)
            size = _mmap_size(line)
            if address == "-1" or size is None:
                ignored += 1
                continue
            ptr = int(address, 16)
            outstanding[ptr] = size
            classes[str(size)] += 1
            mmap_calls += 1
            mapped_bytes += size
            continue

        munmap = _MUNMAP_RE.search(line)
        if munmap:
            ptr = int(munmap.group(1), 16)
            size = int(munmap.group(2))
            result = int(munmap.group(3))
            if result == 0:
                munmap_calls += 1
                unmapped_bytes += size
                outstanding.pop(ptr, None)
            continue

    return {
        "mmap_calls": mmap_calls,
        "munmap_calls": munmap_calls,
        "mapped_bytes": mapped_bytes,
        "unmapped_bytes": unmapped_bytes,
        "outstanding_mappings": len(outstanding),
        "outstanding_bytes": sum(outstanding.values()),
        "mmap_size_classes": dict(sorted(classes.items(), key=lambda item: int(item[0]))),
        "ignored_records": ignored,
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("--trace-file", type=Path)
    parser.add_argument("command_args", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv)
    command_args = args.command_args
    if command_args and command_args[0] == "--":
        command_args = command_args[1:]

    strace = shutil.which("strace")
    if strace is None:
        print("check_linux_allocator_trace: strace is required on Linux", file=sys.stderr)
        return 2
    if not args.executable.is_file() or not os.access(args.executable, os.X_OK):
        print(f"not an executable: {args.executable}", file=sys.stderr)
        return 2

    trace_path: Path
    temporary = False
    if args.trace_file:
        trace_path = args.trace_file
        trace_path.parent.mkdir(parents=True, exist_ok=True)
    else:
        fd, name = tempfile.mkstemp(prefix="tigr-mmap-", suffix=".strace")
        os.close(fd)
        trace_path = Path(name)
        temporary = True

    try:
        command = [strace, "-f", "-qq", "-e", "trace=mmap,munmap", "-o", str(trace_path), str(args.executable), *command_args]
        completed = subprocess.run(command, check=False)
        summary = parse_trace(trace_path.read_text(encoding="utf-8", errors="replace"))
        summary["exit_code"] = completed.returncode
        summary["trace_file"] = str(trace_path)
        print(json.dumps(summary, sort_keys=True))
        return completed.returncode
    finally:
        if temporary:
            trace_path.unlink(missing_ok=True)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
