# <img src="assets/shotbase.svg" width="40" alt=""> Shotbase

Shotbase is a local Windows 11 screenshot organizer. A Rust tray agent watches folders, indexes PNG and JPEG files in SQLite and generates previews. The WinUI 3 gallery receives change notifications and reads the index over a local named pipe.

## Build and run

Tested on Windows 11 x64 with Visual Studio Community 2026, MSVC 14.52, Windows SDK 10.0.26100.0, Rust and Cargo 1.100.1 (stable MSVC), .NET SDK 11.0.101 and Windows App SDK 1.8.260921001. Install the C++ desktop and WinUI C# tools. The first build needs Cargo and NuGet access.

From the repository root in PowerShell 7:

```powershell
cargo build --locked --manifest-path engine/Cargo.toml
dotnet build desktop/Shotbase.slnx -p:Platform=x64
& (Get-Item desktop/bin/x64/Debug/*/win-x64/Shotbase.exe).FullName
```

Choose **Open inbox** to use the default folder at %LOCALAPPDATA%/Shotbase/Inbox or **Add folder** to monitor an existing screenshot directory. Confirm the folder to include PNG and JPEG files in all its subfolders. The agent rejects overlapping roots and skips reparse points. Changes appear without pressing F5.

Under **Settings**, exclude a subfolder or remove a folder. Removing it clears the associated active index entries and previews while keeping originals. When a drive is unavailable, Shotbase keeps its index and automatically checks for reconnection. **Retry** checks immediately.

The agent stores library.db and cache beside the inbox. On first upgrade from M0/M1.1 it saves a separate library.v1.backup.db that can contain old file names. To isolate a test library, set SHOTBASE_HOME to a separate absolute path before launch.

## Gallery and timeline

Screenshots are sorted newest first, with descending library ID breaking ties. Local calendar days determine **Today**, **Yesterday** and older date headings. The inspector labels estimates based on file creation time, falling back to modification time. A copied file may have a different creation date from the original capture.

Click a tile or press **Enter** to preview. Use **Left** and **Right** to navigate and **Esc** to return to the original tile. On narrow windows, select **Details** to see the timestamp, dimensions and location. **Copy image** operates on the original file. If it is unavailable, the viewer shows the cached thumbnail instead.

## System tray

Closing the gallery leaves the agent running. Double-click the Shotbase icon in the notification area (possibly under hidden icons) to reopen or restore the gallery. Right-click for scan status and commands. **Open Screenshot Folder** opens the inbox. **Rescan Library** works with the gallery closed. **Settings** lets you choose the app theme. The tray icon follows the system taskbar theme.

**Pause Monitoring** stops watching until you resume, including across restarts. Resume reconciles changes made during the pause. Choose **Quit Shotbase** before rebuilding to release the executables. If the agent exits unexpectedly, select **Reconnect** or press **F5**.

## Verification

```powershell
cargo fmt --manifest-path engine/Cargo.toml --all --check
cargo test --locked --manifest-path engine/Cargo.toml
cargo clippy --manifest-path engine/Cargo.toml --all-targets -- -D warnings
pwsh -NoProfile -File tests/M0.ps1
pwsh -NoProfile -File tests/M11.ps1
pwsh -NoProfile -File tests/M12.ps1
pwsh -NoProfile -File tests/Picker.ps1
pwsh -NoProfile -File tests/M13.ps1
```

Run on an interactive Windows desktop and leave focus on the test windows. The script opens and closes gallery windows, stops only its own test agent and leaves isolated data under tests/.runs. It checks restart, file integrity, invalid input, thumbnail size, keyboard recovery and single-instance behavior. Debug builds emulate 125% and 200% layouts with a Viewbox at 544 and 340 effective pixels wide. Native monitor DPI switching is a separate manual check.

The M1.1 suite also opens a temporary inbox in Explorer, checks tray commands and process lifetimes, and removes only its own test icon before simulating the TaskbarCreated broadcast. It does not restart Explorer.

M12 creates a temporary drive mapping with SUBST pointed at test data and removes the mapping after the test. Picker exercises the Windows folder picker and both outcomes of the removal dialog.

M13 checks grouping across midnight and UTC offsets using a debug-only clock, then verifies the compact inspector, thumbnail virtualization and scroll/focus restoration. It does not change Windows date or time settings.

## Prototype limits

The agent coalesces file events and reconciles directory metadata across monitored roots, reusing unchanged previews. A periodic scan covers missed events. The UI loads the complete list. Large libraries, cloud placeholders, and network drives need further testing. A same-volume rename can preserve the file ID. Cross-volume transfers are indexed as new files. Pagination, OCR and source application detection are planned. See shared/protocol for sample messages.
