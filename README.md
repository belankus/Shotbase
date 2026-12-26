![Shotbase — Screenshot organizer for Windows 11](assets/banner.png)

Organize screenshots locally on **Windows 11 x64**. Shotbase watches your folders and adds new PNG and JPEG images to a searchable gallery.

![Shotbase in dark mode with nine demo screenshots grouped by date and icons for Edge, File Explorer and VS Code](assets/gallery.png)

## Get started

- **[Install Shotbase from the Microsoft Store](https://apps.microsoft.com/detail/9NB48KCQLWFK)** for Windows 11 24H2 or later (x64).
- **[Download from GitHub](https://github.com/belankus/Shotbase/releases)** for the per-user MSI or portable ZIP. Choose [v0.3.6 stable](https://github.com/belankus/Shotbase/releases/tag/v0.3.6) or [v0.4.0 Release Candidate](https://github.com/belankus/Shotbase/releases/tag/v0.4.0). Both GitHub builds are unsigned. Compare the download’s SHA-256 with SHA256SUMS.txt using PowerShell’s Get-FileHash before running the MSI or extracting the entire ZIP.

Open Shotbase and press **Alt+S** to review the folders it watches. Store and GitHub releases may have different features.

## Capture and edit in v0.4.0 RC

On first launch, follow Quick start or return to **Settings → Show quick start** at any time.

1. Press **Ctrl+Shift+4** or choose **Take screenshot** in the tray. Drag a rectangle, adjust the handles, or use **Select → Fullscreen** for the current SDR monitor.
2. In **Compact**, choose **Edit**. For always-visible tools, switch to **Extended** under **Settings → Capture → Toolbar layout**. Use **Redact** for sensitive information. Blur and Pixelate can leave details recognizable.
3. Add text, highlights, pen strokes, boxes and arrows. Hover to identify an object, then drag to move it. Resize boxes, adjust arrow endpoints and drag the sides of a text frame to wrap lines. Customize colors and sizes, or add a solid or gradient background with padding, rounded corners and a shadow. Use **Ctrl+Z** and **Ctrl+Y** before export.
4. Press **Enter** to save a PNG, **Ctrl+C** to copy, or open **More (…)** for **Save As** and **Share**. Choose **Open in Shotbase** in the Windows notification to preview the saved image. Saving outside watched folders does not add the folder to your library.

The default save folder, **Screenshots\\Shotbase**, is monitored automatically, including existing images. Change the destination before removing the old folder. New profiles enable capture and source app estimates by default. You can disable both in Settings. See the [capture guide](GUIDE.md#screenshot-capture) for shortcuts and privacy details.

## Find and organize screenshots

- Press **Ctrl+F** to search filenames, app labels and indexed text. **Ctrl+K** opens Quick Search across folders.
- Enable **Settings → Text recognition (OCR)** for new screenshots or the entire library. OCR starts off. Windows OCR works locally. [Optional Enhanced OCR](GUIDE.md#enhanced-ocr) uses PaddleOCR Mobile on individual images.
- Mark favorites and group related screenshots into collections.
- Press **F5** to rescan your folders. Double-click the tray icon to reopen the gallery.

The Store edition has its own library and uses Windows OCR. The MSI and portable editions share a library and support optional Enhanced OCR. Back up any images in the legacy Store Inbox before resetting or uninstalling the app.

[Full guide](GUIDE.md) · [Contributing](CONTRIBUTING.md) · [Report a security issue](SECURITY.md)

[MIT License](LICENSE) © 2026 Bellawan Kusuma
