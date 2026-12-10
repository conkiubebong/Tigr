# Repository layout

| Directory | Contents |
| --- | --- |
| `compiler/` | Compiler written in Tigr, native code generation, runtime sources, tests and packaging |
| `cli/` | DaoMai command driver, project builds and module management |
| `vendor/` | Source modules needed to rebuild the self-hosted compiler |
| `docs/` | Language reference, build instructions and developer notes |
| `specs/` | Specifications for the current release |
| `module/` | Module authoring workflow and skill |
| `skills/` | Downloadable Tigr skills |
| `tests/` | Conformance tests and fixtures |
| `assets/branding/` | Branding and installer artwork |

Independent packages live in separate `tigr-<name>` repositories. Installable modules publish an update manifest and a ZIP with their Tigr source. Check them out alongside Tigr for local development. See [the module import standard](modules.md).

See [building the self-hosted compiler](self-hosting.md) and [release packaging](../compiler/packaging/README.md).
