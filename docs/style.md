# Writing clear Tigr

Use four spaces, `snake_case` for modules, variables and functions, and `PascalCase` for types. Include units in names such as `timeout_ms` and `stride_bytes`. Annotate function boundaries and give empty collections an explicit element type. Explain the accepted range and rounding for numeric APIs, and mutation and lifetime for buffer APIs.

Start with cohesive modules and plain functions. Split files when independent responsibilities emerge. Use a class when state has an invariant to enforce, and prefer composition for shared behavior. Keep domain logic callable without the GUI, CLI, network or storage. Keep acquisition and cleanup of external resources visible.

Give libraries deliberate public exports. Put sources, tests and tools in their own locations and follow the [module contract](modules.md). Use the [runtime verification guide](../skills/tigr-development/references/verification.md) for changes to hot paths.
