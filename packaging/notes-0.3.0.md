## Capture preview for Windows 11 x64

Turn on **Settings → Capture → Enable capture preview** and press **Ctrl+Shift+4**. You can also choose **Ctrl+Shift+5** or use the tray menu.

- Select a region, redact sensitive details, blur, pixelate or draw a box. Undo and redo edits before exporting.
- Save to your library with **Ctrl+L**, save a separate PNG with **Ctrl+S**, copy with **Ctrl+C** or open Windows Share.
- Choose a destination in Settings. The default is the Shotbase subfolder of your Windows Screenshots folder. Review the folder monitoring prompt before granting access.
- Optional source estimation uses window positions and the selected area. Labels can be inaccurate or unavailable.

## Before you install

The MSI installs for the current user. For portable use, extract the entire ZIP. Both GitHub packages are unsigned. Compare the SHA-256 of the downloaded file with SHA256SUMS.txt using Get-FileHash in PowerShell. Quit Shotbase and back up your library and original images, including any legacy Inbox, before changing installations.

Capture is experimental and designed for a single SDR display. Mixed DPI, HDR, concurrent editions, upgrade and recovery scenarios still have limited validation. Avoid running multiple editions together. Use Redact for private content. Clipboard history and synced folders can retain copies. If Esc leaves Windows Share open, close the Share panel to return to your edits.

To disable Capture, clear **Enable capture preview**. Saved files and monitored folders remain in place.
