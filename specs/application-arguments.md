# Application arguments

`daomai run entry.tg -- NAME` passes `NAME` to the program as its first positional argument. The separator belongs to DaoMai. Arguments following it are passed to the application, including strings starting with a dash.

After `daomai build entry.tg -o app`, invoke the resulting binary as `./app NAME` on Linux or macOS, or build with `-o app.exe` and use `.\app.exe NAME` on Windows.

`import sys` exposes `sys.argv` as a list of strings. DaoMai 0.1.0 uses these layouts on Windows x64 and Linux x64.

| Execution mode | Contents of `sys.argv` |
| --- | --- |
| `daomai run` on Windows x64 or Linux x64 | Script path at index 0, then application arguments |
| Windows x64 native binary | Executable path at index 0, then application arguments |
| Linux x64 native binary | Application arguments starting at index 0 |

Applications decide whether to interpret arguments as positional values or flags. [greet.tg](../tests/fixtures/greet.tg) uses the layout shared by source execution and Windows x64 native builds.
