# DaoMai command driver

This directory includes the command driver from [tigr-daomai](https://github.com/conkiubebong/tigr-daomai), paired with this compiler by the revision in [UPSTREAM](UPSTREAM). It lets a Tigr source checkout build the complete command from local sources.

DaoMai handles project selection, workspace settings, module installation and build orchestration. [The compiler](../compiler/) owns the language frontend, native code generation, VM and runtime. See [building from source](../docs/self-hosting.md).

`daomai install MODULE-VERSION` first uses the GitHub Releases API. If an
unauthenticated API request is rate-limited, a pinned version falls back to the
tag's raw `update.json` and deterministic release ZIP URL. The ZIP SHA-256,
module identity and archive layout are still verified before publication.

The installer records the verified release version and ZIP digest alongside the
extracted files in `modules/<package>/.tigr-installed`. A matching project lock
and receipt allow a repeat install to reuse those files. When a checkout changes
the package lock entry or an installation predates receipts, pass `-y` to repair the copy or
`-n` to keep it. A repair preserves the previous copy in `modules-replaced/`.
