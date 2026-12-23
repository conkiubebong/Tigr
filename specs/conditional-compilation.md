# Conditional compilation

DaoMai supports comment-shaped compile-time feature directives for source
that must import optional debug or platform modules without shipping them in
other builds.

```tg
#if feature("ui-debug")
from daomaiui.mcp import start
#endif
```

Build features are selected with `--features` (or `-F`) in manifest mode:

```text
daomai build --features ui-debug
daomai build --no-default-features
```

The compiler reserves the public feature name `mcp` for DaomaiUI inspector
builds. Selecting `--features mcp` automatically activates `ui-debug`, so a
standalone source build and a manifest build use the same capability contract.
Use `daomai mcp --json` to inspect that contract from tooling.

Supported directives are `#if feature("name")`, `#if not feature("name")`,
`#else`, and `#endif`. Inactive lines are removed before lexing and replaced
with blank lines, so source locations remain stable. The feature selection is
part of the frontend and native/MIR cache keys and is propagated to parallel
build workers. A production build that does not select `ui-debug` therefore
does not resolve or compile the guarded MCP module.

Feature directives are compile-time controls, not a runtime security boundary;
production binaries should still avoid exposing debug endpoints or secrets.
