param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$OrganizerHelpersOnly)
. "$PSScriptRoot\M12.ps1" -BuildFolder $BuildFolder -LibraryHelpersOnly

function Find-Control($type,$name) {
    Get-Elements | Where-Object {
        $_.Current.ControlType.ProgrammaticName -eq "ControlType.$type" -and $_.Current.Name -eq $name
    } | Select-Object -First 1
}
function Click-Button($name) {
    $button=Find-Control Button $name
    if(!$button){throw "Missing $name. Controls: $((Get-Elements | ForEach-Object {$_.Current.Name}) -join ', ')"}
    $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 350
}
function Set-Text($label,$value) {
    $field=Find-Control Edit $label
    if(!$field){throw "Missing $label"}
    $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($value)
    Start-Sleep -Milliseconds 300
}
function Check-Status($text){
    Wait-Check $text {Get-Elements | Where-Object {$_.Current.AutomationId -eq 'Status' -and $_.Current.Name -eq $text}}
}
function Check-Album($label){
    $node=Find-Control CheckBox $label
    $node -and $node.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -eq 'On'
}
function New-Album($name){
    Click-Button 'Create and add'
    Wait-Check 'Collection dialog' {Find-Control Edit 'Collection name'}
    Set-Text 'Collection name' $name
    Click-Button 'Create'
    Wait-Check "Added to $name" {Check-Album $name}
}
function Open-Image($name){
    $item=Find-Control ListItem $name
    $item.SetFocus()
    [TestWindow]::Key($ui.MainWindowHandle,13)
    Wait-Check "Opened $name" {Find-Control Button 'Back'}
}
function Check-Only($name){
    Check-Status '1 screenshot'
    Wait-Check "Only $name" {Find-Control ListItem $name}
}
if($OrganizerHelpersOnly){return}
try {
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\code Review.png"
    Copy-Item "$PSScriptRoot\fixtures\Lagoon.png" "$inbox\Code Budget.png"
    Copy-Item "$PSScriptRoot\fixtures\Orchid.png" "$inbox\Design.png"
    $before=Get-Hashes
    Start-Gallery '3 screenshots'
    Set-Text 'Search filenames' 'CODE'
    Check-Status '2 screenshots'
    Set-Text 'Search filenames' ' review   CODE '
    Check-Only 'code Review.png'
    Open-Image 'code Review.png'
    Click-Button 'Add favorite'
    Wait-Check 'Favorite set' {Find-Control Button 'Remove favorite'}
    New-Album 'Projects'
    New-Album 'Reference'
    if(!(Check-Album 'Projects')){throw 'Previous membership lost'}
    foreach($expected in $false,$true) {
        $node=Find-Control CheckBox 'Reference'
        $node.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle()
        Wait-Check "Membership toggled to $expected" { (Check-Album 'Reference') -eq $expected }
        Start-Sleep -Milliseconds 350
    }
    Click-Button 'Back'
    Click-Button 'Projects'
    Check-Only 'code Review.png'
    Set-Text 'Search filenames' 'budget'
    Check-Status 'No matches'
    Click-Button 'Clear filters'
    Check-Status '3 screenshots'
    Click-Button 'Favorites'
    Set-Text 'Search filenames' 'CODE'
    Check-Only 'code Review.png'
    Click-Button 'Projects'
    Click-Button 'Delete collection'
    Click-Button 'Delete'
    Wait-Check 'Other collection retained' {!(Find-Control Button 'Projects') -and (Find-Control Button 'Reference')}
    Close-Gallery
    Stop-TestAgent
    Start-Gallery '3 screenshots'
    Click-Button 'Reference'
    Check-Only 'code Review.png'
    Click-Button 'Favorites'
    Check-Only 'code Review.png'
    Open-Image 'code Review.png'
    if(!(Check-Album 'Reference') -or !(Find-Control Button 'Remove favorite')){throw 'Restart lost metadata'}
    Click-Button 'Remove favorite'
    Wait-Check 'Favorite removed' {Find-Control Button 'Add favorite'}
    Click-Button 'Back'
    Check-Status 'No matches'
    Click-Button 'Reference'
    Check-Only 'code Review.png'
    if((Get-Hashes) -ne $before){throw 'Sources changed'}
    'PASS restart and SHA-256'
    Close-Gallery
    foreach($scale in 125,200){
        if($env:SHOTBASE_RELEASE_REGRESSION){ "SKIP debug-only simulated scale $scale"; continue }
        if($env:USERNAME -eq 'WDAGUtilityAccount'){$env:SHOTBASE_VISUAL='1'}
        $env:SHOTBASE_TEST_SCALE="$scale"
        $env:SHOTBASE_TEST_THEME=if($scale -eq 125){'Light'}else{'Dark'}
        Start-Gallery '3 screenshots'
        Click-Button 'Toggle sidebar'
        Click-Button 'Reference'
        Check-Only 'code Review.png'
        Click-Button 'Clear filters'
        Check-Status '3 screenshots'
        Close-Gallery
    }
    if($env:USERNAME -eq 'WDAGUtilityAccount'){$env:SHOTBASE_VISUAL=''}
    $env:SHOTBASE_TEST_SCALE=''
    $env:SHOTBASE_TEST_THEME=''
    Stop-TestAgent

    $tiny=[Drawing.Bitmap]::new(40,30)
    try{
        foreach($n in 1..62){
            $file=Join-Path $inbox ("Equal-{0:00}.png" -f $n)
            $tiny.Save($file,[Drawing.Imaging.ImageFormat]::Png)
            [IO.File]::SetCreationTimeUtc($file,[DateTimeOffset]::Parse('2026-12-01T12:00Z').UtcDateTime)
        }
    }finally{$tiny.Dispose()}
    $script:ui=Start-Process $exe -PassThru
    Check-Status '65 screenshots'
    Set-Text 'Search filenames' 'equal'
    Check-Status '62 screenshots'
    $seen=[Collections.Generic.HashSet[string]]::new()
    $grid=Get-Elements | Where-Object {$_.Current.AutomationId -eq 'Shots'} | Select-Object -First 1
    $scroll=$grid.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
    foreach($p in 0..20){
        $scroll.SetScrollPercent(-1,$p*5)
        Start-Sleep -Milliseconds 125
        Get-Elements | Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::ListItem} | ForEach-Object {[void]$seen.Add($_.Current.Name)}
    }
    if($seen.Count -ne 60){throw "Page one contains $($seen.Count) unique entries"}
    Click-Button 'Next page'
    Wait-Check 'Page two' { Find-Control Text '2 / 2' }
    Get-Elements | Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::ListItem} | ForEach-Object {[void]$seen.Add($_.Current.Name)}
    if($seen.Count -ne 62){throw 'Equal timestamps skipped or repeated'}
    Click-Button 'Previous page'
    Wait-Check 'Page one restored' { Find-Control Text '1 / 2' }
    'PASS 62 equal timestamps, no duplicates'
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
