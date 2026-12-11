---
name: tigr-repository-layout
description: Choose and apply the directory tree for a tigr-* repository. Use when creating or restructuring a Tigr module, platform module, toolkit or application, or when recording how modules depend on each other.
---

# Tigr repository layout

Each package lives in its own `tigr-<name>` repository. Pick one kind below before adding or moving files. The [module import standard](../../docs/modules.md) and the [module authoring skill](../../module/SKILL.md) cover imports and releases.

## Common files

Every kind has `README.md`, `MODULE_MAP.md`, a license, `tests/` and `.gitignore`. A repository that `daomai install` can fetch also has `update.json`.

## Library

Portable code with no operating system calls.

```text
tigr-<name>/
├── <name>/
│   ├── __init__.tg
│   └── _internal.tg
├── tests/
└── update.json
```

A small library can ship `<name>.tg` instead of the package folder. Ship only one of the two.

## Platform module

Code that calls operating system APIs.

```text
tigr-<name>/
├── <name>/
│   ├── __init__.tg      portable API and types
│   ├── windows/
│   └── linux/
├── tests/
└── update.json
```

Consumers import an adapter by its full path, such as `from <name>.windows.host import value`. Keep shared behavior in the portable files. List a target in `verified_targets` after running the release on it.

## Toolkit

A core library with command-line, server or agent entry points.

```text
tigr-<name>/
├── <name>/              importable core
├── cli/
├── mcp/
├── skills/
├── packaging/
├── tests/
└── update.json
```

The core imports nothing from `cli/` or `mcp/`.

## Application or UI

A program that people run, or a widget toolkit.

```text
tigr-<name>/
├── <name>/
│   ├── __init__.tg
│   ├── widgets/         one file for each reusable control or control family
│   ├── features/        one folder for each user-facing feature
│   └── platform/        window, input and device adapters
├── assets/
├── examples/
├── packaging/
├── tests/
└── main.tg              applications only
```

Create a folder only when it has content. A UI toolkit that others install keeps `update.json` and leaves `examples/` out of its release ZIP.

## Dependencies between modules

- Declare every module that the released sources import directly, under that version's `dependencies` in `update.json`. Do not rely on a dependency of a dependency.
- Keep dependencies one-way. A lower-level module does not import its consumers.
- List each direct dependency and the files that use it in `MODULE_MAP.md`.

## Working files and Git

Keep plans, task notes, agent memory, caches and build output out of Git. Start `.gitignore` with:

```gitignore
work/
planning/
__tgcache__/
*.exe
*.zip
```

Review the staged file list before a commit. Commit or push only when the repository owner asks.

## Restructuring an existing repository

Preserve published import names and signatures. Move one responsibility at a time, run the tests after each move, then verify the packaged ZIP from a clean consumer.
