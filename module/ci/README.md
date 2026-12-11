# Module release automation

`.github/workflows/module-release.yml` is a reusable workflow. A module repository adds the short caller
[caller-release.yml](caller-release.yml) as `.github/workflows/release.yml`.

| Event | What runs |
| --- | --- |
| push or pull request on `main` | layout check with [pack-module.ps1](pack-module.ps1) and `tests/run_tests.ps1` when the module has one |
| push of a tag `vX.Y.Z` | the same, then the ZIP is built, `update.json` at the tag must describe exactly that ZIP, the GitHub Release is created, its asset is downloaded and compared, and `daomai install` is run in clean folders |

Nothing is published unless every earlier step passed. The Windows legs block the release; the Linux legs report but do
not block while the Linux compiler package still needs `--path` for the runtime.

## Why the ZIP is built by a script

`daomai install` checks the SHA-256 in `update.json` at the tagged revision, so the digest has to be known before the tag
exists. [pack-module.ps1](pack-module.ps1) writes the ZIP itself: stored entries, sorted names, a fixed timestamp, contents
read from the committed blobs (not from the working tree). The same revision therefore gives the same bytes on Windows,
Linux and in the workflow. Run it locally to see the digest:

```powershell
pwsh module/ci/pack-module.ps1 -Repo ../tigr-NAME -Out NAME.zip
```

## Releasing a module

1. Commit the sources, tests, README and `MODULE_MAP.md`.
2. Run `tigr_module.ps1 release NAME --version X.Y.Z --verified <targets>` (or write the new `update.json` entry with the
   digest printed by `pack-module.ps1`), commit it and push the tag.
3. The workflow publishes. If the digest in `update.json` is wrong the run fails and says which digest it computed.

The ZIP holds every committed file except `tests/`, `planning/`, `work/`, `.github/`, `update.json`, `.gitignore` and
`.gitattributes`.
