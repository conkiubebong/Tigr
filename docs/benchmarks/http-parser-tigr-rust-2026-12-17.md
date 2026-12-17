# HTTP header parser baseline (2026-12-17)

This is a runtime/code-generation comparison. Build time is excluded. Both
programs parse the same 335-byte HTTP/1.1 request head 20,000 times on the same
Windows host (Intel Xeon E5-2686 v4, 18 cores/36 logical processors).

| implementation | parser | throughput | release image |
| --- | --- | ---: | ---: |
| Tigr/DaoMai 0.2.28 | `tigr_http.parser.parse_request_head` | **66,688 req/s** (21.31 MB/s), 5-run median; range 62,761–68,406 | 204,288-byte ViewBoost native image* |
| Rust 1.100.0 | `httparse` 1.10.1 | **3,353,847 req/s** (1,071.49 MB/s), 5-run median; range 3,334,000–3,975,747 | 1,258,073-byte benchmark image |

With the same Tigr fixture built using `--mem-stats`, the full three-part run
reported `alloc=761552 free=761552 live=0 peak=75516983 bytes=364676537`.
The parser portion therefore performs roughly 38 managed allocations per
request (the body tests account for the remainder), while still returning to
`live=0`; this is a real allocation-shape bottleneck, not a leak.

`*` The Tigr number is from the release-native `tigr_http` benchmark fixture;
the image-size column records the separately built ViewBoost `app/run.tg`
release image used by the integration smoke, not the benchmark's temporary
executable. Rust compilation and Tigr compilation are intentionally absent from
the timing.

## Interpretation

This is not a network comparison: no sockets are used. The Tigr parser creates
managed request/header values and crosses the current managed-list/string
runtime on every iteration, while `httparse` writes into a stack header array.
The first optimization targets are therefore parser allocation shape and
temporary ownership traffic; only after a no-allocation/arena experiment should
the result be attributed to instruction selection or branch prediction.

The median parser gap in this run is about **50.3x**; it is a baseline, not a
claim that all Tigr code is 50x slower.
The next paired probe should keep the same input and report parse-only time,
allocation count, peak RSS, and a version using reusable parser storage.
