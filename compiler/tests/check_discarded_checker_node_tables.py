"""Compare node-table retirement with a pre-fix Tigr checkout on Windows.

Usage: python check_discarded_checker_node_tables.py DAOMAI BASELINE_ROOT
"""

import re
import subprocess
import sys
import tempfile
from pathlib import Path


PROBE = r"""
import fs
import sys
from pipeline import Compilation, compile_front, compile_lower, mir_text_line


def check(source: str, paths: list[str], mode: str, output: str) -> None:
    comp: Compilation = compile_front(source, paths)
    if mode == "error":
        assert len(comp.errors) == 1
        assert comp.errors[0] == source + ':3: cannot assign str to `broken` of type int'
        print(comp.errors[0])
        return
    assert len(comp.errors) == 0
    if mode == "control":
        assert len(comp.loader.mod_files) == comp.files
    else:
        assert len(comp.loader.mod_files) > comp.files

    size: int = len(comp.loader.parser.ast.nodes)
    assert len(comp.checker.info.node_type) >= size
    assert len(comp.checker.info.node_cast) == len(comp.checker.info.node_type)
    assert comp.checker.info.find_fn("<module>") >= 0

    if mode == "mir":
        compile_lower(comp)
        assert len(comp.errors) == 0 and len(comp.mir.instrs) > 0
        text: str = ""
        for instr in comp.mir.instrs:
            text = text + mir_text_line(instr) + "\n"
        fs.write_text(output, text)


def main() -> None:
    args: list[str] = sys.argv
    assert len(args) == 5
    runs: int = int(args[2])
    mode: str = args[3]
    assert runs > 0 and (mode == "error" or mode == "control" or mode == "recheck" or mode == "mir")
    paths: list[str] = ["compiler", "compiler/pipeline", "compiler/runtime"]
    for _ in range(runs):
        check(args[1], paths, mode, args[4])
    print("OK " + mode)


main()
"""

def build_probe(compiler, root, source, binary):
    command = [
        str(compiler), "build", str(source), "--strict", "--release",
        "--no-cache", "--mem-stats-table", "-o", str(binary),
    ]
    for path in ("compiler", "compiler/pipeline", "compiler/runtime"):
        command.extend(("--path", path))
    subprocess.run(command, cwd=root, check=True)


def run_probe(root, binary, source, runs, mode, output="-"):
    result = subprocess.run(
        [str(binary), str(source), str(runs), mode, str(output)],
        cwd=root, capture_output=True, text=True,
    )
    if result.returncode != 0 or f"OK {mode}" not in result.stdout.splitlines():
        raise AssertionError(result.stdout + result.stderr)
    return result


def live_bytes(root, binary, fixture, runs, mode):
    result = run_probe(root, binary, fixture, runs, mode)
    stats = re.search(r"\blive-requested=(\d+)", result.stderr)
    assert stats is not None, result.stderr
    return int(stats[1])


def main(compiler, baseline):
    root = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory(prefix="tigr-discarded-checker-") as directory:
        scratch = Path(directory)
        source = scratch / "probe.tg"
        source.write_text(PROBE, encoding="utf-8")
        invalid = scratch / "error.tg"
        invalid.write_text(
            'items: dict[str, int] = {}\nitems["key"] = 1\nbroken: int = "text"\n',
            encoding="utf-8",
        )
        slopes = {}
        diagnostics = {}
        mir = {}
        for version, sources in (("before", baseline), ("after", root)):
            binary = scratch / f"{version}.exe"
            build_probe(compiler, sources, source, binary)
            for mode, name in (
                ("control", "win_test_modules"),
                ("recheck", "win_test_coll_dicts"),
            ):
                fixture = f"compiler/tests/{name}.tg"
                first = live_bytes(root, binary, fixture, 1, mode)
                last = live_bytes(root, binary, fixture, 11, mode)
                slopes[version, mode] = (last - first) / 10

            diagnostics[version] = run_probe(root, binary, invalid, 1, "error").stdout
            output = scratch / f"{version}.mir"
            run_probe(root, binary, "compiler/tests/win_test_coll_dicts.tg", 1, "mir", output)
            mir[version] = output.read_bytes()

        assert diagnostics["before"] == diagnostics["after"], diagnostics
        assert mir["before"] == mir["after"], "MIR changed after runtime recheck"
        for mode in ("control", "recheck"):
            print(f"{mode}: {slopes['before', mode]:.1f} -> {slopes['after', mode]:.1f} requested-live bytes/compile")
        assert abs(slopes["before", "control"] - slopes["after", "control"]) <= 256, slopes
        assert slopes["before", "recheck"] - slopes["after", "recheck"] >= 8192, slopes
        print("PASS public TypeInfo, diagnostic, MIR, and recheck retention")


if __name__ == "__main__":
    main(*(Path(arg).resolve(strict=True) for arg in sys.argv[1:]))
