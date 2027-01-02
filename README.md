<div align="center">
<img src="assets/branding/logo.png" alt="DaoMai logo" width="112">

# Tigr

A statically typed language with Python-like syntax, ownership and native machine code. The compiler is written in Tigr. The command is `daomai`.

[Download](https://github.com/conkiubebong/Tigr/releases) · [Quick start](#quick-start) · [Commands](#commands) · [Modules](#modules) · [DaomaiUI Inspector](#daomaiui-inspector) · [Skills](#skills)
</div>

## Install

Choose the compiler for your host from the [latest stable release](https://github.com/conkiubebong/Tigr/releases/latest).
On Windows use the versioned per-user `setup-tigr-<version>.exe` or extract the embeddable ZIP.
On Linux extract the archive and add its directory to `PATH`, or invoke the
executable by its absolute path. Keep `runtime/` beside the executable and keep the
name `daomai.exe` on Windows or `daomai` on other hosts.

```sh
daomai target list
```

The Windows setup can optionally register the per-user PATH entry; open a new
Command Prompt after installation before invoking `daomai`. Every release also
contains portable Linux, macOS Intel/Apple Silicon and Android ARM archives,
source archives and `SHA256SUMS`.

## Quick start

Save this program as `hello.tg`.

```tigr
def fibonacci(n: int) -> int:
    if n <= 1:
        return n
    return fibonacci(n - 1) + fibonacci(n - 2)

print(fibonacci(10))
```

Run the program or build a native executable. Both print `55`.

```sh
daomai run hello.tg
daomai build hello.tg -o hello
./hello
```

On Windows use `-o hello.exe`, then run `.\hello.exe`.

## Commands

| Command | Purpose |
| --- | --- |
| `daomai run app.tg` | Run Tigr source. Windows x64 compiles it natively in memory and caches the image; other hosts interpret it. |
| `daomai run --interpret app.tg` | Run Tigr source with the interpreter. |
| `daomai run --strict app.tg` | Check ownership before running. |
| `daomai check app.tg --strict` | Check types and ownership without generating code. |
| `daomai check app.tg --incremental` | [Reuse a successful check when all inputs still match](docs/caching.md#repeating-a-check). |
| `daomai build app.tg --incremental --timings-detail -o app` | [Inspect cache decisions and phase timings](docs/caching.md#measuring-a-build). |
| `daomai build app.tg -o app` | Produce a native executable. Use an `.exe` output on Windows. |
| `daomai build app.tg --target=windows --windows-gui -o app.exe` | Build a Windows GUI executable that opens without a console. Omit `--windows-gui` for a console executable. |
| `daomai build app.tg --release --target linux-x64 -o app-linux` | Build an optimized native executable for an explicit target. |
| `daomai install tigr-base64` | Install the latest published module and its dependencies. Use `tigr-base64-0.1.3` to select a version. |
| `daomai install modules.txt` | Read one module ID, versioned ID or release ZIP URL per line. |
| `daomai --version` | Show the compiler version. |
| `daomai update --check` | Compare the installed version with the latest stable release on Windows x64 or Linux x64. |
| `daomai graph app.tg` | Export module and function relationships into a sibling `Tigr-Graph/` directory. |
| `daomai target list` | List supported output targets. |
| `daomai mcp --json` | Report the compiler's MCP/DaomaiUI inspector capability contract. The `mcp` build feature implies `ui-debug`. |
| `daomai build --help`, `daomai run --help`, `daomai install --help` | Show the options for each command. |

### Pass arguments to your app

Pass application arguments after the source file. The separator `--` is optional for a direct source invocation.

```sh
daomai run app.tg arg1 arg2
daomai run app.tg -s SERIAL
daomai run app.tg -- arg1 arg2
```

The first and third commands pass the same two arguments. The second passes `-s` and `SERIAL` to the app. The code in `app.tg` decides how many arguments to accept and how to interpret them. Put DaoMai options, such as `--strict`, before the source file. See [application arguments](specs/application-arguments.md) for `sys.argv` and the project-mode syntax.

## Modules

Install a module by its package name or by a specific GitHub Release ZIP URL from the `conkiubebong` registry. Get the current DaoMaiUI download link from its [latest release](https://github.com/conkiubebong/tigr-DaoMaiUI/releases/latest).

The Windows x64 and Linux x64 registry command downloads the latest published
ZIP from a `conkiubebong/tigr-*` GitHub Release, verifies its SHA-256 and
extracts stored ZIP entries into the current project's `modules/` directory.
The HTTPS client is the host's curl 8.3 or newer. ZIP extraction is built
into DaoMai.

```sh
daomai install tigr-base64
```

You can also pass the ZIP link copied from a module release.

```sh
daomai install "https://github.com/conkiubebong/tigr-DaoMaiUI/releases/download/TAG/tigr-daomaiui-TAG.zip"
```

Replace `TAG` with the release tag shown in the download link. A module ID with a version suffix, such as `tigr-base64-0.1.3`, resolves the corresponding GitHub tag. Pass one or more `.txt` lists to install their entries in order. Blank lines and lines starting with `#` are ignored. An unavailable version is reported and the remaining requests are still processed. DaoMai verifies the tagged `update.json`, GitHub's asset checksum, the ZIP layout and each declared import entry before registering the package.

Save the following as `app.tg` in the same project.

```tigr
import base64

print(base64.b64_encode([84, 105, 103, 114]))
```

```sh
daomai run app.tg
daomai build app.tg -o app
```

See the [module guide](docs/modules.md) for manual installation, private releases and library layout.

## DaomaiUI Inspector

DaomaiUI includes a debug-only frame inspection foundation for AI-assisted UI
porting and stress testing. A debug adapter can record semantic nodes from an
immediate-mode frame, including stable IDs, parent scopes, bounds, interaction
state, style tokens, layers and hit-test metadata. The adapter contract covers
tree/accessibility-tree inspection, picking, highlighting, screenshots, event replay and bounded
stress scenarios through the host-side MCP dispatcher.

The inspection code is opt-in at compile time. For a standalone source file,
pass the feature directly; a manifest is only needed for package selection:

```sh
daomai build app.tg --features ui-debug --path compiler --path compiler/modules/tigr_daomaiui -o app-debug
daomai build app.tg --path compiler --path compiler/modules/tigr_daomaiui -o app
```

The second command has debug disabled by default. The feature flag is the only
switch needed; no project TOML manifest is required for this workflow.

Applications can use `from daomaiui import Ui`; the same facade exposes the debug bridge and
overlay only under `#if feature("ui-debug")`. See the [DaomaiUI inspector acceptance matrix](compiler/modules/tigr_daomaiui/docs/MCP_UI_INSPECTOR_ACCEPTANCE.md),
the [debug adapter design](docs/development/design/daomaiui-mcp-debug-adapter-2026-12-16.md),
and the [`tigr-anything` UI porting skill](skills/tigr-anything/SKILL.md) for the
current workflow. The host-side dispatcher and app-side authenticated bridge
share a bounded JSON-lines contract; native pixel screenshot capture and
long-lived heap profiling remain platform-specific follow-up work. Bounded native
and browser stress replay are implemented. The in-tree recorder,
bridge and overlay are intentionally safe to include only in debug builds.

For Web MCP, Node.js is not part of the product runtime. Start the built-in
Tigr/native bridge with `daomai bridge-mcp-web [PORT] [TOKEN] [ORIGIN]`; the
browser WebSocket is translated to the MCP stdio contract by DaoMai itself.
Node fixtures are optional interoperability checks only and are not required
to run, debug, or stress-test a DaoMaiUI Web application. Web error boundaries
retain a zero-JS alert/retry fallback; the opt-in enhancement reports uncaught
browser errors and disables retry controls while offline.

For least-privilege browser debugging, `TOKEN` may be scoped, for example
`inspect=tree-secret;capture=shot-secret;interact=input-secret;stress=load-secret`.
The query token selects one capability session; an inspect token cannot inject
input or run stress. A plain token keeps the legacy local-debug behaviour.

For local Web iteration, `daomai web-dev [DIRECTORY] [PORT] [--no-reload]`
starts the Tigr-native loopback server and exposes bounded capability/version
diagnostics. Reload polling is development-only; production asset emission does
not import this server.

DaoMaiUI Web also supports a zero-JS server baseline with shared semantic
controls, date/time/list/image/canvas fallbacks, flex/grid/container-query
layout, CSS theme/motion tokens, realtime enhancement, and multipart
upload/download fallbacks. The debug MCP supports bounded inspect, accessibility,
click, type, keyboard, touch, drag, wait, highlight and stress replay. Use `--web=server` for HTML/CSS only; opt into
`--web=enhanced` and named capabilities such as `upload` when browser
progressive enhancement is wanted. The upload runtime adds progress and
cancellation while ordinary form/download behavior remains available to
non-scripting clients.
See the runnable [Web MCP example](compiler/modules/tigr_daomaiui/examples/web_mcp_project/README.md)
for the complete `app.tg` → `web-dev` → `bridge-mcp-web` workflow.

## Native targets

`daomai target list` shows the compiler's targets. The same Tigr source can be
built for Windows x64, Linux x64, macOS Intel or Apple Silicon, and Android
ARM64 or ARMv7 where the target is supported by the compiler.

```sh
daomai build hello.tg --target linux-x64 --release -o hello-linux
```

The [release download list](https://github.com/conkiubebong/Tigr/releases) describes
available **host compiler** packages. The list of **output targets** can be
broader.

## Calculations

For supported scripts and calculations, use `daomai run` to execute Tigr source. Save this typed loop as `sum_squares.tg`.

```tigr
total: int = 0
for value in range(10000):
    total = total + value * value
print(total)
```

Both `daomai run` and the native executable print `333283335000`.

```sh
daomai run sum_squares.tg
daomai build sum_squares.tg --release -o sum-squares
./sum-squares
```

On Windows use an `.exe` suffix and run `.\sum-squares.exe`. When porting a Python calculation, compare equivalent inputs and outputs before measuring runtime and peak memory. Measure a built executable, not `daomai run`, whose time includes compiling on the first run.

## Skills

Download the [Tigr development and module-authoring skills](skills/) for writing Tigr, building native applications and testing module packages. For a module repository template, see [creating a module](module/).

## Source layout

| Directory | Contents |
| --- | --- |
| [compiler/](compiler/) | Frontend, native code generation, runtime, tests and packaging |
| [cli/](cli/) | DaoMai driver, project builds and module management |
| [compiler/modules/](compiler/modules/) | Git submodules of the Tigr module repositories the compiler builds with (`git submodule update --init`) |
| [tests/](tests/) | Conformance tests and fixtures |
| [docs/](docs/) | Guides and compiler internals |
| [specs/](specs/) | Specifications for the current release |
| [assets/](assets/) | Branding |
| [LICENSES/](LICENSES/) | Full licenses and distribution notices |


## Contributing

Use an existing DaoMai compiler to [build the compiler from source](docs/self-hosting.md).
Test CLI changes from a clean directory, and verify both the VM and the native
output when a change affects both. Read the [documentation index](docs/) and follow the [style guide](docs/style.md)
and [code of conduct](docs/CODE_OF_CONDUCT.md). Report security issues through
the [security policy](docs/SECURITY.md).

## License

Tigr is available under the [MIT license](LICENSES/LICENSE-MIT) or
[Apache-2.0](LICENSES/LICENSE-APACHE). See the [copyright notice](LICENSES/COPYRIGHT),
[third-party notices](LICENSES/THIRD_PARTY.md) and [naming policy](LICENSES/TRADEMARKS.md).
