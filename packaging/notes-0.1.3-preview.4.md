Shotbase Preview 4 for Windows 11 x64 remembers your app name corrections across restarts.

## Changes

- In **Edit app**, save a name for future screenshots from the same executable, change one screenshot only, or forget the saved name. Programs with the same executable filename share the rule. Existing labels on other screenshots stay unchanged.
- The MSI creates desktop and Start menu shortcuts. Use the checkbox on the final screen to choose whether Shotbase opens when you select **Finish**.
- Settings now explains app naming and displays the updated About information.

## Before upgrading

Quit any portable copy. The MSI and portable build share a library by default. Opening a schema 5 library creates **library.v5.backup.db** and upgrades it to schema 6. Older builds cannot open the upgraded database. Keep a separate backup before switching versions.

Choose **Shotbase-0.1.3-preview.4-x64.msi** for a per-user install or extract **Shotbase-0.1.3-preview.4-x64.zip** in full. Both include the runtimes.

**Unsigned preview.** Compare the SHA-256 of your download with the matching entry in **SHA256SUMS.txt** before opening it.

```powershell
Get-FileHash .\Shotbase-0.1.3-preview.4-x64.msi -Algorithm SHA256
```

OCR and full-text search are experimental developer benchmarks and are unavailable in this release.
