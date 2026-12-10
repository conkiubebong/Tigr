"""Fuzz runner for the self-hosted Tigr compiler (ONO-0436, L8 robustness).  Python 3.11, Windows only.

  python -I -X utf8 fuzz.py run  --tigrc T --tigr O --kind mutation|grammar|stress|all --seed 1 --count 2000
                                 [--workers 8] [--out DIR] [--no-reduce] [--known known.txt] [--max-src BYTES]
  python -I -X utf8 fuzz.py seeds --tigrc T --tigr O          # rewrite seeds.txt (mutation seeds that compile and run)
  python -I -X utf8 fuzz.py reduce --tigrc T --tigr O FILE --cls CLASS --key KEY [--mode mutant|grammar]
  python -I -X utf8 fuzz.py publish --out DIR                 # copy DIR/findings into tests/fuzz/findings, update index

Verdict classes: see README.md.  Exit code of `run`: 0 unless --known is given and a finding is not listed in it.
"""
import argparse, collections, concurrent.futures as cf, hashlib, json, os, re, shutil, sys, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import fuzzlib as fl                      # noqa: E402
import gen_mutate, gen_grammar, gen_stress  # noqa: E402

PY311 = r"F:\Android_Build\python_3.11\python.exe"
FINDINGS = os.path.join(HERE, "findings")
SIDE = {"WRONG-OUTPUT": "tigrc", "ACCEPTS-INVALID": "tigrc", "COMPILER-CRASH": "tigrc", "COMPILER-HANG": "tigrc",
        "EXE-CRASH": "tigrc", "EXE-HANG": "tigrc", "REJECT-NO-LOCATION": "tigrc", "ORACLE-WRONG": "oracle"}


def slug(cls, key):
    return "%s_%s" % (cls.lower().replace("-", "_"), hashlib.sha1(key.encode()).hexdigest()[:8])


# ---------------------------------------------------------------------------------------------------------------
# reduction (delta debugging, bytes level: lines first, then tokens)
# ---------------------------------------------------------------------------------------------------------------
def ddmin(items, test, deadline, budget, joiner):
    """Classic ddmin: remove chunks while test(joined) stays true.  items: list of bytes."""
    n = 2
    calls = [0]

    def t(cand):
        if time.time() > deadline or calls[0] >= budget:
            return False
        calls[0] += 1
        return test(joiner(cand))

    while len(items) >= 2 and time.time() < deadline and calls[0] < budget:
        size = max(1, len(items) // n)
        reduced = False
        for start in range(0, len(items), size):
            comp = items[:start] + items[start + size:]
            if comp and t(comp):
                items = comp
                n = max(n - 1, 2)
                reduced = True
                break
        if not reduced:
            if size == 1:
                break
            n = min(len(items), n * 2)
    return items


def reduce_input(ctx, data, cls, key, mode, budget=350, seconds=240):
    def test(b):
        r = fl.evaluate(ctx, b, mode, stop_at=cls if cls in fl.COMPILE_STAGE else None)
        return r["cls"] == cls and r["key"] == key

    if not test(data):
        return data, False                       # not reproducible any more
    deadline = time.time() + seconds
    lines = data.split(b"\n")
    lines = ddmin(lines, test, deadline, budget, lambda c: b"\n".join(c))
    cur = b"\n".join(lines)
    ts = gen_mutate.toks(cur)
    ts = ddmin(ts, test, deadline, budget, lambda c: b"".join(c))
    cur = b"".join(ts)
    # drop a trailing run of blank lines / trailing whitespace if the class survives
    for cand in (cur.rstrip() + b"\n", cur.rstrip()):
        if cand != cur and test(cand):
            cur = cand
            break
    return cur, True


# ---------------------------------------------------------------------------------------------------------------
# campaign
# ---------------------------------------------------------------------------------------------------------------
class Campaign:
    def __init__(self, a):
        self.a = a
        self.out = os.path.abspath(a.out)
        os.makedirs(self.out, exist_ok=True)
        py = a.python or (PY311 if os.path.isfile(PY311) else sys.executable)
        self.ctx = fl.Ctx(os.path.abspath(a.tigrc), os.path.abspath(a.tigr), py, os.path.join(self.out, "work"),
                          a.compile_timeout, a.run_timeout, a.oracle_timeout)
        self.counts = collections.Counter()                        # class -> n
        self.keys = {}                                              # (cls, key) -> dict(count, hits[], kind)
        self.lock = threading.Lock()
        self.done = 0
        self.t0 = time.time()
        self.fh = {}
        os.makedirs(os.path.join(self.out, "raw"), exist_ok=True)

    def log(self, kind, rec):
        with self.lock:
            f = self.fh.get(kind)
            if f is None:
                f = self.fh[kind] = open(os.path.join(self.out, "results_%s.jsonl" % kind), "a", encoding="utf-8")
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            f.flush()

    def record(self, kind, name, data, r, mode, extra=None):
        with self.lock:
            self.counts[r["cls"]] += 1
            self.done += 1
            if self.done % 500 == 0:
                print("  %d done, %.0fs, %s" % (self.done, time.time() - self.t0, dict(self.counts)), flush=True)
            hit = None
            if r["cls"] in fl.FINDING:
                k = (r["cls"], r["key"])
                hit = self.keys.setdefault(k, {"count": 0, "hits": [], "kind": kind, "mode": mode})
                hit["count"] += 1
                if len(hit["hits"]) < 4:
                    d = os.path.join(self.out, "raw", r["cls"])
                    os.makedirs(d, exist_ok=True)
                    p = os.path.join(d, name + ".tg")
                    with open(p, "wb") as fh:
                        fh.write(data)
                    hit["hits"].append({"name": name, "path": p, "size": len(data), "extra": extra})
        rec = {"name": name, "cls": r["cls"], "key": r["key"], "detail": r["detail"]}
        if extra:
            rec["extra"] = extra
        self.log(kind, rec)

    def map(self, kind, jobs, mode):
        """jobs: iterator of (name, data, expect, extra). Runs them on the thread pool with a bounded window."""
        a = self.a
        results = {}
        with cf.ThreadPoolExecutor(a.workers) as ex:
            pending = {}
            it = iter(jobs)
            exhausted = False
            while pending or not exhausted:
                while not exhausted and len(pending) < a.workers * 3:
                    try:
                        name, data, expect, extra = next(it)
                    except StopIteration:
                        exhausted = True
                        break
                    fut = ex.submit(fl.evaluate, self.ctx, data, mode, expect)
                    pending[fut] = (name, data, extra)
                if not pending:
                    break
                done, _ = cf.wait(list(pending), return_when=cf.FIRST_COMPLETED)
                for fut in done:
                    name, data, extra = pending.pop(fut)
                    try:
                        r = fut.result()
                    except Exception as e:                      # harness bug: say so, never hide it
                        r = {"cls": "HARNESS-ERROR", "key": repr(e)[:100], "detail": ""}
                    self.record(kind, name, data, r, mode, extra)
                    results[name] = r
        return results

    # ---- kinds ---------------------------------------------------------------------------------------------
    def run_mutation(self):
        a = self.a
        print("mutation: seed %d, %d inputs from %d seed programs" % (a.seed, a.count, len(gen_mutate.seeds())), flush=True)

        def jobs():
            for i in range(a.start, a.start + a.count):
                name, b, d = gen_mutate.generate(a.seed, i)
                yield name, b, None, d
        self.map("mutation", jobs(), "mutant")

    def run_grammar(self):
        a = self.a
        n = a.gcount if a.gcount is not None else a.count
        print("grammar: seed %d, %d programs" % (a.seed, n), flush=True)

        def jobs():
            for i in range(a.start, a.start + n):
                name, b, d = gen_grammar.generate(a.seed, i)
                yield name, b, None, d
        self.map("grammar", jobs(), "grammar")

    def run_stress(self):
        a = self.a
        shapes = [s for s in gen_stress.SHAPES if not a.shapes or s in a.shapes.split(",")]
        print("stress: %d shapes" % len(shapes), flush=True)
        table = {}

        def jobs():
            for s in shapes:
                pts = []
                for n in gen_stress.SHAPES[s][1]:            # ascending; the source grows with n
                    src, exp = gen_stress.build(s, n)
                    if src is None or len(src) > a.max_src:
                        break
                    pts.append((n, src, exp))
                if a.scount and a.scount < len(pts):          # evenly spaced, always the first and the last
                    idx = sorted(set(round(i * (len(pts) - 1) / (a.scount - 1)) for i in range(a.scount))) if a.scount > 1 else [len(pts) - 1]
                    pts = [pts[i] for i in idx]
                for n, src, exp in pts:
                    yield "stress_%s_%d" % (s, n), src.encode("utf-8"), exp, {"shape": s, "n": n}
        res = self.map("stress", jobs(), "stress")
        table = self.thresholds(shapes, res)
        return table

    def thresholds(self, shapes, res):
        """per shape the largest n that is SAME below the first failure, then bisect (shapes in parallel)"""
        table = {}

        def one(s):
            pts = sorted((int(k.rsplit("_", 1)[1]), v) for k, v in res.items()
                         if re.fullmatch(r"stress_%s_\d+" % re.escape(s), k))
            return s, self.threshold(s, pts)
        with cf.ThreadPoolExecutor(self.a.workers) as ex:
            for s, t in ex.map(one, shapes):
                table[s] = t
        with open(os.path.join(self.out, "stress_thresholds.json"), "w", encoding="utf-8") as fh:
            json.dump(table, fh, indent=1)
        print("\nstress thresholds (largest n verified SAME / first n that is not SAME):")
        for s, t in table.items():
            print("  %-24s ok<=%-9s first-not-same=%-9s %s" % (s, t.get("max_ok"), t.get("first_bad"), t.get("what", "")))
        return table

    def threshold(self, shape, pts):
        ok = None
        bad = None
        for n, r in pts:
            if r["cls"] == "SAME":
                if bad is None:
                    ok = n
            elif bad is None:
                bad = (n, r)
        if bad is None:
            return {"max_ok": ok, "first_bad": None, "what": "no cliff up to n=%s" % (pts[-1][0] if pts else None)}
        lo, hi = ok if ok is not None else 0, bad[0]
        hr = bad[1]
        a = self.a
        steps = 0
        while hi - lo > 1 and steps < 14:
            mid = (lo + hi) // 2
            src, exp = gen_stress.build(shape, mid)
            if src is None:
                break
            r = fl.evaluate(self.ctx, src.encode("utf-8"), "stress", exp)
            steps += 1
            if r["cls"] == "SAME":
                lo = mid
            else:
                hi, hr = mid, r
        return {"max_ok": lo or None, "first_bad": hi, "what": "%s: %s" % (hr["cls"], hr["key"])}

    # ---- reduction ---------------------------------------------------------------------------------------
    def reduce_all(self):
        todo = []
        for (cls, key), v in self.keys.items():
            todo.append((cls, key, v))
        print("reducing %d distinct findings ..." % len(todo), flush=True)
        outdir = os.path.join(self.out, "findings")
        index = []

        def one(item):
            cls, key, v = item
            # smallest kept input
            hit = min(v["hits"], key=lambda h: h["size"])
            data = open(hit["path"], "rb").read()
            if v["kind"] == "stress":
                return item, hit, data, False
            budget = 60 if cls == "COMPILER-HANG" else 350
            red, ok = reduce_input(self.ctx, data, cls, key, v["mode"], budget=budget)
            return item, hit, red, ok
        with cf.ThreadPoolExecutor(self.a.workers) as ex:
            for item, hit, red, ok in ex.map(one, todo):
                cls, key, v = item
                d = os.path.join(outdir, cls)
                os.makedirs(d, exist_ok=True)
                fn = slug(cls, key) + ".tg"
                with open(os.path.join(d, fn), "wb") as fh:
                    fh.write(red)
                index.append({"cls": cls, "key": key, "file": "%s/%s" % (cls, fn), "count": v["count"],
                              "seed": self.a.seed, "name": hit["name"], "kind": v["kind"], "mode": v["mode"],
                              "reduced": ok, "bytes": len(red), "from_bytes": hit["size"], "side": SIDE.get(cls, "tigrc"),
                              "extra": hit["extra"]})
        with open(os.path.join(self.out, "findings_index.jsonl"), "w", encoding="utf-8") as fh:
            for e in index:
                fh.write(json.dumps(e, ensure_ascii=False) + "\n")
        return index

    def summary(self):
        print("\n=== %d inputs in %.0f s ===" % (self.done, time.time() - self.t0))
        for c, n in sorted(self.counts.items(), key=lambda kv: -kv[1]):
            print("  %-22s %d" % (c, n))
        print("distinct findings: %d" % len(self.keys))
        for (cls, key), v in sorted(self.keys.items(), key=lambda kv: (fl.SEVERITY.index(kv[0][0]), -kv[1]["count"])):
            print("  %-19s x%-5d %s   [%s]" % (cls, v["count"], key, v["hits"][0]["name"]))


def load_known(path):
    s = set()
    if path and os.path.isfile(path):
        for l in open(path, encoding="utf-8"):
            l = l.rstrip("\n")
            if l and not l.startswith("#") and "\t" in l:
                c, k = l.split("\t", 1)
                s.add((c, k))
    return s


def cmd_run(a):
    c = Campaign(a)
    kinds = ["mutation", "grammar", "stress"] if a.kind == "all" else [a.kind]
    for k in kinds:
        getattr(c, "run_" + k)()
    c.summary()
    if a.known is not None:
        known = load_known(a.known)
        new = [k for k in c.keys if k not in known]
        for cls, key in new:
            print("NEW-FINDING %s\t%s  [%s]" % (cls, key, c.keys[(cls, key)]["hits"][0]["path"]))
        print("SUMMARY inputs=%d findings=%d known=%d new=%d harness_errors=%d" % (
            c.done, len(c.keys), len(c.keys) - len(new), len(new), c.counts.get("HARNESS-ERROR", 0)))
        return 1 if new or c.counts.get("HARNESS-ERROR", 0) else 0
    if not a.no_reduce:
        c.reduce_all()
    return 0


def cmd_finish(a):
    """Rebuild the finding table of an interrupted campaign from results_*.jsonl and raw/, then run the missing
    steps (stress thresholds, reduction)."""
    a.seed = a.seed
    c = Campaign(a)
    modes = {"mutation": "mutant", "grammar": "grammar", "stress": "stress"}
    stress = {}
    for kind, mode in modes.items():
        p = os.path.join(c.out, "results_%s.jsonl" % kind)
        if not os.path.isfile(p):
            continue
        for l in open(p, encoding="utf-8"):
            e = json.loads(l)
            c.counts[e["cls"]] += 1
            c.done += 1
            if kind == "stress":
                stress[e["name"]] = {"cls": e["cls"], "key": e["key"], "detail": e["detail"]}
            if e["cls"] in fl.FINDING:
                v = c.keys.setdefault((e["cls"], e["key"]), {"count": 0, "hits": [], "kind": kind, "mode": mode})
                v["count"] += 1
                rp = os.path.join(c.out, "raw", e["cls"], e["name"] + ".tg")
                if os.path.isfile(rp) and len(v["hits"]) < 4 and not any(h["name"] == e["name"] for h in v["hits"]):
                    v["hits"].append({"name": e["name"], "path": rp, "size": os.path.getsize(rp), "extra": e.get("extra")})
    if stress and not os.path.isfile(os.path.join(c.out, "stress_thresholds.json")):
        c.thresholds(list(gen_stress.SHAPES), stress)
    c.summary()
    if not a.no_reduce:
        c.reduce_all()
    return 0

def cmd_seeds(a):
    a.out = a.out or os.path.join(fl.REPO, ".scratch", "fuzz", "seeds")
    c = Campaign(a)
    cands = gen_mutate.all_candidates()
    print("%d candidate seed programs" % len(cands))
    keep = []

    def one(p):
        data = open(p, "rb").read()
        return p, fl.evaluate(c.ctx, data, "mutant")
    with cf.ThreadPoolExecutor(a.workers) as ex:
        for p, r in ex.map(one, cands):
            if r["cls"] == "SAME":
                keep.append(gen_mutate.rel(p))
            else:
                print("  skip %s: %s %s" % (gen_mutate.rel(p), r["cls"], r["key"]))
    with open(os.path.join(HERE, "seeds.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("# mutation seed programs (relative to compiler/tests): compile and run to the same output\n")
        for k in keep:
            fh.write(k + "\n")
    print("kept %d of %d" % (len(keep), len(cands)))
    return 0


def cmd_reduce(a):
    c = Campaign(a)
    data = open(a.file, "rb").read()
    red, ok = reduce_input(c.ctx, data, a.cls, a.key, a.mode)
    sys.stdout.buffer.write(b"reduced=%d from %d to %d bytes\n" % (ok, len(data), len(red)))
    with open(a.file + ".min", "wb") as fh:
        fh.write(red)
    return 0


def retry_eval(ctx, data, mode, expect, cls, tries=3):
    """evaluate, again up to `tries` times while the class is not the wanted one (some crashes are intermittent)"""
    r = None
    for _ in range(tries):
        r = fl.evaluate(ctx, data, mode, expect)
        if r["cls"] == cls:
            break
    return r

def cmd_publish(a):
    src = os.path.join(os.path.abspath(a.out), "findings")
    idx = os.path.join(os.path.abspath(a.out), "findings_index.jsonl")
    os.makedirs(FINDINGS, exist_ok=True)
    cur = {}
    ip = os.path.join(FINDINGS, "index.jsonl")
    if os.path.isfile(ip):
        for l in open(ip, encoding="utf-8"):
            if l.strip():
                e = json.loads(l)
                cur[(e["cls"], e["key"])] = e
    tsrc = os.path.join(os.path.abspath(a.out), "stress_thresholds.json")
    if os.path.isfile(tsrc):
        shutil.copyfile(tsrc, os.path.join(FINDINGS, "stress_thresholds.json"))
    entries = [json.loads(l) for l in open(idx, encoding="utf-8") if l.strip()]
    if a.tigrc:                    # re-derive every key from the reduced reproducer (current normalisation) and merge
        ctx = fl.Ctx(os.path.abspath(a.tigrc), os.path.abspath(a.tigr), a.python or (PY311 if os.path.isfile(PY311) else sys.executable),
                     os.path.join(os.path.abspath(a.out), "work_verify"))
        merged = {}
        thr = {}
        tp = os.path.join(os.path.abspath(a.out), "stress_thresholds.json")
        if os.path.isfile(tp):
            thr = json.load(open(tp, encoding="utf-8"))
        for e in entries:
            data = open(os.path.join(src, *e["file"].split("/")), "rb").read()
            if e["kind"] == "stress":
                # the smallest source that shows the finding: the first failing size of every shape that failed this way
                best = None
                for shape, t in thr.items():
                    if t.get("first_bad") and t.get("what", "") == "%s: %s" % (e["cls"], e["key"]):
                        sc, ex = gen_stress.build(shape, t["first_bad"])
                        if sc is None or (best and len(sc) >= best[0]):
                            continue
                        rr = retry_eval(ctx, sc.encode("utf-8"), "stress", ex, e["cls"])
                        if rr["cls"] == e["cls"] and (not best or len(sc) < best[0]):
                            best = (len(sc), shape, t["first_bad"], sc.encode("utf-8"), ex)
                if best:
                    data = best[3]
                    e["name"] = "stress_%s_%d" % (best[1], best[2])
                    e["extra"] = {"shape": best[1], "n": best[2]}
                    e["bytes"] = len(data)
                    with open(os.path.join(src, *e["file"].split("/")), "wb") as fh:
                        fh.write(data)
            r = retry_eval(ctx, data, e["mode"], None if e["kind"] != "stress" else gen_stress.build(e["extra"]["shape"], e["extra"]["n"])[1], e["cls"])
            if r["cls"] == e["cls"]:
                e["key"] = r["key"]
            else:
                e["note"] = "did not reproduce on verification (%s)" % r["cls"]
                print("  not reproduced: %s %s -> %s" % (e["cls"], e["key"], r["cls"]))
            k = (e["cls"], e["key"])
            if k in merged:
                m = merged[k]
                m["count"] += e["count"]
                if e["bytes"] < m["bytes"]:
                    e["count"] = m["count"]
                    merged[k] = e
            else:
                merged[k] = e
        entries = list(merged.values())
    for e in entries:
        k = (e["cls"], e["key"])
        old = cur.get(k)
        if old:
            e["count"] += old["count"]
            e["note"] = old.get("note", "")
            if old["bytes"] <= e["bytes"] and os.path.isfile(os.path.join(FINDINGS, *old["file"].split("/"))):
                e.update(file=old["file"], bytes=old["bytes"], name=old["name"], seed=old["seed"])
        d = os.path.join(FINDINGS, e["cls"])
        os.makedirs(d, exist_ok=True)
        if not old or e["file"] != old["file"] or e["bytes"] < old["bytes"]:
            shutil.copyfile(os.path.join(src, *e["file"].split("/")), os.path.join(FINDINGS, *e["file"].split("/")))
        cur[k] = e
    for k in [k for k, e in cur.items() if e.get("note", "").startswith("did not reproduce")]:
        print("  dropped (not reproducible): %s %s" % k)
        del cur[k]
    for e in cur.values():                       # a big stress source is kept as the generator command, not as a file
        if e["kind"] == "stress" and e["bytes"] > 100000 and e["file"].endswith(".tg"):
            fp = os.path.join(FINDINGS, *e["file"].split("/"))
            sh, n = e["extra"]["shape"], e["extra"]["n"]
            e["file"] = e["file"][:-3] + ".txt"
            with open(os.path.join(FINDINGS, *e["file"].split("/")), "w", encoding="ascii", newline="\n") as fh:
                fh.write("python -I -X utf8 gen_stress.py --shape %s --n %d --out <dir>   # %d bytes of source\n" % (sh, n, e["bytes"]))
            if os.path.isfile(fp):
                os.remove(fp)
    save_index(cur)
    print("published %d findings" % len(cur))
    return 0


def save_index(cur):
    with open(os.path.join(FINDINGS, "index.jsonl"), "w", encoding="utf-8", newline="\n") as fh:
        for k in sorted(cur, key=lambda k: (fl.SEVERITY.index(k[0]), k[1])):
            fh.write(json.dumps(cur[k], ensure_ascii=False) + "\n")
    with open(os.path.join(FINDINGS, "known.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("# class<TAB>normalised first message: findings the gate (check_fuzz.ps1) tolerates\n")
        for k in sorted(cur, key=lambda k: (fl.SEVERITY.index(k[0]), k[1])):
            fh.write("%s\t%s\n" % k)
    write_findings_md(cur)


def cmd_render(a):
    """Rewrite known.txt and FINDINGS.md from findings/index.jsonl (after editing notes there)."""
    cur = {}
    for l in open(os.path.join(FINDINGS, "index.jsonl"), encoding="utf-8"):
        if l.strip():
            e = json.loads(l)
            cur[(e["cls"], e["key"])] = e
    save_index(cur)
    print("rendered %d findings" % len(cur))
    return 0


def write_findings_md(cur):
    """FINDINGS.md: generated from findings/index.jsonl (notes are kept in the index, field "note")."""
    lines = ["# Fuzz findings (ONO-0436)", "",
             "Generated by `fuzz.py publish` from `findings/index.jsonl`; `findings/known.txt` is the list the gate tolerates.",
             "Columns: class, normalised first message or crash code, which side is wrong, hits in the recorded campaign(s), "
             "seed and input that found it (`mut_S_I` = `gen_mutate.py --seed S --start I`, `gram_S_I` = `gen_grammar.py`, "
             "`stress_<shape>_<n>` = `gen_stress.py --shape --n`), reduced reproducer, note.", "",
             "| class | message | wrong side | hits | found by | reproducer | note |", "|---|---|---|---|---|---|---|"]
    for k in sorted(cur, key=lambda k: (fl.SEVERITY.index(k[0]), -cur[k]["count"])):
        e = cur[k]
        msg = e["key"].replace("|", "\\|")
        lines.append("| %s | %s | %s | %d | seed %s %s | `findings/%s` (%d bytes) | %s |" % (
            e["cls"], msg, e.get("side", "tigrc"), e["count"], e["seed"], e["name"], e["file"], e["bytes"],
            e.get("note", "").replace("|", "\\|")))
    tp = os.path.join(FINDINGS, "stress_thresholds.json")
    if os.path.isfile(tp):
        thr = json.load(open(tp, encoding="utf-8"))
        lines += ["", "## Stress shapes: thresholds", "",
                  "Largest size verified `SAME` below the first size that is not, found by a ladder of powers of two and a "
                  "bisection (`gen_stress.py --shape S --n N` regenerates a size). Time limits: compile 20 s, run 5 s; "
                  "hang thresholds depend on the machine load.", "",
                  "| shape | largest n that works | first n that fails | how it fails |", "|---|---|---|---|"]
        for sh, t in thr.items():
            lines.append("| %s | %s | %s | %s |" % (sh, t.get("max_ok"), t.get("first_bad") or "-", t.get("what", "").replace("|", "\\|")))
    with open(os.path.join(HERE, "FINDINGS.md"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lines) + "\n")

def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest="cmd", required=True)

    def common(p):
        p.add_argument("--tigrc", required=True)
        p.add_argument("--tigr", required=True)
        p.add_argument("--python", default="")
        p.add_argument("--workers", type=int, default=8)
        p.add_argument("--out", default="")
        p.add_argument("--compile-timeout", type=int, default=20)
        p.add_argument("--run-timeout", type=int, default=5)
        p.add_argument("--oracle-timeout", type=int, default=15)
        p.add_argument("--seed", type=int, default=1)
        p.add_argument("--start", type=int, default=0)
        p.add_argument("--count", type=int, default=1000)
    r = sp.add_parser("run")
    common(r)
    r.add_argument("--kind", default="all", choices=["mutation", "grammar", "stress", "all"])
    r.add_argument("--gcount", type=int, default=None, help="grammar programs (default --count)")
    r.add_argument("--scount", type=int, default=None, help="ladder points per stress shape (default all)")
    r.add_argument("--shapes", default="")
    r.add_argument("--max-src", type=int, default=64 << 20)
    r.add_argument("--known", default=None)
    r.add_argument("--no-reduce", action="store_true")
    fin = sp.add_parser("finish")
    common(fin)
    fin.add_argument("--no-reduce", action="store_true")
    fin.add_argument("--shapes", default="")
    s = sp.add_parser("seeds")
    common(s)
    d = sp.add_parser("reduce")
    common(d)
    d.add_argument("file")
    d.add_argument("--cls", required=True)
    d.add_argument("--key", required=True)
    d.add_argument("--mode", default="mutant")
    sp.add_parser("render")
    pb = sp.add_parser("publish")
    pb.add_argument("--out", required=True)
    pb.add_argument("--tigrc", default="")
    pb.add_argument("--tigr", default="")
    pb.add_argument("--python", default="")
    a = ap.parse_args()
    if a.cmd == "publish":
        return cmd_publish(a)
    if a.cmd == "render":
        return cmd_render(a)
    if not a.out:
        a.out = os.path.join(fl.REPO, ".scratch", "fuzz", "run_%s_%d" % (a.cmd, a.seed))
    return {"run": cmd_run, "seeds": cmd_seeds, "reduce": cmd_reduce, "finish": cmd_finish}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
