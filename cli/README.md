# DaoMai command driver

This directory includes the command driver from [tigr-daomai](https://github.com/conkiubebong/tigr-daomai), paired with this compiler by the revision in [UPSTREAM](UPSTREAM). It lets a Tigr source checkout build the complete command from local sources.

DaoMai handles project selection, workspace settings, module installation and build orchestration. [The compiler](../compiler/) owns the language frontend, native code generation, VM and runtime. See [building from source](../docs/self-hosting.md).

`daomai install MODULE-VERSION` first uses the GitHub Releases API. If an
unauthenticated API request is rate-limited, a pinned version falls back to the
tag's raw `update.json` and deterministic release ZIP URL. The ZIP SHA-256,
module identity and archive layout are still verified before publication.

Run a source file with `daomai lam_viec` or `daomai run lam_viec`. Both look for a file named `lam_viec` in the current directory, then `lam_viec.tg`. You can also specify a relative or absolute path. To run a file named after a command, use an explicit path such as `daomai ./run`.

On Linux x64, use `daomai run --native app.tg -- args` to build and execute a
temporary native image in the working directory. The program inherits the
environment and standard streams. DaoMai passes each argument through
unchanged, returns the program's exit status, and removes the image when
the program finishes. Use `--mem-stats` to report native allocation counts.
Plain `daomai run` on Linux uses the interpreter.

The installer derives an empty `modules/<package>/.tigr-installed-<hash>/`
directory from the verified release version and ZIP digest. On Windows, when
the hex receipt would exceed the host's path limit, the installer uses
`.r-<base32>/` with the same full receipt digest. A matching project lock and
either receipt allow a repeat install to reuse those files. When restoring a
missing package, the installer keeps one lock record for a matching version and
ZIP digest, including when the download uses another official asset URL. If a
checkout changes the lock entry or an installation predates receipts, pass `-y`
to repair the copy or `-n` to keep it. A repair preserves the previous copy in
`modules-replaced/`.
