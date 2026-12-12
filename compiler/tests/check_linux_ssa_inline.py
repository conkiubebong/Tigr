#!/usr/bin/env python3
"""Exercise POSIX x64 leaf inlining and the inlined call-depth guard on Linux."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


TESTS = Path(__file__).resolve().parent
COMPILER = TESTS.parent


def build(daomai, source, binary, dump, inline):
    command = [
        daomai, "build", TESTS / source, "-o", binary, "--strict", "--release",
        "--target", "linux-x64", "--path", COMPILER, "--path", COMPILER / "rt",
        f"--ssa-dump={dump}",
    ]
    if not inline:
        command.append("--ssa-no-inlining")
    result = subprocess.run(command, capture_output=True, check=True, text=True, timeout=30)
    assert ("depth_update" in result.stdout) == inline, result.stdout


def verify(binary, args, expected):
    result = subprocess.run([binary, *args], capture_output=True, text=True, timeout=15)
    actual = (result.returncode, result.stdout, result.stderr)
    assert actual == expected, (args, expected, actual)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("daomai", type=Path)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="tigr-leaf-inline-") as directory:
        leaf = Path(directory) / "leaf"
        depth = Path(directory) / "depth"
        for inline in (True, False):
            build(args.daomai.resolve(), "linux_ssa_inline_leaf.tg", leaf, "update", inline)
            for offsets in (("0", "2"), ("-4", "2")):
                verify(leaf, (*offsets, "3"), (0, "261\n", ""))
            for indices in (("0", "4"), ("-5", "2")):
                verify(leaf, (*indices, "0"), (70, "", "trap: index out of range\n"))
            for values in (("2", "2", "65535"), ("0", "2", "-259")):
                verify(leaf, values, (70, "", "trap: integer out of range in u8()\n"))
            build(args.daomai.resolve(), "win_test_ssa_inline_depth.tg", depth, "rec", inline)
            verify(depth, (), (70, "99998\n49999\n", "trap: stack overflow\n"))
    print("Linux x64 SSA leaf inlining checks passed")


if __name__ == "__main__":
    main()
