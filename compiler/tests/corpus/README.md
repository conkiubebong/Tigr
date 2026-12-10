# L5 corpus differential runner (ONO-0435)

Runs programs nobody wrote for the self-hosted compiler through the Rust-hosted oracle and through the
native `tigrc`, and compares behaviour (stdout bytes and exit status).

- `run_corpus.ps1` / `run_corpus.py`: the runner (usage at the top of the .ps1). Python 3.11, Windows.
- `manifest.jsonl`: the programs: id, corpus, path relative to the repository root, SHA-256 of the source,
  `skip` reason (FFI, network, process, paths outside the work directory; imports are followed).
  Rebuild with `python -I -X utf8 run_corpus.py manifest` after the sources under `.scratch/new-repos` change.
- `rs/`: 1,544 programs extracted from `crates/tigr_cli/tests/*.rs` by `extract_rs.py` (committed, 200 KB).
  Corpora `lib` (libraries and tests with a top-level entry under `.scratch/new-repos`, module search path = all
  library directories: `TIGR_PATH` for the oracle, `--path` for tigrc) and `stress` (`tigr-stress/tg`, `deep/tg`,
  `deep/plain_tg`, `deep/probe`) are read in place from `.scratch/new-repos`.
- `golden/<corpus>.jsonl`: per program the oracle's stdout hash and length (plus a 200-byte preview), exit
  status, status (`ran`, `reject` with error code, `timeout`, `crash`), the SHA-256 of the program source and of
  the oracle binary. `-Golden` compares against these and starts no oracle process; it gives the same
  verdicts as live mode (`run_corpus.py compare live.jsonl golden.jsonl`).
- `SUMMARY.md`: counts per corpus and verdict, the `TIGRC-REJECTS` to-do list, every `WRONG-OUTPUT`, `CRASH`, `TIMEOUT`.
- `repro/`: triage of the dangerous classes with small reproducers (`repro/README.md`).

Verdicts: SAME, REJECTED-BOTH, TIGRC-REJECTS, WRONG-OUTPUT, TIGRC-ACCEPTS-ORACLE-REJECTS, CRASH (tigrc or the
executable dies abnormally, exit code >= 0x80000000), TIMEOUT (oracle, compile or executable; 20 s per process by
default, 60 s compile; output over 64 MB counts as a timeout), ORACLE-CRASH. Tooling states: SKIPPED, NO-GOLDEN.
The oracle "rejects" when `tigr run` exits non-zero with `error[Exxxx]:` on stderr; a trap or an uncaught
exception is a run. Each worker has its own scratch directory (cwd and TMP of the programs); every child runs
in a job object (killed on expiry, 4 GB memory cap, at most 16 processes). Programs run with stdin closed.
Timing-sensitive programs near the limit can flip between SAME and TIMEOUT from run to run.
## CPython as a second oracle (ONO-0462)

Where the Rust-hosted oracle gives no usable answer, CPython 3.11 is the reference, because the owner's goal is that
Python-style code behaves as in Python. `golden/python.jsonl` holds, per program that the Rust oracle rejects or whose
verdict was `WRONG-OUTPUT`, the CPython result in the same shape as the oracle record (`exit`, `stdout_sha256`,
`stdout_len`, `stdout_preview`, `stderr_first`, `status`) plus the source hash. `status` is `ran`, `not-python`
(the run ended with `SyntaxError`, `IndentationError`, `TabError`, `NameError`, `ImportError` or `ModuleNotFoundError`:
Tigr-only types, builtins or modules; the program keeps its old verdict; `reason` names the error) or `timeout`.

Recording (done by a person, never by the gate; rewrites the file; needs `golden/*.jsonl` and `baseline_verdicts.json`):

    F:\Android_Build\python_3.11\python.exe -I -X utf8 run_corpus.py record-python [--filter REGEX]

The program runs as `__main__` with `python -I -X utf8`, stdout/stderr set to LF line ends, stdin closed, in the
worker's scratch directory (as the executables of the other runs), 20 s limit.

Gate time (no Python process): for a program with a `ran` record, when its Rust verdict is not `SAME`:
`SAME-PY` = the executable's stdout and exit status equal CPython's; `WRONG-PY` = they differ (a trap, exit 70, against a
Python exception, exit 1, is a difference). A crash or timeout of the executable of a program the Rust oracle rejects is
`WRONG-PY` as well. Programs that are `SAME` against the Rust oracle are never re-judged; `REJECTED-BOTH` and
`TIGRC-REJECTS` stay as they are. `check_corpus.ps1` protects `SAME-PY` like `SAME` and lets `WRONG-PY` not grow.
Findings by cause: `PY_FINDINGS.md`.