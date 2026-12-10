"""Check affine index proofs while preserving negative indexing and traps."""
import argparse
from pathlib import Path
import subprocess


CASES = (
    ("minimum guard", "guarded", 3, 1, 1, 0, "11"),
    ("positive index", "guarded", 3, 2, 2, 0, "55"),
    ("false guard", "guarded", 2, 2, 7, 0, "-1"),
    ("negative index", "unchecked", 3, 1, 0, 0, "55"),
    ("negative stride", "unchecked", -3, 2, 1, 0, "33"),
    ("guarded upper bound", "guarded", 3, 2, 3, 70, "index out of range"),
    ("negative bound", "unchecked", 3, 0, -2, 70, "index out of range"),
    ("multiply overflow", "guarded", 9_223_372_036_854_775_807, 2, 1, 70, "integer overflow"),
    ("guard overflow", "guarded", "min", 1, 1, 70, "integer overflow"),
    ("add overflow", "guarded", 9_223_372_036_854_775_807, 1, 1, 70, "integer overflow"),
)


def main() -> None:
    """Require a fixed stdout oracle or a specific runtime trap for every case."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    args = parser.parse_args()
    image = str(args.executable.resolve())
    for case, mode, stride, row, column, code, expected in CASES:
        result = subprocess.run([image, mode, str(stride), str(row), str(column)],
                                capture_output=True, text=True, timeout=10, check=False)
        assert result.returncode == code, (case, result)
        if code:
            assert not result.stdout and expected in result.stderr, (case, result)
        else:
            assert result.stdout.strip() == expected and not result.stderr, (case, result)
        print(f"{case}: exit {code}")


if __name__ == "__main__":
    main()
