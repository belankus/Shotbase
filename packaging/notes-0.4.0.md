## Annotate screenshots before saving

- Capture a region with **Ctrl+Shift+4** or choose **Select → Fullscreen**. Adjust the selection using the corner and edge handles.
- Choose **Edit** in Compact mode or keep the Extended toolbar visible. Add text, highlights, freehand marks, boxes and arrows. Hover to find the object, drag it to move, resize a box, reposition an arrow endpoint or wrap text by dragging its frame.
- Customize colors and sizes. Add padding, rounded corners, a shadow or a gradient background. Use opaque **Redact** for private details. Blur and Pixelate may leave information readable.
- Press **Enter** to save, **Ctrl+C** to copy or open **More** for Save As and Share. Use **Open in Shotbase** on the Windows notification to view the saved screenshot.
- Revisit **Settings → Show quick start**. Local OCR remains opt-in. Search recognized text from the gallery or Quick Search.

## Before installing

Windows 11 x64. The MSI and portable ZIP are unsigned. Compare the SHA-256 of your download with SHA256SUMS.txt using PowerShell Get-FileHash. Extract the entire ZIP before running Shotbase.exe.

Back up your library before upgrading. The MSI blocks downgrades. The capture folder is monitored automatically. Capture and source app estimates default to on for new profiles and can be disabled in Settings.

## Validation limits

The 0.3.6 upgrade retained library metadata, originals and OCR settings in Windows Sandbox. Native notification delivery failed in the elevated Sandbox session. The local candidate ZIP opened the correct screenshot from a Windows notification on a standard desktop. Notification activation after an MSI upgrade still needs confirmation on a regular Windows installation.
