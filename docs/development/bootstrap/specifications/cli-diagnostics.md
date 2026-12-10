# Diagnostics and CLI Specification

This document defines the diagnostic error codes and CLI contract for the Tigr bootstrap SDK.

---

## Registry error codes (E0950–E0969) — `tigr install`

Reserved range: **E0950–E0969** (registry / package manager).  Implemented as of ONO-0104.

| Code | Meaning |
|---|---|
| `E0950` | Package not found — HTTP 404 response or the `update.json` file is missing at the expected URL |
| `E0951` | SHA-256 mismatch — the downloaded artifact's digest does not match the value in `update.json` |
| `E0952` | Network error — connection refused, timeout, or network disabled via `TIGR_NO_NETWORK=1` |
| `E0953` | Invalid `update.json` — the manifest file cannot be parsed or is missing required fields |

### E0950 — package not found

Emitted when:
- The registry returns HTTP 404 for the `update.json` URL.
- The `update.json` exists but the requested version key is absent.

### E0951 — SHA-256 mismatch

Emitted after download when the hex SHA-256 of the artifact does not equal the `sha256` field
in the version entry.  The download is discarded and no files are written to `modules/`.

### E0952 — network error

Emitted when:
- `TIGR_NO_NETWORK=1` is set and an HTTP/HTTPS fetch is attempted.
- The underlying HTTP transport reports a connection error or timeout.

### E0953 — invalid `update.json`

Emitted when the `update.json` bytes cannot be parsed as the expected JSON structure, or when
required fields (`url`, `sha256` per version entry; `latest` at the top level) are absent.
