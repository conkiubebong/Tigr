<div align="center">
<img src="assets/branding/logo.png" alt="DaoMai logo" width="112">

# Tigr

A statically typed language with Python-like syntax, ownership and native machine code. The compiler is written in Tigr. The command is `daomai`.

[Download](https://github.com/conkiubebong/Tigr/releases) · [Quick start](#quick-start) · [Commands](#commands) · [Modules](#modules) · [Source layout](#source-layout) · [Skills](#skills)
</div>

## Install

Choose the compiler for your host from [GitHub Releases](https://github.com/conkiubebong/Tigr/releases).
On Windows use the versioned per-user `setup-tigr-<version>.exe` or extract the embeddable ZIP.
On Linux extract the archive and add its directory to `PATH`, or invoke the
executable by its absolute path. Keep `rt/` beside the executable and keep the
name `daomai.exe` on Windows or `daomai` on other hosts.

```sh
daomai target list
```

The current release is [v0.2.2](https://github.com/conkiubebong/Tigr/releases/tag/v0.2.2).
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

Run the program in the host VM or build a native executable. Both print `55`.

```sh
daomai run hello.tg
daomai build hello.tg -o hello
./hello
```

On Windows use `-o hello.exe`, then run `.\hello.exe`. A single-file program
can run or build without `tigr.toml`.

## Commands

| Command | Purpose |
| --- | --- |
| `daomai run app.tg` | Run Tigr source in the host VM. |
| `daomai run --strict app.tg` | Check ownership before running. |
| `daomai build app.tg -o app` | Produce a native executable. Use an `.exe` output on Windows. |
| `daomai build app.tg --release --target linux-x64 -o app-linux` | Build an optimized native executable for an explicit target. |
| `daomai install tigr-base64` | Install the latest published module. Use `tigr-base64-0.1.3` to select a version. |
| `daomai install modules.txt` | Read one module ID, versioned ID or release ZIP URL per line. |
| `daomai --version` | Show the compiler version. |
| `daomai update --check` | Compare the installed version with the latest stable release on Windows x64 or Linux x64. |
| `daomai graph app.tg` | Export module and function relationships into a sibling `Tigr-Graph/` directory. |
| `daomai target list` | List supported output targets. |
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

For a private module release, set `DAOMAI_GITHUB_AUTH` in the current process to
an `Authorization: Bearer <token>` header for a token with read access to the module
repository. Keep the credential outside project files. DaoMai also imports
modules manually extracted under the project's `modules/` directory. Library
authors can expose either `example.tg` or `example/__init__.tg`. See the
[module guide](docs/modules.md).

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

Both the VM and native executable print `333283335000`.

```sh
daomai run sum_squares.tg
daomai build sum_squares.tg --release -o sum-squares
./sum-squares
```

On Windows use an `.exe` suffix and run `.\sum-squares.exe`. When porting a Python calculation, compare equivalent inputs and outputs before measuring runtime and peak memory. Benchmark native output separately from `daomai run`.

## Skills

Download the [Tigr development and module-authoring skills](skills/) for writing Tigr, building native applications and testing module packages. For a module repository template, see [creating a module](module/).

## Source layout

| Directory | Contents |
| --- | --- |
| [compiler/](compiler/) | Frontend, native code generation, runtime, tests and packaging |
| [cli/](cli/) | DaoMai driver, project builds and module management |
| [vendor/](vendor/) | Tigr source modules used to build the compiler |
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
