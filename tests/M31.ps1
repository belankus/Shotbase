param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class SettingsKeys {
 [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
 public static void Open(IntPtr target) {
   if(target==IntPtr.Zero || GetForegroundWindow()!=target)throw new Exception("Gallery not foreground");
   keybd_event(18,0,0,UIntPtr.Zero);
   try {keybd_event(83,0,0,UIntPtr.Zero);keybd_event(83,0,2,UIntPtr.Zero);}
   finally { keybd_event(18,0,2,UIntPtr.Zero); }
 }
}
'@
function Get-PageScroll {
    $grid=Get-Elements | Where-Object {$_.Current.AutomationId -eq 'Shots'} | Select-Object -First 1
    $grid.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
}
function Check-Settings {
    Wait-Check 'Settings content, six sections and hidden search' {
        $names=@(Get-Elements | ForEach-Object {$_.Current.Name})
        $names -contains 'Appearance' -and $names -contains 'General' -and
        $names -contains 'Screenshot folders' -and $names -contains 'Application context' -and
        $names -contains 'Privacy' -and $names -contains 'About' -and
        $names -like 'MIT License*Bellawan Kusuma' -and $names -like 'Shotbase 0.4.0*' -and
        $names -contains 'Back to gallery' -and $names -notcontains 'Search filenames'
    }
}
function Toggle-Background {
    $box=Find-Control CheckBox 'Keep running in the background'
    $box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle()
}
try{
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
    Start-Gallery '1 screenshot'
    Find-Tray
    $initial=(Find-Control Button Settings).Current.BoundingRectangle
    foreach($n in 1..15){$null=Invoke-Library collections.create @{name="Test collection $n"}}
    Wait-Check 'Long sidebar loaded' {Find-Control Button 'Test collection 15'}
    $pinned=(Find-Control Button Settings).Current.BoundingRectangle
    if(!$pinned.Width -or [math]::Abs($initial.Bottom-$pinned.Bottom) -gt 1){throw 'Settings moved'}
    'PASS pinned Settings'
    Click-Button Settings
    Check-Settings
    if(!(Invoke-Library library.snapshot).ocrSupported -and (Test-GalleryText 'Text recognition (OCR)')){
        throw 'Unsupported OCR card visible'
    }
    if((Find-Control Button Settings).Current.ItemStatus -ne 'Current page'){throw 'Missing active state'}
    Click-Button 'Application context · On'
    Wait-Check 'Application settings dialog' {Find-Control Button Save}
    $estimate=(Find-Control CheckBox 'Estimate source apps').GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
    if($estimate.Current.ToggleState -ne 'On'){throw 'Expected estimation on initially'}
    $estimate.Toggle()
    Set-Text 'Excluded apps (comma-separated)' 'TestBlocked.exe'
    Click-Button Save
    Wait-Check 'Exclusion saved with detection off' {
        $data=Invoke-Library
        $data.excludedApps -eq 'TestBlocked.exe' -and $data.contextEnabled -eq $false
    }
    $box=Find-Control ComboBox 'App theme'
    $menu=$box.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern)
    $menu.Expand()
    Start-Sleep -Milliseconds 500
    (Find-Control ListItem Dark).GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    $menu.Collapse()
    Wait-Check 'Settings ready after theme change' {Find-Control Button 'Back to gallery'}
    Wait-Check 'Dark theme saved' { (Get-Content "$env:SHOTBASE_HOME\theme.txt" -Raw) -eq 'Dark' }
    Click-Button 'Back to gallery'
    Check-Status '1 screenshot'
    $tiny=[Drawing.Bitmap]::new(160,90)
    try{
        foreach($n in 1..90){$tiny.Save("$inbox\Project-$n.png",[Drawing.Imaging.ImageFormat]::Png)}
    }finally{$tiny.Dispose()}
    Check-Status '91 screenshots'
    Set-Text 'Search filenames' 'Project'
    Check-Status '90 screenshots'
    Click-Button 'Next page'
    Wait-Check 'Second page' {Find-Control Text '2 / 2'}
    $scroll=Get-PageScroll
    $scroll.SetScrollPercent(-1,55)
    Start-Sleep -Milliseconds 700
    $grid=Get-Elements | Where-Object {$_.Current.AutomationId -eq 'Shots'}|Select-Object -First 1
    $view=$grid.Current.BoundingRectangle
    $tile=Get-Elements|Where-Object {
        $_.Current.ControlType -eq [Windows.Automation.ControlType]::ListItem -and
        $_.Current.Name -like 'Project-*.png' -and $_.Current.BoundingRectangle.Top -gt $view.Top+50 -and
        $_.Current.BoundingRectangle.Bottom -lt $view.Bottom
    }|Select-Object -First 1
    $tile.SetFocus()
    Start-Sleep -Milliseconds 300
    $origin=$tile.Current.Name
    $before=$scroll.Current.VerticalScrollPercent
    [SettingsKeys]::Open($ui.MainWindowHandle)
    Check-Settings
    Start-Sleep -Milliseconds 350
    [TestWindow]::Key($ui.MainWindowHandle,27)
    Check-Status '90 screenshots'
    Wait-Check 'Same page and keyboard focus' {
        (Find-Control Text '2 / 2') -and [Windows.Automation.AutomationElement]::FocusedElement.Current.Name -eq $origin
    }
    $after=(Get-PageScroll).Current.VerticalScrollPercent
    if($before -lt 10 -or [math]::Abs($before-$after) -gt 1){throw "Scroll $before -> $after"}
    "PASS viewport $before -> $after"
    Invoke-Tray 4
    Check-Settings
    Click-Button Favorites
    Wait-Check 'Favorites navigation leaves settings' {Find-Control Edit 'Search filenames'}
    Click-Button Settings
    Toggle-Background
    Wait-Check 'Exit preference saved' {Test-Path "$env:SHOTBASE_HOME\exit-on-close"}
    Close-Gallery
    Wait-Check 'Opt-out quits the tray' {!(Get-TestAgent)}
    foreach($scale in 125,200){
        if($env:SHOTBASE_RELEASE_REGRESSION){ "SKIP debug-only simulated scale $scale"; continue }
        if($env:USERNAME -eq 'WDAGUtilityAccount'){$env:SHOTBASE_VISUAL='1'}
        $env:SHOTBASE_TEST_SCALE="$scale"
        $env:SHOTBASE_TEST_THEME=if($scale -eq 125){'Light'}else{'Dark'}
        $script:ui=Start-Process $exe -PassThru
        Check-Status '91 screenshots'
        Click-Button 'Toggle sidebar'
        Click-Button Settings
        Check-Settings
        if(Check-Album 'Keep running in the background'){throw 'Lost exit preference'}
        Click-Button 'Back to gallery'
        Check-Status '91 screenshots'
        Close-Gallery
        Wait-Check "Compact $scale exit" {!(Get-TestAgent)}
    }
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
