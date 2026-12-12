# Module equivalents

Equivalent libraries in other ecosystems and their Tigr module counterparts.

| Other ecosystem | Tigr module | Status / notes |
| --- | --- | --- |
| flutter (HapticFeedback) | tigr-haptics | released v0.1.0 |
| pywebview | tigr-webview | released v0.1.0 (browser-spawn/--app mode, Windows only; no IPC/JS injection) |
| keyboard, pynput (hotkey) | tigr-hotkey | released v0.1.0 (Windows user32 RegisterHotKey; Linux stub) |
| tendo, single_instance | tigr-single-instance | released v0.1.0 (Windows Named Mutex + Named Pipe; Linux flock + UNIX socket) |
| watchdog, watchfiles | tigr-filewatcher | released v0.1.0 (Windows ReadDirectoryChangesW; Linux inotify planned v0.2.0) |
| webbrowser (custom scheme) | tigr-deeplink | released v0.1.0 (Windows advapi32 Registry; Linux xdg-mime/.desktop) |
| click, argparse, typer | none | **MISSING** — tigr-cli: subcommands, flags, help text, --version |
| charset-normalizer, chardet | none | **MISSING** — tigr-charset: encoding detection + transcode |
| idna | none | **MISSING** — IDNA 2008 encode/decode (small; candidate for tigr-url v0.3.0) |
| opentelemetry-api | none | **MISSING** — tigr-otel: spans, traces, OTLP export (low priority) |
