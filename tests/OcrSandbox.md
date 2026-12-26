# Desktop OCR tests

Run in PowerShell 7 on a Windows machine with Windows Sandbox enabled.

    ./tests/BuildOcrTest.ps1 -Sandbox -Enhanced

The test build uses the same Cargo feature as the Desktop release. The script verifies the staged agent hash. To rerun the tests without rebuilding, use the following command.

    ./tests/OcrSandbox.ps1 -Enhanced

The enhanced suite expects the local artifacts/ocr-env Python environment with RapidOCR and both pinned mobile models. It builds a fresh virtual environment in the guest and copies the packages into it. No network or host clipboard access is enabled. Only the per-run Results folder is mapped writable. Each run uses synthetic images and an isolated gallery. See tests/.runs/ocr-guest-*/Results/status.log and the individual standard output and error logs.

## Coverage

- Model compiles the instrumented editor separately and checks toolbar layouts, object selection, resizing, wrapping, undo, redaction and the PNG stream used by Share.
- AnnotationsGuest runs the actual release capture executable against a guest-only synthetic desktop. It draws and edits annotations, saves a PNG through Save As and checks pixels in the exported file. The build hashes, model log, annotations-ui.png and annotated.png are saved in Results.

- OcrAgent checks OCR availability, opt-in, pause, queue persistence and cleanup when Windows OCR is available. On low power it explicitly prioritizes queued sample images.
- M43 checks settings and queue behavior. M44 checks preview, extraction and copying.
- M45 exercises search in Gallery and Quick Search from the tray.
- M46 runs the optional local PaddleOCR worker, checks its output and confirms the worker exits.

When Windows reports zero recognizer languages, OcrAgent, M43 and M44 verify the unavailable-language state. This does not validate successful Windows OCR extraction. In that case M45 and M46 use the optional local engine. Without it the suite reports incomplete coverage. On a Windows installation with OCR language data, run the native recognition checks separately with an isolated profile.

    ./tests/OcrAgent.ps1 -Agent ./tests/.runs/shotbase-040-ocr/shotbase-agent.exe

For manual testing use Start-OcrGallery.ps1. It creates a sample image under tests/.runs/ocr-gallery/Inbox, uses a separate profile and discovers the local Enhanced OCR runtime if present. Recognition remains off until you choose an OCR mode. Exit the test tray before switching builds.

## Upgrade regression for 0.4.0

Use the official 0.3.6 x64 MSI after verifying its SHA-256 against the published release checksum. Extract the 0.4.0 release ZIP into a directory with Shotbase.exe at its root. Supply the paths in PowerShell 7.

    ./tests/OcrSandbox.ps1 -Enhanced -Baseline $oldMsi -Candidate $newMsi -BuildFolder $extractedZip

The offline guest installs the old version, creates a library, starts the upgrade while the old agent is running and verifies metadata, OCR settings, file hashes and downgrade rejection. The guest compares the installed executables with the extracted ZIP before running UI tests. Uninstall and reinstall cover data retention. Allow several minutes per MSI on a cold offline guest.

For a faster rerun of the editor and legacy UI cases against the extracted ZIP, use the following command.

    ./tests/OcrSandbox.ps1 -LegacyOnly -BuildFolder $extractedZip

This mode skips the MSI lifecycle and OCR suites. It checks Share without choosing a recipient and exercises the M32 clipboard case. Release builds skip Debug-only simulated gallery scales in M14 and M31. Editor layout tests use a separately instrumented binary. A guest without Windows OCR language packs checks the missing-language path and uses Enhanced OCR for actual recognition.


## Pre-release checks

Build a separate self-contained Debug gallery with the release OCR agent. Run the following commands from the project root in PowerShell 7 after building the release agent.

    dotnet build desktop/Shotbase.csproj -c Debug -p:Platform=x64 -p:SelfContained=true -p:AgentProfile=ocr/release -r win-x64 -o tests/.runs/preflight-debug
    ./tests/PreflightSandbox.ps1 -DebugFolder tests/.runs/preflight-debug -Baseline $oldMsi -Candidate $newMsi

The launcher prints the run directory. Inspect Results/status.log and the individual .out and .err files. A DONE marker indicates completion even when some checks fail. Use -ScaleOnly without MSI arguments to run M14 and M31 separately. The Debug viewbox simulates 125% and 200% using a fixed client area. This does not change display settings.

The full guest checks upgrade, manual startup shortcut and Windows notification activation. It restarts only the disposable guest and compares LastBootUpTime before checking the installed tray agent. The second toast probe runs after startup. Check both native toast exit codes separately. A notification submission failure does not test the preview action. Do not run guest scripts directly on the host.
