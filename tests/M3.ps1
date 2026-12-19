param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
$startupLabel='Start Shotbase in the tray when I sign in'
$link=Join-Path $env:SHOTBASE_HOME 'Shotbase Tray.lnk'
function Toggle-Startup {
    $opt=Find-Control CheckBox $startupLabel
    $opt.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle()
}
try{
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
    Start-Gallery '1 screenshot'
    Click-Button Settings
    if(Check-Album $startupLabel){throw 'Startup should default to off'}
    Toggle-Startup
    Wait-Check 'Startup shortcut created in isolated profile' {Test-Path $link}
    $shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($link)
    if($shortcut.TargetPath -ne $exe -or $shortcut.Arguments -ne '--tray'){throw 'Invalid startup target'}
    Close-Gallery
    Stop-TestAgent
    $launch=Start-Process $shortcut.TargetPath -ArgumentList $shortcut.Arguments -PassThru -WindowStyle Hidden
    if(!$launch.WaitForExit(10000) -or $launch.ExitCode){throw 'Login launcher failed'}
    Wait-Check 'Agent starts without gallery' {Get-TestAgent}
    Find-Tray
    Wait-Check 'Login tray icon' {[TrayTest]::Icon($tray,1)}
    Copy-Item "$PSScriptRoot\fixtures\Lagoon.png" $inbox
    Wait-Check 'Login watcher active' {(Invoke-Library).items.Count -eq 2}
    Invoke-Tray 4
    Wait-Reopen
    Wait-Check 'Startup choice retained' {Check-Album $startupLabel}
    Toggle-Startup
    Wait-Check 'Startup can be disabled' {!(Test-Path $link)}
    Invoke-Tray 5
    Wait-Check 'Clean tray exit' {$ui.HasExited -and !(Get-TestAgent)}
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
