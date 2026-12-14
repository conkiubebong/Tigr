---
name: tigr-development
description: Write and review Tigr code, port Python behavior to Tigr, build with DaoMai, and verify application correctness and runtime performance.
---

# Tigr development

1. Read the affected code and tests. Identify the public API, input contract, supported execution modes and host targets. Check the installed DaoMai version and command help.
2. Use four-space indentation, descriptive names and typed function boundaries. Start with plain functions in cohesive modules. Use classes to own state and enforce invariants. Keep core operations callable without device, GUI, network or storage setup. Follow the [Tigr style guide](../../docs/style.md).
3. Keep a shared entry source across hosts. Confine platform-specific details to the module that owns the operation. Select an output target from `daomai target list` and run the output on that target before claiming support.
4. For Python ports, inventory public behavior and dependencies, then apply the [Python-to-Tigr mapping](references/python-port.md). Confirm language and library features with a small program before relying on them.
5. Check source with `daomai run --strict app.tg`. Build and execute the native release artifact. For native-only APIs, test the supported native targets and state the scope. Apply the [runtime verification guide](references/verification.md). If private bytes grow with no obvious cause, use the [RAM leak debugging guide](references/ram-leak-debugging.md) to isolate and verify a fix before committing any compiler change.
6. For libraries, use the [module authoring skill](../../module/SKILL.md). Verify the published import from a clean consumer.
