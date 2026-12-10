"""Best-effort extraction of Tigr programs embedded as string literals in Rust integration tests.

extract(rs_dir, out_dir) -> list of dict(id, path, origin, line)
Raw strings r"..." / r#"..."# / r##"..."## and ordinary "..." literals (with Rust escapes) are
scanned; a literal is kept when it spans >= 2 lines (or is long) and looks like a Tigr program
(contains `print(`, `def `, `class `, `import `, or `from ... import`) and is not a path/regex/template
for something else (`{}` format placeholders are kept: they are rare and the front end rejects them).
"""
import os, re, glob

LOOKS = re.compile(r"(^|\n)\s*(print\(|def |class |import |from \w+ import|for |while |if |return )|\bprint\(")


def _scan_literals(src):
    i, n = 0, len(src)
    line = 1
    out = []
    while i < n:
        c = src[i]
        if c == "\n":
            line += 1; i += 1; continue
        if c == "/" and src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j; continue
        if c == "/" and src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            line += src.count("\n", i, j); i = j; continue
        m = re.match(r'b?r(#*)"', src[i:i+12])
        if m and (i == 0 or not (src[i-1].isalnum() or src[i-1] == "_")):
            hashes = m.group(1)
            start = i + len(m.group(0))
            end_tok = '"' + hashes
            j = src.find(end_tok, start)
            if j < 0: break
            out.append((line, src[start:j], "raw"))
            line += src.count("\n", i, j + len(end_tok)); i = j + len(end_tok); continue
        if c == "'":
            # char literal or lifetime: skip conservatively
            m2 = re.match(r"'(\\.|[^\\'])'", src[i:i+6])
            i += len(m2.group(0)) if m2 else 1
            continue
        if c == '"':
            j = i + 1
            buf = []
            while j < n and src[j] != '"':
                if src[j] == "\\" and j + 1 < n:
                    e = src[j+1]
                    if e == "n": buf.append("\n"); j += 2
                    elif e == "t": buf.append("\t"); j += 2
                    elif e == "r": buf.append("\r"); j += 2
                    elif e == "0": buf.append("\0"); j += 2
                    elif e in '"\\\'': buf.append(e); j += 2
                    elif e == "\n":
                        j += 2
                        while j < n and src[j] in " \t\r\n": j += 1
                    elif e == "x" and j + 3 < n: buf.append(chr(int(src[j+2:j+4], 16))); j += 4
                    elif e == "u":
                        k = src.find("}", j)
                        try: buf.append(chr(int(src[j+3:k], 16)))
                        except Exception: pass
                        j = k + 1
                    else: buf.append(e); j += 2
                else:
                    buf.append(src[j]); j += 1
            out.append((line, "".join(buf), "str"))
            line += src.count("\n", i, j + 1); i = j + 1; continue
        i += 1
    return out


def extract(rs_dir, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    res = []
    for f in sorted(glob.glob(os.path.join(rs_dir, "*.rs"))):
        base = os.path.splitext(os.path.basename(f))[0]
        src = open(f, encoding="utf-8", errors="replace").read()
        k = 0
        seen = set()
        for line, s, how in _scan_literals(src):
            if s.count("\n") < 1 and len(s) < 60: continue
            if not LOOKS.search(s): continue
            if re.search(r"\.(tg|rs|toml|json|exe)\b", s) and s.count("\n") < 2 and "def " not in s: continue
            if s.startswith("error") or s.startswith("warning"): continue
            key = s.strip()
            if key in seen: continue
            seen.add(key)
            k += 1
            p = os.path.join(out_dir, "%s__%03d.tg" % (base, k))
            open(p, "w", encoding="utf-8", newline="\n").write(s if s.endswith("\n") else s + "\n")
            res.append({"id": "rs:%s:%03d" % (base, k), "path": p, "origin": f, "line": line, "kind": how})
    return res


if __name__ == "__main__":
    import sys, json
    r = extract(sys.argv[1], sys.argv[2])
    print(len(r), "programs from", len(set(x["origin"] for x in r)), "files")
