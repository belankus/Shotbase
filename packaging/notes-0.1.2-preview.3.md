Shotbase organizes screenshots locally on Windows 11 x64. This first public preview includes a WinUI 3 gallery and a Rust background agent.

## Highlights

- Browse by date or app, search filenames and labels, and organize screenshots with favorites and collections.
- Monitor multiple folders from the system tray. Use the folder tree in Settings to exclude subfolders or bring them back.
- Enable experimental app detection in Settings, or assign a label and icon manually in **Edit app**.
- Choose whether Shotbase starts in the tray when you sign in.

## Install or upgrade

Choose **Shotbase-0.1.2-preview.3-x64.msi** for a per-user installation or extract **Shotbase-0.1.2-preview.3-x64.zip** to a folder and run **Shotbase.exe**. Both include the required runtimes. Quit any running portable copy before switching builds.

**This preview is unsigned.** Windows may display an unverified publisher warning. Compare the SHA-256 hash of your download with the corresponding line in **SHA256SUMS.txt**. For the MSI, run this in PowerShell from your download folder.

```powershell
Get-FileHash .\Shotbase-0.1.2-preview.3-x64.msi -Algorithm SHA256
```

## Known limitations

- Source detection is off by default. Estimates can be incorrect or show Unknown.
- Editing an app name applies to the selected screenshot. New screenshots may still use the detected name, such as explorer instead of File Explorer.
- Excluding a folder keeps the original images but removes their indexed labels, favorites, previews and collection memberships. Including it again does not restore that metadata.

[Build and test results](https://github.com/belankus/Shotbase/actions/runs/50483421331) · [User guide](https://github.com/belankus/Shotbase/blob/v0.1.2-preview.3/README.md)
