param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
function Check-Rule($name,$state){
    Wait-Check "$name $state" {
        $node=Find-Control CheckBox "Monitor $name"
        $node -and $node.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -eq $state
    }
}
function Toggle-Rule($name){
    $node=Find-Control CheckBox "Monitor $name"
    $node.SetFocus()
    Start-Sleep -Milliseconds 200
    [TestWindow]::Key($ui.MainWindowHandle,32)
    Start-Sleep -Milliseconds 400
}
function Folder-Action($name){
    Click-Button 'Folder actions for Inbox'
    $item=Find-Control MenuItem $name
    if(!$item){throw "Missing $name"}
    $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 400
}
try{
    $private=New-Item "$inbox\Work\Private" -ItemType Directory
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
    Copy-Item "$PSScriptRoot\fixtures\Orchid.png" $private
    $original=(Get-FileHash "$private\Orchid.png").Hash
    Start-Gallery '2 screenshots'
    Find-Tray
    $shot=(Invoke-Library).items | Where-Object name -eq 'Orchid.png'
    $null=Invoke-Library shots.app @{shotId=$shot.id;app='Private app'}
    $null=Invoke-Library indexing.pause @{paused=$true}
    Wait-Check 'Paused' {(Invoke-Library).paused}
    Click-Button Settings
    Click-Button 'Folders in Inbox'
    Start-Sleep -Milliseconds 700

    Check-Rule Work On
    if(Find-Control CheckBox 'Monitor Private'){throw 'Nested folder loaded early'}
    $branch=Get-Elements | Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::TreeItem} | Select-Object -First 1
    $branch.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
    Check-Rule Private On
    Toggle-Rule Private
    Wait-Check 'Impact and warning' {Get-Elements | Where-Object {$_.Current.Name -like '*1 screenshot will*app labels*Original files*'}}
    Click-Button Cancel
    if((Invoke-Library).excluded.Count){throw 'Cancel mutated rules'}
    Check-Rule Private On
    Toggle-Rule Private
    Click-Button Exclude
    Check-Rule Work Indeterminate
    Check-Rule Private Off
    if((Invoke-Library).items.Count -ne 1 -or (Test-Path "$env:SHOTBASE_HOME\cache\$($shot.id).png")){throw 'Exclusion did not purge while paused'}
    Folder-Action 'Collapse all'
    Wait-Check 'Tree collapsed' {!(Find-Control CheckBox 'Monitor Work')}
    Folder-Action 'Expand all'
    Check-Rule Private Off
    Toggle-Rule Private
    Click-Button Include
    Check-Rule Work On
    Wait-Check 'Include waits while paused' {$data=Invoke-Library; !$data.excluded.Count -and $data.items.Count -eq 1}
    $null=Invoke-Library indexing.pause @{paused=$false}
    Wait-Check 'Reindexed without previous metadata' {$data=Invoke-Library; $data.items.Count -eq 2 -and !($data.items | Where-Object app)}
    Wait-Check 'Active count' {Find-Control Text 'Active · 2 screenshots'}
    Folder-Action 'Rescan folder'
    Check-Rule Private On
    Toggle-Rule Private
    Click-Button Exclude
    Check-Rule Work Indeterminate
    Toggle-Rule Work
    Click-Button Include
    Check-Rule Work On
    Wait-Check 'Include all clears descendant rules' {!(Invoke-Library).excluded.Count}
    Click-Button 'Back to gallery'
    Click-Button Settings
    Check-Rule Private On
    if((Get-FileHash "$private\Orchid.png").Hash -ne $original){throw 'Original modified'}
    'PASS Original SHA-256 unchanged'
    $shell=New-Object -ComObject Shell.Application
    Folder-Action 'Open in Explorer'
    Wait-Check 'Explorer opens the selected fixture root' {
        $script:folderWindow=$shell.Windows() | Where-Object { $_.Document.Folder.Self.Path -eq $inbox.FullName } | Select-Object -First 1
        $null -ne $folderWindow
    }
    if($folderWindow.Document.Folder.Self.Path -eq $inbox.FullName){$folderWindow.Quit()}
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
