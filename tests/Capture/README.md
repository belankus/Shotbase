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
