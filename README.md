# <img src="assets/shotbase.svg" width="40" alt=""> Shotbase

Shotbase is a local Windows 11 screenshot organizer. A Rust tray agent scans one inbox, indexes PNG and JPEG files in SQLite and generates previews. A C# WinUI 3 gallery requests the list over a local named pipe.

## Build and run

Tested on Windows 11 x64 with Visual Studio Community 2026, MSVC 14.52, Windows SDK 10.0.26100.0, Rust and Cargo 1.100.1 (stable MSVC), .NET SDK 11.0.101 and Windows App SDK 1.8.260921001. Install the C++ desktop and WinUI C# tools. The first build needs Cargo and NuGet access.

From the repository root in PowerShell 7:

```powershell
cargo build --locked --manifest-path engine/Cargo.toml
dotnet build desktop/Shotbase.slnx -p:Platform=x64
& (Get-Item desktop/bin/x64/Debug/*/win-x64/Shotbase.exe).FullName
```

Choose **Open inbox**, copy screenshots there and press **F5** or **Refresh**. The default folder is %LOCALAPPDATA%/Shotbase/Inbox. The agent writes library.db and cache beside the inbox. To isolate a test library, set SHOTBASE_HOME to a separate absolute path before launch.

## System tray

Closing the gallery leaves the agent running. Double-click the Shotbase icon in the notification area (possibly under hidden icons) to reopen or restore the gallery. Right-click for scan status and commands. **Open Screenshot Folder** opens the inbox. **Rescan Library** works with the gallery closed. **Settings** lets you choose the app theme. The tray icon follows the system taskbar theme.

Choose **Quit Shotbase** before rebuilding to release the executables. If the agent exits unexpectedly, select **Reconnect** or press **F5**. Scanning is manual until the folder watcher is available.

## Verification

```powershell
cargo fmt --manifest-path engine/Cargo.toml --all --check
cargo test --locked --manifest-path engine/Cargo.toml
cargo clippy --manifest-path engine/Cargo.toml --all-targets -- -D warnings
pwsh -NoProfile -File tests/M0.ps1
pwsh -NoProfile -File tests/M11.ps1
```

Run on an interactive Windows desktop and leave focus on the test windows. The script opens and closes gallery windows, stops only its own test agent and leaves isolated data under tests/.runs. It checks restart, file integrity, invalid input, thumbnail size, keyboard recovery and single-instance behavior. Debug builds emulate 125% and 200% layouts with a Viewbox at 544 and 340 effective pixels wide. Native monitor DPI switching is a separate manual check.

The M1.1 suite also opens a temporary inbox in Explorer, checks tray commands and process lifetimes, and removes only its own test icon before simulating the TaskbarCreated broadcast. It does not restart Explorer.

## Prototype limits

The inbox is flat. Refresh rescans the entire folder and regenerates thumbnails. The UI loads the complete list. No file watcher, background reconciliation, pagination, OCR or source application detection yet. Removed files are hidden but cached previews and index rows are retained. Use synthetic images for testing. See shared/protocol/list.jsonl for the M0 request and response.
