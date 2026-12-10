"""Mutation generator (ONO-0436, L8).  Python 3.11 standard library only.

Input `i` of seed `s` is a pure function of (s, i): random.Random("mut:%d:%d" % (s, i)) picks a committed program
(tests/win_test_*.tg, tests/corpus/rs/*.tg; programs that use FFI, files, sockets or processes are skipped) and applies
1 to 3 token-level or line-level mutations.

  python -I -X utf8 gen_mutate.py --seed 1 --count 20 --out DIR     # writes DIR/mut_1_<i>.tg
"""
import argparse, os, random, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = os.path.dirname(HERE)
SKIP = re.compile(r"@extern|@callback|\bdll\s*=|\bfs\.|\bopen\s*\(|\bsocket|\bnet\.|\bhttp|urllib|\bos\.|\bsubprocess|"
                  r"\bprocess\.|\bspawn|\bshell\s*\(|\bmem\.|[\"'][A-Za-z]:[\\/]")
TOKEN = re.compile(rb'#[^\n]*|"""[\s\S]*?(?:"""|\Z)|[fFbBrR]?"(?:[^"\\\n]|\\.)*"?|[fFbBrR]?\'(?:[^\'\\\n]|\\.)*\'?|'
                   rb'[A-Za-z_]\w*|0[xXbBoO][0-9A-Fa-f_]+|\d[\d_]*|\*\*|//|<<|>>|[<>=!]=|->|[+\-*/%&|^~<>=]=?|[ \t]+|\r?\n|[\s\S]')
IDENT = re.compile(rb"[A-Za-z_]\w*\Z")
INT = re.compile(rb"\d[\d_]*\Z")
OPS = [b"+", b"-", b"*", b"//", b"%", b"&", b"|", b"^", b"<<", b">>", b"==", b"!=", b"<", b"<=", b">", b">=",
       b"and", b"or", b"+=", b"-=", b"*=", b"=", b"in", b"not in", b"is", b"**", b"/"]
OPSET = set(OPS) | {b"->", b":", b","}
KEYWORDS = {b"def", b"class", b"if", b"elif", b"else", b"while", b"for", b"in", b"return", b"and", b"or", b"not",
            b"True", b"False", b"None", b"pass", b"break", b"continue", b"import", b"from", b"match", b"case", b"is",
            b"lambda", b"global", b"nonlocal", b"try", b"except", b"raise", b"with", b"as", b"print", b"len", b"str",
            b"int", b"bool", b"list", b"dict", b"tuple"}
BOUNDARY = [b"0", b"-1", b"9223372036854775807", b"9223372036854775808", b"1000000000000000000000000000000",
            b"4294967295", b"4294967296", b"2147483648", b"255", b"256", b"-9223372036854775808", b"0x7fffffffffffffff",
            b"0xffffffffffffffff", b"1_000", b"00", b"0b0", b"0o17", b"99999999999999999999"]
UNBAL = [b"(", b")", b"[", b"]", b"{", b"}", b'"', b"'", b'"""', b"`", b"\\", b":", b"(((", b")))", b"\"'", b"#",
         b"\\\n", b"f\"{", b"}"]
NONASCII = ["Ã©", "æ—¥æœ¬", "â€‹", "ï»¿", "\U0001f600", "Ì", "Â ", "â€¨", "íŸ¿",
            "ï¿¿", "\u0080", "Î»", "Ù ", "â˜ƒ", "\u0000"[1:] or "â˜ƒ"]


def seed_files():
    """Sorted list of candidate seed programs (paths); seeds.txt (committed) narrows it to programs known to compile."""
    lst = os.path.join(HERE, "seeds.txt")
    names = []
    if os.path.isfile(lst):
        names = [l.strip() for l in open(lst, encoding="utf-8") if l.strip() and not l.startswith("#")]
        return [os.path.join(TESTS, *n.split("/")) for n in names]
    return all_candidates()


def all_candidates():
    out = []
    for sub in (".", "corpus/rs"):
        d = os.path.join(TESTS, *sub.split("/"))
        for f in sorted(os.listdir(d)):
            if (f.startswith("win_test_") if sub == "." else True) and f.endswith(".tg"):
                p = os.path.join(d, f)
                b = open(p, "rb").read()
                if len(b) > 24000 or SKIP.search(b.decode("utf-8", "replace")):
                    continue
                out.append(p)
    return out


def rel(p):
    return os.path.relpath(p, TESTS).replace("\\", "/")


def toks(b):
    return TOKEN.findall(b)


def nonws(ts):
    return [i for i, t in enumerate(ts) if not t.isspace() and not t.startswith(b"#")]


# ---- token-level mutations: list[bytes] -> list[bytes] -----------------------------------------------------------
def m_delete(r, ts):
    ix = nonws(ts)
    if ix:
        del ts[r.choice(ix)]
    return ts


def m_dup(r, ts):
    ix = nonws(ts)
    if ix:
        i = r.choice(ix)
        ts.insert(i, ts[i])
    return ts


def m_swap(r, ts):
    ix = nonws(ts)
    if len(ix) >= 2:
        k = r.randrange(len(ix) - 1)
        a, b = ix[k], ix[k + 1]
        ts[a], ts[b] = ts[b], ts[a]
    return ts


def m_op(r, ts):
    ix = [i for i in nonws(ts) if ts[i] in OPSET]
    if ix:
        ts[r.choice(ix)] = r.choice(OPS)
    return ts


def m_int(r, ts):
    ix = [i for i in nonws(ts) if INT.match(ts[i])]
    if ix:
        ts[r.choice(ix)] = r.choice(BOUNDARY)
    return ts


def m_ident(r, ts):
    ix = [i for i in nonws(ts) if IDENT.match(ts[i]) and ts[i] not in KEYWORDS]
    if len(ix) >= 2:
        i = r.choice(ix)
        j = r.choice(ix)
        ts[i] = ts[j]
    return ts


def m_unbalanced(r, ts):
    pos = r.randrange(len(ts) + 1)
    ts.insert(pos, r.choice(UNBAL))
    return ts


def m_nonascii(r, ts):
    s = r.choice(NONASCII).encode("utf-8", "surrogatepass")
    ix = nonws(ts)
    if ix and r.random() < 0.6:
        i = r.choice(ix)
        if r.random() < 0.5:
            ts[i] = ts[i] + s            # inside / after an identifier, literal or comment
        else:
            ts.insert(i, s)
    else:
        ts.insert(r.randrange(len(ts) + 1), s)
    return ts


def m_nul(r, ts):
    ts.insert(r.randrange(len(ts) + 1), b"\x00")
    return ts


def m_tab(r, ts):
    ts.insert(r.randrange(len(ts) + 1), r.choice([b"\t", b"\t\t", b" \t", b"\x0b", b"\x0c", b"\r"]))
    return ts


TOKEN_MUTS = [(m_delete, 4), (m_dup, 3), (m_swap, 3), (m_op, 4), (m_int, 3), (m_ident, 4), (m_unbalanced, 3),
              (m_nonascii, 2), (m_nul, 1), (m_tab, 1)]


# ---- line-level and byte-level mutations: bytes -> bytes ----------------------------------------------------------
def lines_of(b):
    return b.split(b"\n")


def l_delete(r, b):
    ls = lines_of(b)
    if len(ls) > 1:
        del ls[r.randrange(len(ls))]
    return b"\n".join(ls)


def l_dup(r, b):
    ls = lines_of(b)
    i = r.randrange(len(ls))
    ls.insert(i, ls[i])
    return b"\n".join(ls)


def l_swap(r, b):
    ls = lines_of(b)
    if len(ls) > 1:
        i = r.randrange(len(ls) - 1)
        ls[i], ls[i + 1] = ls[i + 1], ls[i]
    return b"\n".join(ls)


def l_indent(r, b):
    ls = lines_of(b)
    i = r.randrange(len(ls))
    c = r.random()
    if c < 0.4:
        ls[i] = b" " * r.randint(1, 8) + ls[i]
    elif c < 0.8:
        ls[i] = ls[i][r.randint(1, 8):] if ls[i].startswith(b" ") else ls[i]
    else:
        ls[i] = b"\t" + ls[i].lstrip(b" ")
    return b"\n".join(ls)


def l_truncate(r, b):
    return b[:r.randrange(len(b) + 1)]


def l_crlf(r, b):
    if r.random() < 0.7:
        return b.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    ls = lines_of(b)                                  # a few CRLF lines only
    for _ in range(r.randint(1, 3)):
        i = r.randrange(len(ls))
        ls[i] += b"\r"
    return b"\n".join(ls)


def l_bom(r, b):
    return b"\xef\xbb\xbf" + b


def l_tabs(r, b):
    return re.sub(rb"(?m)^((?:    )+)", lambda m: b"\t" * (len(m.group(1)) // 4), b)


def l_badutf8(r, b):
    i = r.randrange(len(b) + 1)
    return b[:i] + r.choice([b"\xff", b"\xc3", b"\xe2\x82", b"\xed\xa0\x80", b"\xf8\x88\x80\x80\x80"]) + b[i:]


def l_nofinalnl(r, b):
    return b.rstrip(b"\n")


def l_lineinject(r, b):
    ls = lines_of(b)
    junk = [b"    ", b"\\", b"    return", b"else:", b"class", b"def", b"    pass", b"@", b"x:", b"if", b"def f(:",
            b"print(", b"import", b"from x import", b"  # c", b"\t", b"for x in", b"x = =", b"match x:", b"    case 1:"]
    ls.insert(r.randrange(len(ls) + 1), r.choice(junk))
    return b"\n".join(ls)


BYTE_MUTS = [(l_delete, 4), (l_dup, 3), (l_swap, 3), (l_indent, 5), (l_truncate, 3), (l_crlf, 1), (l_bom, 1),
             (l_tabs, 1), (l_badutf8, 1), (l_nofinalnl, 1), (l_lineinject, 4)]


def pick(r, table):
    tot = sum(w for _, w in table)
    x = r.uniform(0, tot)
    for f, w in table:
        x -= w
        if x <= 0:
            return f
    return table[-1][0]


_SEEDS = []


def seeds():
    if not _SEEDS:
        for p in seed_files():
            _SEEDS.append((rel(p), open(p, "rb").read()))
    return _SEEDS


def generate(seed, i):
    """-> (name, bytes, description).  Pure function of (seed, i)."""
    r = random.Random("mut:%d:%d" % (seed, i))
    sname, src = r.choice(seeds())
    b = src
    applied = []
    for _ in range(r.choice([1, 1, 1, 2, 2, 3])):
        if r.random() < 0.6:
            f = pick(r, TOKEN_MUTS)
            ts = f(r, toks(b))
            b = b"".join(ts)
        else:
            f = pick(r, BYTE_MUTS)
            b = f(r, b)
        applied.append(f.__name__)
    return "mut_%d_%d" % (seed, i), b, "%s: %s" % (sname, "+".join(applied))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20)
    ap.add_argument("--start", type=int, default=0)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    for i in range(a.start, a.start + a.count):
        name, b, d = generate(a.seed, i)
        with open(os.path.join(a.out, name + ".tg"), "wb") as fh:
            fh.write(b)
        print(name, d)


if __name__ == "__main__":
    main()
