# Observing module invalidation

From a checkout with the [self-hosting dependencies](../../self-hosting.md),
run the following command with a native compiler built from the same revision.

```sh
python3 compiler/tests/check_module_shadow.py /absolute/path/to/daomai
```

This builds a separate probe in a temporary directory. Each edit starts a fresh
probe process, runs the full front end and ownership checker, then compares
`daomai check --strict` with a fresh `build --strict --no-cache`. Rejections must
match on structured diagnostics. Accepted executables must print the values
specified in the history. A new output path per step keeps the clean builds
independent, including on hosts that cache executable signatures.

The report lists the user sources visited by the loader in `processed`. On
failure the probe repeats loading to recover the read set because the front end
retires failed sessions. `recheck` predicts which modules need semantic analysis.
`recode` includes every transitive importer of those modules because this pilot
has no record of inlined bodies or specializations. For example, changing only
the implementation of `tax.rate` requires checking `tax` and potentially
regenerating `tax`, `prices` and `app`. The independent `display` branch stays
out of both predictions.

The Python test driver replaces a checksummed JSON snapshot after each edit.
It includes source and runtime digests, the ordered search paths, absent paths,
the resolved file and imported symbol for each edge, and declaration facts.
Only file paths and names identify declarations across processes. A renamed
import replaces the old edge even when both files have identical content.

The pilot recognizes explicit, fixed-arity integer signatures without ownership
effects and simple integer literals. Class field order, field types and
constructor moves are recorded. A class reader is conservatively rechecked
when the provider needs checking because these facts omit method semantics.
A failed check, rejected cycle, unreadable snapshot, change in negative lookups
or missing contract forces full analysis. The loader currently rejects circular
imports. Supporting accepted cycles would require grouping their members.

This test covers direct source builds with explicit search paths. It does not
model project discovery, feature selection or compiler flags. No compiler
command reads the snapshots. Keep reuse disabled until differential validation
covers at least 1,000 reproducible edit histories per host without stale output,
diagnostic divergence or unexplained failures.

## Generated histories

To exercise more edits, select a contiguous range of integer seeds.

```sh
python3 compiler/tests/check_module_shadow_seeds.py /absolute/path/to/daomai --seed 0 --count 1001
```

Each seed creates a new project and snapshot. Six steps cover a clean start,
body and signature edits, rejection, repair, and a module rename or display
edit. The rejection rotates across ownership, missing input, cycle, type and
arity errors. The test compares incremental and forced builds on status,
diagnostics and executable digests. It runs each successful clean image and
checks the printed value. For ownership errors the probe's source location
and message must also agree with the forced build. Replay a failure with the
last printed seed and `--count 1`. Separate processes may run disjoint ranges.
