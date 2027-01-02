# SPDX-License-Identifier: MIT OR Apache-2.0
"""Compare observation-only predictions with full checks and clean builds."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from check_incremental import update
from module_shadow import build_probe, observe

APP = "from prices import total\nfrom display import unit\nprint(total() + unit())\n"
PRICE = "from tax import rate\ndef total() -> int:\n    return rate(2) + 20\n"
TAX = "def rate(n: int) -> int:\n    return n\n"
DISPLAY = "def unit() -> int:\n    return 1\n"
BOX = """class Box:
    items: list[int]
    def __init__(self, items: list[int]) -> None:
        self.items = items
"""
USE_BOX = """from levy import Box
def inspect() -> int:
    items: list[int] = [1, 2]
    b: Box = Box(items)
    return len(b.items)
print(inspect())
def total() -> int:
    return 20
"""
ALL = "app prices tax display"
RENAMED = "app prices levy display"


def check(driver, root):
    probe = build_probe(driver, root)
    state = root / "previous.json"
    src = root / "src"
    src.mkdir()
    paths = ["--path", "extra"]
    (src / "extra").mkdir()

    def run(command, *args):
        process = subprocess.run([driver, command, "app.tg", "--strict", "--message-format=json",
                                  *paths, *args], cwd=src, capture_output=True, text=True, timeout=45)
        events = [json.loads(line) for line in process.stdout.splitlines()]
        assert process.returncode in (0, 1), (process.args, events, process.stderr)
        return process.returncode, [e for e in events if e["reason"] == "compiler-message"]

    def step(name, changes, expected, recheck, reads="tax:rate", recode=None):
        output = src / (name + (".exe" if sys.platform == "win32" else ".out"))
        update(src, changes)
        report = observe(probe, src, "app.tg", ["extra"], state)
        snapshot = json.loads(state.read_text())
        check_result = run("check")
        clean = run("build", "-o", output, "--no-cache")
        assert clean == check_result, (name, clean, check_result)
        assert clean[0] == int(expected is None) and snapshot["ok"] == (expected is not None), (name, clean, snapshot)
        if expected is None:
            assert clean[1], name
        else:
            assert subprocess.check_output([output], cwd=src, text=True, timeout=5) == f"{expected}\n", name
            target, symbol = reads.split(":")
            assert snapshot["imports"] == {
                "app.tg": [["display.tg", "unit"], ["prices.tg", "total"]],
                "prices.tg": [[target + ".tg", symbol]],
            }, (name, snapshot)
        wanted = sorted(m + ".tg" for m in recheck.split())
        assert report["recheck"] == wanted, (name, wanted, report)
        modules = ["app.tg", "display.tg", "prices.tg"]
        if name != "missing":
            modules.append(reads.split(":")[0] + ".tg")
        assert report["processed"] == sorted(modules), (name, report)
        if recode is not None:
            assert report["recode"] == sorted(m + ".tg" for m in recode.split()), (name, report)
        print(name, json.dumps(report, sort_keys=True), flush=True)
        return snapshot

    # Changes in rejected runtime markers also affect the search decision.
    runtime = root / "runtime-case"
    time_file = {"darwin": "time_macos.tg", "linux": "time_posix.tg", "win32": "time.tg"}[sys.platform]
    update(runtime, {"app.tg": "import time\ntime.sleep(0.0)\n",
                     "a/runtime/str.tg": "# rt-contract: 0\n", "b/runtime/str.tg": "# rt-contract: 1\n",
                     "a/runtime/" + time_file: "def rt_time_sleep(secs: float) -> None:\n    print(17)\n",
                     "b/runtime/" + time_file: "def rt_time_sleep(secs: float) -> None:\n    print(42)\n",
                     "b/runtime/float.tg": "# No operations.\n"})
    observed = root / "runtime.json"
    observe(probe, runtime, "app.tg", ["a", "b"], observed)
    before = json.loads(observed.read_text())
    assert before["ok"] and "a/runtime/str.tg" in before["runtime"], before
    assert "b/runtime/" + time_file in before["runtime"], before
    update(runtime, {"a/runtime/str.tg": "# rt-contract: 1\n"})
    result = observe(probe, runtime, "app.tg", ["a", "b"], observed)
    after = json.loads(observed.read_text())
    assert after["ok"] and "a/runtime/" + time_file in after["runtime"], after
    assert result["recheck"] == ["app.tg"], result

    first = step("first", {"app.tg": APP, "prices.tg": PRICE, "tax.tg": TAX, "display.tg": DISPLAY}, 23, ALL)
    assert first["exports"]["tax.tg"]["rate"]["signature"] == ["int", "n:int"]
    step("same", {}, 23, "", recode="")
    step("body", {"tax.tg": TAX.replace("return n", "return 3")}, 24, "tax", recode="app prices tax")
    step("revert", {"tax.tg": TAX}, 23, "tax", recode="app prices tax")
    step("signature", {"tax.tg": TAX.replace("n:", "v:").replace("return n", "return v")},
         23, "tax prices", recode="app prices tax")
    alias = PRICE.replace("import rate", "import rate as amount").replace("rate(2)", "amount(2)")
    step("alias", {"prices.tg": alias}, 23, "prices", recode="app prices")
    step("alias-revert", {"prices.tg": PRICE}, 23, "prices")
    step("api-error", {"tax.tg": TAX.replace("n: int", "n: int, x: int")}, None, ALL)
    step("repair", {"tax.tg": TAX}, 23, ALL)
    step("type-error", {"tax.tg": TAX.replace("return n", 'return "bad"')}, None, ALL)
    step("type-repair", {"tax.tg": TAX}, 23, ALL)
    step("cycle", {"tax.tg": "from prices import total\n" + TAX}, None, ALL)
    step("cycle-repair", {"tax.tg": TAX}, 23, ALL)
    step("rename", {"tax.tg": None, "levy.tg": TAX, "prices.tg": PRICE.replace("tax", "levy")},
         23, "prices levy", "levy:rate")
    step("obsolete", {"tax.tg": TAX.replace("return n", "return 9")}, 23, "", "levy:rate")
    missing = step("missing", {"levy.tg": None}, None, "app prices display")
    assert "levy.tg" in missing["absent"] and "levy.tg" not in missing["sources"]
    extra = step("restore", {"extra/levy.tg": TAX}, 23, "app prices display extra/levy", "extra/levy:rate")
    assert "levy.tg" in extra["absent"]
    local = step("shadow", {"levy.tg": TAX}, 23, RENAMED, "levy:rate")
    assert "levy.tg" not in local["absent"] and "extra/levy.tg" not in local["sources"]
    const_price = PRICE.replace("tax import rate", "levy import RATE").replace("rate(2)", "RATE")
    step("constant", {"levy.tg": "RATE: int = 2\nOTHER: int = 5\n", "prices.tg": const_price},
         23, "prices levy", "levy:RATE")
    step("unused", {"levy.tg": "RATE: int = 2\nOTHER: int = 6\n"}, 23, "levy", "levy:RATE")
    step("embedded", {"levy.tg": "RATE: int = 3\nOTHER: int = 6\n"}, 24, "prices levy", "levy:RATE")
    box = step("move", {"levy.tg": BOX, "prices.tg": USE_BOX}, "2\n21", "prices levy", "levy:Box")
    borrowed = BOX.replace(" = items", " = [len(items)]")
    other = step("borrow", {"levy.tg": borrowed}, "1\n21", "prices levy", "levy:Box")
    assert box["exports"]["levy.tg"]["Box"]["moves"] and not other["exports"]["levy.tg"]["Box"].get("moves")
    wider = borrowed.replace("    def", "    x: int\n    def") + "        self.x = 1\n"
    wide = step("layout", {"levy.tg": wider}, "1\n21", "prices levy", "levy:Box")
    assert wide["exports"]["levy.tg"]["Box"]["layout"] == ["items:list[int]", "x:int"]
    step("unsupported", {"levy.tg": TAX.replace("n: int", "n: int = 3"),
                         "prices.tg": PRICE.replace("tax", "levy")}, 23, RENAMED, "levy:rate")
    state.write_text("{")
    step("corrupt", {"levy.tg": TAX}, 23, RENAMED, "levy:rate")
    step("mutable", {"levy.tg": "RATE: int = 3\nRATE = 4\n", "prices.tg": const_price},
         25, RENAMED, "levy:RATE")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        check(Path(sys.argv[1]).resolve(strict=True), Path(work))
    print("PASS observation-only module history")
