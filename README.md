![Shotbase — Screenshot organizer for Windows 11](assets/banner.png)

Organize screenshots locally on **Windows 11 x64**. Shotbase watches your folders and adds new PNG and JPEG images to a searchable gallery.

![Shotbase in dark mode with nine demo screenshots grouped by date and icons for Edge, File Explorer and VS Code](assets/gallery.png)

## Get started

- **[Install Shotbase from the Microsoft Store](https://apps.microsoft.com/detail/9NB48KCQLWFK)** for Windows 11 24H2 or later (x64).
- **[Download from GitHub](https://github.com/belankus/Shotbase/releases)** for the per-user MSI or portable ZIP. The v0.3.0 GitHub packages are unsigned. Compare the download’s SHA-256 with SHA256SUMS.txt using PowerShell’s Get-FileHash before running the MSI or extracting the entire ZIP.

Open Shotbase and press **Alt+S** to review the folders it watches. Store and GitHub releases may have different features.

## Capture a region (v0.3.0 and later)

In **Settings → Capture**, turn on **Enable capture preview**. Press **Ctrl+Shift+4** on one SDR display, drag a region and use **Redact** to cover sensitive details. **Ctrl+L** saves to the Shotbase subfolder of your Windows Screenshots folder by default. See the [capture guide](GUIDE.md#capture-preview-experimental-builds) for shortcuts and privacy details.

## Find and organize screenshots

- Press **Ctrl+F** to search filenames, app labels and indexed text. **Ctrl+K** opens Quick Search across folders.
- Enable **Settings → Text recognition (OCR)** for new screenshots or the entire library. OCR starts off. Windows OCR works locally. [Optional Enhanced OCR](GUIDE.md#enhanced-ocr) uses PaddleOCR Mobile on individual images.
- Mark favorites and group related screenshots into collections.
- Press **F5** to rescan your folders. Double-click the tray icon to reopen the gallery.

The Store edition has its own library and uses Windows OCR. The MSI and portable editions share a library and support optional Enhanced OCR. Back up any images in the Store Inbox before resetting or uninstalling the app.

[Full guide](GUIDE.md) · [Contributing](CONTRIBUTING.md) · [Report a security issue](SECURITY.md)

[MIT License](LICENSE) © 2026 Bellawan Kusuma
