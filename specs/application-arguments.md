# Application arguments

With a source file, `daomai run entry.tg NAME` and `daomai run entry.tg -- NAME` pass the same argument. All tokens after the file are application arguments, including `-s` and `--verbose`. DaoMai consumes one `--` if it appears directly after the file. To pass `--` as the first application argument, use `daomai run entry.tg -- --`. A `--` after another application argument is forwarded as written.

Put DaoMai options before the file, as in `daomai run --strict entry.tg NAME`. In project mode with no explicit source file, use `--` to separate project selectors from application arguments, as in `daomai run --bin app -- NAME`.

After `daomai build entry.tg -o app`, invoke the resulting binary as `./app NAME` on Linux or macOS, or build with `-o app.exe` and use `.\app.exe NAME` on Windows.

`import sys` exposes `sys.argv` as a list of strings. DaoMai 0.2.0 uses these layouts on Windows x64 and Linux x64.

| Execution mode | Contents of `sys.argv` |
| --- | --- |
| `daomai run` on Windows x64 or Linux x64 | Script path at index 0, then application arguments |
| Windows x64 native binary | Executable path at index 0, then application arguments |
| Linux x64 native binary | Application arguments starting at index 0 |

Applications decide whether to interpret arguments as positional values or flags. [greet.tg](../tests/fixtures/greet.tg) uses the layout shared by source execution and Windows x64 native builds.
