"""Shared machinery of the L8 robustness harness (ONO-0436).  Python 3.11, Windows only, standard library only.

* run_proc: run a child with a time limit inside a Windows job object (the whole process tree dies on expiry,
  memory is capped, no crash dialogs).  Pattern taken from corpus/run_corpus.py.
* evaluate: the verdict of ONE input: compile with tigrc, then (when it compiles) run the executable and
  compare with the oracle (Rust-hosted `tigr run`) and, where it makes sense, with CPython.
* norm_msg: normalisation of a first message so that findings can be de-duplicated.

Classes (see README.md): finding classes are in FINDING; everything else is a note, not a failure.
"""
import ctypes, hashlib, os, re, shutil, subprocess, threading, time
from ctypes import wintypes as wt


def interpret_flag(tigr, cache={}):
    """["--interpret"] when `tigr run` has it (DaoMai compiles natively by default), else [] (the Rust binary)."""
    if tigr not in cache:
        try:
            got = subprocess.run([tigr, "run", "--help"], capture_output=True, timeout=30)
            cache[tigr] = ["--interpret"] if b"--interpret" in got.stdout + got.stderr else []
        except (OSError, subprocess.SubprocessError):
            cache[tigr] = []
    return cache[tigr]

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = os.path.dirname(HERE)
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))            # repos/tigr
FINDING = ("WRONG-OUTPUT", "ACCEPTS-INVALID", "COMPILER-CRASH", "COMPILER-HANG", "EXE-CRASH", "EXE-HANG",
           "REJECT-NO-LOCATION", "ORACLE-WRONG")
# most serious first
SEVERITY = ("WRONG-OUTPUT", "ACCEPTS-INVALID", "COMPILER-CRASH", "COMPILER-HANG", "EXE-CRASH", "EXE-HANG",
            "REJECT-NO-LOCATION", "ORACLE-WRONG")
COMPILE_STAGE = ("COMPILER-CRASH", "COMPILER-HANG", "REJECT-NO-LOCATION")
NOTES = ("SAME", "REJECT", "ORACLE-ONLY-REJECTS", "BOTH-HANG", "ORACLE-TIMEOUT", "ORACLE-CRASH", "BEYOND-ORACLE")

k32 = ctypes.WinDLL("kernel32", use_last_error=True)
k32.CreateJobObjectW.restype = wt.HANDLE
k32.CreateJobObjectW.argtypes = [ctypes.c_void_p, wt.LPCWSTR]
k32.AssignProcessToJobObject.argtypes = [wt.HANDLE, wt.HANDLE]
k32.SetInformationJobObject.argtypes = [wt.HANDLE, ctypes.c_int, ctypes.c_void_p, wt.DWORD]
k32.TerminateJobObject.argtypes = [wt.HANDLE, wt.UINT]
k32.CloseHandle.argtypes = [wt.HANDLE]
k32.SetErrorMode.argtypes = [wt.UINT]
k32.SetErrorMode(0x8003)          # no crash / file-open dialogs for this process and its children


class _BASIC(ctypes.Structure):
    _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                ("LimitFlags", wt.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wt.DWORD),
                ("Affinity", ctypes.c_size_t), ("PriorityClass", wt.DWORD), ("SchedulingClass", wt.DWORD)]


class _IO(ctypes.Structure):
    _fields_ = [(n, ctypes.c_uint64) for n in ("a", "b", "c", "d", "e", "f")]


class _EXT(ctypes.Structure):
    _fields_ = [("Basic", _BASIC), ("Io", _IO), ("ProcessMemoryLimit", ctypes.c_size_t),
                ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                ("PeakJobMemoryUsed", ctypes.c_size_t)]


OUT_LIMIT = 16 << 20
CREATE_NO_WINDOW = 0x08000000


def make_job(mem):
    job = k32.CreateJobObjectW(None, None)
    info = _EXT()
    info.Basic.LimitFlags = 0x2000 | 0x100 | 0x8      # kill on close | process memory | active process limit
    info.Basic.ActiveProcessLimit = 16
    info.ProcessMemoryLimit = mem
    k32.SetInformationJobObject(job, 9, ctypes.byref(info), ctypes.sizeof(info))
    return job


def run_proc(cmd, cwd, env, timeout, mem=2 << 30):
    """Run cmd with stdin closed.  Returns dict(rc, timed_out, flood, out, err, secs); out/err are the first 64 KiB
    plus out_len/out_sha of everything."""
    t0 = time.time()
    p = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, creationflags=CREATE_NO_WINDOW)
    job = make_job(mem)
    k32.AssignProcessToJobObject(job, int(p._handle))
    box = {"flood": False}
    res = {}

    def reader(name, stream):
        h = hashlib.sha256()
        head = bytearray()
        n = 0
        while True:
            b = stream.read(65536)
            if not b:
                break
            h.update(b)
            n += len(b)
            if len(head) < 65536:
                head += b[:65536 - len(head)]
            if n > OUT_LIMIT:
                box["flood"] = True
                k32.TerminateJobObject(job, 1)
                break
        res[name] = (n, h.hexdigest(), bytes(head))

    th = [threading.Thread(target=reader, args=("o", p.stdout), daemon=True),
          threading.Thread(target=reader, args=("e", p.stderr), daemon=True)]
    for t in th:
        t.start()
    timed_out = False
    try:
        p.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
    k32.TerminateJobObject(job, 1)
    p.wait()
    for t in th:
        t.join(10)
    k32.CloseHandle(job)
    for s in (p.stdout, p.stderr):
        try:
            s.close()
        except Exception:
            pass
    o = res.get("o", (0, hashlib.sha256().hexdigest(), b""))
    e = res.get("e", (0, hashlib.sha256().hexdigest(), b""))
    return {"rc": p.returncode, "timed_out": timed_out or box["flood"], "flood": box["flood"],
            "out_len": o[0], "out_sha": o[1], "out": o[2], "err_len": e[0], "err": e[2],
            "secs": round(time.time() - t0, 2)}


def is_crash_rc(rc):
    return rc is None or (rc & 0xFFFFFFFF) >= 0x80000000


def rc_text(rc):
    u = rc & 0xFFFFFFFF
    names = {0xC0000005: "access violation", 0xC00000FD: "stack overflow", 0xC0000094: "integer divide by zero",
             0xC000001D: "illegal instruction", 0xC0000409: "stack buffer overrun", 0xC0000374: "heap corruption",
             0xC0000096: "privileged instruction", 0xC0000017: "no memory", 0xC000012D: "commit limit"}
    return "0x%08X%s" % (u, " (%s)" % names[u] if u in names else "")


def text(b):
    return b.decode("utf-8", "replace").replace("\r", "")


def clean_dir(d):
    if not os.path.isdir(d):
        return
    for n in os.listdir(d):
        p = os.path.join(d, n)
        try:
            if os.path.isdir(p):
                shutil.rmtree(p, ignore_errors=True)
            else:
                os.remove(p)
        except OSError:
            pass


# ---------------------------------------------------------------------------------------------------------------
# message normalisation (the de-duplication key)
# ---------------------------------------------------------------------------------------------------------------
LOCATED = re.compile(r"^(?P<file>.+?):(?P<line>\d+)(?::(?P<col>\d+))?: (?P<msg>\S.*)$")
# a trap or panic of the compiler's own code (NOT a located diagnostic such as "unreachable case")
TRAP = re.compile(r"(?im)^\s*(trap:.*|thread '.*' panicked.*|internal (?:compiler )?error.*|"
                  r".*\bindex out of range.*|.*field or method of None.*)$")


def norm_msg(s, wd=""):
    if wd:
        s = s.replace(wd, "")
    s = re.sub(r"[A-Za-z]:[\\/][^\s:]*\.(?:tg|py|exe)", "FILE", s)
    s = re.sub(r"\bp\.tg\b", "FILE", s)
    s = re.sub(r"`[^`]*`", "`X`", s)
    s = re.sub(r"'[^'\n]*'", "'X'", s)
    s = re.sub(r'"[^"\n]*"', '"S"', s)
    s = re.sub(r"(?<=name: )[\w.]+|(?<=function )[\w.]+|(?<=call of )[\w.]+|(?<=module )[\w.]+", "X", s)
    s = re.sub(r"U\+[0-9A-Fa-f]{1,6}", "U+X", s)
    s = re.sub(r"0x[0-9A-Fa-f]+", "0xN", s)
    s = re.sub(r"\d+", "N", s)
    return s.strip()[:110]


def first_located(out, err):
    for l in (text(out) + "\n" + text(err)).split("\n"):
        m = LOCATED.match(l.strip())
        if m:
            return m
    return None


def first_line(out, err):
    for l in (text(out) + "\n" + text(err)).split("\n"):
        if l.strip():
            return l.strip()
    return ""


REJECT_RE = re.compile(r"^error(?:\[(E\d+)\])?:")
LIMIT_WORDS = re.compile(r"(?i)depth|too deep|nest|limit|too many|too long|too large|overflow|exceed")


class Ctx:
    """tigrc / tigr / python paths, scratch dir, time limits; one work directory per thread."""

    def __init__(self, tigrc, tigr, python, scratch, compile_timeout=20, run_timeout=5, oracle_timeout=15):
        self.tigrc, self.tigr, self.python, self.scratch = tigrc, tigr, python, scratch
        self.compile_timeout, self.run_timeout, self.oracle_timeout = compile_timeout, run_timeout, oracle_timeout
        self.local = threading.local()
        self.lock = threading.Lock()
        self.nworker = 0
        self.nrun = 0                # evaluations (for statistics)
        os.makedirs(scratch, exist_ok=True)

    def worker(self):
        wd = getattr(self.local, "wd", None)
        if wd is None:
            with self.lock:
                self.nworker += 1
                k = self.nworker
            wd = os.path.join(self.scratch, "w%02d_%d" % (k, os.getpid()))
            os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
            self.local.wd = wd
            self.local.env = dict(os.environ, TMP=os.path.join(wd, "tmp"), TEMP=os.path.join(wd, "tmp"),
                                  PYTHONUTF8="1")
            self.local.seq = 0
        return self.local.wd, self.local.env


def _res(cls, key="", detail="", **kw):
    d = {"cls": cls, "key": key, "detail": detail}
    d.update(kw)
    return d


def _stdout_key(e, o):
    """Normalised symptom of a wrong output."""
    parts = []
    if e["rc"] != o["rc"]:
        parts.append("exit %s vs %s" % (e["rc"], o["rc"]))
    if e["out_sha"] != o["out_sha"]:
        parts.append("stdout differs")
    return "; ".join(parts)


def evaluate(ctx, data, mode="mutant", expect=None, stop_at=None):
    """Verdict of one input.  mode: "mutant" (oracle, CPython only when the oracle rejects), "grammar" (oracle and
    CPython both compared), "stress" (an expected stdout `expect` replaces the oracle when given).
    stop_at: a finding class of the compile stage; evaluation stops after the compile step (used by the reducer).
    Returns dict(cls, key, detail, ...)."""
    wd, env = ctx.worker()
    with ctx.lock:
        ctx.nrun += 1
    clean_dir(wd)
    os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
    src = os.path.join(wd, "p.tg")
    with open(src, "wb") as fh:
        fh.write(data)
    ctx.local.seq += 1
    bindir = os.path.join(wd + "_bin", "%d" % ctx.local.seq)
    shutil.rmtree(bindir, ignore_errors=True)
    os.makedirs(bindir, exist_ok=True)
    exe = os.path.join(bindir, "prog.exe")
    try:
        return _evaluate(ctx, wd, env, src, exe, data, mode, expect, stop_at)
    finally:
        for _ in range(3):
            shutil.rmtree(bindir, ignore_errors=True)
            if not os.path.exists(bindir):
                break
            time.sleep(0.2)


def _evaluate(ctx, wd, env, src, exe, data, mode, expect, stop_at):
    cmd = [ctx.tigrc, "p.tg", "-o", exe]
    c = run_proc(cmd, wd, env, ctx.compile_timeout, 3 << 30)
    retries = 0
    # tigrc sometimes cannot open its own output file for a moment (antivirus); a harness matter, retry
    while retries < 5 and b"cannot open file" in (c["out"] + c["err"]) and b"prog.exe" in (c["out"] + c["err"]):
        retries += 1
        time.sleep(0.3)
        c = run_proc(cmd, wd, env, ctx.compile_timeout, 3 << 30)
    both = c["out"] + b"\n" + c["err"]
    if c["timed_out"]:
        return _res("COMPILER-HANG", "compile exceeded %ss" % ctx.compile_timeout, "flood" if c["flood"] else "")
    if is_crash_rc(c["rc"]):
        return _res("COMPILER-CRASH", "exit " + rc_text(c["rc"]), first_line(c["out"], c["err"])[:200])
    tm = TRAP.search(text(both))
    if tm:
        return _res("COMPILER-CRASH", "trap: " + norm_msg(tm.group(1).strip(), wd), tm.group(1).strip()[:200])
    if c["rc"] != 0:
        m = first_located(c["out"], c["err"])
        if m is None:
            return _res("REJECT-NO-LOCATION", "exit %s: %s" % (c["rc"], norm_msg(first_line(c["out"], c["err"]), wd)),
                        first_line(c["out"], c["err"])[:200])
        return _res("REJECT", norm_msg(m.group("msg"), wd), "line %s: %s" % (m.group("line"), m.group("msg"))[:200])
    if not os.path.isfile(exe):
        return _res("REJECT-NO-LOCATION", "exit 0 but no output file", first_line(c["out"], c["err"])[:200])
    if stop_at in COMPILE_STAGE:
        return _res("SAME", "", "compiled")
    # ---- compiled: the oracle ----
    orc = None
    if not (mode == "stress" and expect is not None):
        orc = run_proc([ctx.tigr, "run"] + interpret_flag(ctx.tigr) + ["p.tg"], wd, env, ctx.oracle_timeout, 3 << 30)
        clean_files(wd, keep=("p.tg", "tmp"))
    e = run_proc([exe], wd, env, ctx.run_timeout, 2 << 30)
    clean_files(wd, keep=("p.tg", "tmp"))
    # ---- stress mode: the shape knows the answer ----
    if mode == "stress" and expect is not None:
        if e["timed_out"]:
            return _res("EXE-HANG", "ran past %ss" % ctx.run_timeout)
        if is_crash_rc(e["rc"]):
            return _res("EXE-CRASH", "exit " + rc_text(e["rc"]), text(e["err"])[:120])
        if e["rc"] == 0 and text(e["out"]).strip() == expect.strip():
            return _res("SAME")
        return _res("WRONG-OUTPUT", "exit %s; stdout %s" % (e["rc"], "differs from the expected value"),
                    "got %r expected %r" % (text(e["out"])[:80], expect[:80]))
    # ---- the oracle verdict ----
    if orc["timed_out"]:
        if e["timed_out"]:
            return _res("BOTH-HANG")
        return _res("ORACLE-TIMEOUT")
    if is_crash_rc(orc["rc"]):
        return _res("ORACLE-CRASH", "exit " + rc_text(orc["rc"]))
    first = first_line(orc["out"], orc["err"]) if orc["rc"] != 0 else ""
    errl = text(orc["err"]).strip().split("\n")[0] if orc["rc"] != 0 else ""
    m = REJECT_RE.match(errl) if errl else None
    if m:                                          # the oracle rejects the program
        key = norm_msg(errl, wd)
        py = cpython(ctx, wd, env, data)
        if (not e["timed_out"] and not is_crash_rc(e["rc"]) and e["rc"] == 0 and py is not None and py["rc"] == 0
                and not py["timed_out"] and text(py["out"]).replace("\r", "") == text(e["out"])):
            return _res("ORACLE-ONLY-REJECTS", key)
        if mode == "stress" and LIMIT_WORDS.search(errl):
            return _res("BEYOND-ORACLE", key)
        det = "oracle: %s; py: %s" % (errl[:120], "n/a" if py is None else ("exit %s" % py["rc"]))
        return _res("ACCEPTS-INVALID", key, det)
    # the oracle ran the program
    if e["timed_out"]:
        return _res("EXE-HANG", "ran past %ss" % ctx.run_timeout)
    if is_crash_rc(e["rc"]):
        return _res("EXE-CRASH", "exit " + rc_text(e["rc"]), "oracle exit %s" % orc["rc"])
    same = e["rc"] == orc["rc"] and e["out_sha"] == orc["out_sha"] and e["out_len"] == orc["out_len"]
    pyres = None
    if mode == "grammar":
        pyres = cpython(ctx, wd, env, data)
    if same:
        if pyres is not None and not pyres["timed_out"] and (pyres["rc"] != 0 or
                                                              text(pyres["out"]) != text(orc["out"])):
            return _res("ORACLE-WRONG", "tigrc and oracle agree, CPython differs",
                        "py exit %s" % pyres["rc"])
        return _res("SAME")
    if pyres is not None and pyres["rc"] == 0 and text(pyres["out"]) == text(e["out"]) and e["rc"] == 0:
        return _res("ORACLE-WRONG", "oracle differs from tigrc and CPython", "oracle exit %s" % orc["rc"])
    return _res("WRONG-OUTPUT", _stdout_key(e, orc),
                "tigrc exit %s %r | oracle exit %s %r" % (e["rc"], text(e["out"])[:60], orc["rc"], text(orc["out"])[:60]))


def clean_files(wd, keep=()):
    for n in os.listdir(wd):
        if n in keep:
            continue
        p = os.path.join(wd, n)
        try:
            if os.path.isdir(p):
                shutil.rmtree(p, ignore_errors=True)
            else:
                os.remove(p)
        except OSError:
            pass


def cpython(ctx, wd, env, data):
    """Run the input as a Python program (annotations not evaluated).  None if CPython is not configured."""
    if not ctx.python:
        return None
    pf = os.path.join(wd, "p_py.py")
    with open(pf, "wb") as fh:
        fh.write(b"from __future__ import annotations\n" + data)
    r = run_proc([ctx.python, "-I", "-X", "utf8", "p_py.py"], wd, env, 10, 1 << 30)
    clean_files(wd, keep=("p.tg", "tmp"))
    return r
