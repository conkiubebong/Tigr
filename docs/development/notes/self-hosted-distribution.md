# Self-hosted distribution

Build the guarded release entry staged by
`compiler/packaging/stage-release.py`. Keep the filename contract with
the release entry. Developer builds keep the regular compiler entry.

Verify release packages outside the source checkout. Test native build and
execution, resource discovery and rejection of renamed executables. Preserve
portable file permissions and the Windows installer's user PATH ownership.
