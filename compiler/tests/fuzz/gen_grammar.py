"""Grammar generator (ONO-0436, L8).  Python 3.11 standard library only.

Small well-formed programs that are valid in Tigr and in Python 3.11 at the same time, deterministic, bounded
(loops of a few iterations, call budget, values kept small by `% 1000003`), and that print many values, so that
CPython is a second oracle.  Constructs: int / bool / str / list[int] / tuple[int, int], functions (also
recursive), classes with inheritance and overriding, closures called where they are defined, f-strings, if / while /
for / break / continue, match on ints, augmented assignments, list append / element store, field assignment.

Program `i` of seed `s` is a pure function of (s, i):

  python -I -X utf8 gen_grammar.py --seed 1 --count 20 --out DIR       # writes DIR/gram_1_<i>.tg
  --features a,b,...  restricts the optional constructs (default: all of FEATURES)
"""
import argparse, os, random

FEATURES = ("classes", "inherit", "closures", "tuples", "fstrings", "match", "for", "strmeth", "ifexp", "slices",
            "bits", "recursion")

P_ATOM, P_UN, P_MUL, P_ADD, P_SHIFT, P_AND, P_XOR, P_OR, P_CMP, P_NOT, P_LAND, P_LOR, P_IF = (
    100, 90, 70, 60, 55, 50, 45, 40, 30, 25, 20, 15, 10)
MOD = 1000003
WORDS = ["a", "bc", "xyz", "hello", "tigr", "q", "lorem", "ipsum", "x1", "Zz", "foo bar", "n", "-", "0", " ", "a,b",
         "tab\\t", "nl\\n", "q\\\"q", "back\\\\slash"]


class E:
    __slots__ = ("t", "p", "ne")

    def __init__(self, t, p=P_ATOM, ne=True):
        self.t, self.p, self.ne = t, p, ne


def par(e, minp):
    return e.t if e.p >= minp else "(" + e.t + ")"


class Cls:
    def __init__(self, name, base):
        self.name, self.base = name, base
        self.fields = list(base.fields) if base else []         # (name, type) incl. inherited
        self.own_init = []                                       # (name, type) taken by __init__
        self.methods = dict(base.methods) if base else {}        # name -> (params, ret)
        self.subs = []


class Fn:
    def __init__(self, name, params, ret, cost):
        self.name, self.params, self.ret, self.cost = name, params, ret, cost


class Gen:
    def __init__(self, rnd, features):
        self.r = rnd
        self.f = set(features)
        self.n = 0
        self.scopes = []             # list of dict name -> [type, mutable, nonempty]
        self.fscopes = []            # callable functions per scope (list of Fn)
        self.classes = []
        self.cost = 0
        self.loopmult = 1
        self.iterating = []
        self.in_loop = 0
        self.ret = None
        self.nocalls = False
        self.lines = []
        self.ind = 0

    # ---- names / scopes -------------------------------------------------------------------------------------
    def fresh(self, p="v"):
        self.n += 1
        return "%s%d" % (p, self.n)

    def push(self):
        self.scopes.append({})
        self.fscopes.append([])

    def pop(self):
        self.scopes.pop()
        self.fscopes.pop()

    def declare(self, name, t, mutable=True, ne=True):
        self.scopes[-1][name] = [t, mutable, ne]

    def vars_of(self, t, mutable=None, ne=None):
        out = []
        for sc in self.scopes:
            for n, (vt, m, vne) in sc.items():
                if vt == t and (mutable is None or m == mutable) and (ne is None or vne or not ne):
                    out.append(n)
        return out

    def fields_of(self, t, ne=None):
        """attribute atoms `v.f` for class-typed vars in scope"""
        out = []
        for sc in self.scopes:
            for n, (vt, m, vne) in sc.items():
                c = self.cls(vt)
                if c:
                    for fn, ft in c.fields:
                        if ft == t:
                            out.append(n + "." + fn)
        return out

    def cls(self, t):
        for c in self.classes:
            if c.name == t:
                return c
        return None

    def funcs_returning(self, t):
        out = []
        for fs in self.fscopes:
            for f in fs:
                if f.ret == t and self.cost + f.cost * self.loopmult <= 6000:
                    out.append(f)
        return out

    def emit(self, s):
        self.lines.append("    " * self.ind + s)

    # ---- expressions ------------------------------------------------------------------------------------------
    def expr(self, t, d):
        if t == "int":
            return self.e_int(d)
        if t == "bool":
            return self.e_bool(d)
        if t == "str":
            return self.e_str(d)
        if t == "list[int]":
            return self.e_list(d)
        if t == "tuple[int, int]":
            return self.e_tuple(d)
        return self.e_obj(t, d)

    def args(self, params, d):
        return ", ".join(self.expr(t, d - 1).t for _, t in params)

    def call_atom(self, t, d):
        """a call of a function or method returning t, or None"""
        if self.nocalls:
            return None
        r = self.r
        opts = []
        fs = self.funcs_returning(t)
        if fs:
            opts.append("f")
        ms = []
        for sc in self.scopes:
            for n, (vt, m, vne) in sc.items():
                c = self.cls(vt)
                if c:
                    for mn, (params, ret) in c.methods.items():
                        if ret == t and self.cost + 20 * self.loopmult <= 6000:
                            ms.append((n, mn, params))
        if ms:
            opts.append("m")
        if not opts:
            return None
        if r.choice(opts) == "f":
            f = r.choice(fs)
            self.cost += f.cost * self.loopmult
            return E("%s(%s)" % (f.name, self.args(f.params, d)))
        n, mn, params = r.choice(ms)
        self.cost += 20 * self.loopmult
        return E("%s.%s(%s)" % (n, mn, self.args(params, d)))

    def e_int(self, d):
        r = self.r
        k = r.random()
        atoms = self.vars_of("int") + self.fields_of("int")
        if d <= 0 or k < 0.25:
            if atoms and r.random() < 0.65:
                return E(r.choice(atoms))
            v = r.choice([0, 1, 2, 3, 5, 7, 10, 42, 99, 100, 255, 1000, 65535])
            if r.random() < 0.12:
                return E("-%d" % v if v else "0", P_UN)
            return E(str(v))
        if k < 0.5:
            op = r.choice(["+", "-", "+", "-"])
            p = P_ADD
            a, b = self.e_int(d - 1), self.e_int(d - 1)
            return E("%s %s %s" % (par(a, p), op, par(b, p + 1)), p)
        if k < 0.6:
            a, b = self.e_int(d - 1), self.e_int(d - 1)
            ma = E("%s %% 1000" % par(a, P_MUL), P_MUL)
            mb = E("%s %% 1000" % par(b, P_MUL), P_MUL)
            return E("%s * %s" % (par(ma, P_MUL), par(mb, P_MUL + 1)), P_MUL)
        if k < 0.68:
            a = self.e_int(d - 1)
            op = r.choice(["//", "%"])
            return E("%s %s %d" % (par(a, P_MUL), op, r.choice([1, 2, 3, 5, 7, 10, 13, 100])), P_MUL)
        if k < 0.72:
            a = self.e_int(d - 1)
            return E("-" + par(a, P_UN), P_UN)
        if "bits" in self.f and k < 0.8:
            a, b = self.e_int(d - 1), self.e_int(d - 1)
            op, p = r.choice([("&", P_AND), ("|", P_OR), ("^", P_XOR)])
            if r.random() < 0.3:
                return E("(%s %% 1000) << %d" % (par(a, P_MUL), r.randint(0, 6)), P_SHIFT)
            if r.random() < 0.3:
                return E("%s >> %d" % (par(a, P_SHIFT), r.randint(0, 6)), P_SHIFT)
            return E("%s %s %s" % (par(a, p), op, par(b, p + 1)), p)
        if k < 0.86:
            c = self.call_atom("int", d)
            if c:
                return c
        if k < 0.9:
            s = self.e_str(d - 1)
            return E("len(%s)" % s.t)
        if k < 0.93:
            xs = self.vars_of("list[int]", ne=True)
            if xs:
                return E("len(%s)" % r.choice(xs))
            return E("int(%s)" % self.e_bool(d - 1).t)
        if k < 0.96:
            xs = self.vars_of("list[int]", ne=True)
            if xs:
                return E("%s[0]" % r.choice(xs))
        if "tuples" in self.f and k < 0.98 and self.vars_of("tuple[int, int]"):
            return E("%s[%d]" % (r.choice(self.vars_of("tuple[int, int]")), r.randint(0, 1)))
        if "ifexp" in self.f:
            c, a, b = self.e_bool(d - 1), self.e_int(d - 1), self.e_int(d - 1)
            return E("%s if %s else %s" % (par(a, P_IF + 1), par(c, P_IF + 1), par(b, P_IF)), P_IF)
        return E("int(%s)" % self.e_bool(d - 1).t)

    def e_bool(self, d):
        r = self.r
        k = r.random()
        atoms = self.vars_of("bool") + self.fields_of("bool")
        if d <= 0 or k < 0.15:
            if atoms and r.random() < 0.5:
                return E(r.choice(atoms))
            return E(r.choice(["True", "False"]))
        if k < 0.5:
            a, b = self.e_int(d - 1), self.e_int(d - 1)
            op = r.choice(["<", "<=", ">", ">=", "==", "!="])
            return E("%s %s %s" % (par(a, P_CMP + 1), op, par(b, P_CMP + 1)), P_CMP)
        if k < 0.6:
            a, b = self.e_str(d - 1), self.e_str(d - 1)
            op = r.choice(["==", "!=", "<", ">=", "<=", ">"])
            return E("%s %s %s" % (par(a, P_CMP + 1), op, par(b, P_CMP + 1)), P_CMP)
        if k < 0.7:
            a = self.e_bool(d - 1)
            return E("not " + par(a, P_NOT), P_NOT)
        if k < 0.82:
            a, b = self.e_bool(d - 1), self.e_bool(d - 1)
            if r.random() < 0.5:
                return E("%s and %s" % (par(a, P_LAND), par(b, P_LAND + 1)), P_LAND)
            return E("%s or %s" % (par(a, P_LOR), par(b, P_LOR + 1)), P_LOR)
        if k < 0.88:
            xs = self.vars_of("list[int]")
            if xs:
                return E("%s %s %s" % (par(self.e_int(d - 1), P_CMP + 1), r.choice(["in", "not in"]), r.choice(xs)), P_CMP)
        if k < 0.93:
            a, b = self.e_str(d - 1), self.e_str(d - 1)
            return E("%s %s %s" % (par(a, P_CMP + 1), r.choice(["in", "not in"]), par(b, P_CMP + 1)), P_CMP)
        c = self.call_atom("bool", d)
        if c:
            return c
        return E("%s == %s" % (par(self.e_bool(d - 1), P_CMP + 1), par(self.e_bool(d - 1), P_CMP + 1)), P_CMP)

    def e_str(self, d, ne=True):
        r = self.r
        k = r.random()
        atoms = self.vars_of("str", ne=True) + self.fields_of("str")
        if d <= 0 or k < 0.25:
            if atoms and r.random() < 0.55:
                return E(r.choice(atoms))
            return E('"%s"' % r.choice(WORDS))
        if k < 0.5:
            a, b = self.e_str(d - 1), self.e_str(d - 1)
            return E("%s + %s" % (par(a, P_ADD), par(b, P_ADD + 1)), P_ADD)
        if k < 0.58 and "strmul" in self.f:
            a = self.e_str(d - 1)
            return E("%s * %d" % (par(a, P_MUL), r.randint(1, 3)), P_MUL)
        if k < 0.68:
            return E("str(%s)" % self.e_int(d - 1).t)
        if k < 0.72:
            return E("str(%s)" % self.e_bool(d - 1).t)
        if "fstrings" in self.f and k < 0.82:
            parts = []
            for _ in range(r.randint(1, 3)):
                if r.random() < 0.5:
                    parts.append(r.choice(["v=", "x:", "<", "[", ") ", "- "]))
                else:
                    e = self.e_int(min(d - 1, 1)) if r.random() < 0.7 else self.e_str(0)
                    t = e.t
                    if '"' in t or "\\" in t or "{" in t or "}" in t:
                        t = "7"
                    parts.append("{" + t + "}")
            return E('f"%s"' % "".join(parts))
        if "slices" in self.f and k < 0.88 and not ne:
            a = self.e_str(d - 1)
            lo, hi = r.randint(0, 2), r.randint(0, 4)
            return E("%s[%d:%d]" % (par(a, P_ATOM), lo, hi), P_ATOM, False)
        if "strmeth" in self.f and k < 0.92:
            a = self.e_str(d - 1)
            return E("%s.%s()" % (par(a, P_ATOM), r.choice(["upper", "lower"])))
        if k < 0.96:
            a = self.e_str(d - 1)
            return E("%s[0]" % par(a, P_ATOM))
        c = self.call_atom("str", d)
        if c:
            return c
        return E('"%s"' % r.choice(WORDS))

    def e_list(self, d):
        r = self.r
        k = r.random()
        atoms = self.vars_of("list[int]", ne=True)
        if d <= 0 or k < 0.4:
            if atoms and r.random() < 0.5:
                return E(r.choice(atoms))
            return E("[%s]" % ", ".join(self.e_int(max(0, d - 1)).t for _ in range(r.randint(1, 4))))
        if "listcat" in self.f and k < 0.6:
            a, b = self.e_list(d - 1), self.e_list(d - 1)
            return E("%s + %s" % (par(a, P_ADD), par(b, P_ADD + 1)), P_ADD)
        c = self.call_atom("list[int]", d)
        if c:
            return c
        return E("[%s]" % ", ".join(self.e_int(max(0, d - 1)).t for _ in range(r.randint(1, 3))))

    def e_tuple(self, d):
        return E("(%s, %s)" % (self.e_int(max(0, d - 1)).t, self.e_int(max(0, d - 1)).t))

    def e_obj(self, t, d):
        r = self.r
        c = self.cls(t)
        k = c            # the oracle rejects storing a subclass instance in a variable of the base class
        return E("%s(%s)" % (k.name, self.args(k.own_init, d)))

    # ---- statements -----------------------------------------------------------------------------------------
    def block(self, n, d, funcs_ok=True):
        self.push()
        self.ind += 1
        start = len(self.lines)
        for _ in range(n):
            self.stmt(d, funcs_ok)
        if len(self.lines) == start:
            self.emit("pass")
        self.ind -= 1
        self.pop()

    def scalar_types(self):
        ts = ["int", "int", "bool", "str"]
        if self.ind <= 1:               # the oracle's ownership rules: owned values only in straight-line code
            ts.append("list[int]")
            if "tuples" in self.f:
                ts.append("tuple[int, int]")
            for c in self.classes:
                ts.append(c.name)
        return ts

    def stmt(self, d, funcs_ok=True):
        r = self.r
        k = r.random()
        if k < 0.2:                                    # print
            t = r.choice(["int", "int", "int", "bool", "str", "str"] )
            self.emit("print(%s)" % self.expr(t, 3).t)
        elif k < 0.38:                                 # declaration
            t = r.choice(self.scalar_types())
            e = self.expr(t, 3) if t != "str" else self.e_str(3, ne=False)
            v = self.fresh()
            self.emit("%s: %s = %s" % (v, t, e.t))
            self.declare(v, t, True, e.ne if t in ("str", "list[int]") else True)
        elif k < 0.5:                                  # assignment / augmented
            cands = [(n, "int") for n in self.vars_of("int", mutable=True)]
            if cands and r.random() < 0.6:
                n, _ = r.choice(cands)
                op = r.random()
                if op < 0.4:
                    self.emit("%s = (%s + %s) %% %d" % (n, n, par(self.e_int(2), P_ADD + 1), MOD))
                elif op < 0.6:
                    self.emit("%s += %d" % (n, r.randint(0, 9)))
                elif op < 0.75:
                    self.emit("%s -= %d" % (n, r.randint(0, 9)))
                elif op < 0.9:
                    self.emit("%s = %s" % (n, self.e_int(3).t))
                else:
                    self.emit("%s %%= %d" % (n, r.choice([7, 100, 1013])))
            else:
                t = r.choice(["bool", "str"])
                vs = self.vars_of(t, mutable=True)
                if vs:
                    n = r.choice(vs)
                    e = self.expr(t, 2)
                    self.emit("%s = %s" % (n, e.t))
                    if t != "bool":
                        self.scopes_set_ne(n, e.ne)
        elif k < 0.58:                                 # list / field mutation
            xs = [x for x in self.vars_of("list[int]") if x not in self.iterating]
            fl = []
            for sc in self.scopes:
                for n, (vt, m, vne) in sc.items():
                    c = self.cls(vt)
                    if c:
                        for fn, ft in c.fields:
                            if ft in ("int", "str", "bool"):
                                fl.append((n + "." + fn, ft))
            if xs and (not fl or r.random() < 0.5):
                x = r.choice(xs)
                if r.random() < 0.6:
                    self.emit("%s.append(%s)" % (x, self.e_int(2).t))
                elif self.is_ne(x):
                    self.emit("%s[0] = %s" % (x, self.e_int(2).t))
            elif fl:
                n, ft = r.choice(fl)
                if ft == "int" and r.random() < 0.4:
                    self.emit("%s += %d" % (n, r.randint(0, 9)))
                else:
                    self.emit("%s = %s" % (n, self.expr(ft, 2).t))
        elif k < 0.7 and d > 0:                        # if
            self.emit("if %s:" % self.e_bool(3).t)
            self.block(r.randint(1, 3), d - 1)
            for _ in range(r.choice([0, 0, 1, 2])):
                self.emit("elif %s:" % self.e_bool(2).t)
                self.block(r.randint(1, 2), d - 1)
            if r.random() < 0.5:
                self.emit("else:")
                self.block(r.randint(1, 2), d - 1)
        elif k < 0.78 and d > 0 and self.loopmult <= 36:           # while
            i = self.fresh("i")
            lim = r.randint(1, 5)
            self.emit("%s: int = 0" % i)
            self.emit("while %s < %d:" % (i, lim))
            self.push()
            self.ind += 1
            self.emit("%s += 1" % i)
            self.declare(i, "int", False)
            self.loopmult *= lim
            self.in_loop += 1
            for _ in range(r.randint(1, 3)):
                self.stmt(d - 1, False)
            if r.random() < 0.3:
                self.emit("if %s:" % self.e_bool(2).t)
                self.ind += 1
                self.emit(r.choice(["break", "continue"]))
                self.ind -= 1
            self.in_loop -= 1
            self.loopmult //= lim
            self.ind -= 1
            self.pop()
        elif "for" in self.f and k < 0.86 and d > 0 and self.loopmult <= 36:   # for
            xs = self.vars_of("list[int]", ne=True)
            if xs and r.random() < 0.5:
                src = r.choice(xs)
                lim = 6
                self.iterating.append(src)
            else:
                lit = [self.e_int(1).t for _ in range(r.randint(1, 4))]
                src = self.fresh("l")
                self.emit("%s: list[int] = [%s]" % (src, ", ".join(lit)))
                self.declare(src, "list[int]", True, True)
                self.iterating.append(src)
                lim = len(lit)
            v = self.fresh("e")
            self.emit("for %s in %s:" % (v, src))
            self.push()
            self.ind += 1
            self.declare(v, "int", False)
            self.loopmult *= lim
            self.in_loop += 1
            mark = len(self.lines)
            for _ in range(r.randint(1, 3)):
                self.stmt(d - 1, False)
            if r.random() < 0.3:
                self.emit("if %s:" % self.e_bool(2).t)
                self.ind += 1
                self.emit(r.choice(["break", "continue"]))
                self.ind -= 1
            if len(self.lines) == mark:
                self.emit("pass")
            self.in_loop -= 1
            self.loopmult //= lim
            self.ind -= 1
            self.pop()
            self.iterating.remove(src)
        elif "match" in self.f and k < 0.92 and d > 0:           # match
            self.emit("match %s %% 4:" % par(self.e_int(2), P_MUL + 1))
            self.ind += 1
            for c in r.sample([0, 1, 2, 3], r.randint(1, 3)):
                self.emit("case %d:" % c)
                self.block(r.randint(1, 2), d - 1)
            self.emit("case _:")
            self.block(1, d - 1)
            self.ind -= 1
        elif "closures" in self.f and funcs_ok and k < 0.97 and d > 0 and self.ret is not None and self.ind == 1:   # closure
            self.closure(d)
        else:
            if self.in_loop == 0 or r.random() < 0.5:
                ms = []
                for sc in self.scopes:
                    for n, (vt, m, vne) in sc.items():
                        c = self.cls(vt)
                        if c:
                            ms += [(n, mn, p) for mn, (p, rt) in c.methods.items() if rt == "int"]
                if ms and not self.nocalls and self.cost + 20 * self.loopmult <= 6000:
                    n, mn, params = r.choice(ms)
                    self.cost += 20 * self.loopmult
                    self.emit("%s.%s(%s)" % (n, mn, self.args(params, 2)))
                    return
            self.emit("print(%s)" % self.e_int(3).t)

    def is_ne(self, name):
        for sc in reversed(self.scopes):
            if name in sc:
                return sc[name][2]
        return True

    def scopes_set_ne(self, name, ne):
        for sc in reversed(self.scopes):
            if name in sc:
                sc[name][2] = sc[name][2] and ne
                return

    def closure(self, d):
        r = self.r
        name = self.fresh("g")
        p = self.fresh("p")
        saved_ret, saved_loop, saved_it = self.ret, self.in_loop, self.iterating
        self.emit("def %s(%s: int) -> int:" % (name, p))
        self.ret, self.in_loop, self.iterating = "int", 0, []
        self.push()
        self.ind += 1
        self.declare(p, "int", True)
        self.cost += 5
        for _ in range(r.randint(0, 2)):
            self.stmt(1, False)
        self.emit("return %s" % self.e_int(3).t)
        self.ind -= 1
        self.pop()
        self.ret, self.in_loop, self.iterating = saved_ret, saved_loop, saved_it
        self.fscopes[-1].append(Fn(name, [(p, "int")], "int", 8))
        # use it at once
        self.emit("print(%s(%s))" % (name, self.e_int(2).t))

    # ---- top level pieces ----------------------------------------------------------------------------------
    def gen_function(self, i):
        r = self.r
        name = "fn%d" % i
        ret = r.choice(["int", "int", "int", "bool", "str"] + [])
        params = [(self.fresh("a"), r.choice(["int", "int", "bool", "str"])) for _ in range(r.randint(0, 3))]
        self.emit("def %s(%s) -> %s:" % (name, ", ".join("%s: %s" % p for p in params), ret))
        self.push()
        self.ind += 1
        self.ret = ret
        c0 = self.cost
        self.cost = 0
        for pn, pt in params:
            self.declare(pn, pt, True, True)
        for _ in range(self.r.randint(0, 4)):
            self.stmt(2, True)
        if r.random() < 0.3:
            self.emit("if %s:" % self.e_bool(2).t)
            self.ind += 1
            self.emit("return %s" % self.expr(ret, 2).t)
            self.ind -= 1
        self.emit("return %s" % self.expr(ret, 3).t)
        cost = self.cost + 10
        self.cost = c0
        self.ind -= 1
        self.pop()
        self.ret = None
        self.emit("")
        # parameters of lists must be non-empty arguments: expr() gives non-empty lists (ne=True) except slices
        self.fscopes[0].append(Fn(name, params, ret, cost))

    def gen_recursive(self, i):
        name = "fn%d" % i
        if self.r.random() < 0.5:
            self.lines += ["def %s(n: int, a: int) -> int:" % name, "    if n <= 0:", "        return a % 1000",
                           "    return (%s(n - 1, a + n) + %d) %% %d" % (name, self.r.randint(0, 5), MOD), ""]
            self.rec_fns = getattr(self, "rec_fns", []) + [(name, 20, 2)]
        else:
            self.lines += ["def %s(n: int) -> int:" % name, "    if n < 2:", "        return n",
                           "    return (%s(n - 1) + %s(n - 2)) %% %d" % (name, name, MOD), ""]
            self.rec_fns = getattr(self, "rec_fns", []) + [(name, 14, 1)]

    def gen_class(self, i, base):
        r = self.r
        name = "C%d" % i
        c = Cls(name, base)
        nf = r.randint(1, 3)
        new = [(self.fresh("fld"), r.choice(["int", "int", "str", "bool"])) for _ in range(nf)]
        if base is None:
            c.fields += new
            c.own_init = list(c.fields)
        else:
            new = new[:r.randint(0, nf)]
            c.fields += new
            c.own_init = list(c.fields)
        # methods
        ms = {}
        for _ in range(r.randint(1, 3)):
            mn = self.fresh("m")
            ms[mn] = ([(self.fresh("a"), r.choice(["int", "int", "bool"]))] if r.random() < 0.6 else [],
                      r.choice(["int", "int", "str", "bool"]))
        if base and base.methods and r.random() < 0.8:
            ov = r.choice(sorted(base.methods))
            ms[ov] = base.methods[ov]                         # override with the same signature
        hdr = "class %s%s:" % (name, "(%s)" % base.name if base else "")
        self.emit(hdr)
        self.ind += 1
        for fn, ft in (new if base else c.fields):
            self.emit("%s: %s" % (fn, ft))
        self.emit("def __init__(self%s) -> None:" % "".join(", %s: %s" % p for p in c.own_init))
        self.ind += 1
        for fn, _ in c.own_init:
            self.emit("self.%s = %s" % (fn, fn))
        self.ind -= 1
        c.methods.update(ms)
        self.classes.append(c)                                 # self-referencing calls are not generated
        if base:
            base.subs.append(c)
        for mn, (params, ret) in ms.items():
            self.emit("def %s(self%s) -> %s:" % (mn, "".join(", %s: %s" % p for p in params), ret))
            self.push()
            self.ind += 1
            self.declare("self", name, False)
            for pn, pt in params:
                self.declare(pn, pt, True)
            saved = (self.ret, self.cost, self.loopmult)
            self.ret = ret
            self.nocalls = True
            for _ in range(r.randint(0, 2)):
                self.stmt(1, False)
            self.emit("return %s" % self.expr(ret, 3).t)
            self.ret, self.cost, self.loopmult = saved
            self.nocalls = False
            self.ind -= 1
            self.pop()
        self.ind -= 1
        self.emit("")
        return c

    def program(self):
        r = self.r
        self.push()
        if "classes" in self.f:
            top = []
            for i in range(r.randint(0, 3)):
                base = None
                if "inherit" in self.f and top and r.random() < 0.6:
                    base = r.choice(top)
                c = self.gen_class(i + 1, base)
                top.append(c)
        # methods call nothing (their scope sees only self/params); functions may use classes
        for i in range(r.randint(0, 4)):
            self.gen_function(i + 1)
        if "recursion" in self.f and r.random() < 0.5:
            self.gen_recursive(9)
        wrap = r.random() < 0.4
        if wrap:
            self.emit("def main() -> None:")
            self.ind += 1
            self.push()
        for _ in range(r.randint(6, 18)):
            self.stmt(3, True)
        for name, depth, npar in getattr(self, "rec_fns", []):
            self.emit("print(%s(%s))" % (name, ", ".join(str(r.randint(0, depth)) if k == 0 else "3" for k in range(npar))))
        # finish with a summary of the variables of the top scope so that state is observed
        for n, (t, m, ne) in list(self.scopes[-1].items()):
            if t in ("int", "bool", "str"):
                self.emit("print(%s)" % n)
            elif t == "list[int]":
                self.emit("print(len(%s))" % n)
                if ne:
                    self.emit("print(%s[0])" % n)
            elif t == "tuple[int, int]":
                self.emit("print(%s[0] + %s[1])" % (n, n))
        if wrap:
            self.pop()
            self.ind -= 1
            self.emit("")
            self.emit("main()")
        return "\n".join(self.lines) + "\n"


def generate(seed, i, features=FEATURES):
    r = random.Random("gram:%d:%d" % (seed, i))
    g = Gen(r, features)
    src = g.program()
    return "gram_%d_%d" % (seed, i), ("# generated program %d/%d\n" % (seed, i) + src).encode("utf-8"), "grammar"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20)
    ap.add_argument("--start", type=int, default=0)
    ap.add_argument("--features", default=",".join(FEATURES))
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    for i in range(a.start, a.start + a.count):
        name, b, _ = generate(a.seed, i, [x for x in a.features.split(",") if x])
        with open(os.path.join(a.out, name + ".tg"), "wb") as fh:
            fh.write(b)
    print("wrote", a.count, "programs to", a.out)


if __name__ == "__main__":
    main()
