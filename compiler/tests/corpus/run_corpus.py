"""L5 corpus differential runner (ONO-0435).  Python 3.11, Windows only.

Runs every program of the corpus with the oracle (Rust-hosted `tigr run`) and with the native
self-hosted compiler (`tigrc <file> -o <exe>`, then the executable) and gives one verdict per program.

  python -I -X utf8 run_corpus.py manifest                    # rebuild manifest.jsonl
  python -I -X utf8 run_corpus.py run --tigrc T --tigr O      # live mode (oracle process per program)
  python -I -X utf8 run_corpus.py run --tigrc T --golden      # golden mode (no oracle process)
  python -I -X utf8 run_corpus.py run ... --write-golden      # live mode, also (re)write golden/*.jsonl
  python -I -X utf8 run_corpus.py record-python [--python PY]  # (re)record the CPython reference, golden/python.jsonl
  python -I -X utf8 run_corpus.py summary RESULTS.jsonl OUT.md
  python -I -X utf8 run_corpus.py compare A.jsonl B.jsonl     # same verdicts?

See README.md in this directory.
"""
import argparse, base64, collections, concurrent.futures as cf, ctypes, hashlib, json, os, re, shutil
import subprocess, sys, threading, time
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
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", "..", ".."))       # control-repo / worktree root
MANIFEST = os.path.join(HERE, "manifest.jsonl")
GOLDEN_DIR = os.path.join(HERE, "golden")
PY_GOLDEN = os.path.join(GOLDEN_DIR, "python.jsonl")      # ONO-0462: CPython 3.11 as a second, recorded oracle
BASELINE = os.path.join(HERE, "baseline_verdicts.json")
DEFAULT_PY = r"F:\Android_Build\python_3.11\python.exe"
RS_DIR = os.path.join(HERE, "rs")
CORPORA = ("rs", "lib", "stress")

VERDICTS = ("SAME", "REJECTED-BOTH", "TIGRC-REJECTS", "WRONG-OUTPUT", "TIGRC-ACCEPTS-ORACLE-REJECTS",
            "CRASH", "TIMEOUT", "ORACLE-CRASH", "SAME-PY", "WRONG-PY")
# not verdicts of a compared program: tooling states, counted and listed separately
EXTRA = ("SKIPPED", "NO-GOLDEN", "ORACLE-UNUSABLE")

# --------------------------------------------------------------------------------------------
# Windows job objects: kill the whole process tree on expiry, cap memory, no crash dialogs
# --------------------------------------------------------------------------------------------
k32 = ctypes.WinDLL("kernel32", use_last_error=True)
k32.CreateJobObjectW.restype = wt.HANDLE
k32.CreateJobObjectW.argtypes = [ctypes.c_void_p, wt.LPCWSTR]
k32.AssignProcessToJobObject.argtypes = [wt.HANDLE, wt.HANDLE]
k32.SetInformationJobObject.argtypes = [wt.HANDLE, ctypes.c_int, ctypes.c_void_p, wt.DWORD]
k32.TerminateJobObject.argtypes = [wt.HANDLE, wt.UINT]
k32.CloseHandle.argtypes = [wt.HANDLE]
k32.SetErrorMode.argtypes = [wt.UINT]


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


MEM_LIMIT = 4 << 30
OUT_LIMIT = 64 << 20          # a program printing more than this is killed and counted as a timeout
CREATE_NO_WINDOW = 0x08000000


def make_job():
    job = k32.CreateJobObjectW(None, None)
    info = _EXT()
    info.Basic.LimitFlags = 0x2000 | 0x100 | 0x8      # kill on close | process memory | active process limit
    info.Basic.ActiveProcessLimit = 16
    info.ProcessMemoryLimit = MEM_LIMIT
    k32.SetInformationJobObject(job, 9, ctypes.byref(info), ctypes.sizeof(info))
    return job


PROG_TOKEN = b"<PROG>"


def path_subs(*paths):
    """ONO-0474: byte patterns (the path as given, its slash variants, UTF-8) that run_proc replaces by PROG_TOKEN."""
    pats = set()
    for p in paths:
        for q in (p, p.replace("\\", "/"), p.replace("/", "\\")):
            pats.add(q.encode("utf-8"))
    return [(q, PROG_TOKEN) for q in sorted(pats, key=len, reverse=True)]


def run_proc(cmd, cwd, env, timeout, subs=None):
    """Run cmd with stdin closed; returns dict(rc, timed_out, out_len, out_sha, out_head, err_len, err_head, secs).
    subs: list of (bytes, bytes): replaced in stdout and stderr before hashing (ONO-0474, machine paths of the program)."""
    t0 = time.time()
    p = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, creationflags=CREATE_NO_WINDOW)
    job = make_job()
    k32.AssignProcessToJobObject(job, int(p._handle))
    box = {"flood": False}
    res = {}
    keep = max((len(a) for a, _ in subs), default=1) - 1 if subs else 0

    def reader(name, stream):
        h = hashlib.sha256()
        head = bytearray()
        n = 0
        carry = b""
        eof = False
        while not eof:
            b = stream.read(65536)
            eof = not b
            if subs:
                data = carry + b
                for pat, tok in subs:
                    data = data.replace(pat, tok)
                cut = len(data) if eof else max(len(data) - keep, 0)
                carry, b = data[cut:], data[:cut]
            if not b:
                continue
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
    k32.TerminateJobObject(job, 1)           # also reaps grandchildren that keep the pipes open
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
            "out_len": o[0], "out_sha": o[1], "out_head": o[2], "err_len": e[0], "err_head": e[2],
            "secs": round(time.time() - t0, 2)}


def is_crash_rc(rc):
    if rc is None:
        return True
    u = rc & 0xFFFFFFFF
    return u >= 0x80000000


def rc_text(rc):
    u = rc & 0xFFFFFFFF
    names = {0xC0000005: "access violation", 0xC00000FD: "stack overflow", 0xC0000094: "integer divide by zero",
             0xC000001D: "illegal instruction", 0xC0000409: "stack buffer overrun / fast fail",
             0xC0000374: "heap corruption", 0xC0000096: "privileged instruction", 0xC000013A: "ctrl-c"}
    return "0x%08X%s" % (u, " (%s)" % names[u] if u in names else "")


def text(b, n=300):
    return b.decode("utf-8", "replace").replace("\r", "")


# --------------------------------------------------------------------------------------------
# manifest
# --------------------------------------------------------------------------------------------
SKIP_PATTERNS = [
    ("ffi", re.compile(r"@extern|\bdll\s*=|@callback")),
    ("network", re.compile(r"\bnet\.|\bsocket\s*\(|\bwinsock\b|\bhttp\.|urllib|\bWSAStartup")),
    ("process", re.compile(r"\bos\.(system|exec|spawn|popen|kill)|\bsubprocess\b|\bprocess\.|\bspawn\s*\(|\bshell\s*\(")),
    ("path-outside", re.compile(r"[\"'][A-Za-z]:[\\/]|[\"']/(etc|tmp|usr|home|var|dev|proc)\b|[\"']\.\.[\\/]")),
]
# ONO-0459: programs whose output depends on an unseeded random number: the oracle itself prints
# something else on every run, so no compiler can be compared with it.
NONDETERMINISTIC = {
    "rs:builtins_ono0412__003": "prints an unseeded random.randint",
    "rs:modloader_imports__027": "prints an unseeded random.randint",
    "lib:tigr-uuid/smoke_test": "prints a random uuid4",
}
IMPORT_RE = re.compile(r"^\s*(?:from\s+([A-Za-z_][\w.]*)\s+import|import\s+([A-Za-z_][\w., ]*))", re.M)
ENTRY_RE = re.compile(r"^(?:main\s*\(|[A-Za-z_][\w.]*\s*\(.*\)\s*$|if\s+__name__\s*==|sys\.exit\s*\()", re.M)
DEF_RE = re.compile(r"^(def|class|import|from|if|elif|else|for|while|try|except|finally|with|return|assert|del|global|pass|break|continue|raise)\b")


def read_text(path):
    return open(path, "rb").read().decode("utf-8", "replace")


def skip_reason(path, seen=None, depth=0):
    """Why this program must not be run (touches network / FFI / paths outside its directory), or None.
    Local imports are followed."""
    seen = seen if seen is not None else set()
    if path in seen or depth > 6:
        return None
    seen.add(path)
    try:
        src = read_text(path)
    except OSError:
        return None
    body = re.sub(r"(?m)^\s*#.*$", "", re.sub(r'"""[\s\S]*?"""', "", src))
    for why, rx in SKIP_PATTERNS:
        m = rx.search(body)
        if m:
            return "%s: %s%s" % (why, m.group(0)[:40], " (in %s)" % os.path.basename(path) if depth else "")
    d = os.path.dirname(path)
    for m in IMPORT_RE.finditer(src):
        for name in [m.group(1)] if m.group(1) else [x.strip().split(" as ")[0] for x in m.group(2).split(",")]:
            for dd in [d] + lib_paths():
                f = os.path.join(dd, name.split(".")[0] + ".tg")
                if os.path.isfile(f):
                    r = skip_reason(f, seen, depth + 1)
                    if r:
                        return r
                    break
    return None


_LIBPATHS = []


def lib_paths():
    """Every library directory under .scratch/new-repos (module search path of the `lib` corpus)."""
    if not _LIBPATHS:
        nr = os.path.join(ROOT, ".scratch", "new-repos")
        for dp, dn, fn in os.walk(nr):
            dn[:] = sorted(d for d in dn if d not in ("out", "repros", "tigr-stress", ".import-hygiene", "__pycache__")
                           and not d.startswith("."))
            if dp != nr and any(f.endswith(".tg") for f in fn):
                _LIBPATHS.append(dp)
    return _LIBPATHS


def has_entry(src):
    """A program, not a module: a top-level call statement or `if __name__` at column 0,
    or a call statement nested (at any depth) inside a top-level if/elif/else/for/while/
    try/except/finally/with block -- those run at import time too, unlike a call nested
    in a top-level def/class body. (ONO-0488: a smoke test whose only top-level statements
    are `ok = True` / annotated assignments, with every `print(...)` indented under a
    trailing `if ok: ... else: ...`, used to be missed entirely and never entered the
    corpus.)"""
    skip_def_or_class_body = False
    for line in src.splitlines():
        if not line.strip() or line.lstrip()[0] == "#":
            continue
        if line[0] not in " \t":
            skip_def_or_class_body = False
            if line.startswith("if __name__"):
                return True
            if DEF_RE.match(line):
                if line.startswith("def ") or line.startswith("class "):
                    skip_def_or_class_body = True
                continue
            if re.match(r"[A-Za-z_][\w.]*\s*\(", line):
                return True
        elif not skip_def_or_class_body and re.match(r"[A-Za-z_][\w.]*\s*\(", line.lstrip()):
            return True
    return False


def rel(p):
    return os.path.relpath(p, ROOT).replace("\\", "/")


def sha_file(p):
    # Line endings depend on the checkout (core.autocrlf); hash the LF form so that the manifest and the
    # golden files are valid in every worktree.
    return hashlib.sha256(open(p, "rb").read().replace(b"\r\n", b"\n")).hexdigest()


def build_manifest():
    recs = []
    for f in sorted(os.listdir(RS_DIR)):
        if f.endswith(".tg"):
            p = os.path.join(RS_DIR, f)
            recs.append({"id": "rs:" + f[:-3], "corpus": "rs", "path": rel(p), "sha256": sha_file(p)})
    nr = os.path.join(ROOT, ".scratch", "new-repos")
    for dirpath, dirs, files in os.walk(nr):
        parts = os.path.relpath(dirpath, nr).split(os.sep)
        dirs[:] = sorted(d for d in dirs if d not in ("out", "repros", "tigr-stress", ".import-hygiene", "__pycache__")
                         and not d.startswith("."))
        for f in sorted(files):
            if not f.endswith(".tg"):
                continue
            p = os.path.join(dirpath, f)
            if not has_entry(read_text(p)):
                continue
            recs.append({"id": "lib:" + os.path.relpath(p, nr).replace("\\", "/")[:-3], "corpus": "lib",
                         "path": rel(p), "sha256": sha_file(p)})
    st = os.path.join(nr, "tigr-stress")
    for sub in ("tg", "deep/tg", "deep/plain_tg", "deep/probe"):
        d = os.path.join(st, *sub.split("/"))
        for f in sorted(os.listdir(d)):
            if f.endswith(".tg"):
                p = os.path.join(d, f)
                recs.append({"id": "stress:%s/%s" % (sub, f[:-3]), "corpus": "stress", "path": rel(p),
                             "sha256": sha_file(p)})
    for r in recs:
        r["skip"] = skip_reason(os.path.join(ROOT, *r["path"].split("/")))
        if not r["skip"] and r["id"] in NONDETERMINISTIC:
            r["skip"] = "nondeterministic: " + NONDETERMINISTIC[r["id"]]
    with open(MANIFEST, "w", encoding="utf-8", newline="\n") as fh:
        for r in recs:
            fh.write(json.dumps(r, ensure_ascii=False) + "\n")
    c = collections.Counter((r["corpus"], bool(r["skip"])) for r in recs)
    print("manifest: %d programs; %s" % (len(recs), dict(c)))


def load_manifest():
    return [json.loads(l) for l in open(MANIFEST, encoding="utf-8") if l.strip()]


# --------------------------------------------------------------------------------------------
# oracle and tigrc records
# --------------------------------------------------------------------------------------------
REJECT_RE = re.compile(r"^error(?:\[(E\d+)\])?:")


def oracle_record(r):
    err = text(r["err_head"])
    first = next((l for l in err.split("\n") if l.strip()), "")
    rec = {"exit": r["rc"], "stdout_sha256": r["out_sha"], "stdout_len": r["out_len"],
           "stdout_preview": text(r["out_head"][:200]), "stderr_first": first[:240], "secs": r["secs"]}
    if r["timed_out"]:
        rec["status"] = "timeout"
    elif is_crash_rc(r["rc"]):
        rec["status"] = "crash"
        rec["crash"] = rc_text(r["rc"])
    else:
        m = REJECT_RE.match(first) if r["rc"] != 0 else None
        if m:
            rec["status"] = "reject"
            rec["reject_code"] = m.group(1) or ""
        else:
            rec["status"] = "ran"
    return rec


def first_error_line(out, err):
    lines = [l for l in (text(out) + "\n" + text(err)).split("\n") if l.strip()]
    for l in lines:
        if re.match(r"^\S[^:]*:\d+(:\d+)?: ", l):
            return l.strip()[:300]
    for l in lines:
        if "error" in l.lower() or "not supported" in l.lower() or "unsupported" in l.lower():
            return l.strip()[:300]
    return lines[0].strip()[:300] if lines else ""


def clean_dir(d):
    for n in os.listdir(d):
        p = os.path.join(d, n)
        try:
            if os.path.isdir(p):
                shutil.rmtree(p, ignore_errors=True)
            else:
                os.remove(p)
        except OSError:
            pass


class Ctx:
    pass


def run_one(ctx, m):
    wd = ctx.local.__dict__.get("wd")
    if wd is None:
        with ctx.lock:
            ctx.nworker += 1
            k = ctx.nworker
        wd = os.path.join(ctx.scratch, "w%02d" % k)
        os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
        ctx.local.wd = wd
        ctx.local.env = dict(os.environ, TMP=os.path.join(wd, "tmp"), TEMP=os.path.join(wd, "tmp"))
    env = ctx.local.env
    src = os.path.join(ROOT, *m["path"].split("/"))
    out = {"id": m["id"], "corpus": m["corpus"], "path": m["path"]}
    if m.get("skip"):
        out.update(verdict="SKIPPED", detail=m["skip"])
        return out
    if sha_file(src) != m["sha256"]:
        out.update(verdict="NO-GOLDEN", detail="source differs from manifest (run `manifest`)")
        return out
    clean_dir(wd)
    os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
    # ---- oracle
    if ctx.golden:
        g = ctx.golden_map.get(m["id"])
        if g is None or g.get("src_sha256") != m["sha256"]:
            out.update(verdict="NO-GOLDEN", detail="no golden record for this source")
            return out
        orc = g["oracle"]
    else:
        oenv = dict(env, TIGR_PATH=os.pathsep.join(ctx.libpaths)) if m["corpus"] == "lib" else env
        orc = oracle_record(run_proc([ctx.tigr, "run"] + interpret_flag(ctx.tigr) + [src], wd, oenv, ctx.timeout))
        clean_dir(wd)
        os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
    out["oracle"] = dict(orc)
    out["oracle_record"] = orc                       # kept for --write-golden
    if orc["status"] == "timeout":
        out.update(verdict="TIMEOUT", detail="oracle timed out")
        return out
    if orc["status"] == "crash":
        out.update(verdict="ORACLE-CRASH", detail="oracle died: %s" % orc.get("crash", ""))
        return out
    # ---- tigrc
    # Each program gets its own directory for the executable: a prog.exe that has just run can stay
    # locked for seconds (antivirus scan, delayed handle close), and reusing the name made tigrc fail
    # with "cannot open file", which is the harness, not the compiler.
    ctx.local.seq = ctx.local.__dict__.get("seq", 0) + 1
    # The directory name carries the process id so that a leftover of an earlier run (still locked,
    # could not be deleted) is never reused.
    bindir = os.path.join(wd + "_bin", "%d_%06d" % (os.getpid(), ctx.local.seq))
    shutil.rmtree(bindir, ignore_errors=True)
    os.makedirs(bindir, exist_ok=True)
    exe = os.path.join(bindir, "prog.exe")
    # TIGRC_EXTRA_ARGS (for example "--backend=ssa") lets the same corpus be run through another back end.
    cmd = [ctx.tigrc] + os.environ.get("TIGRC_EXTRA_ARGS", "").split() + [os.path.basename(src), "-o", exe]
    if m["corpus"] == "lib":
        for d in ctx.libpaths:
            cmd += ["--path", d]
    c = run_proc(cmd, os.path.dirname(src), env, ctx.compile_timeout)
    # Even in a fresh directory tigrc sometimes cannot open its own output file (another process,
    # presumably the antivirus, holds the new file for a moment). Retry; a persistent failure is still
    # reported. Recorded as a compiler robustness follow-up.
    retries = 0
    while retries < 5 and b"cannot open file" in (c["out_head"] + c["err_head"]) and b"prog.exe" in (c["out_head"] + c["err_head"]):
        retries += 1
        time.sleep(0.3)
        c = run_proc(cmd, os.path.dirname(src), env, ctx.compile_timeout)
    if retries:
        out["compile_retries"] = retries
    out["compile_secs"] = c["secs"]
    if c["timed_out"]:
        out.update(verdict="TIMEOUT", detail="tigrc compile timed out after %ss" % ctx.compile_timeout)
        return out
    if is_crash_rc(c["rc"]):
        out.update(verdict="CRASH", detail="tigrc died: %s" % rc_text(c["rc"]),
                   tigrc_error=first_error_line(c["out_head"], c["err_head"]))
        return out
    compiled = c["rc"] == 0 and os.path.isfile(exe)
    if not compiled:
        msg = first_error_line(c["out_head"], c["err_head"])
        if orc["status"] == "reject":
            out.update(verdict="REJECTED-BOTH", detail=msg, oracle_code=orc.get("reject_code"))
        else:
            out.update(verdict="TIGRC-REJECTS", detail=msg)
        return _rm(exe, out)
    rejected = orc["status"] == "reject"
    ref = py_ref(ctx, m)                             # recorded CPython result, or None
    if rejected and ref is None:
        out.update(verdict="TIGRC-ACCEPTS-ORACLE-REJECTS", detail="oracle: " + orc.get("stderr_first", ""))
        return _rm(exe, out)
    # ---- run the executable
    clean_dir(wd)
    os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
    e = run_proc([exe], wd, env, ctx.timeout, path_subs(exe))   # ONO-0474: own path -> <PROG>
    out["exe"] = {"exit": e["rc"], "stdout_sha256": e["out_sha"], "stdout_len": e["out_len"],
                  "stdout_preview": text(e["out_head"][:200]), "stderr_first": text(e["err_head"])[:240].split("\n")[0],
                  "secs": e["secs"]}
    if rejected:
        out["python"] = ref
    if e["timed_out"]:
        if rejected:
            out.update(verdict="WRONG-PY", detail="executable ran past %ss%s; python: exit %s" % (ctx.timeout, " (output flood)" if e["flood"] else "", ref["exit"]))
        else:
            out.update(verdict="TIMEOUT", detail="executable ran past %ss%s" % (ctx.timeout, " (output flood)" if e["flood"] else ""))
    elif is_crash_rc(e["rc"]):
        if rejected:
            out.update(verdict="WRONG-PY", detail="executable died: %s; python: exit %s" % (rc_text(e["rc"]), ref["exit"]))
        else:
            out.update(verdict="CRASH", detail="executable died: %s; oracle: exit %s %s" % (
                rc_text(e["rc"]), orc["exit"], orc.get("stderr_first", "")[:80]))
    elif not rejected and same_result(e, orc):
        out["verdict"] = "SAME"
    elif ref is not None:
        # ONO-0462: the Rust oracle gave no usable answer (rejected, or tigrc differs from it): CPython decides.
        # A trap (exit 70) against a Python exception (exit 1) is a difference and is not normalised.
        out["python"] = ref
        if same_result(e, ref):
            out["verdict"] = "SAME-PY"
        else:
            why = []
            if e["rc"] != ref["exit"]:
                why.append("exit %s vs python %s" % (e["rc"], ref["exit"]))
            if e["out_sha"] != ref["stdout_sha256"] or e["out_len"] != ref["stdout_len"]:
                why.append("stdout %d bytes vs python %d" % (e["out_len"], ref["stdout_len"]))
            out.update(verdict="WRONG-PY", detail="; ".join(why))
    else:
        why = []
        if e["rc"] != orc["exit"]:
            why.append("exit %s vs oracle %s" % (e["rc"], orc["exit"]))
        if e["out_sha"] != orc["stdout_sha256"] or e["out_len"] != orc["stdout_len"]:
            why.append("stdout %d bytes vs oracle %d" % (e["out_len"], orc["stdout_len"]))
        out.update(verdict="WRONG-OUTPUT", detail="; ".join(why))
    return _rm(exe, out)


def same_result(e, ref):
    """e: run_proc result of the executable; ref: recorded oracle result (oracle or CPython)."""
    exit_ref = ref["exit"]
    return e["out_sha"] == ref["stdout_sha256"] and e["out_len"] == ref["stdout_len"] and e["rc"] == exit_ref


def py_ref(ctx, m):
    """The recorded CPython result of this program if it is usable (ran under CPython, source unchanged)."""
    g = ctx.py_map.get(m["id"])
    if g is None or g.get("src_sha256") != m["sha256"] or g["python"].get("status") != "ran":
        return None
    return g["python"]


def clean_dir_keep(d, keep):
    for n in os.listdir(d):
        p = os.path.join(d, n)
        if os.path.abspath(p) == os.path.abspath(keep):
            continue
        try:
            shutil.rmtree(p, ignore_errors=True) if os.path.isdir(p) else os.remove(p)
        except OSError:
            pass


def _rm(exe, out):
    shutil.rmtree(os.path.dirname(exe), ignore_errors=True)
    return out


def cmd_run(a):
    ctx = Ctx()
    ctx.tigrc = os.path.abspath(a.tigrc)
    ctx.tigr = os.path.abspath(a.tigr) if a.tigr else None
    ctx.golden = a.golden
    ctx.timeout, ctx.compile_timeout = a.timeout, a.compile_timeout
    ctx.local, ctx.lock, ctx.nworker = threading.local(), threading.Lock(), 0
    # module search path for the `lib` corpus: every library directory (TIGR_PATH for the oracle,
    # --path for tigrc), first match wins on both sides; the directory of the file always comes first
    ctx.libpaths = list(lib_paths())
    if not os.path.isfile(ctx.tigrc):
        sys.exit("tigrc not found: " + ctx.tigrc)
    if not a.golden and not (ctx.tigr and os.path.isfile(ctx.tigr)):
        sys.exit("live mode needs --tigr <tigr.exe> (or use --golden)")
    k32.SetErrorMode(0x0001 | 0x0002 | 0x8000)
    ctx.golden_map = {}
    if a.golden:
        for c in CORPORA:
            gp = os.path.join(GOLDEN_DIR, c + ".jsonl")
            if os.path.isfile(gp):
                for l in open(gp, encoding="utf-8"):
                    if l.strip():
                        g = json.loads(l)
                        ctx.golden_map[g["id"]] = g
    ctx.py_map = load_py_golden()
    scratch = os.path.abspath(a.scratch or os.path.join(ROOT, "repos", "tigr", ".scratch", "corpus", "work"))
    if os.path.isdir(scratch):
        shutil.rmtree(scratch, ignore_errors=True)
    os.makedirs(scratch, exist_ok=True)
    ctx.scratch = scratch
    progs = [m for m in load_manifest() if (not a.corpus or m["corpus"] in a.corpus.split(","))
             and (not a.filter or re.search(a.filter, m["id"]))]
    if a.limit:
        progs = progs[:a.limit]
    outdir = os.path.abspath(a.out or os.path.join(ROOT, "repos", "tigr", ".scratch", "corpus", "results"))
    os.makedirs(outdir, exist_ok=True)
    resp = os.path.join(outdir, "results.jsonl")
    tigrc_sha = sha_file(ctx.tigrc)
    tigr_sha = sha_file(ctx.tigr) if ctx.tigr else None
    t0 = time.time()
    results = []
    done = 0
    with cf.ThreadPoolExecutor(max_workers=a.workers) as ex:
        futs = {ex.submit(run_one, ctx, m): m for m in progs}
        for f in cf.as_completed(futs):
            m = futs[f]
            try:
                r = f.result()
            except Exception as e:  # tooling bug: never lose the program
                r = {"id": m["id"], "corpus": m["corpus"], "path": m["path"], "verdict": "NO-GOLDEN",
                     "detail": "runner exception: %r" % (e,)}
            results.append(r)
            done += 1
            if done % 100 == 0:
                print("  %d/%d  %.0fs" % (done, len(progs), time.time() - t0), flush=True)
    results.sort(key=lambda r: r["id"])
    meta = {"meta": True, "mode": "golden" if a.golden else "live", "tigrc": ctx.tigrc, "tigrc_sha256": tigrc_sha,
            "tigrc_bytes": os.path.getsize(ctx.tigrc), "oracle": ctx.tigr, "oracle_sha256": tigr_sha,
            "programs": len(progs), "workers": a.workers, "timeout": a.timeout, "wall_secs": round(time.time() - t0, 1)}
    with open(resp, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(json.dumps(meta) + "\n")
        for r in results:
            r2 = {k: v for k, v in r.items() if k != "oracle_record"}
            fh.write(json.dumps(r2, ensure_ascii=False) + "\n")
    if a.write_golden:
        if a.golden or a.corpus or a.filter or a.limit:
            sys.exit("--write-golden needs a full live run (no --golden/--corpus/--filter/--limit)")
        os.makedirs(GOLDEN_DIR, exist_ok=True)
        by = collections.defaultdict(list)
        for r in results:
            if "oracle_record" in r:
                by[r["corpus"]].append({"id": r["id"], "src_sha256": next(m["sha256"] for m in progs if m["id"] == r["id"]),
                                        "oracle_sha256": tigr_sha, "oracle": r["oracle_record"]})
        for c, recs in by.items():
            with open(os.path.join(GOLDEN_DIR, c + ".jsonl"), "w", encoding="utf-8", newline="\n") as fh:
                for g in sorted(recs, key=lambda x: x["id"]):
                    fh.write(json.dumps(g, ensure_ascii=False) + "\n")
        print("golden files written:", {c: len(v) for c, v in by.items()})
    shutil.rmtree(scratch, ignore_errors=True)       # executables are gone, drop the scratch tree too
    cnt = collections.Counter((r["corpus"], r["verdict"]) for r in results)
    print("done: %d programs in %.0fs -> %s" % (len(results), time.time() - t0, resp))
    for c in CORPORA:
        row = {v: cnt[(c, v)] for v in VERDICTS + EXTRA if cnt[(c, v)]}
        if row:
            print("  %-7s %s" % (c, row))


# --------------------------------------------------------------------------------------------
# CPython as a second oracle (ONO-0462)
# --------------------------------------------------------------------------------------------
def load_py_golden():
    m = {}
    if os.path.isfile(PY_GOLDEN):
        for l in open(PY_GOLDEN, encoding="utf-8"):
            if l.strip():
                g = json.loads(l)
                m[g["id"]] = g
    return m


# CPython runs the file as __main__; stdout/stderr are switched to LF so that the bytes equal what tigrc prints.
PY_RUNNER = ("import sys, runpy; sys.stdout.reconfigure(newline='\\n'); sys.stderr.reconfigure(newline='\\n'); "
             "p = sys.argv[1]; sys.argv = [p]; runpy.run_path(p, run_name='__main__')")
# ONO-0474: second attempt for a program that ended with RecursionError (CPython's default limit is 1000 frames, the
# owner's compiler has no such limit): the same program in a thread with the largest stack Windows CPython accepts (255 MiB) and a very high recursion limit.
# Only these programs are re-run, so every other record is what the first attempt gave.
PY_RUNNER_DEEP = ("import sys, runpy, threading, traceback; sys.stdout.reconfigure(newline='\\n'); sys.stderr.reconfigure(newline='\\n'); "
                  "p = sys.argv[1]; sys.argv = [p]; code = [0]\n"
                  "def main():\n"
                  "    try:\n"
                  "        runpy.run_path(p, run_name='__main__')\n"
                  "    except SystemExit as e:\n"
                  "        c = e.code\n"
                  "        if c is None: code[0] = 0\n"
                  "        elif isinstance(c, int): code[0] = c\n"
                  "        else: sys.stderr.write(str(c) + '\\n'); code[0] = 1\n"
                  "    except BaseException:\n"
                  "        traceback.print_exc(); code[0] = 1\n"
                  "sys.setrecursionlimit(50000000); threading.stack_size(255 * 1024 * 1024)\n"
                  "t = threading.Thread(target=main); t.start(); t.join()\n"
                  "sys.stdout.flush(); sys.stderr.flush(); sys.exit(code[0])")# exceptions that mean "this is not Python (or uses a Tigr-only module)": the program has no CPython reference
NOT_PYTHON_RE = re.compile(r"^(SyntaxError|IndentationError|TabError|NameError|ImportError|ModuleNotFoundError)\b")


def py_record(r):
    err = text(r["err_head"])
    lines = [l for l in err.split("\n") if l.strip()]
    last = lines[-1] if lines else ""
    rec = {"exit": r["rc"], "stdout_sha256": r["out_sha"], "stdout_len": r["out_len"],
           "stdout_preview": text(r["out_head"][:200]), "stderr_first": last[:240], "secs": r["secs"]}
    mm = NOT_PYTHON_RE.match(last) if r["rc"] != 0 else None
    if r["timed_out"]:
        rec["status"] = "timeout"
        rec["reason"] = "timeout or output flood"
    elif is_crash_rc(r["rc"]):
        rec["status"] = "not-python"
        rec["reason"] = "interpreter died: " + rc_text(r["rc"])
    elif mm:
        rec["status"] = "not-python"
        rec["reason"] = mm.group(1)
    else:
        rec["status"] = "ran"
    return rec


def cmd_record_python(a):
    py = os.path.abspath(a.python)
    ver = subprocess.run([py, "-I", "-c", "import sys; print(sys.version.split()[0])"], capture_output=True, text=True).stdout.strip()
    if not ver.startswith("3.11"):
        sys.exit("CPython 3.11 expected, got %r" % ver)
    base = json.load(open(BASELINE, encoding="utf-8"))
    oracle = {}
    for c in CORPORA:
        gp = os.path.join(GOLDEN_DIR, c + ".jsonl")
        if os.path.isfile(gp):
            for l in open(gp, encoding="utf-8"):
                if l.strip():
                    g = json.loads(l)
                    oracle[g["id"]] = g
    progs = []
    for m in load_manifest():
        if m.get("skip"):
            continue
        g = oracle.get(m["id"])
        if g is None or g["src_sha256"] != m["sha256"]:
            continue
        if g["oracle"]["status"] == "reject" or base.get(m["id"]) in ("WRONG-OUTPUT", "WRONG-PY", "SAME-PY"):   # the baseline holds the CPython verdicts of the earlier recording
            if not a.filter or re.search(a.filter, m["id"]):
                progs.append(m)
    k32.SetErrorMode(0x0001 | 0x0002 | 0x8000)
    scratch = os.path.abspath(a.scratch or os.path.join(ROOT, "repos", "tigr", ".scratch", "corpus", "pywork"))
    shutil.rmtree(scratch, ignore_errors=True)
    os.makedirs(scratch, exist_ok=True)
    libpaths = list(lib_paths())
    local, lock, counter = threading.local(), threading.Lock(), [0]

    def one(m):
        wd = getattr(local, "wd", None)
        if wd is None:
            with lock:
                counter[0] += 1
                k = counter[0]
            wd = os.path.join(scratch, "w%02d" % k)
            os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
            local.wd = wd
            local.env = dict(os.environ, TMP=os.path.join(wd, "tmp"), TEMP=os.path.join(wd, "tmp"), PYTHONHASHSEED="0")
        clean_dir(wd)
        os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
        src = os.path.join(ROOT, *m["path"].split("/"))
        subs = path_subs(src)                        # ONO-0474: the program's own path -> <PROG>
        r = run_proc([py, "-I", "-X", "utf8", "-c", PY_RUNNER, src], wd, local.env, a.timeout, subs)
        deep = False
        tail = [l for l in text(r["err_head"]).split("\n") if l.strip()][-1:]
        if r["rc"] == 1 and tail and tail[0].startswith("RecursionError"):
            clean_dir(wd)
            os.makedirs(os.path.join(wd, "tmp"), exist_ok=True)
            r = run_proc([py, "-I", "-X", "utf8", "-c", PY_RUNNER_DEEP, src], wd, local.env, a.timeout, subs)
            deep = True
        clean_dir(wd)
        rec = py_record(r)
        if deep:
            rec["deep"] = True                       # recorded with the raised recursion limit
        return {"id": m["id"], "src_sha256": m["sha256"], "python_version": ver, "python": rec}

    recs = []
    with cf.ThreadPoolExecutor(max_workers=a.workers) as ex:
        for r in ex.map(one, progs):
            recs.append(r)
    recs.sort(key=lambda x: x["id"])
    with open(PY_GOLDEN, "w", encoding="utf-8", newline="\n") as fh:
        for g in recs:
            fh.write(json.dumps(g, ensure_ascii=False) + "\n")
    shutil.rmtree(scratch, ignore_errors=True)
    cnt = collections.Counter(g["python"]["status"] for g in recs)
    why = collections.Counter(g["python"].get("reason", "") for g in recs if g["python"]["status"] != "ran")
    print("recorded %d programs: %s; not-ran reasons: %s" % (len(recs), dict(cnt), dict(why)))


# --------------------------------------------------------------------------------------------
# summary and compare
# --------------------------------------------------------------------------------------------
def load_results(p):
    meta, rows = None, []
    for l in open(p, encoding="utf-8"):
        if not l.strip():
            continue
        d = json.loads(l)
        if d.get("meta"):
            meta = d
        else:
            rows.append(d)
    return meta, rows


def strip_loc(msg):
    return re.sub(r"^.*?\.tg:\d+(:\d+)?:\s*", "", msg)


def norm_msg(msg):
    m = strip_loc(msg)
    m = re.sub(r"`[^`]*`", "`X`", m)
    m = re.sub(r"'[^']*'", "'X'", m)
    m = re.sub(r"\"[^\"]*\"", "\"X\"", m)
    m = re.sub(r"\b\d+\b", "N", m)
    return m.strip()


def cmd_summary(a):
    meta, rows = load_results(a.results)
    L = []
    w = L.append
    w("# L5 corpus run (ONO-0435)")
    w("")
    w("Generated by `run_corpus.py summary`. Compiler under test: `%s` (%d bytes, sha256 `%s`). Oracle: `tigr.exe` sha256 `%s`"
      % (os.path.basename(meta["tigrc"]), meta["tigrc_bytes"], meta["tigrc_sha256"][:16], (meta.get("oracle_sha256") or "golden")[:16]))
    w("(mode `%s`, %d programs, %d workers, limit %ss per process, wall time %.0f s)." % (
        meta["mode"], meta["programs"], meta["workers"], meta["timeout"], meta["wall_secs"]))
    w("")
    w("## Verdicts per corpus")
    w("")
    cols = [v for v in VERDICTS + EXTRA if any(r["verdict"] == v for r in rows)]
    w("| corpus | total | " + " | ".join(cols) + " |")
    w("|---|---:|" + "---:|" * len(cols))
    cnt = collections.Counter((r["corpus"], r["verdict"]) for r in rows)
    for c in list(CORPORA) + ["all"]:
        sel = [r for r in rows if c == "all" or r["corpus"] == c]
        if not sel:
            continue
        w("| %s | %d | " % (c, len(sel)) + " | ".join(str(sum(1 for r in sel if r["verdict"] == v)) for v in cols) + " |")
    w("")
    w("Corpora: `rs` = programs embedded in the Rust compiler's CLI tests (`crates/tigr_cli/tests/*.rs`, extracted by `extract_rs.py`); "
      "`lib` = programs with an entry point under `.scratch/new-repos` (libraries and their tests); `stress` = `tigr-stress/tg` and `deep`.")
    w("SKIPPED programs are not run (FFI, network, process or paths outside the work directory); counted by reason at the end (each one with its reason in `manifest.jsonl`).")
    w("")
    rej = [r for r in rows if r["verdict"] == "TIGRC-REJECTS"]
    w("## TIGRC-REJECTS: the compiler's to-do list (%d programs)" % len(rej))
    w("")
    groups = collections.defaultdict(list)
    for r in rej:
        groups[norm_msg(r.get("detail", ""))].append(r)
    w("| count | message (names and numbers normalised) | example |")
    w("|---:|---|---|")
    for k, v in sorted(groups.items(), key=lambda kv: (-len(kv[1]), kv[0])):
        ex = v[0]
        w("| %d | %s | `%s`: %s |" % (len(v), k.replace("|", "\\|") or "(no message)", ex["id"], ex.get("detail", "").replace("|", "\\|")))
    w("")
    w("### Top 40 messages with the names kept (digits normalised)")
    w("")
    w("| count | message | example program |")
    w("|---:|---|---|")
    raw = collections.defaultdict(list)
    for r in rej:
        raw[re.sub(r"\b\d+\b", "N", strip_loc(r.get("detail", "")))].append(r)
    for k, v in sorted(raw.items(), key=lambda kv: (-len(kv[1]), kv[0]))[:40]:
        w("| %d | %s | `%s` |" % (len(v), k.replace("|", "\\|"), v[0]["id"]))
    w("")
    for v in ("WRONG-OUTPUT", "WRONG-PY", "CRASH", "TIMEOUT", "ORACLE-CRASH", "TIGRC-ACCEPTS-ORACLE-REJECTS"):
        sel = [r for r in rows if r["verdict"] == v]
        w("## %s (%d)" % (v, len(sel)))
        w("")
        if not sel:
            w("None.")
            w("")
            continue
        if v == "TIGRC-ACCEPTS-ORACLE-REJECTS":
            g2 = collections.defaultdict(list)
            for r in sel:
                g2[norm_msg(r.get("detail", "").replace("oracle: ", ""))].append(r)
            w("tigrc compiles these although the Rust-hosted compiler rejects them (a gap in tigrc's checking, or a language limit the oracle imposes), grouped by the oracle's error:")
            w("")
            w("| count | oracle error (names and numbers normalised) | example |")
            w("|---:|---|---|")
            for k, x in sorted(g2.items(), key=lambda kv: (-len(kv[1]), kv[0])):
                w("| %d | %s | `%s` |" % (len(x), k.replace("|", "\\|"), x[0]["id"]))
            w("")
            continue
        if v == "CRASH":
            g3 = collections.defaultdict(list)
            for r in sel:
                g3[re.sub(r"; oracle:.*", "", r.get("detail", ""))].append(r)
            w("By kind: " + "; ".join("%s x%d" % (k, len(x)) for k, x in sorted(g3.items(), key=lambda kv: -len(kv[1]))))
            w("")
        for r in sel:
            line = "- `%s`: %s" % (r["id"], r.get("detail", ""))
            if v == "WRONG-OUTPUT" and "exe" in r:
                line += " | oracle `%s` | exe `%s`" % (
                    (r["oracle"].get("stdout_preview") or r["oracle"].get("stderr_first", ""))[:50].replace("\n", "\\n"),
                    (r["exe"].get("stdout_preview") or r["exe"].get("stderr_first", ""))[:50].replace("\n", "\\n"))
            w(line)
        w("")
    rb = [r for r in rows if r["verdict"] == "REJECTED-BOTH"]
    w("## REJECTED-BOTH (%d)" % len(rb))
    w("")
    codes = collections.Counter(r.get("oracle_code") or "-" for r in rb)
    w("Oracle error codes: " + ", ".join("%s x%d" % (k, n) for k, n in codes.most_common()))
    w("")
    sk = [r for r in rows if r["verdict"] == "SKIPPED"]
    if sk:
        w("## SKIPPED (%d) by reason" % len(sk))
        w("")
        why = collections.Counter(r["detail"].split(":")[0] for r in sk)
        for k, n in why.most_common():
            w("- %s: %d" % (k, n))
        w("")
        w("Listing: `results.jsonl` (verdict SKIPPED) or `manifest.jsonl` (field `skip`).")
        w("")
    nd = [r for r in rows if r["verdict"] in ("NO-GOLDEN",)]
    if nd:
        w("## NO-GOLDEN (%d)" % len(nd))
        for r in nd[:50]:
            w("- `%s`: %s" % (r["id"], r.get("detail", "")))
        w("")
    open(a.out, "w", encoding="utf-8", newline="\n").write("\n".join(L) + "\n")
    print("wrote", a.out)


def cmd_compare(a):
    _, A = load_results(a.a)
    _, B = load_results(a.b)
    da = {r["id"]: r for r in A}
    db = {r["id"]: r for r in B}
    diff = [(i, da[i]["verdict"], db.get(i, {}).get("verdict")) for i in sorted(da) if da[i]["verdict"] != db.get(i, {}).get("verdict")]
    ids = set(da) ^ set(db)
    print("programs: %d vs %d; differing verdicts: %d; ids in one only: %d" % (len(da), len(db), len(diff), len(ids)))
    for d in diff[:50]:
        print("  ", d)
    sys.exit(1 if diff or ids else 0)


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest="cmd", required=True)
    sp.add_parser("manifest")
    r = sp.add_parser("run")
    r.add_argument("--tigrc", required=True)
    r.add_argument("--tigr")
    r.add_argument("--golden", action="store_true")
    r.add_argument("--write-golden", action="store_true")
    r.add_argument("--workers", type=int, default=12)
    r.add_argument("--timeout", type=float, default=20)
    r.add_argument("--compile-timeout", type=float, default=60)
    r.add_argument("--corpus")
    r.add_argument("--filter")
    r.add_argument("--limit", type=int)
    r.add_argument("--out")
    r.add_argument("--scratch")
    p = sp.add_parser("record-python")
    p.add_argument("--python", default=DEFAULT_PY)
    p.add_argument("--workers", type=int, default=8)
    p.add_argument("--timeout", type=float, default=20)
    p.add_argument("--filter")
    p.add_argument("--scratch")
    s = sp.add_parser("summary")
    s.add_argument("results")
    s.add_argument("out")
    c = sp.add_parser("compare")
    c.add_argument("a")
    c.add_argument("b")
    a = ap.parse_args()
    {"manifest": lambda _: build_manifest(), "run": cmd_run, "record-python": cmd_record_python, "summary": cmd_summary, "compare": cmd_compare}[a.cmd](a)


if __name__ == "__main__":
    main()
