# G1 capture tests

Use a **disposable Windows Sandbox only** for interactive tests. Run in the logged-in guest desktop, keep the session visible and leave focus alone. The harness displays a full-screen synthetic pattern, injects Ctrl+Shift+4, posts tray commands and closes test processes. Install.ps1 adds a temporary guest signing certificate to TrustedPeople. Discard the guest afterwards.

Build from an isolated working copy in a fresh PowerShell with the normal packaging prerequisites, Visual Studio x64 C++ tools and Windows SDK 26100 or later. Set $env:ShotbaseCaptureTest='true' for packaging/Build.ps1 and packaging/Build.ps1 -Store. Never publish these instrumented builds. Use a separate clean output for normal builds. For the optional native comparison, run in an x64 VS developer shell

    cl /nologo /std:c++20 /EHsc /O2 /MT tests\Capture\NativeProbe.cpp /Fo:probe.obj /Fe:NativeProbe.exe /link /SUBSYSTEM:WINDOWS

Map a dedicated input directory read-only to C:\Input and an empty writable output directory to C:\Results. Disable networking and clipboard, enable vGPU. Supply the files from this directory, the portable ZIP with Shotbase.exe at its root as G1c.zip, G1.msi, unsigned G1.msix, x64 Windows SDK signtool.exe and its adjacent signing/Appx DLLs and manifests, and optionally NativeProbe.exe. Inside the guest run

    New-Item C:\G1 -ItemType Directory
    & C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:winexe /out:C:\G1\Pattern.exe C:\Input\Pattern.cs
    Expand-Archive C:\Input\G1c.zip C:\G1\AppC
    Set-Location C:\Input

Run each line separately in the guest and check the corresponding transcript before proceeding.

    powershell -NoProfile -ExecutionPolicy Bypass -File .\Run.ps1 -Trials 4 -Run portable
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Run.ps1 -Trials 100 -Pairs -Run series
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Run.ps1 -Conflict -Run collision
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Run.ps1 -Trials 4 -PauseCheck -Run pause
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Edition MSI
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Run.ps1 -Edition MSI -Trials 4 -Run smoke-MSI
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Edition MSIX
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Run.ps1 -Edition MSIX -Trials 4 -Run smoke-MSIX
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Check.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Audit.ps1

Use Run.ps1 -Trials 100 -Pairs -Native -Run native only for latency diagnosis. Its minimal preview skips export on cancel and has no interactive message loop. The application series exercises Escape in the packaged shotbase-capture.exe. Its WGC path uses D3D11 WARP, a staging texture, row-pitch-aware CPU readback and a Win32 window. deviceMs includes monitor and SDR checks, waitMs includes pool/session setup through first frame, copyMs covers readback and disposeMs includes teardown. The optional historical comparator has no breakdown. Each pair restarts the tray before its first shot. Both shots launch a fresh process. Timing ends after the preview calls DwmFlush. No disk cache flush. GPU counters are a sample after exit.

Inside the guest run powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\Verify.ps1 C:\Results series for pixel, timing and p95 checks. Only the verified synthetic crop is written as PNG. Check DONE markers and package identity separately for smoke runs. Use unique run names to preserve failed attempts.

## G2 interactive design check

Use the same isolated guest and the matching instrumented capture host. Include EditorTest.cs, EditorTest.ps1, Pattern.cs and the instrumented shotbase-capture.exe in C:\Input. The desktop must be at least 936 by 600 physical pixels at 125% for the scenario screenshot. Leave the guest desktop visible while the driver owns focus.

    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\EditorTest.ps1 -CheckShare

The driver copies the supplied test host over the guest portable copy, draws a simulated review window, checks UI Automation, sends mouse and keyboard input, writes a uniquely named PNG inside C:\G1 and verifies it against the screen fixture. It retries the same destination to check that an existing file survives. The optional Share check only dismisses the system surface or checks for a fallback. No recipient is selected. Test-only model checks use a marker removed in finally. Review model.log, editor.log, interaction.txt, editor.png and export.png. Keep previous results separately before repeating. The driver never runs on the host. Rerun the 100 paired hotkeys with this executable after the driver exits.

Preview shortcuts include Ctrl+A for the entire monitor, S for selection, R for opaque masking, arrows to move, Shift+arrows to resize, Ctrl for a ten-pixel step, Enter to apply a pending keyboard mask, Ctrl+Z/Y, Ctrl+S for a new PNG and Esc to cancel. The selection does not move masks relative to the captured monitor. The 64-mask limit rejects another mask without dropping older ones.

## G2.1 floating toolbar

Keep the G2 guest configuration, with ToolbarTest.ps1 and the latest matching EditorTest, Pattern and instrumented native binary in C:\Input. For a complete run including the binary and export hashes, paired hotkeys and cleanup, run ToolbarMatrix.ps1 in a fresh guest PowerShell with all scripts in C:\Input. For individual scenarios run these commands sequentially inside the prepared guest. A nonzero exit invalidates that run even if older PNGs exist.

    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\ToolbarTest.ps1 -Theme light
    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\ToolbarTest.ps1 -Theme dark
    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\ToolbarTest.ps1 -Theme contrast
    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\ToolbarTest.ps1 -Theme system

Each run stores evidence under C:\Results\<theme>. Light and dark exercise the gallery palettes against synthetic documents. Contrast selects the system-color rendering path over a busy background, without changing the operating system theme. Forced modes disable animation. System uses guest preferences. Verify the binary hash, nine registered tooltips, four corners at five DPIs, extreme selections, forward and reverse focus, F2 visibility, redaction and exact PNG output. Inspect the screenshots. Follow with the G1 paired series in a new guest PowerShell process. Full OS contrast themes, assistive technology and physical mixed-DPI hardware need separate coverage.

## Gallery activation

In an English Windows Sandbox guest with an interactive desktop, install the MSI, enable Ctrl+Shift+4, leave the default output folder selected and open the gallery. Put Pattern.exe in C:\G1, provide a writable C:\Results and keep the active Shotbase icon in the tray overflow. Run in a fresh PowerShell process and leave the mouse and keyboard idle.

    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\Activation.ps1

The script drives the tray menu and tray double-click, saves two synthetic screenshots, closes the gallery, then opens the first screenshot from Notification Center. Enable Shotbase notifications and clear any previous test notifications before running. On a Debug build with the non-instrumented capture host, add `-VerifyRegistration` to check that Windows registered each exact screenshot notification before opening Notification Center. Verify the installer Finish button separately.

## Snipping area

In a fresh Windows Sandbox profile, launch Shotbase with its default settings and prepare the same Pattern.exe and results directory as above. Run this test before changing any capture settings.

    powershell -NoProfile -ExecutionPolicy Bypass -File C:\Input\SnippingArea.ps1

The test launches capture with Ctrl+Shift+4, switches Rectangle → Fullscreen → Rectangle in the toolbar, checks that Select preserves the selection, then verifies a new capture starts in Rectangle and saves a fullscreen PNG with the expected dimensions. It leaves one screenshot in the guest library.
