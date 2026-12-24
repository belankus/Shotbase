![Shotbase — Screenshot organizer for Windows 11](assets/banner.png)

Organize screenshots locally on **Windows 11 x64**. Shotbase watches your folders and adds new PNG and JPEG images to a searchable gallery.

![Shotbase in dark mode with nine demo screenshots grouped by date and icons for Edge, File Explorer and VS Code](assets/gallery.png)

## Get started

1. [Download Shotbase](https://github.com/belankus/Shotbase/releases). Choose the **MSI** installer or extract the entire **portable ZIP**.
2. The v0.3.0 GitHub packages are unsigned. Before opening a package, use PowerShell’s `Get-FileHash` to compare the download with `SHA256SUMS.txt`.
3. Open Shotbase and press **Alt+S** to review the folders it watches.

## Capture a region

In **Settings → Capture**, turn on **Enable capture preview**. Press **Ctrl+Shift+4** on one SDR display, drag a region and use **Redact** to cover sensitive details. **Ctrl+L** saves to the Shotbase subfolder of your Windows Screenshots folder by default. See the [capture guide](GUIDE.md#capture-preview-experimental-builds) for shortcuts and privacy details.

## Find and organize screenshots

- Press **Ctrl+F** to search filenames, app labels and indexed text. **Ctrl+K** opens Quick Search across folders.
- Enable **Settings → Text recognition (OCR)** for new screenshots or the entire library. OCR starts off. Windows OCR works locally. [Optional Enhanced OCR](GUIDE.md#enhanced-ocr) uses PaddleOCR Mobile on individual images.
- Mark favorites and group related screenshots into collections.
- Press **F5** to rescan your folders. Double-click the tray icon to reopen the gallery.

Both versions share the same local library. Back it up before upgrading and keep original screenshots outside the program folder.

[Full guide](GUIDE.md) · [Contributing](CONTRIBUTING.md) · [Report a security issue](SECURITY.md)

[MIT License](LICENSE) © 2026 Bellawan Kusuma
