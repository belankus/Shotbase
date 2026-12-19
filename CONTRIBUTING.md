# Contributing to Shotbase

Use Windows 11 x64 and the [build instructions](README.md#build-and-run). Work on a short-lived branch. Keep changes small enough to test independently.

## Before opening a pull request

- Run rustfmt, Clippy and the Rust tests with all targets, then build the WinUI solution. Run the interactive scripts for affected features on an idle desktop.
- Use synthetic screenshots under a fresh SHOTBASE_HOME. Never attach a personal index, a crash dump, a full desktop screenshot or a real window title.
- For schema changes include a transactional migration, a backup test and a regression test that preserves manual labels, exclusions and original images.
- Update both IPC clients and examples in shared/protocol when the named-pipe contract changes. Keep local-only behavior and opt-in defaults.
- Explain the user-visible change, Windows build, DPI, test results and known gaps. Include before/after crops from fixtures for UI changes.

Contributions are licensed under the repository's MIT license. Only submit code and assets you have permission to share. Report security issues privately using SECURITY.md.
