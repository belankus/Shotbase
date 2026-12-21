## Search inside screenshots

Enable **Settings → Text recognition (OCR)** to index new screenshots or your existing library with Windows OCR. Recognition starts off and runs locally. By default, older screenshots wait for idle time, low CPU usage and AC power. Pause the queue, check progress and inspect badges in Gallery.

- **Ctrl+F** combines filename, app and recognized text with your filters.
- **Ctrl+K** in Gallery or **Quick Search** in the tray opens results across folders. Use the arrow keys and Enter to open a screenshot.
- Preview, copy or rerun recognition for a single image. **Clear extracted text** turns OCR off and removes results and pending work in the active database. Turning OCR off alone keeps results searchable.

## Optional Enhanced OCR

For difficult text, try PaddleOCR Mobile on one screenshot at a time. Install [uv](https://docs.astral.sh/uv/), then run `./Install-EnhancedOCR.ps1` from the Shotbase program folder in PowerShell as your usual user. Restart Shotbase from the tray and enable recognition. Setup downloads Python 3.12, locked dependencies and two verified models. Recognition runs offline. The separate environment stays installed when removing Shotbase. See [setup and removal](https://github.com/belankus/Shotbase/blob/v0.2.0/GUIDE.md#enhanced-ocr).

## Install or upgrade

Choose the per-user **MSI** or extract the entire **ZIP** on Windows 11 x64. Both are unsigned. Compare `Get-FileHash .\Shotbase-0.2.0-x64.msi` or the ZIP hash with **SHA256SUMS.txt** before running. Windows may display a SmartScreen warning.

Quit any portable instance and back up your Shotbase profile before upgrading. The library migrates to schema 8 even when OCR is off. Older builds cannot open it. Migration backups may retain paths and recognized text. Keep original screenshots outside the program folder.

This release also adds desktop and Start menu shortcuts, an installer launch option and improvements to Gallery and upgrade handling since Preview 3.
