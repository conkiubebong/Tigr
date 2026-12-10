---
name: tigr-module-authoring
description: Create, restructure, test, and package Tigr libraries for DaoMai with stable imports and GitHub Release ZIPs.
---

# Tigr module authoring

Read [the module workflow](README.md) and [the import contract](../docs/modules.md) when available. Preserve existing public import names and signatures. Use a flat entry for small modules, or a package initializer with explicit exports for a larger library. Group sources by responsibility. Give independently reusable UI widgets dedicated files and keep shared state in its owning module.

Document the distribution name, Tigr import name, dependencies, tested targets, and a complete consumer example. Put package source paths at the root of a stored ZIP and record its ID, public imports, tested targets, dependencies, URL and SHA-256 in `update.json`. Verify the actual install from a clean project using the supported DaoMai release, then test both source execution and native output when supported.
