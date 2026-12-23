---
name: tigr-repository-layout
description: Choose and apply the directory tree for a tigr-* repository. Use when creating or restructuring a Tigr module, platform module, toolkit or application, or when recording how modules depend on each other.
---

# Tigr repository layout

Each package lives in its own `tigr-<name>` repository. Pick one kind below before adding or moving files. The [module import standard](../../docs/modules.md) and the [module authoring skill](../../module/SKILL.md) cover imports and releases.

## Common files

Every module and toolkit has `README.md`, `MODULE_MAP.md`, a license, `tests/` and `.gitignore`; an application uses the tree in "Application (project)". A repository that `daomai install` can fetch also has `update.json`.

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

## UI toolkit

A widget library that others install.

```text
tigr-<name>/
├── <name>/
│   ├── __init__.tg
│   ├── widgets/         one file for each reusable control or control family
│   └── platform/        window, input and device adapters
├── assets/
├── examples/            left out of the release ZIP
├── tests/
└── update.json
```

## Application (project)

A program that people run. Every application project uses this tree; create a folder only when it has content. The detailed template, with file names, the small-project form and the old-to-new table, is [references/project-tree.md](references/project-tree.md).

```text
<app>/
├── main.tg              the only entry point
├── app/
│   ├── core/            logic without UI; native helpers in core/logic/
│   ├── widgets/         reusable controls
│   ├── features/        one folder for each user-facing screen
│   └── platform/        window, input and device adapters
├── updater/             self-update flow
├── <sub-project>/       a second program with its own entry point, kept whole
├── resources/
├── tools/               helper and build scripts
├── docs/
├── test/
│   ├── unit/            mirrors the source paths
│   ├── ui/              UI tests through MCP
│   ├── support/
│   └── run_tests.ps1    the single test command
├── modules/             installed modules, never committed
├── work/                logs and builds, never committed
└── README.md
```

Rules:

- Keep one entry point, `main.tg`. It starts the application and passes on the exit code; logic lives in `app/`.
- All application code goes into `app/`. `app/core/` never imports the UI folders next to it.
- Do not create `tigr.toml` or `tigr.lock` in a project.
- Installed modules live in `modules/` (gitignored) and are imported by module name.
- `.gitignore` covers `work/`, `modules/`, `__tgcache__/`, `*.exe`, `*.zip`.

### Removing old forms

When restructuring, move the content, fix every import and script, then delete the old path. Do not leave both.

| Old | New |
| --- | --- |
| `app_main.tg`, per-platform root entry points | `main.tg` |
| `core/`, `native_logic/` at the root | `app/core/`, `app/core/logic/` |
| `tests/` | `test/unit/`, `test/ui/`, `test/support/` |
| root `run_tests.ps1` | `test/run_tests.ps1` |
| root build scripts | `tools/` |
| `out/`, `planning/`, scratch and one-off repro folders | `work/` or delete |

Check for uncommitted and untracked work before deleting anything.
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
