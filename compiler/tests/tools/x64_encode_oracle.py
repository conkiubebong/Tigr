"""Development-only oracle for tests/win_test_x64_encode.tg (ONO-0460, plan item P-03).

NEVER run at gate time. It needs GNU objdump, which is not part of the toolchain.

    python -I -X utf8 x64_encode_oracle.py <output of win_test_x64_encode> [--objdump <objdump.exe>]

Reads the output of the test program (the golden file win_expected_win_test_x64_encode.txt or a fresh
run), derives for every case (every token of every row and every H line, except the raw.* fragments)
the instruction(s) it must be from the case's form and parameters alone, concatenates all case bytes
into one blob, disassembles it once with `objdump -D -b binary -m i386:x86-64 -M intel`, and checks
for each case that:
  - the instructions decoded from the case's first byte end exactly at its last byte (so every case
    decodes to exactly its own instruction(s), lengths included, and nothing is left over);
  - their number equals the expected number;
  - each has the expected mnemonic and operands: registers by name, memory operands as
    (size, base, index, scale, displacement value), immediates and branch targets as values.
A bare `rex` prefix shown by objdump (an unused REX 0x40) is accepted and counted; any other REX
annotation (rex.W, rex.B, ...) means a REX bit that the instruction ignores and is a mismatch.
Prints one line per mismatch and a final `ORACLE: cases=N ok=N mismatch=N rex40=N`. Exit code 0 when
there is no mismatch.
"""

import os
import re
import subprocess
import sys
import tempfile

R64 = ["rax", "rcx", "rdx", "rbx", "rsp", "rbp", "rsi", "rdi",
       "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"]
R8 = ["al", "cl", "dl", "bl", "spl", "bpl", "sil", "dil",
      "r8b", "r9b", "r10b", "r11b", "r12b", "r13b", "r14b", "r15b"]
XMM = ["xmm%d" % i for i in range(16)]
CC = ["o", "no", "b", "ae", "e", "ne", "be", "a", "s", "ns", "p", "np", "l", "ge", "le", "g"]
ALU_RR = {1: "add", 9: "or", 0x21: "and", 0x29: "sub", 0x31: "xor", 0x39: "cmp", 0x85: "test", 0x89: "mov"}
OP_RM = {0x8B: "mov", 0x03: "add", 0x2B: "sub", 0x3B: "cmp", 0x8D: "lea"}
EXT_I = {0: "add", 1: "or", 4: "and", 5: "sub", 6: "xor", 7: "cmp"}
EXT_U = {2: "not", 3: "neg", 6: "div", 7: "idiv"}
EXT_S = {0: "rol", 1: "ror", 4: "shl", 5: "shr", 7: "sar"}  # ONO-0482: rol / ror
BITSCAN = {0xBC: "bsf", 0xBD: "bsr"}  # ONO-0482
SSE = {0x51: "sqrtsd", 0x58: "addsd", 0x59: "mulsd", 0x5C: "subsd", 0x5E: "divsd"}
CMPSD = ["cmpeqsd", "cmpltsd", "cmplesd", "cmpunordsd", "cmpneqsd", "cmpnltsd", "cmpnlesd", "cmpordsd"]
BASE_RVA = 4096


def s64(v):
    v %= 1 << 64
    return v - (1 << 64) if v >= 1 << 63 else v


def mem(size, base, disp, index=None, scale=1):
    """Canonical memory operand; index 4 (RSP) is not encodable: SIB index 100 = no index."""
    if index is not None and index == 4:
        index = None
    idx = "-" if index is None else "%s*%d" % (R64[index], scale)
    b = base if isinstance(base, str) else R64[base]
    return "%s[%s|%s|%d]" % (size, b, idx, s64(disp))


def num(v):
    return str(s64(v))


def ins(mn, *ops):
    return mn + " " + ",".join(ops)


def expect(form, p, start):
    """The canonical instruction list of one case; `start` = its offset in the blob."""
    g = lambda k: p[k]
    if form == "mov_rr":
        return [ins("mov", R64[g("dst")], R64[g("src")])]
    if form == "alu_rr":
        return [ins(ALU_RR[g("op")], R64[g("dst")], R64[g("src")])]
    if form == "imul_rr":
        return [ins("imul", R64[g("dst")], R64[g("src")])]
    if form == "bitscan":  # ONO-0482
        return [ins(BITSCAN[g("op")], R64[g("dst")], R64[g("src")])]
    if form == "bswap":  # ONO-0482
        return [ins("bswap", R64[g("r")])]
    if form == "sse_rr":
        return [ins(SSE[g("op")], XMM[g("dst")], XMM[g("src")])]
    if form == "cmpsd":
        return [ins(CMPSD[g("predicate")], XMM[g("dst")], XMM[g("src")])]
    if form == "movq_xr":
        return [ins("movq", XMM[g("x")], R64[g("r")])]
    if form == "movq_rx":
        return [ins("movq", R64[g("r")], XMM[g("x")])]
    if form == "cvtsi2sd":
        return [ins("cvtsi2sd", XMM[g("x")], R64[g("r")])]
    if form == "load":
        return [ins("mov", R64[g("dst")], mem("Q", g("base"), g("disp")))]
    if form == "store":
        return [ins("mov", mem("Q", g("base"), g("disp")), R64[g("src")])]
    if form == "lea":
        return [ins("lea", R64[g("dst")], mem("", g("base"), g("disp")))]
    if form == "op_rm":
        size = "" if g("op") == 0x8D else "Q"
        return [ins(OP_RM[g("op")], R64[g("reg")], mem(size, g("base"), g("disp")))]
    if form == "op_mr":
        return [ins(ALU_RR[g("op")], mem("Q", g("base"), g("disp")), R64[g("reg")])]
    if form == "store_imm":
        return [ins("mov", mem("Q", g("base"), g("disp")), num(g("v")))]
    if form == "load_byte":
        return [ins("movzx", R64[g("dst")], mem("B", g("base"), g("disp")))]
    if form == "store_byte":
        return [ins("mov", mem("B", g("base"), g("disp")), R8[g("src")])]
    if form == "store_byte_imm":
        return [ins("mov", mem("B", g("base"), g("disp")), str(g("v") % 256))]
    if form == "alu_mi":
        return [ins(EXT_I[g("ext")], mem("Q", g("base"), g("disp")), num(g("v")))]
    if form == "push_m":
        return [ins("push", mem("Q", g("base"), g("disp")))]
    if form == "pop_m":
        return [ins("pop", mem("Q", g("base"), g("disp")))]
    if form in ("loadx", "storex", "leax", "load_bytex"):
        sc = 1 << p.get("scale_bits", 0)
        if form == "loadx":
            return [ins("mov", R64[g("dst")], mem("Q", g("base"), g("disp"), g("index"), sc))]
        if form == "storex":
            return [ins("mov", mem("Q", g("base"), g("disp"), g("index"), sc), R64[g("src")])]
        if form == "leax":
            return [ins("lea", R64[g("dst")], mem("", g("base"), g("disp"), g("index"), sc))]
        return [ins("movzx", R64[g("dst")], mem("B", g("base"), g("disp"), g("index"), 1))]
    if form == "mov_ri":
        v = g("v")
        mn = "mov" if -2**31 <= v <= 2**31 - 1 else "movabs"
        return [ins(mn, R64[g("dst")], num(v))]
    if form == "alu_ri":
        return [ins(EXT_I[g("ext")], R64[g("dst")], num(g("v")))]
    if form == "push_i":
        return [ins("push", num(g("v")))]
    if form == "shift_ri":
        return [ins(EXT_S[g("ext")], R64[g("r")], num(g("count")))]
    if form == "shift_cl":
        return [ins(EXT_S[g("ext")], R64[g("r")], "cl")]
    if form == "unary":
        return [ins(EXT_U[g("ext")], R64[g("r")])]
    if form == "setcc":
        r = g("r")
        return [ins("set" + CC[g("cc")], R8[r]), ins("movzx", R64[r], R8[r])]
    if form in ("push", "pop"):
        return [ins(form, R64[g("r")])]
    if form == "call_r":
        return [ins("call", R64[g("r")])]
    if form in ("cqo", "ret", "leave", "int3"):
        return [ins(form)]
    if form == "rep_movsb":
        return ["=RAW:rep movs BYTE PTR [rdi],BYTE PTR [rsi]"]
    if form in ("lea_rip", "load_rip", "store_rip", "call_rip", "push_rip", "pop_rip"):
        after = 1 if p.get("after") == "ret" else 0
        length = 7 if form in ("lea_rip", "load_rip", "store_rip") else 6
        m = mem("" if form == "lea_rip" else "Q", "rip", g("target_rva") - (BASE_RVA + after + length))
        if form == "lea_rip":
            return [ins("lea", R64[g("dst")], m)]
        if form == "load_rip":
            return [ins("mov", R64[g("dst")], m)]
        if form == "store_rip":
            return [ins("mov", m, R64[g("src")])]
        return [ins(form[:-4], m)]
    if form in ("jcc", "jmp", "call", "lea_label"):
        d = p["dir"]
        size = {"jcc": 6, "jmp": 5, "call": 5, "lea_label": 7}[form]
        target = {"back": 0, "fwd": size + 1, "next": size}[d]
        if form == "lea_label":
            first = ins("lea", R64[g("dst")], mem("", "rip", target - size))
        else:
            mn = "j" + CC[g("cc")] if form == "jcc" else form
            first = ins(mn, num(start + target))
        return [first] + (["int3"] if d == "fwd" else [])
    if form == "labels" and p.get("seq") == "long":
        out = [ins("jle", num(start + 167))]
        out += [ins("movabs", R64[i], num(0x123456789ABCDEF0)) for i in range(15)]
        out += [ins("call", num(start + 166)), ins("jmp", num(start)), ins("ret"), ins("jmp", num(start + 167))]
        return out
    raise ValueError("no expectation for form " + form)


MEM_RE = re.compile(r"^(?:(BYTE|QWORD|DWORD|WORD) PTR )?(?:[a-z]s:)?\[([^\]]*)\]$")


def canon_operand(op):
    op = op.strip()
    m = MEM_RE.match(op)
    if m:
        size = {"BYTE": "B", "QWORD": "Q", "DWORD": "D", "WORD": "W", None: ""}[m.group(1)]
        base, index, disp = "-", "-", 0
        for t in re.findall(r"[+-]?[^+-]+", m.group(2)):
            sign = -1 if t.startswith("-") else 1
            t = t.lstrip("+-")
            if t.startswith("0x"):
                disp += sign * int(t, 16)
            elif "*" in t:
                reg, sc = t.split("*")
                index = "-" if reg == "riz" else "%s*%s" % (reg, sc)
            elif t == "riz":
                index = "-"
            else:
                base = t
        return "%s[%s|%s|%d]" % (size, base, index, s64(disp))
    if re.match(r"^-?0x[0-9a-f]+$", op):
        return str(s64(int(op, 16)))
    return op


def canon(text):
    text = text.split("#")[0].strip()
    text = re.sub(r"\s+", " ", text)
    rex40 = 0
    words = text.split(" ")
    while words and words[0] == "rex":
        rex40 += 1
        words = words[1:]
    if words and words[0] == "rep":
        return "=RAW:" + " ".join(words), rex40
    mn = words[0] if words else ""
    rest = " ".join(words[1:])
    ops = [canon_operand(o) for o in rest.split(",")] if rest else []
    return ins(mn, *ops), rex40


def parse_value(v, sweeps):
    if v.startswith("@"):
        return sweeps[v[1:]]
    try:
        return int(v)
    except ValueError:
        return v


def main():
    args = sys.argv[1:]
    objdump = r"F:\Android_Build\mingw64\bin\objdump.exe"
    if "--objdump" in args:
        i = args.index("--objdump")
        objdump = args[i + 1]
        del args[i:i + 2]
    lines = open(args[0], encoding="utf-8-sig").read().splitlines()
    sweeps = {}
    cases = []  # (description, bytes, form, params)
    for line in lines:
        if line.startswith("#") or not line.strip():
            continue
        if line.startswith("sweep @"):
            name, vals = line[len("sweep @"):].split(":", 1)
            sweeps[name] = [int(x) for x in vals.split()]
            continue
        hand = line.startswith("H ")
        if hand:
            line = line[2:]
        head, toks = line.split(": ", 1)
        toks = toks.split()
        if hand:
            toks = toks[:1]  # drop OK / MISMATCH want=...
        words = head.split()
        form = words[0]
        if form.startswith("raw."):
            continue
        params = {}
        swept = None
        for w in words[1:]:
            k, v = w.split("=", 1)
            pv = parse_value(v, sweeps)
            if isinstance(pv, list):
                swept = (k, pv)
            else:
                params[k] = pv
        if swept is None:
            if len(toks) != 1:
                raise ValueError("expected one token: " + head)
            cases.append((head, bytes.fromhex(toks[0]), form, dict(params)))
        else:
            k, vals = swept
            if len(vals) != len(toks):
                raise ValueError("token count %d != sweep length %d: %s" % (len(toks), len(vals), head))
            for v, t in zip(vals, toks):
                p = dict(params)
                p[k] = v
                cases.append((head.replace("@", "", 1) + " [" + k + "=" + str(v) + "]", bytes.fromhex(t), form, p))
    blob = bytearray()
    spans = []
    for desc, b, form, p in cases:
        spans.append((len(blob), len(blob) + len(b)))
        blob += b
    fd, path = tempfile.mkstemp(suffix=".bin")
    os.write(fd, bytes(blob))
    os.close(fd)
    try:
        out = subprocess.run([objdump, "-D", "-b", "binary", "-m", "i386:x86-64", "-M", "intel",
                              "--insn-width=16", path], capture_output=True, text=True, check=True).stdout
    finally:
        os.remove(path)
    decoded = {}  # offset -> (length, text)
    for l in out.splitlines():
        m = re.match(r"^\s*([0-9a-f]+):\t([0-9a-f ]+?)\s*\t(.*)$", l)
        if m:
            decoded[int(m.group(1), 16)] = (len(m.group(2).split()), m.group(3))
    ok = bad = rex40 = 0
    for (desc, b, form, p), (s, e) in zip(cases, spans):
        want = expect(form, p, s)
        got = []
        at = s
        problem = ""
        while at < e:
            if at not in decoded:
                problem = "no instruction starts at +%d" % (at - s)
                break
            n, text = decoded[at]
            c, r = canon(text)
            rex40 += r
            got.append((c, text))
            at += n
        if not problem and at != e:
            problem = "the last instruction runs %d byte(s) past the case" % (at - e)
        if not problem and len(got) != len(want):
            problem = "%d instruction(s) decoded, %d expected" % (len(got), len(want))
        if not problem:
            for (c, text), w in zip(got, want):
                if c.strip() != w.strip():
                    problem = "decoded %r (%s), expected %s" % (text, c, w)
                    break
        if problem:
            bad += 1
            print("MISMATCH %s: %s: %s" % (desc, b.hex(), problem))
        else:
            ok += 1
    print("ORACLE: cases=%d ok=%d mismatch=%d rex40=%d" % (ok + bad, ok, bad, rex40))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
