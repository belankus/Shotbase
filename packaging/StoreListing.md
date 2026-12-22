# Shotbase for Microsoft Store

## Product settings

| Field | Value |
| --- | --- |
| Name | Shotbase |
| Publisher | Bellawan Kusuma |
| Category | Productivity |
| Price | Free |
| Language | English (United States) |
| Platform | Windows 11 24H2 or later, x64 |
| Support | https://github.com/belankus/Shotbase/issues |
| Privacy policy | https://shotbase.netlify.app/privacy.html |
| Website | https://shotbase.netlify.app/ |
| Store ID | 9NB48KCQLWFK |

## Short description

Find screenshots by filename, app or text in the image. Keep your library on your Windows PC.

## Description

Shotbase brings screenshots from multiple folders into one searchable gallery. Add a folder and browse your PNG and JPEG images by date. Mark favorites or group related screenshots into collections without moving the originals.

Looking for a message or an error code? Turn on Windows text recognition to search for words inside screenshots. Choose whether to index existing images or just new ones. Recognition runs on your device and uses the language support installed in Windows.

Press Ctrl+K in the gallery to search across folders. You can keep monitoring folders after closing the gallery, pause from the system tray or quit entirely. Startup at sign-in is optional.

Shotbase is free and open source. No account is required.

## Features

- Monitor multiple folders and exclude individual subfolders.
- Find screenshots by filename, app label or recognized text.
- Review images in a timeline and organize them with favorites and collections.
- Copy recognized text from a screenshot preview.
- Switch between light and dark themes.

## Release notes

First Microsoft Store release. This edition uses the Windows OCR engine and keeps its own library separate from the MSI and portable editions.

## Certification notes for reviewers

No sign-in or paid service is required. Open the gallery and choose Add folder. Select a test folder containing PNG or JPEG files and confirm. Add a new image to verify monitoring. Press Ctrl+K in the gallery and search for its filename.

Use Alt+S to open Settings. Under Text recognition, enable Windows OCR and open an image containing clear text in an installed language. Manual recognition is available if automatic jobs are waiting for power or idle conditions.

Closing the gallery can leave the agent running. Right-click the Shotbase tray icon to pause, resume or quit. Startup is disabled by default.

## Full trust justification

Shotbase is a WinUI desktop application. The gallery launches the packaged shotbase-agent.exe to monitor selected folders, update the local search index, run Windows OCR and manage the notification area icon. The agent can reopen the packaged gallery and ask Windows to show the Inbox folder. Optional source estimation observes foreground application activity to suggest labels. This Store build excludes the external Python OCR launcher and model installer.

## Screenshot captions

1. Browse screenshots by date, filter by app and group images into collections.
2. Open a screenshot to read and copy text recognized locally by Windows OCR.
3. Press Ctrl+K in the gallery to search across folders by filename, application or recognized text.

## Internal submission checklist

- Open [Shotbase in Partner Center](https://partner.microsoft.com/en-us/dashboard/products/9NB48KCQLWFK/overview) and choose Start submission.
- Review availability, markets, free pricing and release timing. Complete the age-rating questionnaire.
- Upload Shotbase-0.2.2-x64.msix under Packages. Review the full trust declaration and package validation results.
- Use the English (United States) listing, the 300 × 300 app icon and the three numbered screenshots with captions in order.
- Enter the public privacy URL, support URL and reviewer notes. Review all fields before submitting for certification.
