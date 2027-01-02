# SPDX-License-Identifier: MIT OR Apache-2.0
"""Compare incremental checks with uncached checks. Replay with --seed N --count 1."""
import argparse
from pathlib import Path
import shutil
import tempfile

from check_incremental import events, invoke, update
from check_module_shadow_seeds import history


def edits(seed):
    for label, changes, value, _ in history(seed):
        if label == "first" and seed % 3 == 0:
            # A newly created local module must invalidate the earlier negative lookup.
            changes["modules/display.tg"] = changes.pop("display.tg")
            yield label, changes, True
            yield "shadow", {"display.tg": 'def unit() -> int:\n    return "bad"\n'}, False
            yield "unshadow", {"display.tg": None}, True
        else:
            yield label, changes, value is not None


def check(driver, folder, option):
    code, out, err = invoke(folder, [driver, "check", "app.tg", "--strict", option,
                                     "--timings-detail", "--message-format=json"])
    entries = list(events(folder, out))
    assert not err and entries and entries[-1] == {
        "reason": "build-finished", "success": code == 0
    }, (option, code, out, err)
    diagnostics = [e for e in entries if e["reason"] == "compiler-message"]
    hit = any(e["reason"] == "build-detail" and e.get("phase") == "check-cache"
              and e.get("status") == "hit" for e in entries)
    return (code, diagnostics), hit


def replay(driver, root, seed):
    clean, current = root / "clean", root / "current"
    for label, changes, valid in edits(seed):
        update(clean, changes)
        update(current, changes)
        expected, hit = check(driver, clean, "--no-cache")
        assert not hit and expected[0] == int(not valid), (label, expected, hit)
        assert valid or expected[1], (label, expected)
        for repeat in (False, True):
            actual, hit = check(driver, current, "--incremental")
            assert actual == expected, (label, repeat, expected, actual)
            # Restoring old contents can reuse an earlier successful check.
            if repeat or label not in ("repair", "unshadow"):
                assert hit == (repeat and valid), (label, repeat, hit)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--count", type=int, default=5)
    args = parser.parse_args()
    if args.count < 1:
        parser.error("--count must be positive")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        driver = Path(shutil.copy2(args.driver, root))
        for seed in range(args.seed, args.seed + args.count):
            print(f"seed={seed}", flush=True)
            with tempfile.TemporaryDirectory(dir=root) as work:
                replay(driver, Path(work), seed)
    print(f"PASS {args.count} analysis histories")


if __name__ == "__main__":
    main()
