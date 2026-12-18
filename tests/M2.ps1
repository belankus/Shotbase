param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly

try {
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\Code Review.png"
    Copy-Item "$PSScriptRoot\fixtures\Lagoon.png" "$inbox\Code Budget.png"
    Copy-Item "$PSScriptRoot\fixtures\Orchid.png" "$inbox\Design.png"
    Start-Gallery '3 screenshots'
    Find-Tray
    $data=Invoke-Library
    if($data.contextEnabled -ne $false -or ($data.items | Where-Object appSource -ne unknown)){throw 'Unsafe defaults'}
    Open-Image 'Code Review.png'
    Wait-Check 'Unknown reason and opt-in hint' {Get-Elements | Where-Object {$_.Current.Name -like 'Unknown · App detection was off*Enable Application context*'}}
    Click-Button 'Edit app'
    Set-Text 'Application name' 'VS Code'
    Click-Button 'Save'
    Wait-Check 'Manual source' {Find-Control Text 'VS Code · Manual'}
    Click-Button Back
    Set-Text 'Search filenames' 'CODE'
    Check-Status '2 screenshots'
    $box=Find-Control ComboBox Applications
    $box.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
    Start-Sleep -Milliseconds 500
    $option=Find-Control ListItem 'VS Code'
    $option.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    $box.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse()
    Check-Only 'Code Review.png'
    Click-Button 'Clear filters'
    Set-Text 'Search filenames' 'vs REVIEW'
    Check-Only 'Code Review.png'
    Click-Button 'Clear filters'
    Open-Image 'Design.png'
    Click-Button 'Clear app'
    Wait-Check 'Explicit clear' {Find-Control Text 'Unknown · Cleared manually'}
    Click-Button Back
    Close-Gallery
    Stop-TestAgent
    Start-Gallery '3 screenshots'
    Find-Tray
    $items=(Invoke-Library 'shots.list').items
    if(($items | Where-Object name -eq 'Design.png').appSource -ne 'cleared' -or
       ($items | Where-Object name -eq 'Code Review.png').app -ne 'VS Code'){throw 'Manual metadata lost'}
    'PASS restart and rescan'
} finally {try{Close-Gallery}finally{Stop-TestAgent}}
