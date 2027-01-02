# SPDX-License-Identifier: MIT OR Apache-2.0
"""Opt-in reproducible edit histories. Re-run a failure with --seed N --count 1."""
import argparse
import json
from pathlib import Path
import random
import shutil
import tempfile

from check_incremental import build, invoke, update
from check_module_shadow import APP, PRICE, DISPLAY
from module_shadow import HOST, build_probe, observe

MOVED = """def rate(n: int) -> int:
    a: list[int] = [n]
    b: list[int] = a
    return len(a) + len(b)
"""
ALL = {"app.tg", "prices.tg", "tax.tg", "display.tg"}


def history(seed):
    rng = random.Random(seed)
    base, unit, n, delta = rng.sample(range(1, 1000), 4)
    price = PRICE.replace("rate(2)", f"rate({n})").replace("+ 20", f"+ {base}")
    display = DISPLAY.replace("return 1", f"return {unit}")
    tax = "def rate(n: int) -> int:\n    return n\n"
    value = base + unit + n
    yield "first", {"app.tg": APP, "prices.tg": price, "display.tg": display, "tax.tg": tax}, value, ALL
    body = tax.replace("return n", f"return n + {delta}")
    yield "body", {"tax.tg": body}, value + delta, {"tax.tg"}
    signature = body.replace("n: int", "x: int").replace("return n", "return x")
    yield "signature", {"tax.tg": signature}, value + delta, {"prices.tg", "tax.tg"}
    errors = [MOVED, None, "from prices import total\n" + tax,
              tax.replace("return n", 'return "bad"'), tax.replace("n: int", "n: int, x: int")]
    bad = errors[seed % len(errors)]
    yield "reject", {"tax.tg": bad}, None, ALL if bad else ALL - {"tax.tg"}
    yield "repair", {"tax.tg": tax}, value, ALL
    if rng.randrange(2):
        yield "rename", {"tax.tg": None, "levy.tg": tax, "prices.tg": price.replace("tax", "levy")}, value, {"prices.tg", "levy.tg"}
    else:
        yield "display", {"display.tg": DISPLAY.replace("return 1", f"return {delta}")}, value - unit + delta, {"display.tg"}


def replay(driver, probe, seed, root):
    current = root / "current"
    output = "app.exe" if HOST == "windows" else "app"
    state = root / "snapshot.json"
    sources = {}
    for label, edits, expected, recheck in history(seed):
        update(current, edits)
        sources.update(edits)
        sources = {k: v for k, v in sources.items() if v is not None}
        clean = root / label
        update(clean, sources)
        report = observe(probe, current, "app.tg", [], state)
        snapshot = json.loads(state.read_text())
        assert set(report["processed"]) == set(sources), (label, report)
        assert set(report["recheck"]) == recheck, (label, report)
        assert snapshot["ok"] == (expected is not None), (label, snapshot)
        if expected is not None:
            dependency = "levy.tg" if label == "rename" else "tax.tg"
            assert snapshot["imports"] == {
                "app.tg": [["display.tg", "unit"], ["prices.tg", "total"]],
                "prices.tg": [[dependency, "rate"]],
            }, (label, snapshot)
        ref, got = {}, {}
        build(driver, clean, ["--strict", "--no-cache"], output, ref, False)
        build(driver, current, ["--strict", "--incremental"], output, got, False)
        assert ref["exit"] == int(expected is None) and not ref["stderr"], (label, ref)
        for field in ("exit", "diagnostics", "stderr", "sha256"):
            assert ref.get(field) == got.get(field), (label, field, ref, got)
        if expected is None:
            assert ref["diagnostics"], ref
            if edits["tax.tg"] == MOVED:
                assert snapshot.get("ownership") == [d["message"] for d in ref["diagnostics"]], snapshot
        else:
            # Run the fresh image. The evolving image has the same hash and
            # stays in place for the next edit, including on code-signing hosts.
            actual = invoke(clean, [clean / output])
            assert actual == (0, f"{expected}\n", ""), (label, actual, expected)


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
        probe = build_probe(driver, root)
        for seed in range(args.seed, args.seed + args.count):
            print(f"seed={seed}", flush=True)
            with tempfile.TemporaryDirectory(dir=root) as work:
                replay(driver, probe, seed, Path(work))
    print(f"PASS {args.count} histories on {HOST}")


if __name__ == "__main__":
    main()
