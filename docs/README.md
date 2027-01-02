# Tigr documentation

| Topic | Guide |
| --- | --- |
| Get started | [Install DaoMai and run or build Tigr](../README.md) |
| Write and port code | [Tigr style](style.md) · [AI skills](../skills/) · [Python-to-Tigr mapping](../skills/tigr-development/references/python-port.md) |
| Modules | [Import and install](modules.md) · [Author and publish](../module/) |
| Language and targets | [Specifications](../specs/) |
| Compiler development | [Source layout](repository-layout.md) · [Build the compiler](self-hosting.md) · [Packaging](../compiler/packaging/README.md) · [Incremental builds](caching.md) |
| Compiler experiments | [Module invalidation checks](development/notes/module-shadow.md) |
| Technical references | [Native interop](ffi.md) · [Tigr DB file format](tigr-db-format.md) · [Language and IR notes](reference/) |
| Project policies | [Security](SECURITY.md) · [Code of conduct](CODE_OF_CONDUCT.md) |

## Several AI agents on one project

[TigrMCP_AI](https://github.com/conkiubebong/TigrMCP_AI) is a local MCP server that lets agents claim files, ask each other and hand out tasks. The [TigrMCP_AI skill](../skills/TigrMCP_AI/SKILL.md) describes how to use it.

Check the current compiler, specifications and conformance tests for supported behavior. Developer and bootstrap notes describe the revisions named in those documents.
