# Module imports

A project can use `import name` with a source file `modules/name.tg` or a package initializer `modules/name/__init__.tg`. The loader checks the flat module before the package initializer within each search directory.

DaoMai searches local source files and explicit `--path` entries ahead of the project module paths. Project discovery starts from the source directory and walks up through its parents. It adds the nearest project's `modules/` folder and the dependency paths from that project's registry lockfile.

The same import syntax applies to sources installed by `daomai install` and to sources placed manually under `modules/`. A program using only its source files and its local `modules/` folder needs no project manifest or explicit search flag. See the [local package example](../tests/fixtures/local_module/) and the [module guide](../docs/modules.md).
