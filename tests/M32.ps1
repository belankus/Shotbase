param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$TestClipboard)
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
function Get-Zoom {
    (Find-Control Slider 'Thumbnail size').GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern)
}
function Get-Apps {
    Get-Elements | ForEach-Object {$_.Current.Name} | Where-Object {$_ -like 'Filter by *'}
}
try {
    $apps=@('Microsoft Edge','VS Code','One','Two','Three','Zeta','Zeta',$null)
    foreach($n in 0..7){Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\Image$n.png"}
    Start-Gallery '8 screenshots'
    Find-Tray
    Wait-Check 'Unknown fallback' {Find-Control Text 'Unknown'}
    $library=Invoke-Library
    foreach($n in 0..6){
        $id=($library.items|Where-Object Name -eq "Image$n.png").id
        $null=Invoke-Library shots.app @{shotId=$id;app=$apps[$n]}
    }
    Wait-Check 'Ranked top five' {
        (@(Get-Apps) -join ',') -eq 'Filter by Zeta,Filter by Microsoft Edge,Filter by One,Filter by Three,Filter by Two'
    }
    Click-Button 'Show all'
    Wait-Check 'All known apps' { @(Get-Apps).Count -eq 6 }
    Click-Button 'Show less'
    Click-Button Apps
    Wait-Check 'Apps collapsed' {!(Get-Apps)}
    Click-Button Apps
    Click-Button Collections
    Wait-Check 'Collections collapsed' {!(Find-Control Button 'New collection')}
    Click-Button Collections
    Click-Button 'Filter by Zeta'
    Check-Status '2 screenshots'
    Click-Button 'Clear filters'
    Check-Status '8 screenshots'
    Click-Button Pause
    Wait-Check 'Paused' {(Invoke-Library).paused}
    Click-Button Resume
    Wait-Check 'Resumed' {!(Invoke-Library).paused}
    Click-Button 'Filter by Microsoft Edge'
    Check-Status '1 screenshot'
    $before=(Find-Control ListItem 'Image0.png').Current.BoundingRectangle.Width
    (Get-Zoom).SetValue(410)
    Wait-Check 'Larger thumbnails' {(Find-Control ListItem 'Image0.png').Current.BoundingRectangle.Width -gt $before}
    (Find-Control ListItem 'Image0.png').SetFocus()
    Wait-Check 'Quick actions on keyboard focus' {(Find-Control Button 'Copy') -and (Find-Control Button 'More')}
    if($TestClipboard){
        Add-Type -AssemblyName System.Windows.Forms
        Click-Button Copy
        Wait-Check 'Copied fixture' {
            if(!(Find-Control Text 'Image copied')){return $false}
            $image=[Windows.Forms.Clipboard]::GetImage()
            $source=[Drawing.Image]::FromFile("$inbox\Image0.png")
            try{$image -and $image.Width -eq $source.Width -and $image.Height -eq $source.Height}
            finally{$source.Dispose();if($image){$image.Dispose()}}
        }
    }
    (Find-Control ListItem 'Image0.png').SetFocus()
    Click-Button Favorite
    Wait-Check 'Favorite persisted' {((Invoke-Library).items | Where-Object Name -eq 'Image0.png').favorite}
    (Find-Control ListItem 'Image0.png').SetFocus()
    Click-Button More
    Wait-Check 'More actions' {Find-Control MenuItem 'Open preview'}
    (Find-Control MenuItem 'Open preview').GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Wait-Check 'Preview' {Find-Control Button Back}
    Click-Button Back
    Wait-Check 'Focus restored after preview' {
        [Windows.Automation.AutomationElement]::FocusedElement.Current.Name -eq 'Image0.png'
    }
    [TestWindow]::Key($ui.MainWindowHandle,121)
    Wait-Check 'F10 opens actions' {Find-Control MenuItem 'Show in folder'}
    (Find-Control MenuItem 'Unfavorite').GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Wait-Check 'Favorite removed from menu' {((Invoke-Library).items | Where-Object Name -eq 'Image0.png').favorite -eq $false}
    Close-Gallery
    Start-Gallery '8 screenshots'
    Wait-Check 'Zoom restored' {(Get-Zoom).Current.Value -eq 410}
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
