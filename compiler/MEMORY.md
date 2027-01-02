# Memory management of the self-hosted compiler: design (ONO-0461)

The original design makes ADR-0023 concrete: one object layout with a
count word, static drops for unique values, counts for shared values, drops where Python drops.
The numbered sections include the original design and its baseline observations. Baseline source
locations refer to main 6f69de0, with paths relative to `compiler/`. The original measurements used
`tigrc2.exe` of that commit and CPython 3.11.0 (`python -I -X utf8`) on 2026-12-03. Section 7 uses
the shapes of those experiments as tests.

## Leak-hypothesis regression gate

`tests/leak_hypothesis_probes.tg` exercises ownership shapes outside the
MIR/M5-M9 corpus (comprehensions passed as arguments, tuple unpacking from a
call, and a default value created by a call). `tests/check_leak_hypotheses.ps1`
builds the same probe at N=1, 10, 100, 500 and 1000 with `--mem-stats
--mem-debug` and rejects any increase in the final live-block count. The
current release compiler reports `live=2` at every N; those two blocks are a
stable runtime baseline, while alloc/free grow with the workload. This gate
therefore detects an N-scaling leak without misclassifying a fixed runtime
cache as an application leak.

### Native iteration over temporary object lists

Build [the object-list matrix](tests/fixtures/native_iter_object_matrix.tg) with `--release --mem-stats`. Run the binary with a mode and an iteration count, for example `rev 100`. Repeat the build with `--features escaping-item` to enable a function that returns an element of the list.

On compiler source `a330fd5`, Windows and Linux x64 produced these final live-block counts at 100 iterations. Every case returned its expected checksum.

| Mode | Workload | Default | With escaping item |
| --- | --- | ---: | ---: |
| `plain` | Iterate a factory result | 400 | 0 |
| `rev` | Iterate its reversed copy | 600 | 0 |
| `sort` | Iterate its sorted copy with a key callback | 600 | 0 |
| `named` | Reverse a list held in a local variable | 200 | 0 |
| `exits` | Break from reversed iteration, preserve an alias, catch a sort key exception | 600 | 0 |

In a separate control, declaring the function returning an item without calling it also changed `rev 100` from 600 to zero. The default MIR passed the factory result directly to the reversal helper. The control MIR held the input, retained the copied elements and held the result over iteration.

The default `rev` case left six blocks per iteration through 300,000 iterations. Each row below is a fresh native process running the same loop. Windows sampled the peak working-set counter every 2 ms; Linux measured maximum RSS with GNU time. Quarantine was off.

| Iterations | Final live blocks | Windows peak working set (MiB) | Linux maximum RSS (MiB) |
| ---: | ---: | ---: | ---: |
| 10,000 | 60,000 | 5.66 | 2.25 |
| 100,000 | 600,000 | 30.54 | 24.19 |
| 300,000 | 1,800,000 | 85.77 | 73.13 |

On this compiler, binding both the input and the copy gives a strict-compatible alternative:

```tg
src: list[Item] = pair(i)
ordered: list[Item] = reversed(src)
for item in ordered:
    total += item.n
```

The same pattern with `sorted(src, key=key)` also passed. A control performing both operations for 1,000 iterations had zero live blocks on Windows and Linux. Binding only `src` still leaked in the `named` row above.

The native classifier now records shared ownership when a loop iterates a call returning a dynamic list of class instances. In the default matrix all five modes finish at `live=0` on Windows and Linux x64. At 300,000 iterations the reversed case balances 1,800,015 allocations on Windows and 1,800,009 on Linux.

## Interpreter collection ownership proposal

### Current behavior

- [List slots](interp/value_arenas.tg) already store an element arena kind and a separate flag indicating whether to release children. Tuple slots carry a descriptor for their fields.
- [Dict item lowering](mir/lowering/expr.tg) builds a list by appending fresh tuples. The [direct scalar unpack loop](mir/lowering/stmt.tg) marks that list as owning tuples in checked interpretation. Saving the list in a variable takes a different path.
- Both ordinary list [slice handlers](interp/opcode/handlers.tg) pass the source element kind and a zero child-ownership flag to the new list. Copying the kind alone cannot establish ownership of its entries.
- On compiler f8b49b95, materializing 30,000 two-entry scalar item lists left 60,000 guest slots on both Windows and Linux. The same dict workload using only its length left zero.

At compiler `c4a6f82`, the [managed snapshot regression](tests/managed_items_alias_unwind.tg) returns the expected checksum on native and interpreted Windows and Linux x64. Interpretation with `--mem-stats` retains 12 guest slots per iteration. Controls below ran 100 calls with no finalizer. Each dictionary case constructs a fresh local dictionary on every call. Counts refer to guest slots at exit.

| Interpreted function body | Live slots on each host |
| --- | ---: |
| Build one dynamic string and return | 0 |
| Construct a one-entry dictionary with literal string key and value | 500 |
| Construct it with a dynamic key and value | 700 |
| Construct that dynamic dictionary and clear it | 700 |
| Save its items, then clear it | 900 |
| Run the full alias and exception regression | 1200 |

### Ownership contract for review

- Describe owning entries when creating a container, including empty containers later populated through mutation. Reuse the existing list and tuple descriptors. Record key and value ownership independently for dictionaries.
- Moving a container transfers its owner. Borrowing one for a call leaves its owner in the caller. A shallow copy creates a new container with one owned reference per managed entry, including repeated references to the same object.
- Give a fresh item tuple to its result list once. A slice retaining that tuple acquires its own reference. Indexing that returns a longer-lived tuple must also preserve it beyond the source list's lifetime.
- When replacing an entry, acquire the incoming owner before releasing the outgoing owner. On partial construction, unwind only initialized entries. Keep packed-byte and scalar lists on their existing storage paths.
- Apply the same ownership rules on ordinary return, early return and exception propagation. Debug counters observe these rules. Enabling finalizers or diagnostics must not be required to reclaim ordinary containers.

### Implementation and acceptance

1. Trace construction, copy, slicing, index extraction, iteration, replacement, clear and teardown. For each operation identify which layer acquires and releases each reference. Include dictionary keys, values and item snapshots.
2. Implement and test ownership acquisition on every copy path before enabling release on those elements. Verify copied elements and escaped tuples survive destruction of the original container.
3. Enable ordinary cleanup once normal and exceptional exits balance. Exercise two dict keys sharing a list, a shallow copy, self-replacement, partial construction and a counted destructor. Require correct output and exactly one destructor call after the last owner goes away.
4. Run the [saved items fixture](tests/fixtures/interp_checked_scalar_items.tg) in ordinary and checked interpretation and native builds on Windows and Linux. Check a scalar control, live slots after teardown, arena reuse and RSS over ten minutes with quarantine disabled. Compare against matched controls before attributing RSS changes to this fix.

## Ordinary interpreter print assembly

Multi-value print evaluates every argument first. Guest methods still render in
source order before the outer write. The interpreter joins the resulting host
strings directly and formats unshadowed decimal values in the same write.
This keeps concatenation intermediates and decimal renderings out of guest
storage. Allocations made while evaluating guest arguments or rendering other
guest values follow their existing lifetimes.

## Ordinary interpreter string length

A known string prefix plus an unshadowed decimal integer conversion can be
measured directly when no guest code runs between reading the operands and
producing the length. The interpreter uses the prefix's code-point length and
the length of the decimal text. Both guest temporaries are avoided.

## Ordinary interpreter fresh call results

Ordinary source interpretation reclaims an ignored direct call result when the
compiler proves that every normal return transfers an unpublished scalar list.
The proof uses typed bindings, actual direct-call lowering, list displays and
starred captures from scalar tuples. It follows direct wrappers and intersects
local ownership facts where conditional arms rejoin. Aliases among local names
may die with the callee frame. Stores outside the frame and unknown effects
discard those facts. A raised exception leaves no result for the caller to drop.

Borrowed and mixed results, recursive return dependencies, complex control flow,
indirect and foreign calls, assigned caller results, and other object kinds keep
their existing behavior. This is ordinary interpreter lowering and uses the
existing forced list-arena release with diagnostics off. Native and checked
ownership lowering use their existing paths.

Build `tests/mir_interp_fresh_returns.tg` as a strict release executable using
the compiler's normal self-host module paths. Run the executable from the
repository root with `compiler/tests/fixtures/interp_fresh_returns.tg compiler`
for the fast check. Prefix those arguments with `--soak 600` for ten minutes
of ordinary interpreter sessions in one process. Unset `TIGR_MEM_QUARANTINE`
when comparing RSS. The test records guest counters before releasing each
session's arenas and checks the arena fields again after teardown.

## Conditional dictionary and set results

A counted dictionary or set supplied by either arm makes the native
conditional result carry one owner. A fresh arm transfers its existing owner.
A borrowed arm retains the collection before leaving that arm, so the
enclosing class and its fields can be dropped when the function returns.

## Owning reference cycles

The shipped native runtime destroys a counted object when its last owner releases it.
Owning references in fields or containers can keep each object in a cycle alive
after the application drops its last outside reference. Intact cycles leak, including
after exit cleanup releases module bindings. Their objects never reach the last-owner
release that would run `__del__`.

For a parent backlink, store an application-managed scalar ID in the child. To tear
down an existing cycle through a nullable, writable counted field, set that field to
`None` while you still have a live handle. The assignment releases the displaced
reference. Break every owning cycle before dropping the last outside handle. See
[examples for the shipped runtime](../docs/reference/recursive-classes.md#using-the-current-counted-runtime)
in the recursive-classes proposal.

The [detach fixture](tests/leakmatrix/cases/k_cycle_detach.tg) clears an owning field
in a self-cycle, a two-node cycle and a parent-child cycle before scope exit. The native Windows
[leakmatrix](tests/check_leakmatrix.ps1) checks the output and live-block growth
between 1,000 and 10,000 iterations in debug and release builds. The self-cycle,
two-node cycle and parent-child cycle remain recorded as `LEAK` in
[known_failures.txt](tests/leakmatrix/known_failures.txt).
The [exception-path fixture](tests/leakmatrix/cases/k_cycle_detach_unwind.tg) breaks a two-node cycle in `finally` and checks both destructors after each successful or raising call.
On Windows and Linux x64, `--strict` rejects those three fixtures with `E0400` (use after move).

On Windows, `--mem-stats-table` reports cumulative allocations and requested bytes by class name.
The separate `live` counter covers all allocation kinds.

On Linux x64, build an executable with `--mem-stats` to print total allocations, successful frees and live blocks to stderr when the process leader exits.
The totals include pooled blocks and dedicated mappings. An arena refill provides storage for subsequent allocations.
A successful `mremap` continues the same allocation. Join workers before exit to measure their completed allocation and release activity.

## M7 exit cleanup

On normal return, `sys.exit`, and an uncaught exception, the shared exit walk
releases counted module bindings, runs static module drops, then releases the
binary64 scratch lists and Unicode case tables. The exception reporter formats
the diagnostic while the exception is still available.

`compiler/tests/check_exit_cleanup.ps1` checks 30 rounds with float formatting,
Unicode case conversion and a globally owned exception with a generated message.
It checks the return code and equal allocation and free counts on Windows SSA
and stack, including propagation of both global and newly constructed exceptions.

### Classes with more than eight fields

A class with more than eight own fields has a `class_refs` mask like any other class.
`cl_wide_fields` (ownership/classification.tg) shares the types of its list, class and
dict fields, so destroying the object gives back a count and never destroys a value the
alias findings missed. `list[int]`, `list[str]` and lists of classes within the bound
are released without that. A type whose drop runs a `__del__` is counted like any other (`cl_finalized_types`), so
the destructor runs when the last owner gives the value up. A nullable reference
field uses the same mask slot as the present value, and destruction skips a
slot containing `None`. The MIR mask uses one 64-bit word per 64 field slots.
The paragraphs below record the earlier, per-shape rule.

A focused follow-up keeps the eight-field safety cap for arbitrary nested
ownership, but permits `class_refs` for a wider class only when its managed
container field is a flat, non-array `list[int]`. Nested lists, lists of classes,
dictionaries, sets, and other managed containers remain rejected so the destroy
walk cannot recurse through an ownership shape that M8 does not prove safe. The
indexed-pop path for an M8 `REFS` list now transfers the list's owner by
releasing the removed runtime word before returning it.

The `win_mem8_wide_text.tg` and `win_mem8_pop_refs.tg` fixtures pass with
`--mem-stats --mem-debug` on the self-built Windows compiler:

```text
win_mem8_wide_text: alloc=3000 free=3000 live=0
win_mem8_pop_refs: alloc=1003 free=1003 live=0
```

The corresponding wide-record regression, `win_mem8_wide_list_field.tg`, has
one flat `list[int]` field and eight scalar fields.  Earlier lowering omitted
the class reference mask because of the eight-field safety cap, leaving one
list block per iteration.  The lowerer now emits `class_refs` for this narrow
safe shape (but still refuses nested lists, managed classes, dictionaries, sets,
and non-`int` containers).  One thousand iterations now report:

```text
win_mem8_wide_list_field: alloc=5000 free=5000 live=0
```

Thirty independent runs of the same native image produced the same balanced
counter; the `live` value did not grow between runs.

This is not a claim that all shared-object ownership is complete. The full VM
manager churn shape still needs a separate ownership fix and remains a required
gate before a long-running desktop process can be called leak-free.

### Order of work

1. **Reproduce and record.** Build with DaoMai and capture the existing checks for M0–M10. Separate
   per-iteration growth, allocations that live until exit, and the effect of debug quarantine.
   Use the current checkout to run equivalent direct checks if a legacy script still expects the
   original repository layout. Record which gates ran and which checks were exercised directly.
2. **Close known lifetime gaps.** Finish the M9 formatting temporaries, then check their runtime
   scratch storage under M7. Audit the native and interpreter finalizer and exit paths in M6–M7
   before finishing aggregate ownership in M10. Keep the M5 and M8 alias cases in the regression
   checks throughout. Remove an exception only after its existing fixture passes with `live=0`.
3. **Finish M10 by ownership path.** Implement and verify tuples and closures with captured
   references, dicts with managed values, and set paths still missing cleanup. Exercise nested
   cycle-free values and use `aggregates_native__018` to verify destructor order. Keep any remaining
   exception tied to an executable fixture and an identified gap.
4. **Run the release checks.** Rebuild to a deterministic fixed point with DaoMai and run the
   affected ownership, interpreter, SSA, memory, and corpus gates. In the coordination repository,
   compare the existing benchmarks with Rust and measure `dict[str, int]` against
   `HashMap::get` for 30 rounds in one process at each selected size. Record execution time,
   peak working set, allocation balance, and release executable size. Exclude build time from
   application timings. Publish when the active performance goal and the release matrix in
   [AGENTS.md](../AGENTS.md) are satisfied.

## 1. Facts

### 1.1 What a value is today

Every value is one 64-bit word. Unboxed: `int`, `bool`, `None` (False = None = 0), the fixed-width
integers, `float` (its 64 bits) (`MIR.md:39-41`, `MIR.md:982-984`, `MIR.md:1052-1056`). Everything
else is a pointer `p` to a heap block of 8-byte words:

| Kind | Block at `p` | Blocks | Where |
|---|---|---|---|
| `str` | `[tag][byte length][UTF-8 bytes]`. Tag word: bits 0..7 kind 1, bit 8 ASCII, bit 9 COUNTED, bits 32..63 number of code points; a str built at run time from non-ASCII parts has neither flag until the first `len` / index scans it and **writes the tag** | 1 | `native/win/rtlib/core.tg:1877-1886`, `:47-54`, `:2125-2132`; e.g. `:665-668`, `:681-684` |
| `bytes` | the shape of `str`, flagged ASCII (= "indexed by byte") | 1 | `MIR.md:984-987`, `native/win/sized.tg:142-151` |
| `list[T]`, `bytearray` | `[2][length][capacity][pointer to slots]` and a separate slot block of 8-byte words; capacity at least 4, doubled when full, the old slot block is freed | 2 | `native/win/rtlib/core.tg:524-546`, `:499-522`, `:1049-1093` |
| `dict`, `set` | an object of class `RtCollDict`: fields `live mask keys vals hashes index strk`; the four columns are `list[int]`, keys and values are raw words whatever their type; a deleted entry has 0 in `keys` / `vals` | 1 + 4 lists = 9 | `runtime/collections.tg:706-722`, `:914-917`, `MIR.md:1287-1320`, `pipeline/core.tg:17815` |
| object | `[4][class id][one slot per field]`, 16 + 8 * slots bytes | 1 | `native/win/codegen/core.tg:952-955` |
| tuple | `[5][n][v1 .. vn]`, never written after `tuple_new` | 1 | `native/win/codegen/core.tg:1500-1503`, `MIR.md:434-441` |
| function value, closure, bound method | `[6][code address][K][capture 0 ..]`; captures are copied in by value at `fn_make` (there are no cell objects); a bound method is a closure whose capture 0 is the receiver | 1 | `native/win/codegen/core.tg:1550-1576`, `MIR.md:625-639` |
| exception | an ordinary object of a class deriving from `BaseException` (one field, `__exc_msg`); the pending exception is one global word | 1 | `runtime/exc.tg:12-19`, `native/win/codegen/core.tg:998-1024`, `native/win/pe.tg:306` |

- The kind word of every kind except `str` is written and, according to `native/README_WIN.md:201-203`,
  read by nobody (not re-verified routine by routine). The class id of an object is read (`exc_match`,
  `native/win/codegen/core.tg:1031-1042`; virtual calls).
- Generators do not exist: `yield`, `await`, `async` are rejected by the parser
  (`pipeline/core.tg:3089-3090`). `for` walks a list by index (`MIR.md:228-233`); there is no
  iterator object.

An interpreter list uses one arena slot. Packed byte displays and `bytearray`
keep eight scalar byte lanes in each backing word and store the logical length
separately. The interpreter uses the same layout for its `fs.read_bytes`
result, which remains a mutable `list[int]`. A write outside 0–255 or a request
for a raw word address expands that list in its existing arena slot. Slice and
resize preserve packed storage, and the counted destroy path clears it when
the owner is released.
### 1.2 Where memory comes from, and what never moves

- One allocator: `alloc(size)` = `HeapAlloc(process heap, HEAP_ZERO_MEMORY, size)`, status 71 when it
  fails; `free(block)` = `HeapFree` (`native/win/rtlib/core.tg:629-656`). `free` has three callers, all for
  buffers (`native/win/rtlib/core.tg:517`, `:1512`, `native/win/sized.tg:905`). No object is ever freed.
  `mem.alloc` / `mem.free` of the C boundary are separate routines on the same heap
  (`native/win/ffi/core.tg:485-517`).
- Static objects, all in `.rdata`: string literals and run-time messages with an exact tag
  (`native/win/pe.tg:112-121`, `:186-189`, `native/win/rtlib/core.tg:1919-1934`), the 129 one-character strings
  (128 ASCII characters and `""`, 24 bytes each: `native/win/rtlib/core.tg:1936-1950`, `:1904`, `:1974-1980`)
  and `bytes` literals (`native/win/sized.tg:142-151`). Nothing in a static object says that it is static.
- The code-point cache: 8 entries `[str address][code point][byte offset]` in `.bss`, slot
  `(address >> 4) & 7`, used only for non-ASCII strings (`native/win/rtlib/core.tg:2136-2205`). It is keyed
  by address and assumes a `str` is never freed (`:1894-1895`).
- The stack back end does not zero the locals of a function (`native/win/codegen/core.tg:1665-1675`).
- Every function counts nested calls and traps at 100,000 (`native/win/rtlib/core.tg:2040-2056`,
  `native/README_WIN.md:2475-2481`). A recursive drop function per type, as proposed in
  `pipeline/OWNERSHIP.md:316-350`, therefore traps on a long linked list (`OWNERSHIP.md:581-583` notes the recursion).
- Normal end: the entry calls the module-level code, then `ExitProcess(0)`
  (`native/win/rtlib/core.tg:1738-1753`). `sys.exit` is `ExitProcess` directly, with no unwinding
  (`:1530-1534`). A trap writes its message and calls `ExitProcess(70)` (`:550-575`).
- The three executors: the stack back end (`native/win/codegen/core.tg`); the SSA back end, which allocates
  through the same `alloc` (`native/ssa/build.tg:317-328`); the interpreter, whose values are indexes into
  host arenas `strs`, `lists`, `objs`, `fns` (`interp/mir_interp.tg`). Ownership diagnostic runs reclaim
  destroyed runtime string/container slots and reuse them; ordinary runs retain the historical behavior
  until the interpreter root set is complete. MIR literals remain pinned as immortal slots.
  `tigrc run --native` runs the same image in the compiler's process: its own `.bss`, the same process heap
  (`native/README_WIN.md:1113-1116`).

The interpreter ownership-plan regression measures arena high-water slots, not only the difference between allocation and free counters. It checks field replacement, borrowed string aliases, command-line arguments, and caught exceptions with dynamic messages at 100, 1,000 and 10,000 iterations. Every runtime slot created by the fixture returns to a free list before session teardown.

Ordinary interpreter handlers can also reclaim a directly constructed built-in
exception or a built-in arithmetic fault when the handler keeps no reference
to it. The owner saved on a throw distinguishes private text from a borrowed
message. Rethrows in nested handlers carry their own share until they unwind.

Ordinary interpreter string locals can acquire an owner from a fresh numeric
conversion, a typed concatenation, or a private caught message. The current
owner occupies a hidden frame slot. Lowering evaluates and stores the
replacement, acquires its owner if needed, then retires the displaced owner.
Normal returns and propagated exceptions retire the remaining frame owners.
An immutable string that may escape through a supported statement is
published before that statement runs. A capture or an unproven binding
stays on the conservative path. When an exception object stays private and
only its verified runtime message may escape, the object row can still be
recycled independently. Re-raises and dynamic text overrides keep the
existing ownership path.

For public `daomai run --interpret`, a linked program with a supported instance
destructor uses checked drops when it passes strict ownership analysis. The
route works with or without `--strict`. The flag also reports ownership findings
before execution. A permissive invocation whose plan is rejected uses the
ordinary interpreter path and can still execute borrowed aliases. It has no
checked destructor timing guarantee, including for a rejected resurrection
pattern. A cached interpreter plan carries the same selection as a source
compile.

Checked interpreter destruction and native Windows/Linux x64 destruction run
the method before releasing its fields. A destructor exception is reported and
discarded while any travelling exception keeps its owner. An explicit
`obj.__del__()` call follows normal exception handling and leaves the object's
lifetime in the caller's hands.

Ordinary interpreter source runs still lack the complete ownership root plan. At d9949af7 the mixed owned-values fixture reported 255,000 tracked live guest blocks at 10,000 iterations, with 26,608 KiB peak RSS on Linux x64.

Direct indexed and length reads of `sys.argv` avoid temporary list allocation in ordinary interpreter source runs. A mutable snapshot allocates a separate list and shares only its immutable argument strings for the lifetime of the session. The regression compares actual arena slots at 100 and 10,000 iterations because legacy argument snapshots were absent from the allocation counter.

### 1.3 The classifier today

- Classes `CL_UNIQUE`, `CL_SHARED`, `CL_UNCHECKED`, `CL_PLAIN` (`ownership/core.tg:108-111`); queries
  `type_class`, `binding_class`, `temp_class`, `drop_class` (`:4673-4714`); `drop_observable` says whether
  dropping a type can run a `__del__` (`:1471`).
- **Only list and class values are classified.** `str`, `dict`, `set`, tuples and function values are
  `CL_PLAIN`; the functions of `rt/*.tg` are `CL_UNCHECKED` (`pipeline/OWNERSHIP.md:783-792`). Five rt
  functions have findings; two of them return their own parameter (`OWNERSHIP.md:786-789`).
- The drop points are those of the Rust-hosted checker: reverse declaration order at a function end
  (`OWNERSHIP.md:129`, `:274`; measured with `--emit-drops`: `zs, ys, xs` for locals declared `xs, ys, zs`),
  a variable first bound in a loop body is dropped at the end of every iteration (`OWNERSHIP.md:170-173`), one
  bound in an `if` arm at the end of the arm (`:151-154`), a hoisted temporary at the end of its scope (`:89-94`).
- No MIR with drops has ever been produced or run (`OWNERSHIP.md:592-594`). `tigrc run` does not run
  the analysis at all (`OWNERSHIP.md:626`).

### 1.4 Measured

| What | Result |
|---|---|
| The compiler compiling itself | 4.534 s (median of 5), peak working set 377,462,784 bytes (360 MiB), image 1,688,576 bytes (`tests/cost_history.jsonl`, last line) |
| Cost of a heap block. 2,000,000 objects of one class kept in a list; private bytes per object, for requests of 16 / 24 / 32 / 40 / 48 / 56 bytes | 42.8 / 42.8 / 59.9 / 59.9 / 75.3 / 75.3 (about 10 of them are the list). So a block costs the request plus 8, rounded up to 16 |
| `__del__` | never runs natively: the four corpus programs print no `del` line and a wrong counter (30 instead of 33 and 34 in `native_loop_globals__004`) |
| The four corpus programs under CPython and the Rust-hosted oracle | same output, except `lists_native__012`: CPython `del 1 2 7`, `del 2 3 7`; oracle `del 2 2 7`, `del 1 3 7` |
| Their classes (`--explain-shared`) | `lists_native__012`, `native_loop_globals__004`, `process_io__015`: nothing shared; `aggregates_native__018`: `Widget` shared (an object in a tuple) |

Not measured: what the 360 MiB consist of (strings, list headers, slot blocks, objects). Step M0 measures
it; the order of steps M8 and M9 depends on the answer.

## 2. Layout

One layout for every heap object and every static object (ADR-0023 decision 3):

```
p - 8   count word     0 = exactly one owner;  n > 0 = n more owners;  bit 63 set = immortal
p       kind word      as today, plus the flag bits below
p + 8   ...            exactly as today: no existing offset changes
```

- **The count word is the word before the object.** `alloc_obj(size)` allocates `size + 8` and returns
  the block address plus 8; `free_obj(p)` frees `p - 8`. Slot blocks of lists, `mem.alloc` blocks and
  run-time buffers are not objects and keep `alloc` / `free`.
- **"0 = one owner"** makes a zero-filled block a correctly counted object, so allocation does not write
  the word and the code of a unique value never touches it, as decision 3 asks. `retain` adds 1;
  `release` destroys at 0 and subtracts 1 otherwise; both skip `None` and a negative word.
- **Immortal** = a negative count word. Every static object gets the word `0x8000000000000000` in
  front of it in `.rdata`; it is tested before any write, so `.rdata` stays read-only. `frozen(x)`
  (ADR-0020) later sets the same bit on heap objects.
- **Why not inside the kind word.** Bits 32..63 of the kind word are taken for `str` (code-point count)
  and are used below for the reference mask of tuples and closures. A count in the remaining 22 bits
  would cost no memory but would have to saturate at about two million owners (the object then leaks and
  its `__del__` never runs). Rejected for the first version; open question 1 says when to look again.

New flag bits in the kind word (bits 8 and 9 stay the `str` flags):

| Bit | Name | Meaning |
|---|---|---|
| 10 | `REFS` | list: the slots hold references (set where the list is made; the static type decides) |
| 11 | `FWD` | list: destroyed first to last (the columns of a dict); default is last to first |
| 12 | `FINALIZED` | object: its `__del__` has run, and never runs again |
| 13 | `VISITED` | reserved in the original design for an exit traversal mark |
| 32..63 | mask | tuple, closure: bit i set = component / capture i is a reference. For an object the same information is in the class descriptor (5.2); during destruction these bits of an object hold the cursor |

With `REFS`, the masks and the class id, the header of every object says where its references are. That
lets the destruction walk release children and lets type-erased rt code (`list[int]` columns that hold
objects) manage references.

**Cost.** 8 bytes per object. On the process heap that is 0 or 16 bytes per block (1.4): free when the
size today is 8 modulo 16 (list header 32 -> 40, tuple of 2, objects with an even number of fields),
16 bytes when it is 0 modulo 16 (objects with an odd number of fields, closures without captures); strings
on average 8. Every static object grows by 8 bytes of `.rdata`. To be measured in M1 (peak, image size).

**Strings.** The lazy tag write (`native/win/rtlib/core.tg:2125-2132`) stays; it touches the kind word, not
the count word. **Code-point cache:** `free_obj` of a `str` without the ASCII flag compares the entry
at `(p >> 4) & 7` with `p` and zeroes it when equal: one load and one compare per freed non-ASCII string,
nothing for ASCII strings (they are never cached, `:2138`). **Static strings:** `win_add_str`,
`win_sx_add_box` and `win_str_chars_table` emit the immortal word first; a table entry grows from 24 to 32
bytes (`WIN_STR_CHAR_SIZE`, and the address computation of `win_str_char_entry`, `:1974-1980`).

## 3. Semantics

Rule: **a value dies the moment its last owner gives it up.** Owners: a variable (local, module-level),
a field, a list element, a dict key or value, a tuple component, a closure capture, the pending-exception
slot, and a temporary until its consumer has finished. A parameter is not an owner (difference D1).
Dying means: `__del__` runs (once in the life of the object), then the object gives up what it owns, in
the order of 3.2, each child completely before the next, then its memory is returned.

**Observable** = the drop can run a `__del__` (`drop_observable`). The rules below bind the compiler for
observable drops. A value whose drop is not observable may be freed at any point after its last use and
not later than its Python point: nothing can tell.

### 3.1 When an owner gives up (each row measured against CPython 3.11)

| Event | Rule | CPython evidence (program `sem1` / `sem3`) |
|---|---|---|
| `x = v` | evaluate `v`, store, then release the old value of `x` | `x = W(20); x = W(21)`: `del 20` after `W(21)` exists |
| `del x` | release; `x` is unbound | |
| a variable bound in a loop body or an `if` arm | function scope: released when it is bound again, or at the end of the function | `t = W(100 + i)` in a loop: `del 100` at the second binding, `del 101` after the loop, at the function end |
| `for x in xs` | the loop owns the iterated value until the loop ends; `x` owns its element until it is bound again or its scope ends | `for w in mk(10)`: `del 10` when the loop ends, `del 11` when `w` is re-bound |
| end of a function | after the return value is computed: the locals in order of first binding in the source | `a, b, c = W(1), W(2), W(3)`: `del 1`, `del 2`, `del 3` |
| return value | moves to the caller: no count changes; a result nobody binds dies at once | `ret_temp()`: `del 7` before the next statement |
| temporary | dies as soon as its consumer has finished, not at the end of the statement: an argument right after the call returns, the base of `.field` right after the read, an expression statement at once | `print(use(W(10)), "after")`: `del 10` before the line is printed; `W(11).n` likewise |
| arguments | borrowed for the call. Several temporary arguments are released left to right after the call | `two(W(70), W(71))`: `del 70`, `del 71` |
| `o.f = v`, `xs[i] = v`, `d[k] = v` | store first, then release the displaced value | `del 35` after `xs[0] = W(37)` |
| `xs.pop()`, `d.pop(k)` | the element moves to the result | |
| `del xs[i]`, `del d[k]`, `remove`, slice deletion, slice assignment | the container is updated first; removed elements are released last to first | `del xs[1:3]`: `del 3`, `del 2` |
| `xs.clear()` / `d.clear()` | as the death of the container's content (3.2) | `del 34`, `del 33` / `del 43`, `del 44` |
| exception object | owned by the pending slot while it travels, then by the handler; dies at the end of the handler unless stored | `except E as e`: `del 50` after the handler body |
| closure | a capture is an owner for as long as the function value lives | `del 60` when the closure is dropped |

### 3.2 Order inside a dying value

| Kind | Order | CPython evidence |
|---|---|---|
| object | `__del__`, then the fields in slot order (`class_def` order, base class first) | `del outer`, then its fields (see D5 for the order) |
| list, tuple, closure | last element to first | `del 32`, `del 31`, `del 30`; tuple `del 46`, `del 45` |
| dict, set | entries in insertion order | `del 31`, `del 30`, `del 32` for `{"k": [W(30), W(31)], "j": [W(32)]}` |

A child with other owners only loses one owner. The order is depth first, so `[A, B]` destroys all of
`B` before `A`.

### 3.3 The end of the program

- **Normal end** (after the last module-level statement). CPython destroys nothing one by one: it runs
  the `__del__` of every object reachable from the module variables while all of them are still intact,
  in a breadth-first order. Measured (`exit1.py`): for `a = W(1); t = (W(2), W(3)); o1 = Outer(10, W(4));
  b = W(5); o2 = Outer(20, a); xs = [W(6), W(7)]; a2 = a; a = W(8)` the order is `8, outer 10, 5,
  outer 20, 1, 3, 2, 4, 7, 6`, and every `__del__` still reads `a` and appends to the module-level list.
  With an imported module (`sem3.py`): the direct values of the main file, then those of the module,
  then the next level.
  **Tigr exit cleanup** clears and releases counted module bindings. A release that
  removes the last owner enters the ordinary destruction walk. Static module drops
  and runtime scratch cleanup follow. See [M7 exit cleanup](#m7-exit-cleanup).
- **`sys.exit(n)`** and an **uncaught exception**: the exit walk runs, then the process ends with the
  status. Values owned only by frames that are still active are not finalized (D4).
- **Mutation during native list sorting.** A key that modifies the list raises `ValueError`.
  A handler can catch it and continue. If it terminates the process with status 70,
  module cleanup runs. On Linux x64, `--mem-stats` includes allocations still held by
  active frames. Windows x64 omits the counter line for this exit status.
- **Trap** (overflow, index, `None`, stack): nothing runs, no destructor, no report (ADR-0021 decision 5).
- **Exception unwinding:** when an exception leaves a function, the values the function owns are
  released, locals in order of first binding, innermost function first, before the handler runs (D2).
  A `finally` body runs before the values of its function are released.
- **`__del__` raises:** the exception does not leave the destructor. One line goes to standard error
  (`Exception ignored in C.__del__: <Class>: <message>`) and the program continues; a pending exception
  that was travelling is kept. CPython does the same with a longer text (measured, `sem2.py`). A trap
  inside `__del__` is a trap.
- **`__del__` resurrects its object** (stores `self` somewhere): the object lives on; when it dies again
  `__del__` does not run again (measured in CPython: one `del R 1`, silence at the second death).
- **Intact owning cycles leak** (ADR-0023 decision 6). Releasing exit roots leaves the
  owning edges within the cycle in place, so Windows native `--mem-stats` still reports
  their live allocations after cleanup. See [owning reference cycles](#owning-reference-cycles).

### 3.4 Deliberate differences from CPython

| | Difference | Why |
|---|---|---|
| D1 | A parameter is borrowed. An argument lives until the call returns, even if the callee re-binds or `del`s the parameter, and a temporary argument is released after the callee's locals. CPython: `def f(w): w = W(55)` called as `f(W(13))` prints `del 13` inside `f`; `use_local(W(12))` prints `del 12` before the callee's local `del 50` | One calling convention for direct, virtual and function-value calls, and no count traffic at a call: this is what "unique values pay nothing" rests on |
| D2 | Values of functions an exception unwinds through die during the unwinding. CPython keeps them until the handler ends, because the traceback holds the frames: `caught`, then `del 61`, `del 60`, `del 62` | Tigr has no traceback objects and no frames on the heap (open question 4) |
| D3 | Intact owning cycles retain their objects and keep their destructors from running, including at exit | ADR-0023 decision 6 |
| D4 | At `sys.exit` and at an uncaught exception that nobody can catch, values owned by active frames are not finalized. CPython unwinds first (`finally` runs, then `del 1`, `del 2`) | `sys.exit` is not an exception today and such a `raise` ends the program on the spot (`MIR.md:744-746`); open question 5 |
| D5 | Fields are released in slot order. CPython: in the order the attributes were first assigned (`self.b = b; self.a = a` releases `b` first) | The slot order is the layout; equal whenever `__init__` assigns in declaration order |
| D6 | Native exit cleanup releases module bindings in the order emitted by the compiler | Each counted binding gives up its own reference and destruction follows the last-owner rule |
| D7 | A temporary whose unique field is used in place (`make().items.append(1)`) lives until that use ends; CPython releases it right after `.items` | The field value has no count of its own while it is unique |
| D8 | Existing, unchanged: a closure captures by value (`MIR.md:625-631`), so a captured object lives as long as the function value even if the variable is re-bound; a trap runs nothing, where CPython raises an exception | Not part of this design |

`run` and `build` cannot differ from each other: both execute the same MIR, and the interpreter
implements the same rules (5.4).

## 4. Mechanism

**Counted kinds.** A kind is either *uncounted* (never released: today's behaviour) or *counted*
(every owner follows the protocol). The steps of section 8 move kinds from the first set to the second,
one group per step: unique lists and objects; shared lists and objects; `str` / `bytes`; tuples, closures,
dicts and sets. A container releases only children of counted kinds: the lowerer sets `REFS` and the
mask bits for exactly those. Leaking a kind that is not counted yet is safe; counting a kind halfway is not.

**Owned and borrowed values on the operand stack.** The lowerer knows for every expression node whether
its value is *owned* (fresh: a call result, a constructor, a display, a concatenation, `pop()`) or
*borrowed* (read from a variable, a field, an element). A consumer that keeps the value (a store, a
binding, `return`, a display item, a capture) needs an owned value: a borrowed one of a shared class is
made owned with `retain`; a borrowed one of a unique class is a move (the classifier's rule that the
source gives it up). An owned value that nobody keeps is released after its consumer.

**Unique values (`CL_UNIQUE`): no count traffic.** Bindings and stores are moves. A drop is `destroy`,
which does not read the count word. Where: for a non-observable type, at the classifier's drop rows
(they free earliest); for an observable type, at the Python points of 3.1. For those the lowerer does not
use the scoped rows: it stores `None` into the local at function entry, emits `load x`, `destroy` before a
re-binding and at every exit of the function, in order of first binding (`destroy` skips `None`), and stores
`None` after a move out of the variable.

**Shared values (`CL_SHARED`): the binding protocol** (`OWNERSHIP.md:776-780`). Every binding owns one
count: `retain` when it is bound from a borrowed value, nothing when bound from an owned one; `release`
when it is re-bound, deleted or its scope ends, in the same places and order as above. The drop rows of a
shared binding are not used.

**A unique container with children that may be shared.** The static type of the child decides the code,
the count word of the child decides at run time: the container's destruction calls `release` for a child
whose type is shared or of an always-counted kind (count word 0: destroy; positive: decrement; negative:
nothing), and `destroy` for a child of a unique type. A shared type never holds a unique one
(`OWNERSHIP.md:757-759`), so the reverse case does not exist.

**Field and element stores and loads.**

| Operation | Counts |
|---|---|
| `o.f = v`, `xs[i] = v` | `v` made owned; the store pushes the displaced value (`swap_attr`, `list_swap`); it is released (`destroy` for a unique type) after the store |
| `xs.append(v)`, display item, dict store, capture, tuple component | `v` made owned; the container takes it |
| `xs.pop()` | the element moves out: owned result, no count |
| read `o.f`, `xs[i]`, `d[k]`, a variable | borrowed: no count |
| `xs[a:b]`, `xs.copy()`, `xs + ys`, `xs * n` on a `REFS` list | the routine retains every copied element and marks the result `REFS` |

For `dict[str, int]`, bindings use the counted binding protocol. The table borrows the key
passed to insertion and retains it only when the key becomes a new entry. The key column is
a `REFS` list. Deletion clears the slot before releasing the stored key. Copy and update
borrow the source entry and use the same insertion path. String sets still use their own
insertion path.

**Borrowed reads that need no count.** A borrowed value is safe while its source cannot give it up:
(a) the source is a local or a parameter of the current function and the consumer cannot re-bind it
(closures capture by value, so a callee cannot); (b) the value is consumed by an instruction that calls no
user code (a field read, `len`, arithmetic, a comparison without `__eq__`); (c) the effect summaries
(`OWNERSHIP.md:231-240`) show that the consumer cannot cut the path the value was read from. In every other
case - a value read from a field, an element or a module variable and passed to a call that may store to
that place - the lowerer emits `retain` before and `release` after the consumer. For unique values the
classifier already guarantees (c): otherwise it is a finding and the value is shared.

**Deep structures: destruction is a loop, not a recursion.** The run time keeps a stack of the objects
it is destroying, linked through their count words (a dying object's count word is free) and a cursor
per object in a header word a dead object no longer needs:

| Kind | Cursor | Order |
|---|---|---|
| list | the length word, counting down (`FWD`: the capacity word, counting up) | last to first |
| tuple / closure | the `n` / `K` word, counting down | last to first |
| object | bits 32..63 of the kind word, counting up; the class descriptor says which slots are references | slot order |
| str, bytes | none | |

```
destroy(p):  finalize(p); if still dead: push p
  while the stack is not empty:
    q = top;  c = next child of q
    none left:        pop q; clear the cache entry of a non-ASCII str; free the slot block; free_obj(q)
    c is None or immortal:  continue
    count word of c > 0:    subtract 1
    else:                   finalize(c); if still dead: push c
finalize(c): if the class of c has __del__ and FINALIZED is clear: set it; save and empty the pending-exception
             slot and the stack head; call __del__; report and discard an exception it left; restore both;
             if the count word of c is now positive: subtract 1 and c is alive again (resurrected)
```

The order equals that of a recursion (depth first, 3.2), the machine stack does not grow, and no memory
is allocated to free memory. A 100,000-node or 10,000,000-node linked list costs the same stack as one
node. Drops that happen inside a `__del__` body run at once in a nested loop of their own (the stack
head was saved), as in CPython.

**What the classifier must export in addition** (nothing for M5; the rest by step):

1. `drop_observable(type)` as a public query (exists, `ownership/core.tg:1471`), and the order of first
   binding of the locals of a function (M6).
2. `rt/*.tg` analysed, its five findings fixed (M4), or its functions declared "manual" (5.3).
3. `dict` and `set` as owned types like `list`; tuples and closures with an owned component no longer
   a finding by themselves once those kinds are counted (M10).
4. For the always-counted immutable kinds (`str`, `bytes`, tuple, function value): per moving use of a
   local, "last use on every path" (a move) or not (a `retain`); and per binding, "borrow binding" (its
   source outlives it: no count). This is the existing state machine with "use after move" turned from a
   finding into a `retain` (M12, driven by the measurement of M9).
5. Per borrowed read passed to a call: rule (c) above (M8 can start with "always retain").

## 5. MIR and run-time interface

### 5.1 New MIR (to be added to `MIR.md` under the task IDs of the steps)

| Instruction | Stack | Meaning |
|---|---|---|
| `retain` | `v -> v` | `v` gets one more owner. `None` and immortal values: nothing |
| `release` | `v ->` | one owner of `v` is gone; the last one destroys it (section 4). `None`: nothing |
| `destroy` | `v ->` | the only owner of `v` is gone: destroyed without reading its count word. `None`: nothing. The debug run time traps when the count word is not 0 |
| `swap_attr NAME` | `v obj -> old` | `set_attr NAME`; pushes the value the field held, owned by the stack |
| `list_swap` | `v list int -> old` | `list_set`; pushes the displaced element |
| `mark_refs` | `list -> list` | sets `REFS` (after `list_new`, when the element type is a counted kind) |
| `tuple_new N MASK`, `fn_make F K MASK` | as today | `MASK` (decimal, optional, default 0): bit i = component / capture i is a reference of a counted kind |
| `class_refs C HEX` | declaration | after `class_def C`: which slots of `C` are references of a counted kind (bit i = slot i, base class slots first) |
| `global_refs N1,N2,..` | declaration | the module-level variables that hold references, in the order of the exit walk |

`retain`, `release` and `destroy` may carry the static type as an operand (`release str`,
`destroy list[int]`, `destroy C`) so that a back end can inline the cheap cases; the meaning does not
depend on it. Existing instructions keep their meaning: they move words and never count. A tuple or
closure with a reference at index 32 or above is described by a descriptor like a class (flag in the kind
word; detail left to M10). The lowerer emits none of this unless its caller asks (a flag set by
`own_compile`), so the WebAssembly driver, which lowers on its own (`MIR.md:1311-1313`), and
`ir_bridge.rs` are unaffected.

### 5.2 Drop functions, descriptors, run-time entry points

**No per-type drop function is generated.** The run time has one destruction loop (section 4) that reads
headers. Per class, each back end emits a *descriptor* in `.rdata`, indexed by class id:
`[slot count][address of the __del__ the class has or inherits, or 0][reference mask words]`, from
`class_def`, `class_refs` and the function table. `C.__del__` is an ordinary MIR function; for the
`under` / `can` analysis (`MIR.md:726-737`) every `__del__` is a root that is `under`, because the run
time catches what it raises.

| Entry point (emitted by `native/win/rtlib/core.tg`) | Contract |
|---|---|
| `rt.alloc_obj(size) -> p` | zero-filled; count word 0 at `p - 8` |
| `rt.retain(p)`, `rt.release(p)`, `rt.destroy(p)` | as the instructions; keep every register a leaf routine keeps today |
| `rt.exit_walk()` | 3.3; called by the entry point after the module-level code and by `sys.exit` |
| `rt.mem_report()` | section 7; only in images built with `--mem-stats` |

Primitives for rt files (resolved by `TypeChecker.rt_primitive` in [typeck/core.tg](typeck/core.tg)): `__rt_retain(w)`,
`__rt_release(w)`, `__rt_refs(xs) -> bool` (the `REFS` flag), `__rt_mark_refs(xs)`.

### 5.3 The run-time library in Tigr is type-erased

`runtime/collections.tg` moves elements as `int` in `list[int]` (`MIR.md:930-937`), so no inference can count
for it. Rule: **an rt routine that copies an element word into a second place retains it, and one that
drops an element word releases it, when the list has `REFS`**; a routine that returns one of its parameters
retains it; new lists copy the flag of their source. A dict or set marks its `keys` / `vals` columns at
creation (`rt_coll_hd_new` gets the two flags from the lowerer, which knows the static type) and sets
`FWD` on them; `rt_coll_hd_del`, the overwrite in `rt_coll_hd_set_*`, `clear`, `pop` and the set operations
release what they remove. The audit covers 239 `rt_` functions in 19 files (102 in `collections.tg`, 44 in
`str.tg`); most only read. It is done kind by kind with the steps (lists in M8, strings in M9, dicts in M10)
and checked by the leak counter on a test program per routine.

### 5.4 The three executors

| Executor | What changes | Files |
|---|---|---|
| Stack back end | the instructions of 5.1 (inline `retain` / `release` fast path: load `[p-8]`, test, add or call); object, tuple and closure creation through `rt.alloc_obj`; descriptors and the `global_refs` table; the entry and `sys.exit` call `rt.exit_walk` | `native/win/codegen/core.tg` (`:952-955`, `:1500-1503`, `:1571-1576`, `win_cg_line`), `native/win/rtlib/core.tg` (allocation in every routine that makes an object, the list routines for `REFS`, new routines), `native/win/pe.tg` (`:112-121`, tables, counters in `.bss`), `native/win/sized.tg` (`:142-151`, lists made by `buf_new`), `native/win/ffi/core.tg` (objects made from C data, if any: not verified) |
| SSA back end (interface only; its files are being rewritten on `sh/ssa2`) | lower `retain`, `release`, `destroy`, `swap_attr`, `list_swap`, `mark_refs` and the masks, as calls of `rt.retain` / `rt.release` / `rt.destroy` or inline; allocate objects with `rt.alloc_obj` (today `ssa_b_alloc`, `native/ssa/build.tg:317-328`, calls `alloc`). `release` and `destroy` of an observable type are calls with unknown effects (they run user code); of any type they end the lifetime of the value. Until then a function that contains a new instruction falls back to the stack back end (the existing per-function fallback, `native/README_WIN.md:2049`) | after the merge of `sh/ssa2` |
| Interpreter | a count per arena entry (parallel host lists for `strs`, `lists`, `objs`, `fns`), the same loop with a host list as the stack, `FINALIZED` / `REFS` / masks as host lists, free lists of arena indexes so that entries are reused, the exit walk, the counters. How tuples are stored there: not verified | `interp/mir_interp.tg` |
| `tigrc run --native` | nothing of its own: it runs the stack back end's image. Its counters are in the image's `.bss`, so the compiler's own allocations do not appear in them | `native/win/memrun.tg` (not verified that no change is needed) |

Front end: `pipeline/core.tg` (`MirLowerer`: the checklist A1-A14 of `OWNERSHIP.md:385-420` with
the instructions of 5.1 instead of the proposed ones; `exc_finish`, `:14889`, for the pads),
`ownership/core.tg` (exports), `tigrc.tg` (`--mem-stats`, `--mem-debug`; `tigrc run` must run the
analysis, which it skips today).

### 5.5 The allocator

Keep `HeapAlloc` / `HeapFree` until numbers say otherwise. What is known: 8 bytes of overhead and 16-byte
rounding per block (1.4); a list is two blocks, an empty dict nine. What decides a size-class allocator:
(1) M0's histogram of request sizes and the share of peak memory lost to overhead and rounding; (2) after
M9, the share of self-compile time spent in `HeapAlloc` + `HeapFree` (count of calls from `--mem-stats`
times the cost per call from a micro-benchmark); (3) ADR-0020: the process heap limits allocation from
several threads to 6x-13x, and its work package C10 already plans size classes with a per-thread free list.
Recommendation: one allocator for both needs, built when threads need it or when (2) is above a threshold
the lead sets; `rt.alloc_obj` / `free_obj` are the only places that change.

## 6. Threads (ADR-0020, ADR-0023 decision 4)

Counts are not atomic. That is correct when no object can be reached from two threads unless it is
immortal.

- **What the compiler checks, and where:** at every boundary of ADR-0020 section 2 (target, arguments
  and captures of a thread; `submit` / `map` / `for_each`; `join` / `result`; `Queue.put` / `get`;
  `Locked(...)`; `frozen(...)`; an exception leaving a thread), in `ownership/core.tg` together with
  work package C5: the value's type is sendable; a movable value is a `CL_UNIQUE` binding whose type is
  not shared, and it is moved. Otherwise a compile error (ADR-0023: the one place where "shared" stays an
  error) with the text of `--explain-shared` as the reason.
- **"Immutable" is not enough** (a correction to ADR-0023 decision 4 and ADR-0020 3.6). A `str` or tuple
  that two threads hold has one count word that both write. A unique object can hold such a string in a
  field. So the transfer routine (`runtime/thread.tg`, run time) walks the moved value by its headers: an
  immortal object is passed; an object with count word 0 is passed; a `str`, `bytes` or tuple with other
  owners is replaced by a private copy; any other object with other owners is a `ThreadError` (it cannot
  happen for a value the compiler accepted, and is the check for unanalysed code). A `list[u8]` has no
  `REFS`, so moving a buffer stays O(1). `frozen(x)` walks once and sets the immortal bit.
- **Per-thread run-time state** (in the thread context of ADR-0020 3.1): the destruction stack head, the
  pending exception, the code-point cache, the counters of `--mem-stats`. The lazy tag write of a `str`
  stores the same value from any thread.
- Module-level variables: rule R3 of ADR-0020 (thread code reads only thread-visible constants); those
  values are made immortal before the first thread starts. The exit walk runs on the main thread after the
  joins.

## 7. Verification

| Tool | What it is |
|---|---|
| `--mem-stats` | Native Windows and Linux x64 builds report `alloc`, `free`, and `live` on standard error after exit cleanup. Windows also reports peak and byte counts. |
| Interpreter ownership | Use `daomai run --interpret --mem-stats` to count guest slots. Default mode reclaims unpublished list and dictionary comprehensions on exceptions. Directly invoked lambdas are released after return or unwind. Ordinary arena behavior still applies to unclassified values. |
| [Native Windows leakmatrix](tests/check_leakmatrix.ps1) | Checks stdout in debug and release builds. For scaled cases it compares live blocks at the base workload and ten times that workload. Recorded failures, including intact owning cycles, must have their listed status. |
| Leak gate, new layer `tests/check_mem.ps1` in `check_all.ps1` | every `win_test_*.tg` and every corpus program with verdict SAME is built with `--mem-stats`; the output must be unchanged and `live=0`, except the programs listed in `tests/mem_cycles.txt` (each with the cycle named). While kinds are still uncounted the gate checks `live=0` for the counted kinds only |
| `--mem-debug` (build option) | `free_obj` fills the block with a pattern that is not a valid address, sets the count word to a poison value and keeps the block in a quarantine (first in, first out, a fixed number of megabytes) instead of freeing it. `retain` / `release` / `destroy` of a poisoned count word: `trap: use after free`; `destroy` of an object whose count word is not 0: `trap: unique value has other owners` (this tests the classifier's promise); a pointer read from freed memory faults and the existing handler (`native/README_WIN.md:2494`) reports it |
| Differential with CPython | `tests/mem_del_*.tg`, valid Python, expected output produced by CPython 3.11; one program per row of 3.1 - 3.3. A program that shows a difference D1-D8 has a hand-written expected file and a first line `# differs-from-cpython: Dn`. Run on the stack back end, the SSA back end, the interpreter and `run --native`; all four must agree with each other on every program |
| Stress shapes | a linked list of 100,000 and of 10,000,000 nodes dropped; a list of 1,000,000 objects; a dict of 1,000,000 entries and a dict of dicts 100,000 deep; an exception raised and caught 1,000,000 times in a loop (`peak` must not grow with the count); a closure made and dropped in a loop; strings built in a loop; a `__del__` that allocates, that raises, that resurrects; all with `--mem-stats` (`live=0`) and once with `--mem-debug` |
| Self-application | the compiler built with `--mem-debug` compiles itself and the test programs; the fixed point holds |

**Cost, measured at every step** with `tests/record_cost.ps1` (median of 5, before and after, same
machine state): self-compile seconds, peak working set, image size. From `--mem-stats` on the compiler's
own build and on the benchmark kernels: objects per kind, and the two numbers of ADR-0023 decision 7 - the
share of values that are counted (`--explain-shared` summary plus the always-counted kinds) and the count
operations executed per allocated object. Each step writes
`benchmarks/results/self-hosted/<date>-ono-<id>-<step>.md` with the raw samples. ADR-0003: these are
comparisons of Tigr with itself; nothing here supports a statement about Rust.

## 8. Steps

Each step is one worker and one merge. "Gate" always includes `check_all.ps1 -Gate round`, the fixed
point and `SSA-SELFCOMPILE-OK`; only what is added is named.

## 11. Linux native mapping trace

Use native x64 `--mem-stats` for live allocations and measure process RSS
after warmup. The [allocator pool gate](tests/check_linux_allocator_pool.sh)
uses a Tigr trace validator to inspect `mmap` and `munmap`. Linux keeps its
small-block arenas for the process lifetime, so persistent mappings can
represent allocator reuse.

| Step | Goal | Files | Gate added; measurement | After |
|---|---|---|---|---|
| M0 | `--mem-stats`, allocation side only: counts and bytes per kind and per size; report "what the 360 MiB are" | `native/win/rtlib/core.tg`, `native/win/pe.tg`, `tigrc.tg` | output of every program unchanged; the report | - |
| M1 | Layout: count word, immortal statics, `REFS`, masks, descriptors, `rt.alloc_obj`, `class_refs`; nothing is freed | `native/win/rtlib/core.tg`, `win_codegen.tg`, `win_pe.tg`, `win_sized.tg`, one function of `ssa_build.tg`, `pipeline.tg` (masks), `MIR.md` | corpus `regressions=0`; peak and image size before / after | M0 |
| M2 | Run time: `retain` / `release` / `destroy`, the destruction loop, cache invalidation, `--mem-debug`; the instructions of 5.1 in the stack back end; `check_mem.ps1` | `native/win/rtlib/core.tg`, `win_codegen.tg`, `tests/` | hand-written `.mir` programs: every kind freed, `live=0`, the 10,000,000-node list | M1 |
| M3 | Interpreter: the same instructions and counters | `interp/mir_interp.tg` | the `.mir` programs of M2 give the same output and counters | M1 (parallel with M2) |
| M4 | `rt/*.tg` strict-clean and analysed (the five findings; ADR-0023 decision 8) | `runtime/collections.tg`, `ownership/core.tg`, `tests/check_strict.ps1` | `--strict` over rt has no finding; the compiler's build still has 0 shared | - (parallel with M0-M3) |
| M5 | **Unique, non-observable lists and objects are freed** at the classifier's rows; `tigrc run` runs the analysis. Shared values and uncounted kinds leak as today | `pipeline/core.tg` (lowerer), `ownership/core.tg` | whole suite and self-compile under `--mem-debug` with no trap; self-compile seconds and peak: the first report | M2, M4 |
| M6 | **`__del__`** for unique objects: Python points for observable drops, `finalize`, `swap_attr` / `list_swap`, drops at exception pads | lowerer, `native/win/rtlib/core.tg` | `mem_del_*` for unique values against CPython; `native_loop_globals__004` and `process_io__015` become SAME | M5 |
| M7 | The end of the program: exit walk, `global_refs`, `sys.exit`, uncaught exceptions; the leak line after the walk | lowerer, `native/win/rtlib/core.tg`, `interp/mir_interp.tg` | `lists_native__012` gives CPython's output (the oracle's differs: a hand-reviewed expected file); exit programs against CPython | M6 |
| M8 | **Counts for shared lists and objects**: binding protocol, `retain` at stores, protected borrows, list routines of rt honour `REFS` | lowerer, `runtime/collections.tg`, `native/win/rtlib/core.tg` (`list_slice` ..) | `win_test_shared_*` and the 30 programs with shared values: `live=0`, no trap under `--mem-debug`; count operations per object | M5 (parallel with M6, M7: other functions of the lowerer) |
| M9 | **`str` and `bytes` counted** (naive protocol: every binding counts) | lowerer, `runtime/str.tg`, run time | self-compile seconds and peak before / after: this number decides M12 | M8 |
| M10 | Tuples, closures, dicts and sets counted; dict routines of rt; dict / set as owned types | lowerer, `runtime/collections.tg`, `ownership/core.tg` | `aggregates_native__018` becomes SAME (needs M7 and M8); `live=0` for every cycle-free program: the leak gate is complete | M9 |
| M11 | SSA back end lowers the new instructions | the SSA files | `check_ssa.ps1`: no function falls back because of them; kernels before / after | **the merge of `sh/ssa2`**, M2 |
| M12 | Fewer count operations: moves and borrow bindings for immutable kinds, rule (c) for borrowed reads | `ownership/core.tg`, lowerer | same output and `live=0`; count operations and seconds before / after | M9 (parallel with M10) |
| M13 | Stress suite, cost report over all steps, the allocator measurement of 5.5 | `tests/`, `benchmarks/results/self-hosted/` | the report | M10 |
| M14 | The thread rule of section 6 | `ownership/core.tg`, `runtime/thread.tg` | with ADR-0020 work packages C5 / C6 | M10, ADR-0020 |

- Value early: M5 lowers the compiler's own memory only as far as lists and objects carry it; if M0
  shows that strings dominate, M9 moves before M8 (it needs M2 and the `str` part of 5.3 only).
- Parallel: M0-M1-M2 are a chain in the same files; M3 and M4 run beside them; M6, M7 and M8 touch
  different parts of the lowerer and merge one after another; M12 beside M10.
- Only M11 waits for `sh/ssa2`. M1 changes one function there (`ssa_b_alloc`); whoever merges second
  takes that line. Everything else reaches SSA builds through the fallback.
- Must not break at any step: the fixed point (stage 1 = 2 = 3); the compiler's sources strict-clean;
  the wasm driver and `ir_bridge.rs` (drop lowering off for them); determinism of the MIR.
- The corpus programs: `native_loop_globals__004` and `process_io__015` pass after M6 (all their
  values are unique); `aggregates_native__018` after M10 (it needs counted tuples, a shared class and the
  exit walk); `lists_native__012` gives CPython's output after M7, which is not the oracle's: the corpus
  runner needs a per-program expected output for it, or its verdict stays WRONG-OUTPUT.

## 9. Open questions

| # | Question | Recommendation | What decides it |
|---|---|---|---|
| 1 | Count word before the object (8 bytes) or 22 bits inside the kind word (0 bytes, saturating) | the word before the object | M1's measurement: look again only if peak memory grows by more than the lead accepts |
| 2 | Should `str` (and tuples, closures) get ownership states so that most count operations disappear | yes, as M12, after M9 has a number | self-compile time after M9 against M8 |
| 3 | `dict` / `set` as owned types in the classifier (unique when one owner uses them) | yes, in M10; ADR-0020 asks for it too | none needed: since ADR-0023 an alias is a class, not an error |
| 4 | Emulate CPython's "locals of unwound frames live until the handler ends" (D2) by parking them on the exception object | no | a program of the Python scoreboard that depends on it |
| 5 | `sys.exit` as the exception `SystemExit` (unwinds, runs `finally`, removes most of D4) | yes, as a task of the exception work, not of this family | owner or lead: it changes what `finally` does at exit |
| 6 | Run the `__del__` of leaked cycles at exit (a list of the live objects of classes with `__del__`, two words per such object) | not now; first let `--mem-stats` name the classes of live objects | how many scoreboard programs build cycles with destructors; then the collector question of ADR-0023 decision 6 |
| 7 | Field release order: slot order (D5) or the order of first assignment in `__init__` | slot order; if needed, lay out the slots in `__init__` order instead of adding a second order | a scoreboard program that shows it |
| 8 | Borrowed arguments (D1) or arguments owned by the callee | borrowed | measured cost of the alternative on the kernels, and scoreboard programs that re-bind a parameter holding the last reference |
| 9 | `--mem-stats` as a build option or always present behind an environment switch | build option | cost of counters in every image |
| 10 | Does the interpreter reuse arena entries or only count | reuse, so that it passes the leak gate and stays a full oracle | effort in M3 |

## 10. Where ADR-0023 needs a correction

1. **Decision 4** ("unique or immutable" may cross threads): immutable values still have a count word
   that every holder writes. Section 6 gives the rule that works with non-atomic counts (copy counted
   immutables that have other owners, or make them immortal).
2. **Decision 5** ("for a unique value the compiler places the drop statically at that same point"):
   true as a goal, false for today's drop rows, which are the Rust-hosted checker's (reverse order,
   loop and arm scopes, temporaries to scope end) and differ from CPython in every one of these
   (measured, 3.1). The rows are usable as they are only for non-observable values; observable ones need
   the Python points (M6). Full equality with CPython is not reachable without giving up borrowed
   arguments (D1) and without tracebacks (D2).
3. **Decision 8** (the compiler does not depend on the count path): "strict-clean" covers lists and
   objects only. Strings, tuples, closures and dicts are outside the classifier and can only be counted,
   so the compiler's speed will depend on string counts until M12; and rt code is type-erased, so it
   follows a hand-written protocol (5.3) that no inference can check, only the leak gate and `--mem-debug`.
