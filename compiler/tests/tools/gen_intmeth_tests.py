import sys
out_dir = sys.argv[1]
TYPES = [("u8",8,False),("u16",16,False),("u32",32,False),("u64",64,False),("usize",64,False),
         ("i8",8,True),("i16",16,True),("i32",32,True),("i64",64,True),("isize",64,True)]

def vals(bits, signed):
    m = (1 << bits) - 1
    pats = [0, 1, 2, 3, 0x96 & m, 0x5A & m, 0x80 & m, 0xFF & m, 1 << (bits-1), (1 << (bits-1)) - 1, m, m - 1,
            0x1234567890ABCDEF & m, 0xF0F0F0F0F0F0F0F0 & m, 0x0123456789ABCDEF & m, 0x8000000000000001 & m]
    seen = []
    for p in pats:
        if p not in seen:
            seen.append(p)
    res = []
    for p in seen:
        v = p - (1 << bits) if signed and p >= (1 << (bits-1)) else p
        res.append(v)
    return res

def lit(name, v):
    # a constant of the type, built so it never needs a literal outside the int range
    if v >= 2**63:
        return "%s(%d).wrapping_into(%s)" % ("u64", v, name)
    return "%s(%d)" % (name, v) if v >= 0 else "%s(%d)" % (name, v)

def shown(name, bits, signed, expr):
    if name in ("u64", "usize"):
        return "int((%s).wrapping_into(i64))" % expr
    return "int(%s)" % expr

def header(title):
    return "# ONO-0482: %s of the fixed-width types (generated; compared with `tigr run`).\n" % title

# ---- rotate
src = header("rotate_left / rotate_right")
for name, bits, signed in TYPES:
    counts = sorted(set([0, 1, bits-1, bits, bits+1, 2*bits+3, 3*bits, -1, -bits, -(bits+1), 63, 64, 65, 1000]))
    src += "\ndef rot_%s(v: %s) -> None:\n" % (name, name)
    src += "    counts: list[int] = [%s]\n" % ", ".join(str(c) for c in counts)
    src += "    for c in counts:\n"
    src += "        print(%s, %s)\n" % (shown(name,bits,signed,"v.rotate_left(c)"), shown(name,bits,signed,"v.rotate_right(c)"))
src += "\n"
for name, bits, signed in TYPES:
    src += "print(\"%s\")\n" % name
    for v in vals(bits, signed):
        src += "print(%s)\nrot_%s(%s)\n" % (shown(name,bits,signed,lit(name,v)), name, lit(name, v))
# a count that is a bool, and a computed count
src += "print(int(u8(3).rotate_left(True)), int(u16(3).rotate_right(True)))\n"
src += "n: int = 5\nprint(int(u32(0x80000001).rotate_left(n * 7)), int(u32(0x80000001).rotate_right(n - 12)))\n"
open(out_dir + "/win_test_intmeth_rotate.tg", "w", newline="\n").write(src)

# ---- bit counts
src = header("count_ones, leading_zeros, trailing_zeros, swap_bytes, is_power_of_two, next_power_of_two")
for name, bits, signed in TYPES:
    src += "\ndef bits_%s(v: %s) -> None:\n" % (name, name)
    src += "    print(int(v.count_ones()), int(v.leading_zeros()), int(v.trailing_zeros()), %s)\n" % shown(name,bits,signed,"v.swap_bytes()")
    if not signed:
        src += "    print(v.is_power_of_two())\n"
src += "\n"
for name, bits, signed in TYPES:
    src += "print(\"%s\")\n" % name
    for v in vals(bits, signed):
        src += "print(%s)\nbits_%s(%s)\n" % (shown(name,bits,signed,lit(name,v)), name, lit(name, v))
# next_power_of_two
for name, bits, signed in TYPES:
    if signed:
        continue
    src += "\ndef npot_%s(v: %s) -> None:\n    print(%s)\n" % (name, name, shown(name,bits,signed,"v.next_power_of_two()"))
    src += "\n"
    cands = [0, 1, 2, 3, 4, 5, 7, 8, 9, 100, 127, 128, (1 << (bits-1)) - 1, (1 << (bits-1)) - 2, 1 << (bits-1), 1 << (bits-2)]
    seen = []
    for c in cands:
        if c not in seen and c < (1 << bits):
            seen.append(c)
    for c in seen:
        src += "npot_%s(%s)\n" % (name, lit(name, c))
open(out_dir + "/win_test_intmeth_bits.tg", "w", newline="\n").write(src)

# ---- next_power_of_two overflow traps
for name, bits, signed in TYPES:
    if signed:
        continue
    v = (1 << (bits-1)) + 1
    src = header("next_power_of_two overflow (%s)" % name)
    src += "print(1)\nx: %s = %s\nprint(%s)\n" % (name, lit(name, v), shown(name,bits,signed,"x.next_power_of_two()"))
    src += "print(2)\n"
    open(out_dir + "/win_test_intmeth_trap_%s.tg" % name, "w", newline="\n").write(src)
