# Build Manifest (`tigr.toml`) — G3 Specification

Specification for the `tigr.toml` project manifest and project-root discovery,
implemented in ONO-0101.

---

## 1  Manifest Format

A `tigr.toml` file is placed at the root of an Tigr project.  It is a strict
subset of [TOML](https://toml.io/en/v1.0.0); only the constructs described here
are meaningful.  Unknown sections and keys are silently ignored.

```toml
[package]
name    = "my-app"
version = "0.1.0"
tigr   = "0.2"          # language version gate (informational in this SDK)

[[bin]]
name = "my-app"
path = "src/main.tg"    # relative to the directory that contains tigr.toml

[[bin]]
name = "helper"
path = "src/helper.tg"

[[lib]]
name = "mylib"
path = "src/lib.tg"

[dependencies]
# future: pkg = "1.0"
```

### 1.1  `[package]`

| Key       | Type   | Required | Description                             |
|-----------|--------|----------|-----------------------------------------|
| `name`    | string | yes      | Package name                            |
| `version` | string | yes      | Package version (semver)                |
| `tigr`   | string | no       | Minimum language version                |

### 1.2  `[[bin]]`

Declares a binary target.  Multiple `[[bin]]` entries are allowed; they are
ordered by their position in the file.

| Key    | Type   | Required | Description                               |
|--------|--------|----------|-------------------------------------------|
| `name` | string | yes      | Name used by `--bin <name>`               |
| `path` | string | yes      | Source file path, relative to project root |

### 1.3  `[[lib]]`

Declares a library target.  Multiple `[[lib]]` entries are allowed.

| Key    | Type   | Required | Description                               |
|--------|--------|----------|-------------------------------------------|
| `name` | string | yes      | Library name                              |
| `path` | string | yes      | Source file path, relative to project root |

### 1.4  `[dependencies]`

Reserved for future use.  Entries in this section are silently ignored by this
SDK version.

---

## 2  Project-Root Discovery

When `tigr build`, `tigr run`, `tigr check`, or `tigr test` is invoked
**with no source-file argument**, the driver performs a project-root walk:

1. Start at the current working directory.
2. Look for a file named `tigr.toml` in the current directory.
3. If not found, move to the parent directory and repeat.
4. Stop (without error) when the filesystem root is reached and no manifest was
   found; the caller decides what to do (see §3).

The first `tigr.toml` encountered wins.  The directory that contains it
becomes the **project root** and all `[[bin]]`/`[[lib]]` paths are resolved
relative to it.

---

## 3  Command Behaviour Without a Source-File Argument

| Command         | No arg, manifest found       | No arg, no manifest           |
|-----------------|------------------------------|-------------------------------|
| `build`         | Build the first `[[bin]]`    | E0901 (see below)             |
| `run`           | Run the first `[[bin]]`      | E0901 (see below)             |
| `check`         | Check the first `[[bin]]`    | E0901 (see below)             |
| `test`          | Run tests (planned)          | E0901 (see below)             |

### 3.1  `--bin <name>`

The `--bin <name>` flag selects a specific `[[bin]]` entry by name instead of
using the first entry.  It is valid only when no explicit source file is given.

```
tigr build --bin helper
tigr run   --bin helper -- arg1 arg2
```

### 3.2  Error Codes

| Code   | Condition                                                                 |
|--------|---------------------------------------------------------------------------|
| E0901  | No `tigr.toml` found and no source file given                           |
| E0901  | `--bin <name>` given but no matching `[[bin]]` entry in `tigr.toml`     |
| E0901  | `tigr.toml` has no `[[bin]]` entries and `build`/`run`/`check` is used  |

Error message for missing manifest:
> `no tigr.toml found; pass a source file or run from a project root`

---

## 4  Implementation Notes

- The TOML parser used by this SDK is a minimal inline parser that handles only
  the constructs listed in §1.  Third-party TOML libraries are intentionally
  excluded (ADR-0003: zero third-party crates in the bootstrap frontend).
- Path separators in `path` values are stored as given; on Windows both `/` and
  `\` are accepted by the OS when the path is joined with the manifest root.
- An unreadable `tigr.toml` file (permissions, I/O error) is treated the same
  as a missing one: the walk continues up to the next candidate.
