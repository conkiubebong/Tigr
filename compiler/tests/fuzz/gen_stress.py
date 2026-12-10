"""Stress-shape generator (ONO-0436, L8).  Python 3.11 standard library only.

Parameterised extremes.  Every shape is `gen(n) -> (source, expected stdout)`; the expected value is computed here,
so the runner needs no oracle (the Rust-hosted `tigr run` has limits of its own, which are not the question).

  python -I -X utf8 gen_stress.py --list
  python -I -X utf8 gen_stress.py --shape many_locals --n 2900 --out DIR
"""
import argparse, os

MAXSRC = 24 << 20


def S(*lines):
    return "\n".join(lines) + "\n"


def paren_depth(n):
    return S("x: int = " + "(" * n + "1" + ")" * n, "print(x)"), "1"


def block_depth(n):
    out = []
    for i in range(n):
        out.append(" " * i + "if True:")
    out.append(" " * n + "print(1)")
    return S(*out), "1"


def while_depth(n):
    out = []
    for i in range(n):
        out.append(" " * i + "while True:")
    out.append(" " * n + "print(1)")
    out.append(" " * n + "break")
    for i in range(n - 1, 0, -1):
        out.append(" " * i + "break")
    return S(*out), "1"


def call_depth(n):
    return S("def f(a: int) -> int:", "    return a + 1", "print(" + "f(" * n + "0" + ")" * n + ")"), str(n)


def expr_chain(n):
    return S("x: int = " + " + ".join(["1"] * n), "print(x)"), str(n)


def expr_chain_right(n):
    return S("x: int = " + "1 + (" * n + "0" + ")" * n, "print(x)"), str(n)


def mul_chain(n):
    return S("x: int = " + " * ".join(["1"] * n), "print(x)"), "1"


def bool_chain(n):
    return S("x: bool = " + " and ".join(["True"] * n), "print(x)"), "True"


def unary_chain(n):
    return S("x: int = " + "-" * n + "1", "print(x)"), "1" if n % 2 == 0 else "-1"


def not_chain(n):
    return S("x: bool = " + "not " * n + "True", "print(x)"), "True" if n % 2 == 0 else "False"


def string_literal(n):
    return S('s: str = "' + "a" * n + '"', "print(len(s))"), str(n)


def string_concat_chain(n):
    return S("s: str = " + " + ".join(['"a"'] * n), "print(len(s))"), str(n)


def long_identifier(n):
    return S("v" * n + ": int = 5", "print(" + "v" * n + " + 1)"), "6"


def long_comment(n):
    return S("# " + "c" * n, "print(1)"), "1"


def blank_lines(n):
    return "print(1)\n" + "\n" * n + "print(2)\n", "1\n2"


def many_statements(n):
    return S("x: int = 0", *["x += 1"] * n, "print(x)"), str(n)


def many_locals(n):
    out = ["def f() -> int:"]
    out += ["    v%d: int = %d" % (i, i % 7) for i in range(n)]
    out.append("    s: int = 0")
    out += ["    s += v%d" % i for i in range(n)]
    out += ["    return s", "print(f())"]
    return S(*out), str(sum(i % 7 for i in range(n)))


def many_locals_recursive(n):
    out = ["def f(k: int) -> int:"]
    out += ["    v%d: int = %d" % (i, i % 7) for i in range(n)]
    out += ["    if k > 0:", "        return f(k - 1) + v0", "    return v%d" % (n - 1) if n else "    return 0"]
    out += ["print(f(3))"]
    return S(*out), str(((n - 1) % 7) if n else 0)


def many_globals(n):
    out = ["g%d: int = %d" % (i, i % 7) for i in range(n)]
    out += ["def f() -> int:", "    return g0 + g%d" % (n - 1), "print(f())"]
    return S(*out), str(0 + (n - 1) % 7)


def many_functions(n):
    out = []
    for i in range(n):
        out += ["def f%d() -> int:" % i, "    return %d" % (i % 5)]
    out += ["s: int = 0"] + ["s += f%d()" % i for i in range(0, n, max(1, n // 50))] + ["print(s)"]
    return S(*out), str(sum(i % 5 for i in range(0, n, max(1, n // 50))))


def many_params(n):
    ps = ", ".join("a%d: int" % i for i in range(n))
    args = ", ".join(str(i % 5) for i in range(n))
    return S("def f(%s) -> int:" % ps, "    return a0 + a%d" % (n - 1), "print(f(%s))" % args), str(0 + (n - 1) % 5)


def many_call_args_sum(n):
    ps = ", ".join("a%d: int" % i for i in range(min(n, 8)))
    return S("def f(%s) -> int:" % ps, "    return 1", "print(f(%s) + %s)" % (", ".join(["1"] * min(n, 8)), "0")), "1"


def many_classes(n):
    out = []
    for i in range(n):
        out += ["class C%d:" % i, "    x: int", "    def __init__(self, x: int) -> None:", "        self.x = x"]
    out += ["o: C%d = C%d(7)" % (n - 1, n - 1), "print(o.x)"]
    return S(*out), "7"


def many_fields(n):
    out = ["class C:"] + ["    f%d: int" % i for i in range(n)]
    out += ["    def __init__(self) -> None:"] + ["        self.f%d = %d" % (i, i % 9) for i in range(n)]
    out += ["o: C = C()", "print(o.f0 + o.f%d)" % (n - 1)]
    return S(*out), str((n - 1) % 9)


def many_methods(n):
    out = ["class C:", "    x: int", "    def __init__(self) -> None:", "        self.x = 1"]
    for i in range(n):
        out += ["    def m%d(self) -> int:" % i, "        return self.x + %d" % (i % 9)]
    out += ["o: C = C()", "print(o.m0() + o.m%d())" % (n - 1)]
    return S(*out), str(2 + (n - 1) % 9)


def inherit_chain(n):
    out = ["class C0:", "    def f(self) -> int:", "        return 1"]
    for i in range(1, n):
        out += ["class C%d(C%d):" % (i, i - 1), "    def g%d(self) -> int:" % i, "        return %d" % i]
    out += ["o: C0 = C%d()" % (n - 1), "print(o.f())"]
    return S(*out), "1"


def list_literal(n):
    return S("xs: list[int] = [" + ", ".join(str(i % 10) for i in range(n)) + "]", "print(len(xs))",
             "print(xs[%d])" % (n - 1)), "%d\n%d" % (n, (n - 1) % 10)


def dict_literal(n):
    return S("d: dict[str, int] = {" + ", ".join('"k%d": %d' % (i, i % 10) for i in range(n)) + "}",
             "print(len(d))", 'print(d["k%d"])' % (n - 1)), "%d\n%d" % (n, (n - 1) % 10)


def many_elif(n):
    out = ["x: int = %d" % (n - 1), "if x == -1:", "    print(-1)"]
    for i in range(n):
        out += ["elif x == %d:" % i, "    print(%d)" % i]
    out += ["else:", "    print(-2)"]
    return S(*out), str(n - 1)


def many_match_cases(n):
    out = ["x: int = %d" % (n - 1), "match x:"]
    for i in range(n):
        out += ["    case %d:" % i, "        print(%d)" % i]
    out += ["    case _:", "        print(-2)"]
    return S(*out), str(n - 1)


def nested_defs(n):
    out = []
    for i in range(n):
        out.append("    " * i + "def f%d() -> int:" % i)
    out.append("    " * n + "return 1")
    # each level returns the value of the function nested in it; the call goes at the end of the body
    res = []
    # rebuild with bodies: def f_i: [def f_{i+1} ...] return f_{i+1}()
    def body(i):
        ind = "    " * i
        if i == n - 1:
            return [ind + "def f%d() -> int:" % i, ind + "    return 1"]
        return [ind + "def f%d() -> int:" % i] + body(i + 1) + [ind + "    return f%d()" % (i + 1)]
    import sys
    sys.setrecursionlimit(100000)
    res = body(0) + ["print(f0())"]
    return S(*res), "1"

def recursion_depth(n):
    return S("def f(n: int) -> int:", "    if n == 0:", "        return 0", "    return 1 + f(n - 1)",
             "print(f(%d))" % n), str(n)


def recursion_depth_locals(n):
    return S("def f(n: int) -> int:", "    a: int = n", "    b: int = a + 1", "    c: int = b + 1", "    d: int = c + 1",
             "    e: int = d + 1", "    g: int = e + 1", "    h: int = g + 1", "    i: int = h + 1", "    j: int = i + 1",
             "    if n == 0:", "        return 0", "    return 1 + f(n - 1) + j - j", "print(f(%d))" % n), str(n)


def mutual_recursion(n):
    return S("def even(n: int) -> bool:", "    if n == 0:", "        return True", "    return odd(n - 1)",
             "def odd(n: int) -> bool:", "    if n == 0:", "        return False", "    return even(n - 1)",
             "print(even(%d))" % n), "True" if n % 2 == 0 else "False"


def method_recursion_depth(n):
    return S("class R:", "    def f(self, n: int) -> int:", "        if n == 0:", "            return 0",
             "        return 1 + self.f(n - 1)", "r: R = R()", "print(r.f(%d))" % n), str(n)


def string_doubling(n):
    return S("s: str = \"ab\"", "i: int = 0", "while i < %d:" % n, "    s = s + s", "    i += 1", "print(len(s))"), str(2 << n)


def list_growth(n):
    return S("xs: list[int] = [0]", "i: int = 0", "while i < %d:" % n, "    xs.append(i)", "    i += 1",
             "print(len(xs))", "print(xs[%d])" % n if n else "print(xs[0])"), "%d\n%d" % (n + 1, n - 1 if n else 0)


def many_closures(n):
    out = ["def f(a: int) -> int:"]
    for i in range(n):
        out += ["    def g%d(p: int) -> int:" % i, "        return p + a + %d" % (i % 3)]
    out += ["    return g0(1) + g%d(1)" % (n - 1), "print(f(1))"]
    return S(*out), str(2 + 2 + 0 + (n - 1) % 3)


def wide_tuple_index(n):
    # n statements each building and reading a tuple
    out = ["x: int = 0"]
    for i in range(n):
        out += ["t%d: tuple[int, int] = (%d, 1)" % (i, i % 5), "x += t%d[0]" % i]
    out += ["print(x)"]
    return S(*out), str(sum(i % 5 for i in range(n)))


# name -> (generator, ladder) ; the ladder is a list of sizes in increasing order
def _pow(lo, hi, f=2):
    out, v = [], lo
    while v <= hi:
        out.append(v)
        v = int(v * f) if f != 2 else v * 2
    return out


SHAPES = {
    "paren_depth": (paren_depth, _pow(1, 131072)),
    "block_depth": (block_depth, _pow(1, 2048)),
    "while_depth": (while_depth, _pow(1, 1024)),
    "call_depth": (call_depth, _pow(1, 65536)),
    "expr_chain": (expr_chain, _pow(1, 524288)),
    "expr_chain_right": (expr_chain_right, _pow(1, 65536)),
    "mul_chain": (mul_chain, _pow(1, 262144)),
    "bool_chain": (bool_chain, _pow(1, 262144)),
    "unary_chain": (unary_chain, _pow(1, 262144)),
    "not_chain": (not_chain, _pow(1, 262144)),
    "string_literal": (string_literal, _pow(1, 8 << 20)),
    "string_concat_chain": (string_concat_chain, _pow(1, 262144)),
    "long_identifier": (long_identifier, _pow(1, 4 << 20)),
    "long_comment": (long_comment, _pow(1, 8 << 20)),
    "blank_lines": (blank_lines, _pow(1, 4 << 20)),
    "many_statements": (many_statements, _pow(1, 524288)),
    "many_locals": (many_locals, _pow(1, 32768)),
    "many_locals_recursive": (many_locals_recursive, _pow(1, 8192)),
    "many_globals": (many_globals, _pow(1, 65536)),
    "many_functions": (many_functions, _pow(1, 65536)),
    "many_params": (many_params, _pow(1, 8192)),
    "many_classes": (many_classes, _pow(1, 16384)),
    "many_fields": (many_fields, _pow(1, 16384)),
    "many_methods": (many_methods, _pow(1, 16384)),
    "inherit_chain": (inherit_chain, _pow(1, 2048)),
    "list_literal": (list_literal, _pow(1, 524288)),
    "dict_literal": (dict_literal, _pow(1, 131072)),
    "many_elif": (many_elif, _pow(1, 32768)),
    "many_match_cases": (many_match_cases, _pow(1, 32768)),
    "nested_defs": (nested_defs, _pow(1, 512)),
    "recursion_depth": (recursion_depth, _pow(1, 8388608)),
    "recursion_depth_locals": (recursion_depth_locals, _pow(1, 4194304)),
    "mutual_recursion": (mutual_recursion, _pow(1, 4194304)),
    "method_recursion_depth": (method_recursion_depth, _pow(1, 4194304)),
    "string_doubling": (string_doubling, list(range(1, 28))),
    "list_growth": (list_growth, _pow(1, 8388608)),
    "many_closures": (many_closures, _pow(1, 8192)),
    "wide_tuple_index": (wide_tuple_index, _pow(1, 16384)),
}


def build(shape, n):
    src, exp = SHAPES[shape][0](n)
    if len(src) > MAXSRC:
        return None, None
    return src, exp


def ladder(shape, count=None):
    lad = SHAPES[shape][1]
    if count is not None and count < len(lad):
        # keep the extremes: every k-th point, always the last
        step = max(1, len(lad) // count)
        lad = lad[::step][:count]
    return lad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--shape")
    ap.add_argument("--n", type=int)
    ap.add_argument("--out")
    a = ap.parse_args()
    if a.list:
        for k, (_, lad) in SHAPES.items():
            print(k, lad[0], "..", lad[-1])
        return
    src, exp = build(a.shape, a.n)
    p = os.path.join(a.out, "stress_%s_%d.tg" % (a.shape, a.n))
    os.makedirs(a.out, exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(src)
    print(p, "expected:", exp)


if __name__ == "__main__":
    main()
