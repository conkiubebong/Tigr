"""Check Python-shaped source with DaoMai's own parser, resolver and runtime."""

import argparse
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from check_package_imports import expect, run, write


def check_future(compiler: Path, root: Path) -> None:
    """The annotation directive neither looks for a module nor evaluates an annotation."""
    write(root / "__future__.tg", "assert False\n")
    write(
        root / "future.tg",
        "from __future__ import (annotations,)\n"
        "def f(value: str) -> str: return value\n"
        "print(f('ok'))\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "future.tg"), "ok")


def check_relative(compiler: Path, root: Path) -> None:
    """Resolve dot paths, whole modules, aliases, and namespace re-exports."""
    write(root / "src/entry.tg", "from pkg import routers as r\nprint(r.value())\n")
    write(root / "src/pkg/__init__.tg", "from .nested import routers\n")
    write(root / "src/pkg/nested/__init__.tg", "from . import routers\n")
    write(root / "src/pkg/shared.tg", "base: int = 41\n")
    write(root / "src/pkg/nested/one.tg", "one: int = 1\n")
    write(root / "src/pkg/nested/value.tg", "from ..shared import base\nresult: int = base\n")
    write(
        root / "src/pkg/nested/routers.tg",
        "from .value import result\n"
        "from . import one as addend\n"
        "def value() -> int: return result + addend.one\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "src/entry.tg"), "42")
    write(root / "bad.tg", "from . import *\n")
    bad = run(root, compiler, "run", "--no-cache", "bad.tg")
    assert bad.returncode != 0 and "relative wildcard import needs a module name" in bad.stdout + bad.stderr


def check_package_path(compiler: Path, root: Path) -> None:
    """Resolve a package from an explicit search root outside the entry directory."""
    write(root / "app/backend/__init__.py", "from .config import value\n")
    write(root / "app/backend/config.py", "def value() -> int: return 7\n")
    write(root / "shell/app.tg", "from backend import value\nprint(value())\n")
    expect(run(root, compiler, "run", "--no-cache", "--path", "app", "shell/app.tg"), "7")
    write(root / "app/backend/config.tg", "def value() -> int: return 9\n")
    expect(run(root, compiler, "run", "--no-cache", "--path", "app", "shell/app.tg"), "9")


def check_union(compiler: Path, root: Path) -> None:
    """Nullable strings and lists preserve None, empty values and nonempty values."""
    write(
        root / "union.tg",
        'def text(x: str | None = None) -> str:\n'
        '    return "missing" if x is None else x\n'
        'def values(x: None | list[str]) -> int:\n'
        '    if x is None: return 0\n'
        '    if x: return 2\n'
        '    return 1\n'
        'def maybe(i: int) -> "str | None":\n'
        '    if i == 0: return None\n'
        '    return str(i) + "!"\n'
        'for i in range(30):\n'
        '    assert text(maybe(i)) == ("missing" if i == 0 else str(i) + "!")\n'
        '    assert values(None) == 0\n'
        '    assert values([]) == 1\n'
        '    assert values([str(i)]) == 2\n'
        'print(text(), text(""), values(None), values([]), values(["x"]))\n',
    )
    expect(run(root, compiler, "run", "--no-cache", "union.tg"), "missing  0 1 2")
    write(root / "nonnullable.tg", "plain: str = None\nprint(plain)\n")
    bad = run(root, compiler, "run", "--no-cache", "nonnullable.tg")
    assert bad.returncode != 0 and "cannot assign None" in bad.stdout + bad.stderr
    write(root / "unsafe.tg", "def f(x: str | None) -> str: return x\nprint(f(None))\n")
    rejected = run(root, compiler, "run", "--no-cache", "unsafe.tg")
    assert rejected.returncode != 0 and "cannot return str | None" in rejected.stdout + rejected.stderr


def check_typing(compiler: Path, root: Path) -> None:
    """Annotation imports are aliases for DaoMai's supported static types."""
    write(
        root / "typing_imports.tg",
        "from typing import Any, Dict, List as Items, Optional, Tuple, Set, Callable\n"
        "def increment(value: Any) -> int: return value + 1\n"
        "def apply(f: Callable[[int], int], n: int) -> int: return f(n)\n"
        "def count(items: Optional[Items[str]]) -> int: return 0 if items is None else 1\n"
        "def pairs(items: Items[str]) -> Dict[str, int]: return {item: len(item) for item in items}\n"
        "def make() -> Tuple[str, int]: return ('a', apply(increment, 41))\n"
        "keys: Set[str] = {'abc'}\n"
        "label, n = make()\n"
        "print(label, n, count(None), pairs(['abc'])['abc'], 'abc' in keys)\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "typing_imports.tg"), "a 42 0 3 True")


def check_comprehensions(compiler: Path, root: Path) -> None:
    """List, dictionary and set comprehensions preserve filtering and nesting."""
    write(
        root / "comprehensions.tg",
        "xs: list[int] = [x * 2 for x in range(6) if x % 2 == 0]\n"
        "by_key: dict[int, int] = {x: x + 1 for x in xs}\n"
        "seen: set[int] = {x + y for x in xs for y in range(2)}\n"
        "assert xs == [0, 4, 8]\n"
        "assert by_key[4] == 5\n"
        "assert 9 in seen and 7 not in seen\n"
        "print(len(seen))\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "comprehensions.tg"), "6")


def check_variadic(compiler: Path, root: Path) -> None:
    """Existing positional spread and literal keyword spread preserve argument binding."""
    write(
        root / "stars.tg",
        "def calculate(a: int, b: int, c: int = 1) -> int: return a * b + c\n"
        "pair: tuple[int, int] = (3, 4)\n"
        "assert [0, *pair] == [0, 3, 4]\n"
        "assert calculate(*pair) == 13\n"
        "print(calculate(**{'b': 4, 'a': 3}, **{'c': 30}))\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "stars.tg"), "42")
    write(
        root / "variadic.tg",
        "def a(*args: int, **kwargs: int) -> None:\n"
        "    import missing_inside_variadic\n"
        "options: dict[str, int] = {'number': 1}\n"
        "a(**options)\n",
    )
    bad = run(root, compiler, "run", "--no-cache", "variadic.tg")
    output = bad.stdout + bad.stderr
    assert bad.returncode != 0
    for message in ("runtime support for `*args` parameters", "runtime support for `**kwargs` parameters",
                    "dynamic `**kwargs` calls", "missing_inside_variadic"):
        assert message in output, output


def check_async(compiler: Path, root: Path) -> None:
    """Async syntax does not degrade into a synchronous body or hide nested imports."""
    write(
        root / "async_source.tg",
        "async def main():\n"
        "    import missing_async_dep\n"
        "    await another()\n"
        "    async with work(\n"
        "        options={'mode': 1}) as source:\n"
        "        pass\n"
        "    async for item in stream():\n"
        "        yield item\n"
        "def g():\n"
        "    yield from range(4)\n",
    )
    bad = run(root, compiler, "run", "--no-cache", "async_source.tg")
    output = bad.stdout + bad.stderr
    assert bad.returncode != 0 and "unexpected indent" not in output, output
    for line, feature in ((1, "async def"), (3, "await"), (4, "async with"), (7, "async for"),
                          (8, "yield"), (10, "yield from")):
        assert f"async_source.tg:{line}: runtime support for `{feature}`" in output, output
    assert "missing_async_dep" in output


def check_generator(compiler: Path, root: Path) -> None:
    """Both valid generator syntaxes produce a specific lazy-execution diagnostic."""
    write(root / "generator.tg", "g = (x for x in range(2))\nvalues = list(x for x in range(2))\n")
    bad = run(root, compiler, "run", "--no-cache", "generator.tg")
    output = bad.stdout + bad.stderr
    assert bad.returncode != 0
    for line in (1, 2):
        assert f"generator.tg:{line}: runtime support for generator expressions" in output, output


def check_nested(compiler: Path, root: Path) -> None:
    """Bind real nested sources by import, by package member and by re-export."""
    write(root / "app/urllib/parse.tg", "def value() -> int: return 12\n")
    write(root / "app/urllib/request.tg", "def value() -> int: return 11\n")
    write(root / "app/urllib/__init__.tg", "from . import parse as exported\n")
    write(root / "app/logging/handlers.tg", "class RotatingFileHandler:\n    def value(self) -> int: return 13\n")
    write(root / "app/fastapi/responses/__init__.tg", "def value() -> int: return 14\n")
    write(
        root / "shell/entry.tg",
        "import urllib.request\n"
        "import urllib as package\n"
        "from urllib import request as request_again\n"
        "from urllib.parse import value as parsed\n"
        "from logging.handlers import RotatingFileHandler\n"
        "from fastapi.responses import value as response\n"
        "print(urllib.request.value(), request_again.value(), package.exported.value(), "
        "parsed(), RotatingFileHandler().value(), response())\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "--path", "app", "shell/entry.tg"), "11 11 12 12 13 14")
    write(root / "missing.tg", "from fastapi.responses import JSONResponse\n")
    bad = run(root, compiler, "run", "--no-cache", "missing.tg")
    assert bad.returncode != 0 and "module `fastapi.responses` not found" in bad.stdout + bad.stderr


def check_dictionary_spread(compiler: Path, root: Path) -> None:
    """Dictionary spreads apply updates in source order and preserve the sources."""
    write(
        root / "merge.tg",
        "def source() -> dict[str, int]: return {'a': 1, 'b': 2}\n"
        "base: dict[str, int] = source()\n"
        "merged: dict[str, int] = {'a': 0, **base, **{'c': 3}, 'a': 42}\n"
        "assert base['a'] == 1 and merged['b'] == 2 and merged['c'] == 3\n"
        "print(merged['a'], len(merged))\n",
    )
    expect(run(root, compiler, "run", "--no-cache", "merge.tg"), "42 3")
    write(root / "not_mapping.tg", "bad = {**123}\n")
    bad = run(root, compiler, "run", "--no-cache", "not_mapping.tg")
    assert bad.returncode != 0 and "a dictionary spread needs a dict" in bad.stdout + bad.stderr


def check_format_field_quotes(compiler: Path, root: Path) -> None:
    """Quotes in a replacement field belong to its expression."""
    write(
        root / "format_quotes.tg",
        "item: dict[str, str] = {'name': 'DaoMai', \"it's\": 'ready'}\n"
        "print(f'{item['name']} {{ok}} {item['it\\'s']}')\n"
        'print(f"{item.get("name", "fallback")}")\n',
    )
    expect(run(root, compiler, "run", "--no-cache", "format_quotes.tg"), "DaoMai {ok} ready\nDaoMai")


def check_diagnostics(compiler: Path, root: Path) -> None:
    """JSON Lines includes locations, actionable hints and errors from several modules."""
    write(root / "entry.tg", "import first\nimport second\n")
    write(root / "first.tg", "\nimport missing_first\n")
    write(root / "second.tg", "async def f():\n    await missing_call()\n")
    modes = [(), ("--strict",)]
    if os.name == "nt":
        modes.append(("--native",))
    for extra in modes:
        result = run(root, compiler, "run", *extra, "--diagnostics", "json", "--no-cache", root / "entry.tg")
        assert result.returncode == 1, result.stdout + result.stderr
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        assert rows[-1] == {"reason": "run-finished", "success": False, "errors": 3}, rows
        assert [(Path(row["file"]).name, row["line"], row["kind"]) for row in rows[:-1]] == [
            ("first.tg", 2, "import"),
            ("second.tg", 1, "runtime-unsupported"),
            ("second.tg", 2, "runtime-unsupported"),
        ], rows
        assert all(row["suggestion"] and row["level"] == "error" for row in rows[:-1]), rows
    built = run(root, compiler, "build", "--diagnostics=json", root / "entry.tg", "-o", root / "bad.exe")
    assert built.returncode == 1
    events = [json.loads(line) for line in built.stdout.splitlines()]
    assert events[-1] == {"reason": "build-finished", "success": False}, events
    assert sum(row["reason"] == "compiler-message" for row in events) == 3, events


CHECKS = {
    "future": check_future,
    "relative": check_relative,
    "package-path": check_package_path,
    "union": check_union,
    "typing": check_typing,
    "comprehensions": check_comprehensions,
    "variadic": check_variadic,
    "async": check_async,
    "generator": check_generator,
    "nested": check_nested,
    "dictionary-spread": check_dictionary_spread,
    "format-field-quotes": check_format_field_quotes,
    "diagnostics": check_diagnostics,
}


def main() -> None:
    """Run the requested groups in disposable projects."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--scratch", type=Path, required=True)
    parser.add_argument("--group", action="append", choices=CHECKS)
    args = parser.parse_args()
    for group in args.group or CHECKS:
        with TemporaryDirectory(prefix=f"python-{group}-", dir=args.scratch) as folder:
            CHECKS[group](args.compiler.resolve(), Path(folder).resolve())
        print(f"PASS {group}")


if __name__ == "__main__":
    main()
