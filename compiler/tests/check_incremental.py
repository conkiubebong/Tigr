# SPDX-License-Identifier: MIT OR Apache-2.0
"""Check DaoMai incremental histories against empty caches, forced builds and the VM.

Run with a compiler path, optionally --path /path/to/compiler/runtime for
a standalone compiler. --report FILE saves the exact histories and timings.
A failing history is always saved, even when --report was omitted.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import stat
import subprocess
import sys
import tempfile
import time

if os.name == "nt":
    from fuzz.fuzzlib import run_proc


CELL = """class Cell:
    value: int
    def __init__(self, v: int) -> None:
        self.value = v

def get(v: int) -> int:
    c: Cell = Cell(v)
    return c.value

print(get(3))
"""

APP = """import sys
from pkg.part import value
assert sys.argv[-2] == "--"
print(value())
sys.exit(3)
"""
AVERAGE = """import sys

def average(a: float, b: float) -> float:
    return (a + b) / 2.0

print(average(1.5, 2.5))
sys.exit(3)
"""
PART = "modules/pkg/part.tg"
ORIGINAL = "def value() -> int:\n    return 71\n"
EDITED = ORIGINAL.replace("71", "97")

# (name, changed sources, expected stdout or rejection, expected image hit).
# A failed build leaves the last valid executable in place. Repair to a
# different value so that accepting the stale executable is observable.
EDITS = [
    ("first", {"app.tg": APP, PART: ORIGINAL}, "71\n", False),
    ("repeat", {}, "71\n", True),
    ("dependency", {PART: EDITED}, "97\n", False),
    ("dependency-repeat", {}, "97\n", True),
    ("dependency-revert", {PART: ORIGINAL}, "71\n", False),
    ("entry", {"app.tg": APP.replace("value())", "value() + 1)")}, "72\n", False),
    ("entry-revert", {"app.tg": APP}, "71\n", False),
    ("shadow", {"pkg/part.tg": EDITED}, "97\n", False),
    ("shadow-removed", {"pkg/part.tg": None}, "71\n", False),
    ("invalid", {PART: ORIGINAL.replace("71", '"invalid"')}, None, False),
    ("repair", {PART: EDITED}, "97\n", False),
    ("repair-repeat", {}, "97\n", True),
    ("runtime", {"app.tg": AVERAGE}, "2.0\n", False),
    ("runtime-repeat", {}, "2.0\n", True),
]


def update(folder, changes):
    for name, source in changes.items():
        path = folder / name
        if source is None:
            path.unlink()
        else:
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_bytes(source.encode("utf-8"))
            # In particular, the 71 -> 97 edit preserves size and timestamp.
            os.utime(path, (1600000000, 1600000000))


def invoke(folder, command):
    if os.name == "nt":
        result = run_proc(command, folder, os.environ, timeout=45)
        if result["timed_out"]:
            raise RuntimeError(f"timeout or output limit: {command}")
        code, out, err = result["rc"], result["out"], result["err"]
    else:
        result = subprocess.run(command, cwd=folder, capture_output=True, timeout=45)
        code, out, err = result.returncode, result.stdout, result.stderr
    return code, out.decode("utf-8").replace("\r\n", "\n"), err.decode("utf-8").replace("\r\n", "\n")


def events(folder, stdout, instrumented=False):
    for line in stdout.splitlines():
        # The Windows heap probe also prints its counters RVA during emission.
        if instrumented and re.fullmatch(r"mem\.base=\d+", line):
            continue
        event = json.loads(line)
        if event["reason"] == "compiler-message":
            # Preserve locations and diagnostic details except for the scratch root.
            for key in ("message", "file"):
                if event.get(key):
                    event[key] = event[key].replace(str(folder), "<project>").replace(folder.as_posix(), "<project>")
        yield event


def build(driver, folder, args, output, record, instrumented):
    command = ["build", "app.tg", "--timings", "--message-format=json", *args, "-o", output]
    record["command"] = command
    start = time.perf_counter_ns()
    code, out, err = invoke(folder, [driver, *command])
    record["wall_ms"] = (time.perf_counter_ns() - start) / 1_000_000
    entries = list(events(folder, out, instrumented))
    if not entries or entries[-1] != {"reason": "build-finished", "success": code == 0}:
        raise AssertionError(f"missing or inconsistent build result: {code} {out} {err}")
    record["phases_ms"] = {e["phase"]: e["elapsed_ms"] for e in entries if e["reason"] == "build-timing"}
    record["hits"] = [e["path"] for e in entries if e["reason"] == "build-cache-hit"]
    record["diagnostics"] = [e for e in entries if e["reason"] == "compiler-message"]
    record["exit"] = code
    record["stderr"] = err
    if code == 0:
        image = folder / output
        record["sha256"] = hashlib.sha256(image.read_bytes()).hexdigest()
        if not instrumented and os.name != "nt" and stat.S_IMODE(image.stat().st_mode) != 0o700:
            raise AssertionError(f"unexpected native executable permissions for {image}")


def compare_builds(step, output, stdout):
    ref = step["forced"]
    if ref["exit"] != (1 if stdout is None else 0) or ref["stderr"] or ref["hits"]:
        raise AssertionError(f"unexpected forced build: {ref}")
    for mode in ("cold", "incremental"):
        got = step[mode]
        expected_hits = [output] if mode == "incremental" and step["expected_hit"] else []
        fields = ("sha256", "exit", "diagnostics", "stderr")
        if got["hits"] != expected_hits or any(got.get(k) != ref.get(k) for k in fields):
            raise AssertionError(f"{mode} expected hits={expected_hits}, reference={ref}, actual={got}")


def check_program(driver, paths, folders, output, stdout, step):
    vm = ["run", "--interpret", "--no-cache", "--diagnostics=json", *paths, "app.tg", "--", "--", "marker"]
    step["vm_command"] = vm
    step["vm"] = invoke(folders["forced"], [driver, *vm])
    if stdout is None:
        code, out, err = step["vm"]
        diagnostics = [e for e in events(folders["forced"], out) if e["reason"] == "compiler-message"]
        if code != 1 or err or not diagnostics or diagnostics != step["forced"]["diagnostics"]:
            raise AssertionError(f"VM rejection differs: {step['vm']}")
        # Never run a residual image after an error.
        return
    expected = (3, stdout, "")
    if step["vm"] != expected:
        raise AssertionError(f"VM expected {expected}, got {step['vm']}")
    if os.name == "nt" and step["name"] == "first":
        # Exercise the in-process Windows argument parser as well as app.exe.
        probe = folders["forced"] / "argv.tg"
        probe.write_text("import sys\nprint(len(sys.argv))\nprint(sys.argv[1])\nprint(sys.argv[2])\n")
        for backend in ("--interpret", "--native"):
            argv = ["run", backend, "--no-cache", *paths, probe.name, "--", "--", "marker"]
            result = invoke(probe.parent, [driver, *argv])
            if result != (0, "3\n--\nmarker\n", ""):
                raise AssertionError(f"{backend} forwarded incorrect arguments: {result}")
    for mode, folder in folders.items():
        actual = invoke(folder, [folder / output, "--", "marker"])
        step[mode]["program"] = actual
        if actual != expected:
            raise AssertionError(f"{mode} expected {expected}, got {actual}")


def check_history(driver, root, paths, history, sequence=""):
    instrumented = bool(sequence)
    output = "app.exe" if os.name == "nt" or instrumented else "app"
    incremental = root / "incremental"
    incremental.mkdir(parents=True)
    sources = {}
    previous = None
    if instrumented:
        flags = {"A": "--mem-stats", "B": "--profile-alloc"}
        steps = [(flags[c], {"app.tg": CELL} if i == 0 else {}, "3\n", i in (1, 3))
                 for i, c in enumerate(sequence)]
    else:
        steps = EDITS

    for index, (name, changes, stdout, hit) in enumerate(steps):
        step = {"name": name, "changes": changes, "expected_hit": hit, "expected_stdout": stdout}
        history["steps"].append(step)
        update(incremental, changes)
        sources.update(changes)
        sources = {k: v for k, v in sources.items() if v is not None}
        options = [*paths, "--" + history["profile"]]
        if instrumented:
            options.extend(["--target", "windows-x64", name])

        # Never put clean outputs or their MIR beside the evolving project.
        folders = {"forced": root / f"forced-{index}", "cold": root / f"cold-{index}", "incremental": incremental}
        for mode, folder in folders.items():
            if mode != "incremental":
                update(folder, sources)
            cache = "--no-cache" if mode == "forced" else "--incremental"
            step[mode] = {}
            build(driver, folder, [*options, cache], output, step[mode], instrumented)

        compare_builds(step, output, stdout)
        if stdout is None:
            if hashlib.sha256((incremental / output).read_bytes()).hexdigest() != previous:
                raise AssertionError("failed build changed the image")
        else:
            if instrumented and previous and not hit and previous == step["forced"]["sha256"]:
                raise AssertionError("the two clean instrumentation profiles produced identical images")
            previous = step["forced"]["sha256"]
        # check_win_alloc_profile.ps1 runs the instrumented images on Windows.
        if not instrumented:
            check_program(driver, paths, folders, output, stdout, step)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("--scratch", type=Path)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--path", type=Path, action="append", default=[])
    args = parser.parse_args()
    driver = args.driver.resolve(strict=True)
    paths = [arg for path in args.path for arg in ("--path", str(path.resolve(strict=True)))]
    failed = False
    with tempfile.TemporaryDirectory(prefix="tigr-incremental-", dir=args.scratch) as tmp:
        root = Path(tmp).resolve()
        code, version, err = invoke(root, [driver, "--version"])
        if code:
            raise RuntimeError(f"cannot identify compiler: {version} {err}")
        report = {"compiler": version.strip(), "host": sys.platform, "machine": platform.machine(), "histories": {}}
        for name in ("AABBA", "BBAAB", "debug", "release"):
            sequence = name if name in ("AABBA", "BBAAB") else ""
            history = {"profile": "release" if sequence else name, "steps": []}
            report["histories"][name] = history
            try:
                check_history(driver, root / name, paths, history, sequence)
            except (AssertionError, OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
                failed = True
                history["failure"] = str(exc)
                print(f"FAIL {name} step {len(history['steps'])}: {exc}", file=sys.stderr)
            else:
                print(f"PASS incremental {name} ({len(history['steps'])} steps)")

    if args.report or failed:
        path = args.report or Path(tempfile.mkdtemp(prefix="tigr-repro-", dir=args.scratch)) / "history.json"
        path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(f"Incremental histories: {path}")
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
