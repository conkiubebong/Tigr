# Module equivalents

Equivalent libraries in other ecosystems and their Tigr module counterparts.

| Other ecosystem | Tigr module | Status / notes |
| --- | --- | --- |
| flutter (HapticFeedback) | tigr-haptics | pending release (Android via `cmd vibrator`; stub on Windows/Linux) |
| pywebview | tigr-webview | pending release v0.1.0 (browser-spawn/--app mode, Windows only; no IPC/JS injection) |
| keyboard, pynput (hotkey) | tigr-hotkey | pending release v0.1.0 — local repo ready, run publish-pending when GitHub rate limit resets (Windows x64 user32 RegisterHotKey; Linux stub) |
| tendo, single_instance | tigr-single-instance | pending release v0.1.0 — local repo ready, run publish-pending when GitHub rate limit resets (Windows x64 Named Mutex + Named Pipe; Linux flock + UNIX socket) |
