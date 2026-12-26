# Run from PowerShell 7 on an interactive Windows desktop with a Debug x64 build.
param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M0.ps1" -BuildFolder $BuildFolder -HelpersOnly -FreshQuickStart
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class QuickStartTray {
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
}
'@

function Find-Control([string]$label,[switch]$AllowOffscreen) {
    foreach($node in Get-Elements){
        try {
            if($node.Current.Name -eq $label -and ($AllowOffscreen -or !$node.Current.IsOffscreen)){return $node}
        } catch [Windows.Automation.ElementNotAvailableException] { }
    }
}

function Wait-Control([string]$label,[switch]$AllowOffscreen) {
    for($attempt=0;$attempt -lt 60;$attempt++){
        $node=Find-Control $label -AllowOffscreen:$AllowOffscreen
        if($node){return $node}
        Start-Sleep -Milliseconds 200
    }
    throw "Missing visible control $label"
}

function Invoke-Control([string]$label) {
    (Wait-Control $label).GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}

try {
    $trayOnly=Start-Process $exe -ArgumentList '--tray' -PassThru
    if(!$trayOnly.WaitForExit(12000) -or $trayOnly.ExitCode -ne 0){throw 'Tray-only startup failed'}
    if(!(Test-Path "$env:SHOTBASE_HOME\quick-start.pending") -or (Test-Path "$env:SHOTBASE_HOME\quick-start.seen")){
        throw 'Tray startup changed onboarding completion'
    }

    $script:ui=Start-Process $exe -PassThru
    Wait-Control 'Welcome to Shotbase' | Out-Null
    Invoke-Control 'Not now'
    for($attempt=0;$attempt -lt 30 -and !(Test-Path "$env:SHOTBASE_HOME\quick-start.seen");$attempt++){
        Start-Sleep -Milliseconds 100
    }
    $seen=Get-Item "$env:SHOTBASE_HOME\quick-start.seen"
    Close-Gallery

    $script:ui=Start-Process $exe -PassThru
    Wait-Control 'All screenshots' | Out-Null
    Start-Sleep -Milliseconds 500
    if(Find-Control 'Welcome to Shotbase'){throw 'Onboarding reopened automatically'}

    Invoke-Control 'Settings'
    $quickStart=Wait-Control 'Show quick start' -AllowOffscreen
    $pattern=$null
    if($quickStart.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$pattern)){
        $pattern.ScrollIntoView()
    }
    $quickStart.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Wait-Control 'Welcome to Shotbase' | Out-Null
    Invoke-Control 'Try capture'
    Wait-Control 'Capture from anywhere' | Out-Null
    Invoke-Control 'Done'
    if((Get-Item -LiteralPath $seen.FullName).LastWriteTimeUtc -ne $seen.LastWriteTimeUtc){
        throw 'Replaying onboarding changed the completion marker'
    }
    'PASS tray startup, one-time onboarding, replay from Settings, and capture tip'
} finally {
    try { Close-Gallery } finally {
        $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $tray=[QuickStartTray]::FindWindow('Shotbase.Tray',"Shotbase-$sid-$hash")
        if($tray -ne [IntPtr]::Zero){[void][TestWindow]::PostMessage($tray,273,5,0)}
    }
}
