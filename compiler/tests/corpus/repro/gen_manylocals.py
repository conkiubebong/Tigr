"""Prints a program whose single function has N local variables (default 4000).
Native tigrc executables die with an access violation (0xC0000005) from about 2,900 locals on;
the Rust-hosted `tigr run` prints 938359 for N = 4000.   python gen_manylocals.py 4000 > manylocals.tg"""
import sys
n = int(sys.argv[1]) if len(sys.argv) > 1 else 4000
print("def run() -> int:")
print("    v0 = 1")
for i in range(1, n):
    print("    v%d = (v%d * 3 + %d) %% 1000003" % (i, i - 1, i))
print("    return v%d" % (n - 1))
print("print(run())")