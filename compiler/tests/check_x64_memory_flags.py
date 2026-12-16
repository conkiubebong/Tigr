# SPDX-License-Identifier: MIT OR Apache-2.0
"""Check native raw-address traps and scaled arithmetic on x64."""
import argparse
import re
from pathlib import Path
import subprocess
import tempfile


CASE_TRAPS = {
    "add-null": "null",
    "sub-null": "null",
    "and-null": "null",
    "or-null": "null",
    "xor-null": "null",
    "multiply-null": "null",
    "gap-null": "null",
    "join-null": "null",
    "add-overflow": "overflow",
    "sub-overflow": "overflow",
    "shift-overflow": "overflow",
    "scale-overflow": "overflow",
}


def build(compiler, path, output, *flags):
    fixture = Path(__file__).with_name("x64_memory_flags.tg")
    result = subprocess.run([compiler, "build", fixture, "--path", path, "--strict", "--release",
                             "--no-cache", *flags, "-o", output], capture_output=True, text=True, timeout=120)
    if result.returncode:
        raise RuntimeError(result.stdout + result.stderr)
    return result.stdout + result.stderr


def run(binary, mode):
    result = subprocess.run([binary, mode], capture_output=True, text=True, timeout=10)
    return result.returncode, result.stdout, result.stderr


def verify(binary, control):
    for name, trap in CASE_TRAPS.items():
        status, out, err = run(binary, name)
        assert status == 70 and not out and trap in err.lower(), (name, status, out, err)
        if control is not None:
            assert (status, out, err) == run(control, name), (name, status, out, err)
    assert run(binary, "valid") == (0, "PASS x64 addresses and scaled arithmetic\n", "")
    print(f"PASS valid raw addresses, scaled arithmetic and {len(CASE_TRAPS)} traps")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--seed", type=Path)
    args = parser.parse_args()
    compiler = args.compiler.resolve()
    with tempfile.TemporaryDirectory(prefix="tigr-x64-flags-") as folder:
        candidate = Path(folder, "candidate" + compiler.suffix)
        trace = build(compiler, compiler.parent, candidate, "--ssa-dump=small_scale")
        scales = re.findall(r"scale_add [^\n]*\[([123])\]", trace)
        assert set(scales) == {"1", "2", "3"}, trace
        seed = args.seed.resolve() if args.seed else None
        control = Path(folder, "seed" + seed.suffix) if seed else None
        if seed is not None:
            build(seed, seed.parent, control)
        verify(candidate, control)
