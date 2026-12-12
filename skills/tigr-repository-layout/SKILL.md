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

## Large application

A production application with multiple sub-applications, a layered domain, and a UI. Keep the top-level flat: aim for 8–12 folders. Merge related responsibilities before creating a new top-level name.

```text
<app>/
├── app/                 all UI for the main window
│   ├── widgets/         reusable controls (theme, icons, shared widgets)
│   ├── features/        one subfolder per user-facing screen or mode
│   │   ├── <view_a>/
│   │   └── <view_b>/
│   ├── <panel>/         complex panels that don't fit a single feature folder
│   └── platform/        window creation, input, OS dialogs
│
├── core/                business logic — no UI, no device I/O
│   ├── devices/         device discovery and state
│   ├── video/           codec, decode pipeline, frame types
│   └── shell/           shell ops, background workers
│
├── <sub-app>/           a full sub-application with its own src/, tests/, entry point
│
├── native_logic/        platform-native helpers (prefs, OS state, permissions)
├── updater/             self-update flow (separate deployable)
│
├── docs/
├── tests/               integration tests
├── tools/               dev scripts, code-map, audit helpers
│
├── main.tg              application entry point
├── build_native_*.ps1   build helpers (one per host)
└── run_tests.ps1
```

**Rules:**
- `app/` absorbs all UI folders (`gui/`, `control_panel/`, `single_device_view/`, widget libraries). Never create a new top-level folder for a UI view — put it in `app/features/<view>/`.
- `core/` absorbs all stateless domain folders (`video/`, `devices/`, `shell/`, `workers/`). A folder goes into `core/` when it has no window, dialog, or platform-window dependency.
- A sub-application (its own window and entry point) gets its own top-level folder, not a subfolder of `app/`.
- Private or vendored packages belong in `package/` (gitignored); public installed modules belong in `modules/` (gitignored). Neither appears in imports — use module names.
- `.gitignore` must cover: `work/`, `planning/`, `package/`, `modules/`, `out/`, `__tgcache__/`, `*.exe`, `*.zip`. Agent notes, porting plans and build output never enter git.
- Porting notes (`PORT_*.md`), one-off repros (`repros/`), and agent working dirs (`.agents/`) belong in `work/` or are deleted — not committed to the repo root.

**Example — DaoMaiViewPhone-Tigr (905 .tg files, Android remote-control app):**

```text
DaoMaiViewPhone-Tigr/
├── app/
│   ├── widgets/           (was: ui_library/)
│   ├── features/
│   │   ├── control_panel/ (was: control_panel_zoom/)
│   │   ├── device_view/   (was: single_device_view/)
│   │   └── wall/          (was: wall/)
│   ├── fnpanel/           (was: gui/fnpanel/)
│   ├── wiring/            (was: gui/wiring/)
│   └── platform/          (was: gui/ — window_windows.tg etc.)
├── core/
│   ├── devices/           (was: devices/)
│   ├── video/             (was: video/)
│   └── shell/             (was: shell/ + workers/)
├── active-viewcontrol/    sub-app: own entry point, AVC server, TLS
├── native_logic/
├── updater/
├── docs/
├── tests/
├── tools/
├── app_main.tg
├── build_native_windows.ps1
├── build_native_linux.sh
└── run_tests.ps1
```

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
