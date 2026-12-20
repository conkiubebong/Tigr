# SPDX-License-Identifier: MIT OR Apache-2.0
"""Check native raw-address traps, scaled arithmetic and leaf inlining on x64."""
import argparse
import re
from pathlib import Path
import subprocess
import sys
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


def build(compiler, path, output, *flags, fixture="x64_memory_flags.tg"):
    fixture = Path(__file__).with_name(fixture)
    result = subprocess.run([compiler, "build", "--path", path, fixture, "--strict", "--release",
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


def verify_inline(compiler, directory):
    # Intel macOS inlines the same leaves without tracking logical call depth.
    tracks_depth = sys.platform != "darwin"
    outputs = {
        "ok": (0, "PASS inline wrapping arithmetic and scalar memory\n", ""),
        "null-read": (70, "", "trap: mem.read_i32: null address\n"),
        "null-write": (70, "", "trap: mem.write_i32: null address\n"),
    }
    if tracks_depth:
        outputs.update({
            "depth-ok": (0, "99998\n", ""),
            "depth-trap": (70, "", "trap: stack overflow\n"),
        })
    image = directory / ("inline" + compiler.suffix)
    control = directory / ("inline-off" + compiler.suffix)
    fixture = "x64_inline_memory.tg"
    for caller, callees in (
        ("probe_memory", ("read_mark", "write_mark")),
        ("probe_arithmetic", ("wrapped_add", "wrapped_scale")),
        ("probe_depth", ("wrapped_add",)),
    ):
        trace = build(compiler, compiler.parent, image, f"--ssa-dump={caller}",
                      "--ssa-live-check", fixture=fixture)
        before, marker, optimised = trace.partition(f"ssa {caller} (optimised):")
        assert marker and ("depth_check" in optimised) == tracks_depth, trace
        for callee in callees:
            assert f"call {callee}(" in before and f"call {callee}(" not in optimised, trace
    build(compiler, compiler.parent, control, "--ssa-no-inlining", fixture=fixture)
    for mode, want in outputs.items():
        actual = run(image, mode)
        assert actual == run(control, mode) == want, (mode, actual, want)
    coverage = " and logical call depth" if tracks_depth else ""
    print("PASS native leaf inlining, scalar memory, wrapping arithmetic" + coverage)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--seed", type=Path)
    args = parser.parse_args()
    compiler = args.compiler.resolve()
    with tempfile.TemporaryDirectory(prefix="tigr-x64-flags-") as folder:
        directory = Path(folder)
        candidate = directory / ("candidate" + compiler.suffix)
        trace = build(compiler, compiler.parent, candidate, "--ssa-dump=small_scale")
        scales = re.findall(r"scale_add [^\n]*\[([123])\]", trace)
        assert set(scales) == {"1", "2", "3"}, trace
        seed = args.seed.resolve() if args.seed else None
        control = Path(folder, "seed" + seed.suffix) if seed else None
        if seed is not None:
            build(seed, seed.parent, control)
        verify(candidate, control)
        verify_inline(compiler, directory)
