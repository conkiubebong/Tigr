# Creating a Tigr module

Use one GitHub repository per distribution. A repository such as `tigr-example` can expose the source import `example`.

```text
tigr-example/
  README.md
  LICENSE
  update.json
  example/
    __init__.tg
    arithmetic.tg
  tests/
    test_arithmetic.tg
```

A library with one source file can use `example.tg` at the repository root. A larger library can expose the same import through `example/__init__.tg`. Group implementation files by responsibility. For GUI libraries, put each independent widget in a named file beside the related widgets. Keep established imports available when moving implementation.

Use [the update.json guide](../docs/modules.md) for metadata and ZIP layout. Write a README with an install command, a complete import example, prerequisites and tested targets. Place tests and examples outside the package API.

Publish a stored ZIP named `tigr-example-v0.1.0.zip` on the GitHub Release tagged `v0.1.0`. Put the public entry paths directly inside the archive. Record the package ID, import names, tested targets, version, direct dependencies, asset URL and SHA-256 in `update.json`. Keep the release metadata in the repository. Keep the distribution ID lowercase for DaoMai 0.1.0.

From a clean consumer project, run `daomai install tigr-example`, or pass the release ZIP URL to `daomai install`. Verify an example containing `import example` through `daomai run` and the native build on each supported host.

The [module-authoring skill](SKILL.md) follows this workflow.


Use `daomai install tigr-example-0.1.0` to select a version by ID. For a project list, save one package ID, versioned ID or release ZIP URL per line and run `daomai install modules.txt`.
