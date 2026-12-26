# Shotbase guide

Shotbase is a local Windows 11 screenshot organizer. A Rust tray agent watches folders, indexes PNG and JPEG files in SQLite and generates previews. The WinUI 3 gallery receives change notifications and reads the index over a local named pipe.

## Folder indexing in v0.2.2

After you confirm **Add folder**, Settings shows the folder while Shotbase counts PNG and JPEG files. During indexing, the counter and thin progress bar show how many files have been checked. In Gallery, select **Scanning** or **Indexing** above Settings to see details or pause monitoring. Closing the popup keeps indexing running. **Resume** starts a fresh pass over the interrupted folder. If a folder is unavailable, restore access and select **Retry**.

## Installation

### Microsoft Store

[Install Shotbase from the Microsoft Store](https://apps.microsoft.com/detail/9NB48KCQLWFK) on Windows 11 24H2 or later (x64). Use the Store to check for updates. Features can arrive at different times on the Store and GitHub.

The Store edition uses Windows OCR and keeps its own index, settings and collections. Adding the same screenshot folder to another edition does not transfer labels or favorites. Back up images in the legacy Store Inbox before resetting or uninstalling the app. Windows may remove that folder with the app’s local data.

### GitHub MSI and portable ZIP

Windows 11 x64. [Download the MSI](https://github.com/belankus/Shotbase/releases) for a per-user install or extract the entire portable ZIP. Verify the file against SHA256SUMS.txt with `Get-FileHash` before opening it. The v0.3.0 GitHub build is unsigned. Both packages include .NET and the Windows App SDK. Setup requests a graceful exit from the installed copy before upgrading or uninstalling. Quit any portable copy separately before switching builds or clearing shared data. Keep your original screenshots outside the program directory.

The MSI installs under %LOCALAPPDATA%/Programs/Shotbase and creates desktop and Start Menu shortcuts. On the success screen, **Open Shotbase after installation** is checked by default. Clear it before clicking **Finish** to keep Shotbase closed. Uninstall from Windows Settings → Apps or reopen the same MSI. By default, the index, cache, backups and preferences remain in %LOCALAPPDATA%/Shotbase. In the interactive uninstall dialog, opt in to clear those files only if you no longer need collections, favorites and labels. The Inbox and original screenshots stay on disk. For unattended deployment the optional properties are LAUNCHSHOTBASE=1 on install and REMOVEUSERDATA=1 on uninstall. Leave both unset for a silent install without launching and an uninstall that keeps data. The portable build uses the same data directory. Back up the library before upgrading. Older agents may be unable to read an upgraded database.

**Settings → Start Shotbase in the tray when I sign in** is off by default. Enabling it writes a per-user Startup shortcut with `--tray`. Disable it before moving or deleting a portable build. Isolated SHOTBASE_HOME profiles keep test shortcuts inside the profile instead. Alt+S opens Settings, Ctrl+F searches, F5 rescans, Enter opens a selected image, Alt+E edits its source and Escape returns to the gallery.

## Screenshot capture

New profiles start with **Enable screenshot capture** checked in **Settings → Capture**. Each capture starts in **Rectangle** mode. Drag a region or open the arrow beside **Select** to choose **Rectangle** or **Fullscreen**. Fullscreen (**Ctrl+A**) selects the SDR monitor under the pointer. **Select** returns to the selection tool without clearing the current area. With Shotbase running, press **Ctrl+Shift+4** or choose **Take screenshot** in the tray menu. Choose **Ctrl+Shift+5** or tray only if another program uses the shortcut. Press **F2** to hide the toolbar, **Ctrl+Z** to undo or **Esc** to cancel. Use **Redact** for sensitive content. Blur and pixelation can leave details recognizable.

- Choose **Compact** or **Extended** in **Settings → Capture → Toolbar layout** or switch from **More (…)** during selection. In Compact, choose **Edit (E)** to open the tools and **Back (S)** to return to selection. Extended keeps the tools visible.
- Drag with **Redact (R)**, **Blur (B)**, **Pixelate (P)**, **Highlight (H)**, **Pen (D)**, **Arrow (A)** or **Box (O)**. Click with **Text (T)** and type in the text field. Enter finishes typing. Use **Select (S)** to point at an annotation, or choose its drawing tool. A temporary outline identifies the target. Drag with the move cursor to reposition it. Click to select without adding a new object. Drag either side handle of a text frame to wrap the text, a Box handle to resize the rectangle, or either endpoint of an Arrow to change its direction and length. The contextual controls include color, size and tool-specific options. Undo and redo use Ctrl+Z and Ctrl+Y. A capture holds up to 64 edit steps.
- Choose **Background** to add solid or gradient padding, rounded corners and shadow. The frame increases the exported image dimensions. Check the final image before sharing. Keep solid redactions in place until you export.
- **More (…)** contains **Save As (Ctrl+S)** and **Share (Alt+H)** in both layouts.
- **Save (Enter or Ctrl+L)** writes a timestamped PNG with a unique suffix to Screenshots\Shotbase or the folder selected in Settings. A pending keyboard edit takes the first Enter. The editor starts with a dimmed screen and reveals the selected area as you drag. The toolbar hides during the drag and returns on release unless hidden with F2. Shading never appears in the saved PNG.
- In builds after v0.3.0, the capture folder is monitored automatically, including existing images and subfolders. Change the destination before removing the old folder. Pausing delays indexing. Cloud folders may sync independently. After Save or Save As, select the Windows notification to open that screenshot in Shotbase. Notification visibility follows your Windows settings. Images outside monitored folders open without importing the folder.
- **Save As (Ctrl+S)** opens a file picker so you can change the suggested name or location. Choose an unwatched folder to keep it out of the gallery. **Copy (Ctrl+C)** puts the edited image on the clipboard, where Windows history may retain it. **Share** opens Windows sharing. If Esc leaves the Share panel open, close the panel before returning to the editor.
- With optional application context enabled, the agent temporarily records window bounds and executable names before the overlay. The editor sends the final region to the local agent on Save. Attribution is an estimate. Overlapping windows or editing for more than 30 seconds can leave it unknown.

To disable capture, clear **Enable screenshot capture**. This leaves saved images and monitored folders in place. Before switching builds, exit Shotbase and back up your originals and library separately, including any images in the legacy Inbox.

## Build and run

Tested on Windows 11 x64 with Visual Studio Community 2026, MSVC 14.52, Windows SDK 10.0.26100.0, Rust and Cargo 1.100.1 (stable MSVC), .NET SDK 11.0.101 and Windows App SDK 1.8.260921001. Install the C++ desktop and WinUI C# tools. The first build needs Cargo and NuGet access.

Use a short checkout path such as `C:\src\Shotbase`. Deep paths may prevent WinUI from copying generated MsixContent dependencies.

From the repository root in PowerShell 7:

```powershell
cargo build --features ocr --locked --manifest-path engine/Cargo.toml
dotnet build desktop/Shotbase.slnx -p:Platform=x64
& (Get-Item desktop/bin/x64/Debug/*/win-x64/Shotbase.exe).FullName
```

Choose **Open screenshot folder** to open the default capture folder in Screenshots\Shotbase. Choose **Add folder** to monitor another screenshot directory. Confirm the folder to include PNG and JPEG files in all its subfolders. The agent rejects overlapping roots and skips reparse points. Changes appear without pressing F5.

Under **Settings → Screenshot folders**, expand a monitored folder to browse its subfolders. Shotbase reads each branch when opened. The numbers include indexed screenshots in descendant folders. A check means the entire branch is monitored. A dash means some subfolders are excluded. An empty box excludes the entire branch.

Use **Space** on a focused checkbox to change the rule. Review the number of affected screenshots before confirming. Checking a partially monitored folder offers to include all its excluded descendants. Excluding a folder removes previews, favorites, labels and collection membership from the active library even while paused. The original files stay on disk. Including it again indexes the files when monitoring resumes, without restoring old metadata.

Use the **…** menu on a root to open it in Explorer, rescan just that root, expand or collapse all branches, or remove it from the library. Removing a root clears its index and exclusions. While a drive is offline, its cached entries remain available and browsing is disabled. Shotbase automatically checks for reconnection. **Retry** checks immediately.

The agent stores library.db and cache in the app’s local data folder. Upgrading saves a schema-specific backup when migrating an older library to schema 8. Older versions cannot open schema 8. Keep a complete copy of your profile before upgrading. Backups can contain names, paths and recognized text even after exclusions or clearing. To isolate a test library, set SHOTBASE_HOME to a separate absolute path before launch. Screenshot folder shortcuts then open that profile’s Inbox.

## Search and organize

## Text recognition and search

OCR starts off. Choose **Settings → Text recognition (OCR)** and select new screenshots only or all screenshots. Windows OCR uses installed Windows language support. Bulk indexing normally waits for 60 seconds without keyboard or mouse activity, system CPU below 30% and AC power. Settings can change the idle and battery rules. Pause OCR separately from folder monitoring. Turn on persistent badges or hover over a thumbnail to see progress.

Open a screenshot to extract, read or copy text. Recognized text is stored locally in the library database and can include sensitive information. Turning recognition off retains saved text for search. **Clear extracted text** deletes the current library’s OCR results and pending jobs and turns recognition off. Migration backups remain. Copying text uses the Windows clipboard, including any history or sync settings.

**Ctrl+K** or **Quick Search** in the tray searches across all folders. Choose a result with the arrow keys and Enter or use **Show in gallery** to replace your filters.

### Enhanced OCR

The Microsoft Store edition uses Windows OCR only. Enhanced OCR is available in the MSI and portable editions.

For a one-time pass with PaddleOCR Mobile, install [uv](https://docs.astral.sh/uv/) and open PowerShell in the folder containing Shotbase.exe. Run `./Install-EnhancedOCR.ps1` as your usual Windows user. The MSI normally installs under `%LOCALAPPDATA%\Programs\Shotbase`. Setup needs internet to install managed Python 3.12, pinned dependencies and two hash-checked models. See THIRD-PARTY.md. Quit Shotbase from the tray, reopen it, enable text recognition and open an image. **Enhanced OCR** runs locally on demand and uses more memory. A successful result replaces saved text, including an empty result. **Run OCR again** returns to Windows OCR.

MSI and portable builds share the optional component. To remove it, quit Shotbase and delete only `%LOCALAPPDATA%\ShotbaseEnhanced\ppocr-v5-0.2.0`. Uninstalling Shotbase leaves this separate environment and uv's shared cache and interpreter intact. Clearing recognized text is a separate action.

### Gallery filters

Press **Ctrl+F** in the gallery to search filenames, app labels and recognized text. Every word must match at least one field. OCR matches word prefixes. For example, `review CODE` finds `Code Review.png`. The sidebar selection and text search apply together. Use **Clear filters** to return to the whole library. The menu button beside the search field reveals the sidebar on narrow windows.

The **Apps** sidebar ranks the five most frequent identified sources across the library. Select **Show all** to expand the list. **Applications** beside the search field includes Unknown. Both controls set the same filter. Click the **Apps** or **Collections** heading to collapse that section. App icons come from locally registered programs when available, with initials as a fallback.

Use the gallery slider to adjust thumbnail size. Shotbase remembers it in the current profile. Each tile shows the app and local time. Hover or focus a tile to see its filename and quick actions. Choose the star to toggle a favorite, **Copy** to copy the original image, or **More** for preview and folder actions. Press **F10** on a focused tile to open that menu.

Open a screenshot and use **Add favorite** or select any number of collections in the inspector. On a narrow window, select **Details** first. Creating a collection from the inspector adds the current screenshot to it. Creating one from the sidebar starts it empty. Select a collection in the sidebar to delete it. Deleting a collection leaves other memberships, favorites and original files intact. Removing a folder or excluding a subfolder removes the associated index entries and their organization metadata.

## Application icons

Open **Edit app** and search by name, executable or Windows App ID. Choose an app to use its icon for every screenshot with that label. You can change the label before saving. Choose **Use automatic icon** to remove the override. Automatic matching uses the App ID, executable aliases and unique names. Ambiguous matches show initials. Icons never assign a source to an Unknown screenshot.

While the gallery is open, Shotbase reads Windows AppsFolder and App Paths in the background on launch and every 30 minutes. Use **Settings → Application context → Refresh app icons** to rescan and request fresh icons as needed. This works even when source estimation is off. The local catalog stores app IDs, display names, executable filenames and label overrides in catalog.db. Icons are cached on demand under icons/ at 16, 24, 32 or 48 pixels. Shotbase does not upload this inventory. Apps without a usable identifier may be absent.

Removed apps disappear from the picker. Referenced apps and manual mappings retain their cached icons. The MSI's optional data cleanup also clears the catalog and generated icons. Default uninstall preserves them.

## Application context (experimental)

Use **Applications** to narrow a search, collection or favorites. In the inspector, **Edit app** assigns a manual label and **Clear app** records an explicit Unknown. Both survive rescans.

When Shotbase knows the executable, **Apply name to** defaults to this screenshot and future captures from that executable name, even after restart. Programs sharing the same executable name share this rule. Choose **This screenshot only** to leave the rule unchanged, or choose the forget option and save to remove it. **Clear app** affects only this screenshot. Other existing screenshots keep their labels. Older manual labels and Unknown captures without a detected source cannot create rules. The first upgrade from schema 5 saves library.v5.backup.db before migrating through schema 6 to schema 8. Older builds cannot open the upgraded library.

Estimates are on for new profiles after v0.3.0. Upgrades preserve the existing preference. Under **Settings → Application context**, choose **Estimate source apps**, enter any excluded executable names separated by commas, and save. Exclusions affect future estimates only. Images are still indexed unless their folder is excluded.

When enabled, the agent samples the active app, its window geometry and the top-level window under the pointer every 150 ms. It checks for **Win + Shift + S** and the Snipping Tool overlay without registering a hotkey. Keep focus steady for about a second. To capture another visible window, point at it before pressing the shortcut and hold the pointer there for about half a second. Shotbase uses the preceding 750 ms to identify a stable source. It keeps this candidate for up to 15 seconds, with up to two seconds after the overlay closes. Escape during capture discards the candidate. Without a capture signal, it checks five seconds of focus history at file creation.

Pause or changing context settings clears the buffer. Pending file matches expire after nine seconds. The index stores a label, its source and an evidence code for new estimates or an explanation for Unknown results. The inspector explains why the agent could not estimate a source. Older Unknown entries have no recorded reason. No window titles, keystroke history, clipboard contents or focus history are saved.

The inspector reports **High** confidence when focus and three consecutive pointer samples agree, **Medium** for an active-window fallback or a full-screen estimate, and **Low** when a capture signal and a stable pointer suggest a different window. These levels are heuristics. Shotbase does not know the selection coordinates. It never stores pointer coordinates.

A crop can exceed window bounds. An exact match to any monitor or the virtual desktop uses the active app. Without a capture signal, an image at least twice the width or height of the window is treated as a possible composite unless it matches a display. Recent focus switches, excluded apps and old imports can still produce Unknown. Use **Edit app** to correct a label.

## Region attribution experiment (M2.3)

The gallery still uses hybrid estimates. A PNG's dimensions do not identify the selected desktop rectangle. The separate Rust example evaluates explicit selection coordinates and opaque window frames in physical pixels. It does not monitor the desktop or write labels to the library.

Run from the repository root with PowerShell 7 on Windows. The last two commands need an extended desktop. Replace 1920 with the secondary monitor's physical X origin and add `-CanvasOffsetY` if it is vertically offset.

```powershell
cargo test --locked --manifest-path engine/Cargo.toml --all-targets
cargo build --locked --manifest-path engine/Cargo.toml --example region
pwsh -NoProfile -File tests/T053.ps1 -RequireExtended
pwsh -NoProfile -File tests/T052.ps1 -CanvasOffsetX 1920
```

T053 moves two fixture windows, queries their visible frame bounds and tests known selections on each display and across their shared edge. T052 needs the Debug gallery build and temporarily moves the pointer. It uses a simulated capture overlay.

The example reads one JSON object from stdin. Each rectangle is [left, top, right, bottom] with exclusive right and bottom edges. The drag may run in either direction. List visible windows from front to back and use a null app for a protected surface.

```json
{"drag":[0,0,400,100],"monitors":[[0,0,1920,1080]],"windows":[{"app":"Editor","rect":[0,0,200,100]},{"app":"Browser","rect":[0,0,400,100]}]}
```

This example returns `multiple` with 20,000 visible pixels per app. Each pixel counts once. The experiment recommends multiple apps when the second app covers at least 25% of the selection on real displays. Otherwise it recommends a single app at 70% coverage or higher, and Unknown below that. These are provisional thresholds. Exposed protected surfaces force Unknown. Desktop space counts toward the total, gaps between displays do not. Transparency and irregular window shapes are outside the model.

## Gallery and timeline

Screenshots are sorted newest first, with descending library ID breaking ties. Local calendar days determine **Today**, **Yesterday** and older date headings. The inspector labels estimates based on file creation time, falling back to modification time. A copied file may have a different creation date from the original capture.

Click a tile or press **Enter** to preview. Use **Left** and **Right** to navigate and **Esc** to return to the original tile. On narrow windows, select **Details** to see the timestamp, dimensions and location. **Copy image** operates on the original file. If it is unavailable, the viewer shows the cached thumbnail instead.

## System tray

Open **Settings** at the bottom of the sidebar, from the tray, or with Alt+S. Back or Esc returns to the same gallery page, filters and scroll position.

On a new profile, the first gallery launch offers to try capture or add a screenshot folder. Select **Settings → General → Show quick start** to open it again.

By default, closing the gallery leaves the agent running. Turn off **Keep running in the background** in General to quit when you close the gallery. This setting is independent of startup. Double-click the Shotbase icon in the notification area (possibly under hidden icons) to reopen or restore the gallery. Right-click for scan status and commands. **Open Screenshot Folder** opens Screenshots\Shotbase. **Rescan Library** works with the gallery closed. A blue icon with a green check means **Active**. A muted gray icon with a pause badge means **Paused**.

Click the monitoring indicator above **Settings** to pause or resume. The tray command **Pause Monitoring** stops watching until you resume, including across restarts. Resume reconciles changes made during the pause. Choose **Quit Shotbase** before rebuilding to release the executables. If the agent exits unexpectedly, select **Reconnect** or press **F5**.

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
pwsh -NoProfile -File tests/M14.ps1
pwsh -NoProfile -File tests/M2.ps1
pwsh -NoProfile -File tests/M3.ps1
pwsh -NoProfile -File tests/M31.ps1
pwsh -NoProfile -File tests/M32.ps1
pwsh -NoProfile -File tests/M33.ps1
pwsh -NoProfile -File tests/Catalog.ps1
pwsh -NoProfile -File tests/M35.ps1
pwsh -NoProfile -File tests/M36.ps1
pwsh -NoProfile -File tests/T05.ps1
pwsh -NoProfile -File tests/T052.ps1
```

Catalog.ps1 checks deterministic matching and the MSI cleanup routine against synthetic data. M35 requires desktop Edge and a packaged app. It exercises the actual Shell catalog, PNG cache, manual mapping, restart and refresh on a separate test profile. Like other gallery tests, it leaves a local catalog under the ignored tests/.runs folder. Keep that folder private.

M36 checks lazy expansion, keyboard access, tri-state selection, cancellation, inclusion while paused, per-folder rescan and original file integrity. Picker and M12 cover native folder selection, removal, offline drives and reconnect.

M33 compares the Debug gallery, preview, Settings and expanded folder tree with 16 PNG references under `tests/visual/M33`. It uses a 1536 × 1024 client area in both themes and 680 × 920 fixtures at simulated 125% (light) and 200% (dark). Run on an interactive Windows desktop with the pointer away from the test window. Fixture dates and labels are fixed, and paths are anonymized for these Debug renders. The script captures only its own window. Actual renders are under the reported `tests/.runs` directory.

A pixel counts as changed if any RGB channel differs by more than 32. The limits are 1% of the image and 8% of a 192 × 192 block. A synthetic patch verifies the comparison detects local changes. Fonts, system accents, installed app icons, and Windows versions can affect results. Inspect mismatches before using `-Record` to replace references for an intentional design change. Use `-RecordFolders` to update only the Settings and expanded folder references after reviewing layout changes. Use `-DesktopOnly` for a quick pass in the light desktop layout.

T052 moves the cursor over overlapping test windows, simulates the overlay in an isolated Debug profile and restores the cursor on exit. Its images are synthetic. Monitor geometry tests include a simulated secondary display with negative coordinates.

T05 uses four local WinForms test executables and renders only their own controls. Its controlled results do not measure Snipping Tool accuracy.

For an optional live check, run `pwsh -NoProfile -File tests/SnippingTool.ps1 -AllowCapture` on an idle Windows desktop with rectangle mode and PNG autosave enabled. This opens a full-screen fixture and invokes the Windows shortcut. Windows can replace the clipboard and leave a test image in Screenshots. The test copies the new PNG to the isolated test inbox. It never adds your Screenshots folder to the test index.

Run on an interactive Windows desktop and leave focus on the test windows. The script opens and closes gallery windows, stops only its own test agent and leaves isolated data under tests/.runs. It checks restart, file integrity, invalid input, thumbnail size, keyboard recovery and single-instance behavior. Debug builds emulate 125% and 200% layouts with a Viewbox at 544 and 340 effective pixels wide. Native monitor DPI switching is a separate manual check.

The M1.1 suite also opens a temporary inbox in Explorer, checks tray commands and process lifetimes, and removes only its own test icon before simulating the TaskbarCreated broadcast. It does not restart Explorer.

M12 creates a temporary drive mapping with SUBST pointed at test data and removes the mapping after the test. Picker exercises the Windows folder picker and both outcomes of the removal dialog.

M32 checks app ranking, filters, sidebar sections, pause/resume, zoom persistence and quick actions. Pass `-TestClipboard` to also replace the Windows clipboard with a fixture image and verify its dimensions.

M13 checks grouping across midnight and UTC offsets using a debug-only clock, then verifies the compact inspector, thumbnail virtualization and scroll/focus restoration. It does not change Windows date or time settings.

M14 exercises multi-word search, filters, preview actions, persistence across restarts and two pages of equal timestamps. It compares SHA-256 hashes of the source files before and after organization.

## Packaging and benchmarks

For a signed build, run `pwsh -NoProfile -File packaging/Build.ps1 -Thumbprint $thumbprint -TimestampUrl $timestampUrl` with an authorized code signing certificate in CurrentUser/My and an HTTPS RFC 3161 endpoint. The Windows SDK x64 SignTool signs the gallery executable and DLL, Rust agent and MSI helper before packaging, then signs the MSI. The ZIP contains signed app files. Signing requires a valid timestamp and trusted signature. An invalid configuration stops the build. Signed outputs go to artifacts/signed-0.2.0. Verify the final artifacts with `pwsh -NoProfile -File tests/Distribution.ps1 -Thumbprint $thumbprint`. Omit the thumbprint to check an unsigned build. Do not publish staging directories or test fixtures.

Run `pwsh -NoProfile -File packaging/Build.ps1 -UpgradeFixture` from a clean checkout to build the Release agent, self-contained gallery, per-user MSI, ZIP and SHA256SUMS.txt. WiX 5.0.2 is installed locally in artifacts/tools. Distribute only the contents of artifacts/release-0.2.0 after verification. The embedded setup helper builds with the Windows .NET Framework 4.x compiler. The optional baseline is a minimal test MSI for upgrade testing. The actual schema migration is tested against a seeded v1 database. Run tests/Install.ps1 in a disposable Windows profile. tests/CleanAccount.ps1 requires explicit local administrator approval and creates then removes a temporary standard account.

For T07, build the seed example and instrumented Release gallery. Use a fresh local NTFS directory. The 100,000-entry test creates 200,000 file links. Do not point these commands at a personal library.

```powershell
cargo build --release --features ocr --locked --manifest-path engine/Cargo.toml
cargo build --example seed --locked --manifest-path engine/Cargo.toml
dotnet build desktop/Shotbase.csproj -c Release -p:Platform=x64 -p:SelfContained=true -r win-x64 -o artifacts/bench -p:ShotbaseBenchmark=true
$root=(New-Item -ItemType Directory "tests/.runs/perf-$([guid]::NewGuid())" -Force).FullName
foreach($n in 1000,10000,100000){ & engine/target/debug/examples/seed.exe "$root/$n" $n }
pwsh -NoProfile -File tests/Benchmark.ps1 -Root $root
pwsh -NoProfile -File tests/Idle.ps1 -Fixture "$root/10000" -BuildFolder artifacts/bench
```

Cold starts launch both processes against an existing index. Warm starts reopen the gallery with a live agent. Disk caches are not flushed. Search measures the rendering callback for the first matching realized tile, excluding async image decoding. The 30 exact-name queries are synthetic. Idle measures the agent alone for five minutes, with app context off. Private working set requires a recent Windows 11 build.

## License

MIT © 2026 Bellawan Kusuma. See [LICENSE](LICENSE), [contribution guidance](CONTRIBUTING.md) and [security reporting](SECURITY.md). Bundled dependencies retain their own licenses.

## Prototype limits

The agent coalesces file events and reconciles directory metadata across monitored roots, reusing unchanged previews. A periodic scan covers missed events. The UI receives the full metadata snapshot and displays pages of 60 results locally. Large libraries, cloud placeholders, and network drives need further testing. A same-volume rename can preserve the file ID. Cross-volume transfers are indexed as new files. See shared/protocol for sample messages.
