# M4.2 Windows OCR agent

The optional Cargo feature **ocr** adds a Windows Runtime worker and schema 8. Preview 4 builds without it and uses schema 6. Keep the experimental executable and its profile separate. Opening a v6 library with the feature enabled creates library.v6.backup.db and upgrades the working database even when recognition is off. A v7 upgrade saves library.v7.backup.db. Agents built for schema 6 or 7 cannot open schema 8.

From the repository root in PowerShell on Windows with a local English OCR recognizer, run the following commands.

```powershell
cargo build --manifest-path engine/Cargo.toml --features ocr --locked --target-dir engine/target/ocr
./tests/OcrAgent.ps1
cargo test --manifest-path engine/Cargo.toml --locked --features ocr --all-targets
```

The smoke test creates a unique profile under tests/.runs, generates its own PNGs, talks to the named pipe, and restarts only the test agent. Recognition uses the Windows profile recognizer, with no Python or external service. One below-normal priority thread claims the newest available shot, decodes it outside the library lock, and releases the engine when the queue drains. The longest dimension is capped at 4096 pixels after decoding. Existing decoder limits apply.

## Protocol v1

| Method | Params | Behavior |
|---|---|---|
| ocr.configure | mode = off, new, all | Defaults to off. New handles newly indexed or replaced images. All queues missing results including existing valid shots. Switching to new drops bulk and retry work. Off cancels all pending jobs. Both retain completed rows. Optional boolean idleOnly and pauseOnBattery persist across restarts. |
| ocr.status | none | Mode, paused, ocrPaused, monitoringPaused, idleOnly, pauseOnBattery, onBattery, lowPower, bulkWait and counts by job status |
| ocr.pause | paused (boolean) | Pause OCR independently of monitoring. Resume preserves pending work. |
| ocr.enqueue | shotId | Promote or queue a single missing, failed or pending shot while OCR is enabled. |
| ocr.get | shotId | Status, text, engine/language, Unix timestamp in seconds and error code. A valid image with no job returns not_indexed. |
| ocr.retry | shotId | Retry a failed job while enabled |
| ocr.clear | none | Disable OCR and remove current jobs and FTS records. No secure erasure of SQLite free pages or old backups is implied. |

States are queued, processing, indexed, empty and failed. Interrupted processing is queued on restart. Monitoring pause stops new claims and requeues an in-flight result. Offline roots wait for a scan. Shot deletion and folder exclusion cascade to jobs and FTS rows. Changes to file identity or metadata trigger verification. The worker records a SHA-256 digest of the source bytes on successful recognition, including empty results. When the scanner revisits a file, equal bytes preserve the result. Changes invalidate old text and issue a fresh job token. Existing v7 records gain digests on subsequent recognition. This is per shot, not global deduplication. A full scan also consumes up to 4096 modification hints for edits with unchanged metadata. Such edits can be missed without a watcher event, including while monitoring is off.

## Scheduling

New or replaced shots come first, then manual requests, bulk work and explicit retries. Within each class higher shot IDs run first. Both pause controls block all classes. Power policy applies between jobs, with a one-second recheck for CPU waits and ten seconds for other waits. No input contents are captured. Only elapsed time since the last Windows input event is used.

Bulk jobs and retries require 60 seconds of inactivity and external power by default. Both requirements can be independently disabled. Windows energy saver or a low battery flag or charge at or below 20% on battery blocks every automatic class. Manual enqueue bypasses these power and activity limits. Unknown power readings do not imply low charge. bulkWait indicates the current policy restriction (activity, battery, low_power, cpu, cpu_unknown or null), independent of queue size.

Bulk jobs and retries also require system CPU strictly below 30%, independently of idleOnly. Windows GetSystemTimes supplies kernel, user and idle deltas. Samples are shared with status requests for one second. A missing counter or an interval longer than three seconds requires a fresh baseline. ocr.status exposes systemCpuPercent (null until valid) and bulkCpuLimit. New captures and manual requests bypass this CPU gate. The current image finishes before the next scheduling decision.

## M4.3–M4.6 Gallery

Build both parts in separate directories to keep the schema 8 agent away from the standard profile. Run from the repository root.

```powershell
cargo build --manifest-path engine/Cargo.toml --features ocr --locked --target-dir engine/target/ocr
dotnet build desktop/Shotbase.csproj -p:Platform=x64 -p:AgentProfile=ocr/debug -o artifacts/M46
./tests/M43.ps1 -BuildFolder ./artifacts/M46
./tests/M44.ps1 -BuildFolder ./artifacts/M46
./tests/M45.ps1 -BuildFolder ./artifacts/M46
./tests/M46.ps1
./tests/M46.ps1 -Dense
./tests/Start-OcrGallery.ps1
```

The launcher uses tests/.runs/ocr-gallery. Launching the experimental executable directly without SHOTBASE_HOME would upgrade the default library. The standard build hides OCR controls when the snapshot omits ocrSupported or reports false.

Select **Set up text recognition** or open **Settings → Text recognition (OCR)**. The first selection is Off. Save explicitly to enable new images or the entire library. Pausing OCR leaves folder monitoring active. The gallery footer opens the progress card. Processed counts include images without text and failures, shown separately. Clearing requires confirmation and turns OCR off.

**Always show OCR badges** is off by default. Hover or focus a thumbnail to reveal its state. The gallery requests up to 60 IDs through ocr.status per page. The states dictionary contains status strings only. Unindexed images have no badge. While a queue is running the UI refreshes after 1.2 seconds, or four seconds while waiting on resources. There is no recurring OCR poll for an empty or explicitly paused queue.

## M4.4 Extracted text

Open a screenshot and look under **Extracted text** in the inspector. On compact displays select **Details**. **Set up text recognition** opens the consent dialog. In new-only mode, choose **Extract text** for an older image. Existing queued jobs can be prioritized. Manual requests respect OCR and monitoring pauses. Windows OCR returns text with line breaks, the engine language and local processing time. The read-only text field supports selection. **Copy text** writes the entire recognized text to the Windows clipboard.

The gallery reads ocr.get with the current shotId and discards responses when navigation changes. **Run OCR again** sends ocr.rerun for an indexed or empty result. The prior text remains readable until success. A successful empty result clears the old FTS entry. On failure, the prior result and timestamp remain available with an error. Disabling OCR cancels pending recognition without deleting previous results. **Clear extracted text** in Settings removes them.

Run tests/M44.ps1 -TestClipboard to include a clipboard round trip when the clipboard is empty. The test uses synthetic screenshots and a temporary profile. It skips the clipboard write if occupied.
## M4.5 Full-text search and Quick Search

Use **Ctrl+F** to search within Gallery filters. Each word must match somewhere in the filename, application or indexed text. For example, "Sample proj" finds Sample.png containing "Project notes". OCR uses FTS5 word prefixes. The agent treats operators as literal input and supports up to 32 terms. Searching does not start OCR. Previously indexed text remains searchable until cleared.

Open **Quick Search** from the tray, Gallery toolbar or **Ctrl+K** in Gallery. An empty query shows recent screenshots. Type to search the entire library, use the arrow keys and Enter to open a result, or choose **Show in gallery** to replace the current filters. Quick Search lists up to eight results and requests excerpts for the highest ranked text matches.

## M4.6 Enhanced OCR

Before building, prepare the Python 3.12 environment and run the generate and paddle960 steps in [Comparison.md](Comparison.md) to populate local models and synthetic 4K data. This setup needs network access on a fresh machine. Run the Cargo OCR build again after editing enhanced.py, which is embedded in the executable. Close previous test instances before starting the launcher.

The launcher sets SHOTBASE_ENHANCED_PYTHON to the absolute interpreter path in artifacts/ocr-env if present. Without a configured interpreter the Gallery hides Enhanced OCR. Enable recognition, open a screenshot and select **Enhanced OCR**. The result replaces saved text including the search index. An empty successful result clears the previous text. A failed request preserves it. **Run OCR again** uses Windows OCR.

The agent reserves priority -1 for a manual request. One temporary Python worker runs per request with an isolated interpreter, embedded code and raw RGB over stdin. No image path is passed. The worker checks both local SHA-256 digests from Comparison.md and disables the RapidOCR downloader. A 90-second Python watchdog limits normal runs. The experimental runtime and weights are external dependencies and are not included in the installer.

The detector and Latin recognizer match the installed RapidOCR 3.10.1 default_models.yaml registry. See [RapidOCR model attribution](https://rapidai.github.io/RapidOCRDocs/latest/en/model_licenses/), [Paddle detector](https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det) and [Latin recognizer](https://huggingface.co/PaddlePaddle/latin_PP-OCRv5_mobile_rec) for Apache-2.0 provenance. ONNX Runtime 1.32.0 lists MIT in its package metadata. Before bundling, include applicable licenses, notices, model attribution and conversion details and review transitive runtime dependencies.

## M4.7 Release validation

Use Windows x64 with the M4.6 test environment. Restore the self-contained Release dependencies first. The validation switch creates an unsigned local MSI and ZIP with an OCR-enabled agent and a separate version. Keep the normal Preview build untouched. The build refuses to replace existing packages. Test only the latest validation build. Validation.1 predates the database privacy fix.

```powershell
./packaging/Build.ps1 -OcrValidation
./tests/Distribution.ps1 -OcrValidation
$agent = 'engine/target/ocr/release/shotbase-agent.exe'
./tests/OcrAgent.ps1 -Agent $agent
artifacts/ocr-env/Scripts/python.exe -u tests/OcrProbe/validate.py $agent
cargo run --manifest-path engine/Cargo.toml --locked --release --example ocr_search -- artifacts/ocr-probe.jsonl "artifacts/m47-$([guid]::NewGuid()).db"
./tests/OcrAgent.ps1 -Battery -Agent $agent
```

Use the extracted ZIP directory printed by Distribution.ps1 as BuildFolder for M43 through M46. Run tests/CleanAccount.ps1 -OcrValidation in elevated Windows PowerShell with the original Preview 4 MSI available. This creates a temporary Windows user, validates upgrade, downgrade prevention, retention and removal, then removes the test account. Keep test profiles separate from the installed app.

The accuracy probe sends ten synthetic PNGs through both engines using agent IPC. It compares normalized text by edit distance, checks list/status responses and source hashes, clears results and scans the active SQLite file for sample words. SQLite secure_delete and FTS5 secure-delete are enabled. Clear also rebuilds the empty FTS index to discard older segments. Migration backups are retained. These tests do not establish forensic erasure from storage or backups.

The disk benchmark uses a new file and 10,000 FTS rows. It measures repeated ranked SQL queries limited to 50 IDs, excluding IPC and rendering. Idle sampling uses 30 seconds with an empty queue in new-only mode. The battery run requires a discharging laptop and a working WMI discharge sensor. Keep other loads stable. Each phase samples whole-machine discharge every two seconds for a minute. The manual phase repeats OCR on a synthetic 4K image. Battery capacity readings may be quantized. Avoid inferring battery life from short samples.
