# G4 Conformance Plan (ONO-0112)

Normative reference: `specs/concurrency-model-g4.md` §2–§5 (threads, pool, channels, locks, atomics).

## §1 Overview

The G4 conformance suite (`crates/tigr_cli/tests/g4_conformance.rs`) validates the evaluator-layer
implementation of the G4a concurrency stdlib. Each test calls the Rust eval builtin API directly —
no Tigr source compilation is involved — following the same pattern as `g3_conformance.rs` and
`atomic_time.rs`.

The 25 `ATOM-*` and 15 `TIME-*` tests in `atomic_time.rs` are **not** duplicated here.

Pass criterion: **155 tests pass, 0 failures, workspace check clean.**

---

## §2 THREAD-* (35 tests)

Covers `spawn`, `JoinHandle`, `thread_scope`, `sleep`, `yield_now`, `current_thread`,
`ThreadPool`, `Future`, `parallel_map`, `parallel_for_each`, `parallel_join`.

| ID         | Description |
|------------|-------------|
| THREAD-01  | `spawn` returns `i64` via `join` |
| THREAD-02  | `spawn` returns `String` via `join` |
| THREAD-03  | `spawn` returns `bool` via `join` |
| THREAD-04  | `spawn` closure captures environment variable |
| THREAD-05  | Five threads return values; total sum correct |
| THREAD-06  | Panicking thread propagates `ThreadError::Panicked` on `join` |
| THREAD-07  | `is_finished` does not panic before or at join |
| THREAD-08  | `sleep(0.0)` completes without panic |
| THREAD-09  | `sleep(-1.0)` is a no-op; completes without panic |
| THREAD-10  | `yield_now` does not panic |
| THREAD-11  | `yield_now` inside a spawned thread |
| THREAD-12  | `current_thread` returns valid `ThreadInfo` without panic |
| THREAD-13  | `current_thread` inside a spawned thread |
| THREAD-14  | `thread_scope` — single spawn is joined before scope exits |
| THREAD-15  | `thread_scope` — three spawns all complete |
| THREAD-16  | `thread_scope` — 10 threads each increment a counter |
| THREAD-17  | `ThreadPool::new(1)` submit returns correct value |
| THREAD-18  | `ThreadPool::new(2)` two submits sum correctly |
| THREAD-19  | `ThreadPool::workers()` returns the number of workers |
| THREAD-20  | `ThreadPool::map` preserves order |
| THREAD-21  | `ThreadPool::map` on empty vec returns empty |
| THREAD-22  | `ThreadPool::for_each` runs for each item (counter check) |
| THREAD-23  | `ThreadPool::join` waits for all submitted tasks |
| THREAD-24  | `ThreadPool` panicking task returns `ConcurrentError::Panicked` |
| THREAD-25  | `Future::is_ready` does not panic |
| THREAD-26  | `parallel_map` produces correct results |
| THREAD-27  | `parallel_map` preserves order over 8 items |
| THREAD-28  | `parallel_for_each` increments counter for each item |
| THREAD-29  | `parallel_join` returns both results (i64 + String) |
| THREAD-30  | `parallel_join` two integer computations |
| THREAD-31  | Spawn 10 threads and join all; sum is 0+1+…+9 = 45 |
| THREAD-32  | Thread returns result of an in-thread loop |
| THREAD-33  | Thread captures two values from environment |
| THREAD-34  | `thread_scope` — 5 threads add their indices; sum = 10 |
| THREAD-35  | `parallel_map` with identity function over 20 items |

---

## §3 CHAN-* (35 tests)

Covers `unbounded`, `bounded`, `Sender`, `Receiver`, `TrySendError`, `TryRecvError`,
`RecvTimeoutErrorKind`, `Closed`, iterator interface, MPMC patterns.

| ID       | Description |
|----------|-------------|
| CHAN-01   | Unbounded channel send/recv single `i64` |
| CHAN-02   | Unbounded channel send/recv `String` |
| CHAN-03   | Unbounded channel preserves FIFO order over 5 items |
| CHAN-04   | Bounded capacity-1 channel roundtrip |
| CHAN-05   | Bounded `try_send` returns `Full` when at capacity |
| CHAN-06   | `try_recv` on empty unbounded returns `TryRecvError::Empty` |
| CHAN-07   | `try_recv` on empty bounded returns `TryRecvError::Empty` |
| CHAN-08   | `send` after explicit `close()` returns `Err(Closed)` |
| CHAN-09   | `recv` returns `Err(Closed)` after sender dropped and queue empty |
| CHAN-10   | `recv` drains buffered items then returns `Err(Closed)` after drop |
| CHAN-11   | `try_recv` on closed empty channel returns `TryRecvError::Closed` |
| CHAN-12   | `is_closed()` false before close, true after |
| CHAN-13   | `len()` returns correct buffered item count |
| CHAN-14   | `is_empty()` true when empty, false when items present |
| CHAN-15   | `recv_timeout` returns `Timeout` when no item arrives |
| CHAN-16   | `recv_timeout` returns value when one is already buffered |
| CHAN-17   | `recv_timeout` on closed empty returns `Closed` |
| CHAN-18   | Iterator collects all values and stops at drop |
| CHAN-19   | Iterator stops when channel is explicitly closed |
| CHAN-20   | MPMC — 2 producers × 5 items; total 10 received |
| CHAN-21   | Sender clone increments refcount; channel closes when both drop |
| CHAN-22   | 10 items sent then drained; correct count |
| CHAN-23   | Bounded back-pressure unblocked by `recv` |
| CHAN-24   | `try_send` on closed channel returns `TrySendError::Closed` |
| CHAN-25   | Send in spawned thread, `recv` in main thread |
| CHAN-26   | `recv` in spawned thread, `send` in main thread |
| CHAN-27   | Bounded capacity 3 — 3 items then `try_send` returns `Full` |
| CHAN-28   | `recv_timeout(0.0)` returns `Timeout` on empty channel |
| CHAN-29   | 100 items over unbounded; sum is 0+1+…+99 = 4950 |
| CHAN-30   | Bounded sender unblocked by receiver in separate thread |
| CHAN-31   | `is_empty()` true after all items consumed |
| CHAN-32   | `len()` decreases after each `recv` |
| CHAN-33   | MPMC — 2 producers × 5 items, consumed via `take(10)` |
| CHAN-34   | Channel used as work queue; consumer accumulates sum = 55 |
| CHAN-35   | Bounded cap 10 — capacity enforced; order preserved |

---

## §4 LOCK-* (30 tests)

Covers `EvalMutex`, `EvalRwLock`, `EvalCondvar`, `EvalOnce`, `EvalBarrier`, `EvalSemaphore`,
and `std::sync::Arc` shared data across threads.

| ID       | Description |
|----------|-------------|
| LOCK-01  | `EvalMutex` lock/unlock completes without panic |
| LOCK-02  | `EvalMutex` lock and mutate; value preserved after unlock |
| LOCK-03  | `EvalMutex` — 10 sequential increments |
| LOCK-04  | `EvalMutex` `try_lock` succeeds when unlocked |
| LOCK-05  | `EvalMutex` `try_lock` returns `WouldBlock` when another thread holds the lock |
| LOCK-06  | `EvalMutex` clone shares the same underlying mutex |
| LOCK-07  | `EvalMutex` cross-thread mutation via clone |
| LOCK-08  | `EvalMutex` — 10 threads each increment; final value is 10 |
| LOCK-09  | `EvalRwLock` read returns correct initial value |
| LOCK-10  | `EvalRwLock` write modifies value; subsequent read reflects change |
| LOCK-11  | `EvalRwLock` `try_read` succeeds when unlocked |
| LOCK-12  | `EvalRwLock` `try_write` succeeds when unlocked |
| LOCK-13  | `EvalRwLock` clone shares the same underlying lock |
| LOCK-14  | `EvalRwLock` cross-thread write via clone |
| LOCK-15  | `EvalRwLock` multiple read guards coexist (non-exclusive) |
| LOCK-16  | `EvalCondvar` `notify_one` before `wait` — sticky flag works |
| LOCK-17  | `EvalCondvar` `notify_all` before `wait` — sticky flag works |
| LOCK-18  | `EvalCondvar` — thread waits, main signals, thread proceeds |
| LOCK-19  | `EvalOnce` `call_once` runs the closure exactly once |
| LOCK-20  | `EvalOnce` `is_completed` false before call, true after |
| LOCK-21  | `EvalOnce` concurrent — 10 threads race; counter incremented exactly once |
| LOCK-22  | `EvalBarrier` 2 threads — both proceed, exactly one is leader |
| LOCK-23  | `EvalBarrier` 3 threads — exactly one leader |
| LOCK-24  | `EvalSemaphore` new — `available()` equals permits |
| LOCK-25  | `EvalSemaphore` `acquire` decrements, `release` increments |
| LOCK-26  | `EvalSemaphore` `try_acquire` succeeds when permits > 0 |
| LOCK-27  | `EvalSemaphore` `try_acquire` fails when permits == 0 |
| LOCK-28  | `EvalSemaphore` cross-thread acquire/release |
| LOCK-29  | `std::sync::Arc` shared data across two threads |
| LOCK-30  | `EvalSemaphore` multiple acquire/release cycles preserve final count |

---

## §5 ATOM-EXT-* (15 tests)

Covers cross-thread use of `AtomicInt` and `AtomicBool` via `Arc<AtomicInt/AtomicBool>`,
contention correctness, and ordering variants (complement to `atomic_time.rs` ATOM-* tests).

| ID           | Description |
|--------------|-------------|
| ATOM-EXT-01  | `AtomicInt` cross-thread `store` then `load` |
| ATOM-EXT-02  | `AtomicInt` — 2 threads each `fetch_add 1`; final = 2 |
| ATOM-EXT-03  | `AtomicInt` — 10 threads each `fetch_add 1`; final = 10 |
| ATOM-EXT-04  | `AtomicBool` cross-thread `store` then `load` |
| ATOM-EXT-05  | `AtomicBool` used as a once-flag; set by spawned thread |
| ATOM-EXT-06  | `AtomicInt` CAS loop from 0→1 in spawned thread |
| ATOM-EXT-07  | `AtomicInt` — 20 threads × 5 `fetch_add`; final = 100 |
| ATOM-EXT-08  | `AtomicInt` cross-thread `swap`; returned old value is consistent |
| ATOM-EXT-09  | `AtomicInt` counter + `AtomicBool` flag in same multi-thread scenario |
| ATOM-EXT-10  | `AtomicInt` cross-thread `fetch_sub`; final = 0 |
| ATOM-EXT-11  | `AtomicBool` cross-thread `fetch_or` sets flag |
| ATOM-EXT-12  | `AtomicInt` cross-thread `fetch_and`; final = bitwise AND |
| ATOM-EXT-13  | `AtomicInt` cross-thread `fetch_or`; final = bitwise OR |
| ATOM-EXT-14  | `AtomicInt` — 50 threads each `fetch_add 2`; final = 100 |
| ATOM-EXT-15  | `AtomicInt` `AcqRel` ordering on `fetch_add`; 8 threads → final = 8 |

---

## §6 NAT-G4-* (40 tests)

Each test calls `tigr dev eval main.tg` and asserts that stdout matches the expected string.
Programs are accepted G4 Tigr programs exercising the evaluator.

| ID         | Source summary | Expected output |
|------------|----------------|-----------------|
| NAT-G4-01  | `print("g4-start")` | `g4-start` |
| NAT-G4-02  | `print(2 + 2)` | `4` |
| NAT-G4-03  | `print(100 - 37)` | `63` |
| NAT-G4-04  | `print(7 * 8)` | `56` |
| NAT-G4-05  | `print(100 // 7)` | `14` |
| NAT-G4-06  | `print(100 % 7)` | `2` |
| NAT-G4-07  | `print(3 ** 4)` | `81` |
| NAT-G4-08  | `print(abs(-42))` | `42` |
| NAT-G4-09  | `print(max(5, 9))` | `9` |
| NAT-G4-10  | `print(min(5, 9))` | `5` |
| NAT-G4-11  | var int assignment | `7` |
| NAT-G4-12  | var reassignment | `100` |
| NAT-G4-13  | if-else-if chain (x=5) | `mid` |
| NAT-G4-14  | `for i in range(4)` | `0\n1\n2\n3` |
| NAT-G4-15  | while loop 1..5 | `1\n2\n3\n4\n5` |
| NAT-G4-16  | `factorial(6) = 720` | `720` |
| NAT-G4-17  | `fib(7) = 13` | `13` |
| NAT-G4-18  | sum 0+…+10 = 55 | `55` |
| NAT-G4-19  | nested calls: `quad(4)` = 16 | `16` |
| NAT-G4-20  | `not (True and False)` | `True` |
| NAT-G4-21  | `1 < 2`, `2 < 3` | `True\nTrue` |
| NAT-G4-22  | `2 ** 10 = 1024` | `1024` |
| NAT-G4-23  | while with break at i=5 | `5` |
| NAT-G4-24  | nested loops 3×3 sum = 9 | `9` |
| NAT-G4-25  | bool return: `is_even(4)`, `is_even(7)` | `True\nFalse` |
| NAT-G4-26  | `int(True) = 1`, `int(False) = 0` | `1\n0` |
| NAT-G4-27  | `bool(1) = True`, `bool(0) = False` | `True\nFalse` |
| NAT-G4-28  | `a=3, b=4; c = a*a + b*b = 25` | `25` |
| NAT-G4-29  | clamp function (early return) | `0\n50\n100` |
| NAT-G4-30  | `0 ** 0 = 1` | `1` |
| NAT-G4-31  | `17 % 5 = 2` | `2` |
| NAT-G4-32  | float literal `2.5` | `2.5` |
| NAT-G4-33  | `1.0 + 1.5 = 2.5` | `2.5` |
| NAT-G4-34  | deep nested if (x=7) | `big` |
| NAT-G4-35  | sum of range(100) = 4950 | `4950` |
| NAT-G4-36  | sum of range(7) = 21 | `21` |
| NAT-G4-37  | `5 == 5 and 3 != 4` | `True` |
| NAT-G4-38  | `for i in range(0)` then `print("done")` | `done` |
| NAT-G4-39  | short-circuit: `False and True` | `False` |
| NAT-G4-40  | sum of squares 0²+…+5² = 55 | `55` |

---

## §7 Test counts summary

| Category   | Count |
|------------|-------|
| THREAD-*   |    35 |
| CHAN-*      |    35 |
| LOCK-*      |    30 |
| ATOM-EXT-* |    15 |
| NAT-G4-*   |    40 |
| **Total**  |   **155** |

Existing tests NOT counted here (from `atomic_time.rs`): ATOM-* (25) + TIME-* (15) = 40.

---

## §8 Implementation notes

- All THREAD/CHAN/LOCK/ATOM-EXT tests are evaluator-layer tests (Rust API calls); no Tigr
  source compilation is performed.
- NAT-G4 tests use the `tigr dev eval` subprocess, identical to the g3_conformance.rs
  NAT-* pattern.
- Cross-thread tests use `Arc<AtomicInt>` / `Arc<AtomicBool>` since these types are
  `Send + Sync` (backed by `std::sync::atomic::AtomicI64` / `AtomicBool`).
- `EvalCondvar` uses a sticky boolean flag; `notify_before_wait` scenarios work correctly.
- The `LOCK-05` WouldBlock test uses a cross-thread scenario (not same-thread re-entrant
  locking, which is UB in Rust's `std::sync::Mutex`).
