# Importing a Tigr module

Every library should document a public import name. The repository and its release use a distribution name such as `tigr-base64`. Source code uses the import name listed in `update.json`, such as `base64`.

```python
import base64

print(base64.b64_encode([84, 105, 103, 114]))
```

Save the example as `app.tg`. On Windows x64 and Linux x64, use
`daomai install tigr-base64` in the project directory. The [README](../README.md#modules)
describes the HTTPS requirements. For a private module release, set
`DAOMAI_GITHUB_AUTH` in the current process to an `Authorization: Bearer <token>`
header for a token with read access to the module repository, and keep the
credential outside project files. For manual installation, place the source under
`modules/` and keep its layout, such as `modules/base64.tg` or
`modules/base64/__init__.tg`.

```sh
daomai run app.tg
daomai build app.tg -o app
```

On Windows use `-o app.exe`. The example prints `VGlncg==`.

DaoMai searches from the source directory through its parents. It uses a
project-local `module/` folder first, then the nearest project's `modules/`
folder and any dependency directories listed in its registry lockfile. A
local `module/` folder also permits the explicit namespace spelling
`from module.daomaiui.mcp import start`: the project root is searched after
the `module/` root. The project can contain just `app.tg` and `module/` (or
the package-managed `modules/` folder).
The same imports work when invoked from another working directory. Project
module paths come after local source files and explicit `--path` options.

## Layout for new libraries

Use a single public import name by default. Choose a stable identifier and use it consistently in `update.json`, the public source file, README and consumer tests.

```text
tigr-example/
├── update.json
├── README.md
├── example/
│   ├── __init__.tg
│   └── _codec.tg
└── tests/
    └── test_public_api.tg
```

```json
{
  "name": "tigr-example",
  "description": "Example arithmetic module for Tigr.",
  "imports": ["example"],
  "verified_targets": ["windows-x64", "linux-x64"],
  "latest": "v0.1.0",
  "versions": {
    "v0.1.0": {
      "url": "https://github.com/OWNER/tigr-example/releases/download/v0.1.0/tigr-example-v0.1.0.zip",
      "sha256": "<SHA-256 of the published ZIP>",
      "date": "YYYY-MM-DD",
      "dependencies": {}
    }
  }
}
```

Keep `update.json` in the repository. Build the ZIP from the package sources and applicable licenses, upload it to the GitHub Release, and record its digest in `update.json`. List only targets checked against the release. DaoMai resolves imports from the source paths. On Windows x64 and Linux x64, `daomai install` accepts a package ID or its exact HTTPS GitHub Release ZIP URL under `conkiubebong`. DaoMai reads `update.json` at the selected tag, verifies the registered URL and SHA-256, and checks the archive for a README, license and declared import entry points before installing it.

`daomai install` also installs what the selected release lists under `dependencies`, and what those releases list in turn, at the declared versions. When two releases ask for one module, the declaration closest to the modules you named wins, then the higher version. A module already in `modules/` is kept; if it is older than a declaration asks for, DaoMai prints the command that upgrades it, and `-y` upgrades it directly. It is never downgraded. `--no-deps` installs only the modules named, and `--locked` installs only the one pinned package.

For a pinned dependency, run `daomai install --locked tigr_base64-0.0.1` from the project directory, using the exact package ID and version from `tigr.modules.lock`. DaoMai requires one complete matching package record and verifies the resolved release metadata and ZIP against its SHA-256. The installer leaves the lockfile byte-for-byte intact and can fetch the same verified asset through the API or browser download URL.

- Use `example.tg` for a single file and `example/__init__.tg` for a package. Both expose the same import name. A package initializer can re-export public functions with `from ._codec import encode`.
- The loader checks the flat file before the initializer within each search directory. Ship one of those two entry points for a given import name.
- Introduce internal files when a responsibility grows. Keep command entry points, tests, examples and benchmarks outside the public API. Use explicit calls for initialization that opens files, sockets or windows.
- Preserve existing documented import names across compatible releases. Some existing packages export several names. For example, the current `tigr-http` preview exposes `from tigr_http_router import Router`.
- Record direct dependencies under the applicable version in `update.json`. The README should show at least one complete import example. Test that example from outside the module checkout with the extracted release files.

Dependencies installed by a different project stay outside the automatic search paths.
